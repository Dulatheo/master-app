# App update policy

The public `GET /v1/app-config?platform=ios&version=1.0.0` endpoint returns an installation-wide update offer before sign-in. Versions are canonical numeric `major.minor.patch` values, compared component by component. Android build suffixes are omitted; iOS two-component versions are padded with `.0`. Store build numbers must still increase independently when publishing.

- Below `minimumVersion`: required; local skip preferences cannot dismiss it.
- At or above minimum, below `latestVersion`: optional.
- At or above latest, disabled policy, or no policy: no offer.

Each phone remembers all skipped target versions across launches and sign-outs. A new target version is offered again. Clearing app data or reinstalling may reset preferences. Cached responses are scoped to API environment and installed version; a network failure uses that cache. Without a cache, startup continues. This UI gate is not server-side API access enforcement and cannot affect previously shipped clients without this feature.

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

Changes are immediate for subsequent configuration requests, without restarting the API. The command validates versions, all translations, and platform store URLs before writing. There is no public mutation endpoint. Policies are global data and contain no master information. Remote text is the explicit exception to the normal bundled-copy rule; bundled strings provide fallback copy and template defaults.

Android opens the Google Play page. iOS presents `SKStoreProductViewController`, falls back to the App Store if loading fails, and provides a direct store button. Store presentation does not dismiss the required gate or guarantee an update button: test with a published app and an older installed version. Closing the store leaves the update screen in place.

Verify signed-in and signed-out cold launches; skip and restart; a later target version; required escalation of a skipped version; all languages; offline cached required policy; policy disable; and a new installed version. Keep supported OS versions and store rollout availability in mind before raising the minimum.
