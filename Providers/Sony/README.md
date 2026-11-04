# Sony headphones extension

Independently packaged manufacturer extension for Sony WH and WF headphones (every
WH/WF model on Sony's Sound Connect compatibility list, not only 1000X). The helper links
[libmdr](https://github.com/mos9527/SonyHeadphonesClient) (MIT) statically through its C
ABI and feeds it the host's brokered RFCOMM bytes. libmdr's own Bluetooth backends are
never built: the host owns Bluetooth.

**Status: experimental, never run against hardware by this project.** Every profile is
`untested`, every feature `experimental`. `Resources/support-matrix.json` separates
eligibility, upstream evidence and our status per model.

## Build, test, bundle

```sh
Providers/Sony/Scripts/bootstrap-libmdr.sh        # fetch + build pinned libmdr and fmt into .vendor/ (not committed)
swift build --package-path Providers/Sony
swift test --package-path Providers/Sony
Scripts/build-manufacturer-extensions.sh --sony [--test]   # build/Extensions/SonyHeadphonesExtension.app
```

Bootstrap needs git, CMake 3.31+ and Ninja. It pins libmdr to
`fd8e79087a10b568f98d620a73daae1316161618` and fmt to `12.1.0`, checks the C ABI is
version 9 (also a static assert in `Sources/CMDR`), builds universal static archives for
macOS 14 with LTO off, and verifies `Resources/Licenses` matches the pinned notices byte
for byte. A libmdr bump is an extension release.

The SDK dependency is `.package(name: "PixelBudsMacOS", path: "../..")` for local
development; replace it with `.package(url: "<sdk repository>", exact: "<tag>")` once the
SDK is published. The host never links this package. Bundles are ad hoc signed with the
hardened runtime; Developer ID signing and notarization have not been done.

## How a session works

1. The service UUID the device exposes selects the family: MDR V2
   (`956c7b26-...`) when present, else V1 (`96cc203e-...`). Neither present: no channel.
2. libmdr initializes over the brokered channel; its support-function discovery decides
   which feature descriptors exist. Catalog rows carry no features.
3. The handshake model name refines the profile only on an exact model code or Sony's own
   product name (for example "LinkBuds Clip"); anything else keeps the family profile.
4. Writes are staged in libmdr and committed. A device ACK yields `accepted` (delivery
   only; upstream records WF-C700N 2.0.5 acknowledging NC writes without acting), a later
   device report showing the value yields `confirmed`, silence yields `timedOut`.

## What works in mocks

Tests replay the upstream maintainers' recorded device packets (MIT, fetched with libmdr,
not committed here and not captured by this project) through the real helper process
and a fake broker: WH-1000XM3 4.5.2 (V1) and WF-LC900 2.0.3 (V2) initialize, identify
themselves, expose discovery-driven features and topology, and noise-control and EQ
writes produce `confirmed`, `accepted`, `rejected` and `timedOut` as described above.
The WF-1000XM5 capture does not complete initialization under replay, so it is not used.

## Known gaps needing hardware

- macOS SDP visibility of the MDR UUIDs; whether 1000X models expose both families.
- MDR family for most non-1000X models (h.ear, XB, CH, SP, INZONE): unknown until seen.
- Every feature on every model and firmware; companion-app coexistence on multipoint.
- Find, assignable controls and any assistant or host remapping: not implemented.
- Official artwork: generic role placeholders only.
