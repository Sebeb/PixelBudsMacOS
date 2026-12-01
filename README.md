<div align="center">

# PixelBudsMacOS

### Your headphones. At home on your Mac.

Native menu bar controls for Pixel Buds, with experimental Samsung and Sony extensions.
Battery levels, noise control, audio settings and shortcuts in one place.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-20252B?style=flat-square&logo=apple&logoColor=white)
![Swift 5.10+](https://img.shields.io/badge/Swift-5.10%2B-F05138?style=flat-square&logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/license-MIT-507D69?style=flat-square)](LICENSE)

[Features](#features) · [Screenshots](#screenshots) · [Device support](#device-support) · [Build & run](#build--run) · [Architecture](ARCHITECTURE.md)

</div>

---

A fork of [KashaMalaga/PixelBudsMacOS](https://github.com/KashaMalaga/PixelBudsMacOS),
expanded into a shared headphone app with independently packaged manufacturer
extensions. The macOS app is called **Pixel Buds Bar** and its bundle is
`PixelBudsBar.app`.

## Screenshots

<table>
  <tr>
    <td align="center" width="33%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="Documentation/Screenshots/pixel-buds-pro2-dark.png">
        <img src="Documentation/Screenshots/pixel-buds-pro2-light.png" alt="Pixel Buds Pro 2 native popup showing component batteries and four noise-control modes" width="260">
      </picture><br>
      <strong>Pixel Buds Pro 2</strong><br>
      <sub>Battery & noise control</sub>
    </td>
    <td align="center" width="33%" valign="top">
      <img src="Documentation/Artwork/samsung-buds3pro-popup-light.png" alt="Galaxy Buds3 Pro native popup in light mode, with component batteries and noise controls" width="260"><br>
      <strong>Galaxy Buds3 Pro</strong><br>
      <sub>Experimental · Light appearance</sub>
    </td>
    <td align="center" width="33%" valign="top">
      <img src="Documentation/Artwork/sony-xm5-popup-dark.png" alt="Sony WF-1000XM5 native popup in dark mode, with individual earbud and case batteries" width="260"><br>
      <strong>Sony WF-1000XM5</strong><br>
      <sub>Experimental · Dark appearance</sub>
    </td>
  </tr>
</table>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Documentation/Screenshots/audio-dark.png">
    <img src="Documentation/Screenshots/audio-light.png" alt="Native Audio settings with an editable equalizer curve, spectrum display and Clear Bass slider" width="620">
  </picture><br>
  <strong>Shape the sound</strong><br>
  <sub>Custom EQ bands, device-specific controls and an optional system-audio spectrum.</sub>
</p>

These are captures of real SwiftUI/AppKit views using hardware-free fixtures.
Battery values and the audio spectrum are simulated; the Audio pane combines
fixture capabilities to demonstrate the shared controls. Screenshots establish
layout, not physical-device support. [More native artwork evidence](Documentation/Artwork/README.md).

## Features

| | What you get |
| :--- | :--- |
| **At a glance** | Individual earbud, case or headset batteries, charging indicators, low-battery notifications and model-specific menu bar silhouettes. |
| **Noise control** | Switch between the modes your device advertises, such as noise cancellation, transparency, off or adaptive. |
| **Audio controls** | Supported EQ presets, editable custom bands and device-specific sliders, with ranges supplied by the provider. |
| **Live spectrum** | Opt-in local analysis of system audio on macOS 14.2+. Stops when Audio closes or the selected device changes. |
| **Device settings** | Supported touch controls, gesture assignments, conversation detection, multipoint and other settings exposed by your provider. |
| **Find your buds** | Ring supported earbuds individually or together. Google case ringing is unavailable. |
| **Fast switching** | Newly connected supported headphones become active; choose another paired device from the app whenever needed. |
| **Keyboard shortcuts** | Assign shortcuts to cycle noise modes or select Off, Ambient and ANC directly, with a brief native confirmation HUD. |
| **Raycast** | Install bundled commands from Settings to change noise modes or ring supported earbuds through the running app. |
| **Manufacturer extensions** | Install local packages, enable or disable providers, update them independently and restore a retained version. |
| **Native presentation** | SwiftUI and AppKit, light and dark appearances, product artwork and a compact popup beneath the menu bar icon. |

Controls follow the selected device's capabilities and current availability.
A feature listed here is not a promise that every model or firmware supports it.
The spectrum visualizes the system mix before headphone processing; it does not
apply software EQ, change routing or measure the sound reaching your ears.

## Device support

| Provider | Model scope | Current status |
| :--- | :--- | :--- |
| **Google** | Pixel Buds Pro and Pixel Buds Pro 2 | Existing Maestro/GFPS functionality migrated into a separate provider. Physical regression testing remains necessary. |
| **Samsung** | Mainline Galaxy Buds catalog, excluding Fan Editions and Buds Core | **Experimental. No physical-device verification.** Protocol and helper-process tests use simulated devices. |
| **Sony** | WH and WF catalog, including 1000X, LinkBuds and other listed profiles | **Experimental. No physical-device verification.** Tests replay upstream device captures through a fake Bluetooth broker. |

Catalog membership and product artwork do not establish working device support.
Sony features are discovered during the protocol handshake. Some Samsung models
still need verified identity and service information before automatic matching
can work.

For model and firmware evidence, see the
[Samsung support matrix](Providers/Samsung/Resources/support-matrix.json),
[Sony support matrix](Providers/Sony/Resources/support-matrix.json), and provider
[Samsung](Providers/Samsung/README.md) / [Sony](Providers/Sony/README.md) guides.

**Not implemented:** firmware updates, account provisioning and host assistant
remapping. Device-side native assistant assignments are separate provider settings.
The experimental `feat/assistant-gesture` branch remains separate from `main`.

## Build & run

This fork is currently intended for source builds. No signed or notarized release
is provided by this setup. The inherited updater configuration still points to
the original project's feed; it is not a distribution channel for this fork.

You need macOS 14 or later and a full Xcode installation selected with
`xcode-select`. Swift package dependencies resolve during the build; packaging
also uses Xcode's asset tools.

```sh
git clone https://github.com/Sebeb/PixelBudsMacOS.git
cd PixelBudsMacOS
./Scripts/build-app.sh
open build/PixelBudsBar.app
```

The build packages the host and a separate Google helper as an installable seed.
Local builds use ad-hoc signing and an explicitly scoped development trust policy.

1. Pair your headphones in **System Settings > Bluetooth**.
2. Launch **Pixel Buds Bar** and use **Allow Bluetooth** to request access.
3. Connect your headphones to the Mac and select them in the popup.
4. Open Settings for audio controls, device settings, shortcuts and extensions.

Background monitoring follows devices already connected to the Mac. **Connect**
requests a connection explicitly; pairing stays in System Settings. Extension
management remains available without Bluetooth permission.

### Optional Samsung & Sony packages

```sh
# Samsung only
./Scripts/build-manufacturer-extensions.sh --samsung

# Sony: requires CMake 3.31+ and Ninja to build pinned native dependencies
./Providers/Sony/Scripts/bootstrap-libmdr.sh
./Scripts/build-manufacturer-extensions.sh --sony
```

Import the resulting `.app` package from `build/Extensions/` in **Settings > Extensions**.
Only install packages from publishers you trust. Helpers run in separate processes
and use host-brokered Bluetooth, but they are not an operating-system sandbox.
There is no configured public extension download feed.

### Raycast

Use **Settings > Application > Raycast extension** to import the bundled extension.
Node and npm are not needed to install it. Commands share the app's session and
respect the selected device's capabilities. See the [Raycast guide](Raycast/README.md).

## Development

```sh
swift build
swift test
swift test --package-path Providers/Samsung
swift test --package-path Providers/Sony
./Scripts/build-manufacturer-extensions.sh
```

Bootstrap Sony's native dependencies before running its suite. Rebuild with
`./Scripts/build-app.sh` after changes, then relaunch the app to use the new bundle.

The host owns presentation, selection, permissions and Bluetooth transport.
Providers own model identification, protocols, capabilities and artwork. New
manufacturer support should normally ship as an extension rather than a host change.

| Read next | Purpose |
| :--- | :--- |
| [Architecture](ARCHITECTURE.md) | Module boundaries, device contracts and connection lifecycle |
| [Extension API](Documentation/Extensions/API.md) | SDK, IPC, package validation and distribution contracts |
| [Development & verification](Documentation/DEVELOPMENT.md) | Detailed behavior, signing, trust policy and verification limits |
| [Artwork evidence](Documentation/Artwork/README.md) | Screenshot provenance, component assets and source records |
| [Contributor instructions](AGENTS.md) | Build checks, protocol constraints and project conventions |

## Credits & license

Based on [KashaMalaga/PixelBudsMacOS](https://github.com/KashaMalaga/PixelBudsMacOS).
The host is [MIT licensed](LICENSE); the original copyright notice is retained.
Google protocol references come from [qzed/pbpctrl](https://github.com/qzed/pbpctrl),
with its Apache-2.0/MIT notices retained, and the published
[Google Fast Pair Message Stream specification](https://developers.google.com/nearby/fast-pair/specifications/extensions/messagestream).

Sony's package uses MIT-licensed libmdr and fmt with pinned versions and bundled
notices. Samsung support independently implements documented protocol facts and
does not include GPL GalaxyBudsClient code. Product photographs remain the property
of their respective owners; the code license does not grant rights to those images.
This is an independent project, unaffiliated with Google, Samsung or Sony.
