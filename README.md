<p align="center"><img src="Docs/icon.png" width="128" height="128" alt=""></p>
<h1 align="center">Railroam</h1>
<p align="center">Stay online on the train. A menu bar app for the Mac, with a small iPhone app.</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/screenshot-dark.webp">
  <img src="Docs/screenshot-light.webp" alt="Railroam's panel says the connection drops in about 2 minutes. Behind it, a map shows where the connection was good, weak or gone on the line from Hannover to Kassel.">
</picture>

Train Wi-Fi is sometimes faster than your phone, and sometimes nothing gets through. Railroam watches both, uses the better one, and learns where on your route the connection drops.

- **Switches by itself** between the train Wi-Fi and your iPhone's hotspot. With limited mobile data, the iPhone only steps in while the train Wi-Fi isn't good.
- **Warns you before the connection drops**, and says when it should be back. It needs to have recorded the route once.
- **Records your journeys** on a map: speed, delay and gaps, for each connection.
- **Logs in to Deutsche Bahn's Wi-Fi** for you, on ICE and regional trains.
- **Leaves your phone alone** at home. The hotspot is only used on trains, or when nothing else works.

> Railroam is an independent project. It is not affiliated with, endorsed by or supported by Deutsche Bahn or any other train company. Names of companies and trains belong to their owners.

## Install

**Mac** (macOS 26 or later): [download Railroam](https://github.com/unorderly/railroam/releases/latest/download/Railroam.dmg), open the disk image and drag Railroam to your Applications folder. It updates itself.

**iPhone** (iOS 26 or later): [join the beta on TestFlight](https://testflight.apple.com/join/rvM4RVD8). The iPhone app tells your Mac where the train is. You only need it on trains that don't tell their position themselves. ICE trains do.

Then turn on Personal Hotspot on your iPhone and connect it with a cable, so that your Mac can use both connections at once. Railroam's setup walks you through the rest.

### Which trains?

| | Switching, recording, warnings | Automatic login | Position from the train |
| --- | --- | --- | --- |
| ICE | Yes | Yes | Yes |
| DB regional trains (`WIFI@DB`) | Yes | Yes | With the iPhone app |
| Others | Should work, not tested yet | No | With the iPhone app |

Are you often on another train? [Help us support it](CONTRIBUTING.md#support-another-train).

## Train Buddy, for the journey itself

Railroam looks after your connection. For everything else about the ride, get [Train Buddy](https://apps.apple.com/app/id1595947689), a free menu bar app that used to be called ICE Buddy ([code](https://github.com/ICE-Buddy/ICE-Buddy-macOS)). It gives you:

- your next stops, with platforms and delays
- the train's speed, also pinned to the menu bar
- which model of train you're on
- a reminder before you have to get off

It knows ICE, DB regional trains, TGV, ÖBB Railnet and České dráhy. What it can show depends on the train. It asks the train over its Wi-Fi, so it may show nothing while your Mac uses the iPhone.

## Privacy

No account, no analytics, no server of ours. Your journeys are only stored on your Mac, in `~/Library/Application Support/Railroam`.

To do its job, Railroam talks to:

| | What for |
| --- | --- |
| `cp.cloudflare.com`, `www.gstatic.com` | Whether and how quickly a connection answers |
| `speed.cloudflare.com` | Speed, and the name of your mobile provider |
| `captive.apple.com` | Whether a Wi-Fi wants a login |
| `iceportal.de`, `login.wifionice.de`, `wifi.bahn.de` | Position and stops of the train, and its login |
| `github.com` | Updates |
| Apple Maps | The map |

The iPhone app only answers devices on your own hotspot, and only uses GPS while your Mac asks.

The automatic login accepts the terms on Deutsche Bahn's login page for you. You can turn it off in the setup.

The speed tests use roughly 20 MB per hour of your mobile data and 6 MB on the train Wi-Fi. If you choose limited data in the setup, there are none on the iPhone.

## How it works

Railroam changes the order of the network services in macOS, the same list you find in System Settings. It needs no VPN and no server. When you quit it, the old order is back.

Each connection is tested every few seconds, whether it's in use or not. Railroam switches when the current one stops answering, when the other one is clearly better for a while, or when your earlier journeys say that the current one is about to drop. Connections that are already open may stay where they are, so a call can still stutter.

If you allow it, a small helper turns off “Low data mode” and “Disable unless needed” for your iPhone during a journey, and resets both afterwards.

## Contributing

Contributions are welcome, from a bug report on a train we've never been on to a pull request. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to build the apps and where to find things. Please report security problems [privately](SECURITY.md).

## Credits

- Rail lines and stations: © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), under the [ODbL](https://opendatacommons.org/licenses/odbl/). This applies to `Mac/rails.json`.
- ICE drawings: from [Train Buddy](https://github.com/ICE-Buddy/ICE-Buddy-macOS). This applies to `Kit/Sources/RailroamUI/Trains`.
- Updates: [Sparkle](https://sparkle-project.org).

The code is available under the [MIT License](LICENSE). The rail data and the drawings above are not part of it.
