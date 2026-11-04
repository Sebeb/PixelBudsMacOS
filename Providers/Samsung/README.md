# Galaxy Buds extension

Independently packaged manufacturer extension for Samsung mainline Galaxy Buds
(Fan Editions excluded; Galaxy Buds Core excluded pending a product decision). It runs
as an owned helper process speaking the extension SDK over pipes and only ever touches
Bluetooth through the host's brokered channel.

**Status: experimental, never run against hardware.** Every profile is `untested` and
every implemented feature `experimental`. See `Resources/support-matrix.json` for the
per-model, per-feature evidence and `PROTOCOL_FACTS.md` for where each protocol fact
comes from.

## Build, test, bundle

```sh
swift build --package-path Providers/Samsung
swift test --package-path Providers/Samsung
Scripts/build-manufacturer-extensions.sh --samsung [--test]   # build/Extensions/GalaxyBudsExtension.app
Scripts/build-manufacturer-extensions.sh --samsung --resources-only
```

The package resolves the SDK from this repository with `.package(name: "PixelBudsMacOS",
path: "../..")`. Once the SDK is published, replace it with
`.package(url: "<sdk repository>", exact: "<tag>")`; product names stay the same. The
host never depends on this package.

The bundle is ad hoc signed with the hardened runtime. Developer ID signing and
notarization are a separate release gate and have not been done.

## What works in mocks

The provider tests launch the real helper with `ExtensionProcess` and a fake broker that
plays synthetic buds:

- SppNew family match refined to the model reported in EXTENDED_STATUS_UPDATED; FE IDs
  refused with the channel closed; unknown IDs stay on a battery-only family profile.
- Battery, placement, wearing and charging per component; noise control, ambient level,
  equalizer preset, touch controls lock and find, each per model and revision.
- Command results: `confirmed` only on an acknowledgement echoing the value or a later
  status report showing it, `rejected` on a mismatched echo or invalid request,
  `timedOut` on silence, `accepted` for find (ringing is not observable, so the find
  state never claims it). Once a command ends without its acknowledgement, later ACKs
  for that message ID cannot be attributed and only a fresh status report confirms.
- No channel is opened unless the device's own service list contains the UUID.

## Known gaps needing hardware

- macOS SDP visibility of the SppNew and legacy UUIDs; standard SPP models cannot be
  auto-matched at all until a verified identity source exists.
- Whether the buds keep reporting without MANAGER_INFO, which we never send.
- Every offset and payload in `PROTOCOL_FACTS.md`, per model and firmware revision.
- Firmware version (not decoded), fragment semantics, case battery staleness.
- Official artwork: the bundle ships the repo's generic role placeholders only.
- Assistant or host gesture remapping is not implemented.
