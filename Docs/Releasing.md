# Releasing

A tag such as `v1.2` starts two workflows in Xcode Cloud:

- **Mac:** builds and signs the app, has Apple notarize it, signs it for Sparkle, and uploads it to a **draft** release on GitHub. People get it once you publish the draft.
- **iPhone:** uploads the app to TestFlight.

## Make a release

1. Tag the commit and push the tag: `git tag v1.2 && git push origin v1.2`. The version comes from the tag, the build number from Xcode Cloud.
2. Wait for both workflows.
3. Open the draft on GitHub, download `Railroam.zip`, and try it.
4. Write what's new and publish it as the latest release. The website's download button and the update check of installed apps now lead to it.
5. In App Store Connect, add the new build to the public TestFlight group.

If something is wrong with a draft, delete the draft and the tag, and start again. Never replace the files of a published release. Publish a new version instead.

## Where secrets live

None are in this repository. The Mac workflow in Xcode Cloud has all five, as secret environment variables:

| Variable | What it is |
| --- | --- |
| `APPLE_KEY` | App Store Connect team key (`.p8`), encoded with `base64 -i AuthKey_….p8`. The role Developer is enough. For notarizing. |
| `APPLE_KEY_ID` | Its key ID |
| `APPLE_ISSUER_ID` | The issuer ID shown above the list of keys |
| `SPARKLE_KEY` | The private key that signs updates |
| `GITHUB_TOKEN` | Fine-grained token for this repository only, with the permission Contents: Read and write. Give it an expiry date. |

Apple keeps the signing certificates in the cloud. The team ID, the identifiers and Sparkle's public key are in `Config/Shared.xcconfig`. They are part of every app anyway and aren't secret.

Whoever has `SPARKLE_KEY` and can upload a release can put software on everybody's Mac. Whoever loses it can't update installed apps any more. Keep one copy in the password manager.

Xcode Cloud runs the scripts of the commit it builds, with these secrets. So the Mac workflow must only start for tags, never for pull requests, and only maintainers may create tags.

## Set it up once

### GitHub

- Rules > Rulesets: protect `main`, and protect tags `v*` so that only maintainers can create, move or delete them.
- Actions > General: ask for approval before workflows run for outside contributors.
- Advanced Security: turn on secret scanning with push protection, and private vulnerability reporting.

### Apple

1. Register the App ID from `Config/Shared.xcconfig` and create an iOS app with it in App Store Connect. The identifier can't be changed after the first upload.
2. In Xcode, open the Report navigator > Cloud and create the workflows. To connect GitHub, you have to own the organization.

| | Mac | iPhone |
| --- | --- | --- |
| Start | Tags beginning with `v` | Tags beginning with `v` |
| Environment | Latest release of Xcode, Clean, the five secrets | Latest release of Xcode |
| Action | Archive macOS, scheme Railroam Mac | Archive iOS, scheme Railroam iPhone, prepared for TestFlight and App Store |
| Post-action | Notarize | TestFlight, internal group |
| Restrict Editing | On | On |

Remove the default start condition for changes to a branch, and don't add one for pull requests.

Xcode Cloud only gives the script an app signed with a Developer ID if the workflow has the post-action Notarize. That action itself runs after the script, so the script notarizes the app on its own.

3. In TestFlight, create an external group with a public link. The first build needs a review by Apple. It asks for a privacy policy: use `/privacy` on the website.

### Sparkle

The key pair exists already. The private half is in the login Keychain of the Mac it was made on, under the account `railroam`. This copies it to the clipboard, for Xcode Cloud and the password manager. Run it outside the repository:

```bash
f=$(mktemp -u) && generate_keys --account railroam -x "$f" && pbcopy < "$f"; rm -f "$f"
```

`generate_keys` is part of the [Sparkle release](https://github.com/sparkle-project/Sparkle/releases), in `bin`. If you fork Railroam, make your own pair and put your public key and address into `UPDATE_KEY` and `UPDATE_FEED`.

### Website

Import the repository in Vercel and choose `Website` as the root directory, with the preset Other. There's no build command and no environment variable. `/download` leads to the latest release on GitHub, so it only works after the first release.
