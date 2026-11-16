# App update policy

The public `GET /v1/app-config?platform=ios&version=1.0.0` endpoint returns an installation-wide update offer before sign-in. Versions are canonical numeric `major.minor.patch` values, compared component by component. Both apps send the installed version in that form: a build suffix is dropped, missing parts become `0` (`1.1` → `1.1.0`) and parts after the third are ignored. Unknown query parameters are ignored. Store build numbers must still increase independently when publishing.

- Below `minimumVersion`: required; local skip preferences cannot dismiss it.
- At or above minimum, below `latestVersion`: optional.
- At or above latest, disabled policy, or no policy: no offer.

Each phone remembers all skipped target versions across launches and sign-outs. A new target version is offered again. Clearing app data or reinstalling may reset preferences. Cached responses are scoped to API environment and installed version; a network failure uses that cache. Without a cache, startup continues. A failed check is retried on the next return to the app; after a successful one the apps wait 60 seconds before asking again. The check runs alongside the session restore, so it does not delay startup; the update screen covers whatever is underneath. This UI gate is not server-side API access enforcement and cannot affect previously shipped clients without this feature.

## Administration

Run from `backend/`, with the intended environment's database configuration. Build and apply migration `026_app_updates.sql` before deploying clients:

```sh
npm run build
npm run db:migrate
node scripts/app-updates.mjs template ios > /tmp/ios-updates.json
node scripts/app-updates.mjs template android > /tmp/android-updates.json
```

Templates start disabled and use Apple ID `6830778345` for iOS and package `me.jazu.app` for Android. Set versions, edit all `ru`, `kk`, `en` texts and enable the policy only after the release is available to every affected user and supported device. Template generation requires the repository's `localization/strings.json`; generate locally when the production image lacks it.

```sh
npm run app-updates -- set /tmp/ios-updates.json
npm run app-updates -- show ios
npm run app-updates -- disable ios
```

The API caches each platform's policy for 30 seconds, so changes reach clients within that time, without restarting the API. `disable` exits with an error when the database has no policy for that platform. The command validates versions, all translations, and platform store URLs before writing. There is no public mutation endpoint. Policies are global data and contain no master information. Remote text is the explicit exception to the normal bundled-copy rule; bundled strings provide fallback copy and template defaults.

Android opens the Google Play page; iOS opens the App Store page. If the store cannot be opened, the screen says so. Opening the store does not dismiss the required gate or guarantee an update button: test with a published app and an older installed version. Closing the store leaves the update screen in place.

Verify signed-in and signed-out cold launches; skip and restart; a later target version; required escalation of a skipped version; all languages; offline cached required policy; policy disable; and a new installed version. Keep supported OS versions and store rollout availability in mind before raising the minimum.
