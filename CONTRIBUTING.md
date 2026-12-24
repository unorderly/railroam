# Contributing to Railroam

Thank you for helping! Bug reports, ideas, and pull requests are all welcome. For anything bigger, please open an issue first, so we can agree on the direction before you put in the work.

## Report a problem

Tell us which train you were on, which connections you had, and what the panel said. **Look at your screenshots before you post them.** The map and the journey list show where you were and when.

## Build the apps

You need Xcode 26 or later.

1. Copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig` and fill in your own identifier and team. Git ignores this file. The example also explains how to build the Mac app without an Apple developer account.
2. Open `Railroam.xcodeproj`.
3. Run **Railroam Mac** or **Railroam iPhone**.

The version you run from Xcode has its own identifier, settings, permissions and recordings, so it can live next to the released app. Quit the released one first, as only one of them should switch your network.

Run the tests with `swift test --package-path Kit`, or in Xcode with the scheme Railroam Mac.

## Where things are

| | |
| --- | --- |
| `Kit/Sources/RailroamCore` | The rules: how good a connection is, when to switch, forecasts, storage. No system access, so it can be tested. |
| `Kit/Sources/RailroamUI` | The train scene and colours both apps share |
| `Kit/Sources/PhonePort` | How the Mac app and its helper talk to each other |
| `Mac` | The menu bar app. `Engine.swift` brings everything together, `Net.swift` talks to the network. |
| `Phone` | The iPhone app |
| `Helper` | Changes two settings of the iPhone's connection, which needs administrator rights |
| `Website` | The website: plain HTML and CSS, nothing to build |
| `Config` | Identifiers, versions and signing |
| `ci_scripts`, `Tools/release.sh`, `Tools/dmg` | [Releases](Docs/Releasing.md) |

## Work without a train

The Mac app you build in Xcode can draw its windows into a picture, with a made-up journey:

```bash
Railroam.app/Contents/MacOS/Railroam --picture together panel.png --examples --no-logo
```

- `menu`, `map`, `setup` and `offer` draw the other windows. Add `--dark` for dark mode.
- `--examples` replaces your own journeys on the map with made-up ones. Always use it for pictures you share.
- `--no-logo` draws a neutral train.

`Railroam --watch` prints what the app sees and would do, without touching your network. Add `--switch` to let it switch.

## Support another train

This is the most useful thing you can do if you travel with another company. You need to be on the train to try it.

1. **Name of the Wi-Fi:** map it to a portal in `TrainWiFi.networks` in `Kit/Sources/RailroamCore/TrainWiFi.swift`. Railroam then offers to connect.
2. **Login:** see `TrainLogin.swift` in RailroamCore and `acceptTerms` in `Mac/Net.swift`. Keep requests on the train Wi-Fi and check whether it lets you through.
3. **Position, speed and stops,** if the train's portal has them: add the addresses in `TrainWiFi.swift` and read the replies in `Onboard.swift`. ICE uses `TrainStatus.swift`. Add small, anonymous examples to `OnboardTests.swift`.
4. List the hosts in the README and website privacy tables. Mark anything you haven't tried on board as experimental.

If you can't write the code yourself, an issue with the name of the Wi-Fi and the address of the portal already helps. Leave out anything personal, such as a ticket number or session ID.

## Pull requests

- Keep them small, with one topic each, and follow the style of the code around your change.
- Add a test if you change a rule in `RailroamCore`.
- Say what you tested, and on which train. “Not tested on a train” is fine, just say so.
- Never commit keys, recordings (`journeys.sqlite`), or pictures of your own journeys.
- Please don't add analytics, accounts or new servers.

Your contribution is published under the [MIT License](LICENSE).
