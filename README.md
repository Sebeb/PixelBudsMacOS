# PixelBudsMacOS

A native macOS menu-bar application for headphones, with manufacturer support
provided by separately installed extensions. The executable and bundle retain
the PixelBudsBar name during this architectural migration.

The host supplies a consistent popup, menu-bar status, preferences, notifications
and automation. Extensions supply model identification, device protocols,
capabilities and artwork. Controls appear according to the selected device's
actual profile and live availability.

## Current support

| Provider | Scope | Verification |
|---|---|---|
| Google | Pixel Buds Pro and Pro 2 | Migrated existing Maestro/GFPS functionality; physical regression checks remain important |
| Samsung | Mainline Galaxy Buds, excluding Fan Editions | Experimental implementation; no physical-device verification |
| Sony | WH and WF profiles in the coverage catalog | Experimental implementation; no physical-device verification |

A catalog entry is not a claim that every feature works on every firmware.
Provider version 0.1.4 refreshes Samsung/Sony product cutouts and model-specific
status silhouettes. Existing installations can update these packages in
Extensions. Product photos use transparent backgrounds and official front views
where available. Source, attribution and image-edit records ship inside each
package. Edited photos are presentation assets, not evidence of device support.

The developer device catalog displays provider/version, component artwork,
feature descriptors and verification status. See
[manufacturer coverage](Reference/MANUFACTURER_SUPPORT.md) and each provider's
support matrix for protocol evidence and limitations.

## Shared experience

- An arrowless native popup with rounded material corners, positioned directly
  beneath its menu-bar icon.
- Component batteries, charging and availability, including single headsets.
- Model-specific product photos and menu-bar silhouettes for known Google,
  Samsung and Sony profiles; battery bars stay within the artwork width.
- Noise-control modes declared by the device profile.
- Capability-driven settings for supported toggles, choices, ranges, equalizers
  and device-side gestures.
- Shared Audio equalizers with editable band nodes and a smooth curve where the
  device reports custom bands. Preset-only devices show their supported presets;
  extra properties such as Clear Bass remain sliders below the graph.
- Optional live system-audio spectrum on macOS 14.2 or later. Start explicitly
  in Audio and grant System Audio Recording access. Analysis stays local, stops
  when Audio closes or devices change, and never applies software EQ or changes
  audio routing. The spectrum is the system mix before headphone processing,
  including apps routed to other outputs, rather than an acoustic measurement.
- Find actions where the provider implements them.
- Newly connected supported devices become active across the popup, menu bar,
  settings and automation. Manual selection lasts until the next connection.
- Passive background monitoring, low-battery notifications and bounded recovery.
- Extensions management with local install, enable/disable, update, uninstall
  and restoration of a retained version.
- A searchable developer catalog with separate menu-bar and popup artwork.

Features differ by model and firmware. For example, Google five-band EQ and
Pixel gesture encoding live inside its provider rather than defining what other
manufacturers must support. Google Find controls ring buds, not the case.

Host assistant remapping is **not implemented**. Its UI is an unavailable
placeholder, with [pseudocode and future integration boundaries](Documentation/Extensions/AssistantRemapping.md).
A device's existing native assistant assignment is a separate setting.

## Requirements

- macOS 14 or newer.
- Headphones already paired through System Settings.
- An installed compatible provider for the selected device.

Background monitoring uses devices already connected to this Mac. The popup's
Connect button explicitly requests a connection. Pairing itself remains in
System Settings. Use Allow Bluetooth to request access for the host application.
Extension management and the device catalog remain usable before access is
granted. A red dot on the menu bar icon and a red permission panel highlight
missing Bluetooth access. The warning clears when access is granted. Re-signing
an ad-hoc development build can require fresh permission.

## Build and test

```sh
swift build
swift test
./Scripts/build-app.sh
```

The app is assembled at `build/PixelBudsBar.app`. The build also creates a
separate Google helper package and includes it as an installable seed. Independent
manufacturer packages build through:

```sh
swift test --package-path Providers/Samsung
swift test --package-path Providers/Sony
./Scripts/build-manufacturer-extensions.sh
```

See provider READMEs for native build dependencies, pinned upstream libraries,
bundle options and fixture tests. The independent packages currently consume
this repository's SDK products through a local package dependency. They can be
distributed separately from the host.

Build scripts support local ad-hoc signed development artifacts. Ad-hoc signing
does not establish a trusted release publisher. Production distribution requires
approved Developer ID identities, notarization and release validation. A local
developer trust policy must remain explicit and limited to configured package
roots.

Ad-hoc app builds explicitly record development mode and the local
`build/Extensions` directory in the generated Info.plist. They use
`ManufacturerExtensions-Development` under the application's Application Support
namespace. Signed release builds omit those development keys, derive seed trust
from the signing team, and use a separate `ManufacturerExtensions` store.
Distributors may supply `PROVIDER_TRUST_CONFIG` as a plist containing
`ManufacturerPublisherTeams` and optional `ManufacturerExtensionPublishers`
dictionaries to approve publishers and pin particular extension IDs before
signing the host. An approved publisher may introduce another extension ID
without rebuilding the host; every package still needs that publisher's signing
team and release validation. No release identities
or publisher keys are supplied by the repository.

## Extension distribution

Import a compatible manufacturer `.app` package from Extensions settings.
An extension update replaces its package without rebuilding the host, subject
to the SDK/host compatibility contract. Disabling or removing a provider stops
its selected session first. Uninstall preserves device history and preferences.

There is no configured public extension feed or network package downloader in
this rewrite. Signed catalog and checksum APIs are present for future
distribution configuration; do not interpret the Available list as a live
download service. Publisher verification and compatibility checks apply before
activation.

A failed or damaged package remains removable and does not hide healthy
providers. Helpers use private IPC and brokered Bluetooth channels. They are
separate processes, but are not an operating-system sandbox, so publisher trust
remains essential.

## Google protocol and diagnostics

The Google provider uses Maestro/Pigweed RPC over Bluetooth Classic RFCOMM,
plus Google Fast Pair Message Stream for earbud ringing. It preserves unary
liveness checks, one runtime subscription, progressive optional reads and
independent GFPS failure handling. The native transport bounds writes and
serializes asynchronous teardown.

The existing diagnostic CLIs remain available:

```sh
swift run BudsSpike
swift run BudsRead
```

These explicitly open Google protocol channels. They are diagnostic tools, not
the host's passive monitoring path.

## Verification limits

Automated tests cover pure protocols, real child-process IPC with fake broker
bytes, installation/rollback, failure recovery and presentation. Native fixture
screenshots verify UI without connecting to hardware. The packaged app was also
checked with Bluetooth permission unresolved: it stays responsive, manages local
extensions, and exposes catalog search, selection, artwork and the unavailable
assistant placeholder. No permission choice or device protocol operation was
made during that check.

These checks do not substitute for physical Google/Samsung/Sony regression
testing, multipoint handoff, or clean-machine release signing checks. Permission
denial, granting access and persistence after an ad-hoc rebuild still need
user-controlled validation.

The application does not implement firmware updates or account provisioning.
The rewrite does not import the experimental assistant branch into production.

## Project documentation

- [Architecture](ARCHITECTURE.md)
- [Extension SDK and runtime API](Documentation/Extensions/API.md)
- [Rewrite plan](REWRITE_PLAN.md)
- [Manufacturer coverage and sources](Reference/MANUFACTURER_SUPPORT.md)
- [Contributor instructions](AGENTS.md)
- [Release distribution setup](docs/distribution-setup.md)

## Acknowledgments and licensing

The host is MIT licensed. Google protocol references originate from
[qzed/pbpctrl](https://github.com/qzed/pbpctrl), with upstream Apache-2.0/MIT
notices retained. Google Fast Pair behavior follows its published
[Message Stream specification](https://developers.google.com/nearby/fast-pair/specifications/extensions/messagestream).

The Sony package uses MIT-licensed libmdr and fmt, with pinned revisions and
license notices in its package. Samsung protocol facts were independently
implemented; GPL-licensed GalaxyBudsClient code is not included. See provider
source notes and [LICENSE](LICENSE) for details.
