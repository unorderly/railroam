#!/bin/zsh
# Xcode Cloud runs this before every build. The version comes from the git tag, for example v1.2.
set -euo pipefail
cd "$CI_PRIMARY_REPOSITORY_PATH"

put() { sed -i '' "s/^$1 = .*/$1 = $2/" Config/Shared.xcconfig; }

put CURRENT_PROJECT_VERSION "$CI_BUILD_NUMBER"
if [[ -n ${CI_TAG:-} ]]; then
  [[ $CI_TAG =~ '^v[0-9]+(\.[0-9]+){1,2}$' ]] || { echo "The tag $CI_TAG should look like v1.2"; exit 1; }
  put MARKETING_VERSION "${CI_TAG#v}"
fi
