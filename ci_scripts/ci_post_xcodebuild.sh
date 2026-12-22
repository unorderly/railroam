#!/bin/zsh
# Xcode Cloud runs this after every build. Only the Mac app of a tagged version becomes a release.
set -euo pipefail

[[ ${CI_XCODEBUILD_EXIT_CODE:-1} == 0 && ${CI_XCODEBUILD_ACTION:-} == archive ]] || exit 0
[[ ${CI_PRODUCT_PLATFORM:-} == macOS && -n ${CI_TAG:-} && -z ${CI_PULL_REQUEST_NUMBER:-} ]] || exit 0

./release_mac.sh
