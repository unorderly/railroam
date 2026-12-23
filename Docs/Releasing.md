# Releasing

A tag such as `v1.2` starts two workflows in Xcode Cloud:

- **Mac:** builds and signs the app and has Apple notarize it. `Tools/release.sh` then puts it into a **draft** release on GitHub. People get it once you publish the draft.
- **iPhone:** uploads the app to TestFlight.

## Make a release

1. Tag the commit and push the tag: `git tag v1.2 && git push origin v1.2`. The version comes from the tag, the build number from Xcode Cloud.
2. Run `Tools/release.sh v1.2`. It waits for Xcode Cloud, downloads the notarized app, checks it, packs it into a disk image, signs that for Sparkle and creates the draft.
3. Open the draft on GitHub, download `Railroam.dmg`, and try it. Quit the app once as well.
4. Write what's new and publish it as the latest release. The website's download button and the update check of installed apps now lead to it.
5. Give the iPhone build to the testers and send it to Apple for the beta review. `12` stands for the number of the build in Xcode Cloud:

   ```bash
   asc builds add-groups --app io.unorderly.railroam --build-number 12 --platform IOS --group Internal,Public --submit --confirm
   ```

If something is wrong with a draft, delete the draft and the tag, and start again. Never replace the files of a published release. Publish a new version instead.

## The disk image

`Tools/dmg/make.sh` puts the app into a copy of `Tools/dmg/template.dmg`, which already has the picture, the positions of the icons and the link to the Applications folder. To change them, edit `background.svg` or `layout.py` and make a new template. `layout.py` says how. You can try it with any build: `Tools/dmg/make.sh Railroam.app Railroam.dmg`.

The image itself isn't signed. The app in it is, and has Apple's notarization attached, so it opens without a warning.

## Where secrets live

None are in this repository, in Xcode Cloud or on GitHub.

- **Signing certificates:** Apple keeps them in the cloud.
- **Sparkle's private key:** in the login Keychain of the Mac that makes the releases, under the account `railroam`, with a copy in the password manager.
- **Access to App Store Connect and GitHub:** `Tools/release.sh` uses your own logins to [`asc`](https://github.com/rorkai/App-Store-Connect-CLI) and [`gh`](https://cli.github.com).

The team ID, the identifiers and Sparkle's public key are in `Config/Shared.xcconfig`. They are part of every app anyway and aren't secret.

Whoever has Sparkle's private key and can upload a release can put software on everybody's Mac. Whoever loses it can't update installed apps any more.

Every tag beginning with `v` becomes a signed and notarized app. So only maintainers may create these tags, and the workflows must never start for pull requests.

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
| Environment | Latest release of Xcode, Clean | Latest release of Xcode |
| Action | Archive macOS, scheme Railroam Mac | Archive iOS, scheme Railroam iPhone, prepared for TestFlight and App Store |
| Post-action | Notarize | TestFlight, internal group |
| Restrict Editing | On | On |

Remove the default start condition for changes to a branch, and don't add one for pull requests.

`Tools/release.sh` looks for a workflow with the name "Release Mac app". Xcode Cloud can't run a script after the post-action Notarize, which is why the last steps happen on your Mac.

3. In TestFlight, create an external group with a public link. The first build needs a review by Apple. It asks for a privacy policy: use `/privacy` on the website.

### Sparkle

The key pair exists already. To make releases on another Mac, save the private key from the password manager to a file outside the repository, import it, and delete the file:

```bash
generate_keys --account railroam -f sparkle-key.txt && rm sparkle-key.txt
```

`generate_keys` is part of the [Sparkle release](https://github.com/sparkle-project/Sparkle/releases), in `bin`. If you fork Railroam, make your own pair and put your public key and address into `UPDATE_KEY` and `UPDATE_FEED`.

### Website

Import the repository in Vercel and choose `Website` as the root directory, with the preset Other. There's no build command and no environment variable. `/download` leads to the latest release on GitHub, so it only works after the first release.
