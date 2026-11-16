# App update policy

The public `GET /v1/app-config?platform=ios&version=1.0.0` endpoint returns an installation-wide update offer before sign-in. Versions are canonical numeric `major.minor.patch` values, compared component by component. Both apps send the installed version in that form: a build suffix is dropped, missing parts become `0` (`1.1` → `1.1.0`) and parts after the third are ignored. Unknown query parameters are ignored. Store build numbers must still increase independently when publishing.

- Below `minimumVersion`: required; local skip preferences cannot dismiss it.
- At or above minimum, below `latestVersion`: optional.
- At or above latest, disabled policy, or no policy: no offer.

Each phone remembers all skipped target versions across launches and sign-outs. A new target version is offered again. Clearing app data or reinstalling may reset preferences. Cached responses are scoped to API environment and installed version; a network failure uses that cache. Without a cache, startup continues. A failed check is retried on the next return to the app; after a successful one the apps wait 60 seconds before asking again. The check runs alongside the session restore, so it does not delay startup; the update screen covers whatever is underneath. This UI gate is not server-side API access enforcement and cannot affect previously shipped clients without this feature.

## Administration

A policy is one JSON document per platform:

| Field | Meaning |
|---|---|
| `enabled` | `false` hides every prompt for the platform. |
| `minimumVersion` | Installed versions below it get the required screen, which cannot be skipped. |
| `latestVersion` | Versions from `minimumVersion` up to, but not including, this one get the optional screen. Skips are remembered per `latestVersion`, so raising it shows the optional screen again. |
| `storeUrl` | The App Store (`https://apps.apple.com/.../id<number>`) or Google Play (`https://play.google.com/store/apps/details?id=<package>`) page. |
| `required`, `optional` | `title`, `message`, `update`, `skip` for each of `ru`, `kk`, `en`. All three languages are required. |

The template is generated on a checkout of the repository, since it reads `localization/strings.json`. It needs `npm run build` in `backend/` and no database:

```sh
cd backend && npm run build
node scripts/app-updates.mjs template android > android-updates.json
node scripts/app-updates.mjs template ios > ios-updates.json
```

Templates start disabled and use Apple ID `6830778345` for iOS and package `me.jazu.app` for Android. Set the versions, edit the texts, and set `"enabled": true` only after the release is available to every affected user and supported device.

### Production (kz1)

The API image contains the script and connects as the API role, which migration grants read and write access to `app_update_policies`. Migration `026_app_updates.sql` runs with the next `docker compose up -d --build`. Copy the edited file to the server and pipe it into the API container (`set -` reads stdin):

```sh
cd /opt/jazu/app/deploy
docker compose exec -T api node scripts/app-updates.mjs set - < ~/android-updates.json
docker compose exec -T api node scripts/app-updates.mjs show android
docker compose exec -T api node scripts/app-updates.mjs disable android
```

To change only the texts or versions, start from `show`: save its output to a file, edit it, and `set` it again.

### Local and staging

Run from `backend/` with that environment's `DATABASE_URL` in `.env`:

```sh
npm run db:migrate
npm run app-updates -- set android-updates.json
npm run app-updates -- show android
npm run app-updates -- disable android
```

The API caches each platform's policy for 30 seconds, so changes reach clients within that time, without restarting the API. `disable` exits with an error when the database has no policy for that platform. The command validates versions, all translations, and platform store URLs before writing. There is no public mutation endpoint. Policies are global data and contain no master information. Remote text is the explicit exception to the normal bundled-copy rule; bundled strings provide fallback copy and template defaults.

Android opens the Google Play page; iOS opens the App Store page. If the store cannot be opened, the screen says so. Opening the store does not dismiss the required gate or guarantee an update button: test with a published app and an older installed version. Closing the store leaves the update screen in place.

Verify signed-in and signed-out cold launches; skip and restart; a later target version; required escalation of a skipped version; all languages; offline cached required policy; policy disable; and a new installed version. Keep supported OS versions and store rollout availability in mind before raising the minimum.
