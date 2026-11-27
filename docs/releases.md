# Releases

A push to a release branch builds the app, sets its version from the branch name and uploads it.
Nothing is published from `main`.

| Branch | iOS (Xcode Cloud) | Android (GitHub Actions) |
|---|---|---|
| `release/<version>` | App Store Connect | Google Play production track, draft |
| `release-ios/<version>` | App Store Connect | — |
| `release-android/<version>` | — | Google Play production track, draft |
| `staging/<version>` | TestFlight testers | Google Play closed testing |
| `staging-ios/<version>` | TestFlight testers | — |
| `staging-android/<version>` | — | Google Play closed testing |

`<version>` is `1.2` or `1.2.3`; anything else fails the build. It becomes `MARKETING_VERSION` (iOS) and
`versionName` (Android) in the build only: the files in git keep their placeholder version. Build numbers are
automatic: Xcode Cloud numbers its builds, and the Android workflow takes the highest `versionCode` ever uploaded
to Google Play plus one. Pushing to the same branch again uploads a new build of the same version.

```sh
git switch -c release/1.2.0
git push -u origin release/1.2.0
```

After a release upload, finish by hand: in App Store Connect choose the build for the version and submit it for
review; in Play Console review the draft in the production track and roll it out. The store accepts a version only
if it is higher than the last approved one.

## iOS: Xcode Cloud

`ios/MasterApp/ci_scripts/ci_pre_xcodebuild.sh` runs before every Xcode Cloud action. For an archive it refuses a
branch that is not a release or staging branch and writes the version into the project. The branches themselves are
chosen by the workflows in App Store Connect → the app → Xcode Cloud → Manage Workflows:

1. **Remove publishing from `main`:** delete the workflow that archives on `main`, or change its start condition
   to the branches below. With the script in place, an archive from `main` now fails anyway.
2. **Release** workflow: start condition *Branch Changes*, custom branches that begin with `release/` and with
   `release-ios/`; action *Archive* of the `MasterApp Prod` scheme, platform iOS, deployment preparation
   *App Store Connect*.
3. **Staging** workflow: start condition *Branch Changes*, custom branches that begin with `staging/` and with
   `staging-ios/`; action *Archive* of `MasterApp Prod`, deployment preparation *TestFlight (Internal and
   External Testing)*; post-action *TestFlight External Testing* with the closed testing group (or *TestFlight
   Internal Testing* for internal testers only).

Both archives use the Release configuration, so they talk to production.

## Android: GitHub Actions

`.github/workflows/android-publish.yml` runs the unit tests, builds the signed release bundle and uploads it with
`tools/release/play.mjs` (Google Play Developer API, no dependencies). It needs, in GitHub → Settings → Secrets and
variables → Actions:

| Secret | Value |
|---|---|
| `PLAY_SERVICE_ACCOUNT_JSON` | JSON key of a Google Cloud service account invited in Play Console → Users and permissions with *Release to production…* and *Release apps to testing tracks* for the app |
| `ANDROID_UPLOAD_KEYSTORE_BASE64` | the upload keystore, `base64 -i jazu-upload.jks \| pbcopy` |
| `ANDROID_UPLOAD_STORE_PASSWORD`, `ANDROID_UPLOAD_KEY_ALIAS`, `ANDROID_UPLOAD_KEY_PASSWORD` | as in `local.properties` (see `android/README.md`) |

| Variable | Value |
|---|---|
| `MASTERAPP_FIREBASE_PROJECT_ID`, `MASTERAPP_FIREBASE_SENDER_ID`, `MASTERAPP_FIREBASE_API_KEY`, `MASTERAPP_FIREBASE_APP_ID` | the release app's Firebase values; without them the build has no push |
| `PLAY_STAGING_TRACK` (optional) | the closed testing track; `alpha` (Play Console's default closed track) when unset |

A local upload with `MASTERAPP_VERSION_CODE` must also be higher than every code the workflow has uploaded.
