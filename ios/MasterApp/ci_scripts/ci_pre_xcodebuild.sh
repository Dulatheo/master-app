#!/bin/sh
# Xcode Cloud runs this before every xcodebuild action. For an archive it takes the app version from the
# branch name and refuses any branch that is not a release branch, so nothing reaches App Store Connect
# from main by accident:
#   release/<version>, release-ios/<version> → the workflow uploads to App Store Connect
#   staging/<version>, staging-ios/<version> → the workflow uploads to TestFlight testers
# <version> is 1.2 or 1.2.3 and becomes MARKETING_VERSION; Xcode Cloud sets the build number itself.
# Which branch goes where is the workflows' start conditions in App Store Connect; see docs/releases.md.
set -eu

if [ "${CI_XCODEBUILD_ACTION:-}" != "archive" ]; then
  exit 0
fi

branch="${CI_BRANCH:-}"
case "$branch" in
  release/*|release-ios/*|staging/*|staging-ios/*) ;;
  *)
    echo "error: archives are made only from release/, release-ios/, staging/ or staging-ios/ branches, not \"${branch:-no branch}\"." >&2
    exit 1
    ;;
esac

version="${branch#*/}"
if ! echo "$version" | grep -Eq '^[0-9]+\.[0-9]+(\.[0-9]+)?$'; then
  echo "error: the branch must end in a version like 1.2 or 1.2.3, got \"$version\"." >&2
  exit 1
fi

project="$CI_PRIMARY_REPOSITORY_PATH/ios/MasterApp/MasterApp.xcodeproj/project.pbxproj"
sed -i '' -E "s/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = $version;/g" "$project"
echo "MARKETING_VERSION set to $version (build ${CI_BUILD_NUMBER:-?}) from $branch"
