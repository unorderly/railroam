#!/bin/zsh
# Makes a release of the Mac app Xcode Cloud has just built: has Apple notarize it, signs it for
# Sparkle and puts it into a draft on GitHub. Nobody gets it until somebody publishes the draft.
#
# The keys are secrets of the Xcode Cloud workflow, see Docs/Releasing.md.
set -euo pipefail
cd "$CI_PRIMARY_REPOSITORY_PATH"

for name in APPLE_KEY APPLE_KEY_ID APPLE_ISSUER_ID SPARKLE_KEY GITHUB_TOKEN CI_DEVELOPER_ID_SIGNED_APP_PATH; do
  [[ -n ${(P)name:-} ]] || { echo "$name is missing"; exit 1; }
done

repo=$(sed -n 's#^UPDATE_FEED = .*github\.com/\([^/]*/[^/]*\)/releases/.*#\1#p' Config/Shared.xcconfig)
sparkle=$(find "$CI_DERIVED_DATA_PATH" "$CI_WORKSPACE_PATH" -path '*/Sparkle/bin/generate_appcast' -print -quit 2>/dev/null || true)
[[ -n $repo && -n $sparkle ]] || { echo "No repository or no Sparkle tools"; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/release"
built=$(find "$CI_DEVELOPER_ID_SIGNED_APP_PATH" -maxdepth 1 -name 'Railroam.app' -print -quit)
app=$work/Railroam.app
ditto "$built" "$app"
codesign --verify --deep --strict "$app"

echo "Notarizing"
ditto -c -k --keepParent "$app" "$work/upload.zip"
(umask 077; print -r -- "$APPLE_KEY" | base64 --decode > "$work/key.p8")
xcrun notarytool submit "$work/upload.zip" --key "$work/key.p8" --key-id "$APPLE_KEY_ID" --issuer "$APPLE_ISSUER_ID" --wait
# Fails if Apple turned the app down.
xcrun stapler staple "$app"

echo "Signing the update"
ditto -c -k --sequesterRsrc --keepParent "$app" "$work/release/Railroam.zip"
print -r -- "$SPARKLE_KEY" | "$sparkle" --ed-key-file - --download-url-prefix "https://github.com/$repo/releases/download/$CI_TAG/" \
  --link "https://github.com/$repo" --full-release-notes-url "https://github.com/$repo/releases" "$work/release"
grep -q 'sparkle:edSignature=' "$work/release/appcast.xml"

echo "Drafting the release"
github() {
  curl --fail-with-body --silent --show-error --config <(print -r -- "header = \"Authorization: Bearer $GITHUB_TOKEN\"") \
    --header "Accept: application/vnd.github+json" "$@"
}
release=$(jq -n --arg tag "$CI_TAG" '{tag_name: $tag, name: $tag, draft: true, generate_release_notes: true}' |
  github --data @- "https://api.github.com/repos/$repo/releases")
for file in Railroam.zip appcast.xml; do
  github --header "Content-Type: application/octet-stream" --data-binary "@$work/release/$file" \
    "$(print -r -- "$release" | jq -r '.upload_url | split("{")[0]')?name=$file" > /dev/null
done
print -r -- "$release" | jq -r '"Check and publish: " + .html_url'
