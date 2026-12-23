#!/bin/zsh
# Makes a release of the Mac app Xcode Cloud built and notarized for a tag: downloads it, checks it,
# packs it into a disk image, signs that for Sparkle and puts it into a draft on GitHub. Nobody gets
# it until somebody publishes the draft.
#
#   Tools/release.sh v1.2
#
# It needs asc and gh, both logged in, and Sparkle's private key in the Keychain. It stores no
# secrets. See Docs/Releasing.md.
set -euo pipefail
cd "${0:A:h}/.."

fail() { print -u2 -r -- "$1"; exit 1; }
setting() { sed -n "s/^$1 = //p" Config/Shared.xcconfig; }

tag=${1:-}
[[ $tag =~ '^v[0-9]+(\.[0-9]+){1,2}$' ]] || fail "Usage: Tools/release.sh v1.2"
repo=$(setting UPDATE_FEED | sed -n 's#.*github\.com/\([^/]*/[^/]*\)/releases/.*#\1#p')
tools=$(print -rl -- ~/Library/Developer/Xcode/DerivedData/Railroam-*/SourcePackages/artifacts/sparkle/Sparkle/bin(N/om[1]))
[[ -n $repo && -n $tools ]] || fail "No repository or no Sparkle tools. Open the project in Xcode once, so that it loads Sparkle."

# The last line is the commit, also for a tag with a message.
commit=$(git ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}" | tail -1 | cut -f1)
[[ -n $commit ]] || fail "There's no tag $tag on GitHub"
! gh release view "$tag" --repo "$repo" > /dev/null 2>&1 || fail "There's a release for $tag already"

print "Waiting for Xcode Cloud"
workflow=$(asc xcode-cloud workflows list --app "$(setting APP_ID)" --output json |
  jq -r 'first(.data[] | select(.attributes.name == "Release Mac app") | .id) // empty')
[[ -n $workflow ]] || fail "Xcode Cloud has no workflow \"Release Mac app\""
run=$(asc xcode-cloud build-runs list --workflow-id "$workflow" --sort -number --limit 50 --output json |
  jq -r --arg commit "$commit" 'first(.data[] | select(.attributes.sourceCommit.commitSha == $commit) | .id) // empty')
[[ -n $run ]] || fail "Xcode Cloud hasn't started a build for $tag"
# A lost connection only delays this. An hour is far more than a build takes.
result=
for _ in {1..120}; do
  result=$(asc xcode-cloud status --run-id "$run" --output json 2> /dev/null | jq -r '.completionStatus // empty') || true
  [[ -z $result ]] || break
  sleep 30
done
[[ $result == SUCCEEDED ]] || fail "The build for $tag hasn't succeeded: ${result:-still running}"
artifact=$(asc xcode-cloud artifacts list --run-id "$run" --output json |
  jq -r 'first(.data[] | select(.attributes.fileType == "STAPLED_NOTARIZED_ARCHIVE") | .id) // empty')
[[ -n $artifact ]] || fail "The build has no notarized app. Does the workflow have the post-action Notarize?"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/download" "$work/release"
asc xcode-cloud artifacts download --id "$artifact" --path "$work/download.zip" > /dev/null
ditto -x -k "$work/download.zip" "$work/download"
# Xcode Cloud names the app after its product, "Railroam iPhone". The name isn't part of the signature.
app=$work/Railroam.app
mv "$work/download/"*.app "$app"

print "Checking the app"
info() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist"; }
codesign --verify --deep --strict \
  -R="anchor apple generic and identifier \"$(setting APP_ID)\" and certificate leaf[subject.OU] = \"$(setting DEVELOPMENT_TEAM)\"" "$app"
xcrun stapler validate -q "$app"
spctl --assess --type execute "$app"
[[ $(info CFBundleShortVersionString) == ${tag#v} ]] || fail "The app has version $(info CFBundleShortVersionString), not ${tag#v}"
[[ $(info SUPublicEDKey) == $(setting UPDATE_KEY) ]] || fail "The app expects updates signed with another key"

print "Packing and signing the update"
Tools/dmg/make.sh "$app" "$work/release/Railroam.dmg"
"$tools/generate_appcast" --account railroam --download-url-prefix "https://github.com/$repo/releases/download/$tag/" \
  --link "https://github.com/$repo" --full-release-notes-url "https://github.com/$repo/releases" "$work/release"
grep -q 'sparkle:edSignature=' "$work/release/appcast.xml" || fail "The update isn't signed"

print "Drafting the release"
gh release create "$tag" "$work/release/Railroam.dmg" "$work/release/appcast.xml" \
  --repo "$repo" --verify-tag --draft --title "$tag" --generate-notes
