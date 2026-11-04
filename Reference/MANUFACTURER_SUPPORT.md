# Samsung and Sony manufacturer support research (R1)

Date checked: 2026-11-04. No Samsung or Sony hardware has been available
for this research, and nothing here has been verified on a device.

This document separates three things that must never be conflated in
the catalog or the UI:

1. **Eligible**: in the product scope the user set (Samsung mainline
   Galaxy Buds, Sony WH and WF series).
2. **Upstream evidence**: an open-source project claims or documents
   behavior for the model. This is a lead, not our support.
3. **Implemented / verified**: our extension implements it and someone
   has observed it on hardware. **As of this date, no Samsung or Sony
   model is implemented or verified in this repo.** Every catalog entry
   in [`manufacturer-coverage.json`](manufacturer-coverage.json) has
   `implementation: "none"`.

## Sources and pinned revisions

| Source | Revision read | License |
| --- | --- | --- |
| [timschneeb/GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient) (`master`) | [`754b6fd`](https://github.com/timschneeb/GalaxyBudsClient/tree/754b6fdfb1c151b022cece775c8aaad4eb185afa), 2026-10-01 | [GPL-3.0](https://github.com/timschneeb/GalaxyBudsClient/blob/754b6fdfb1c151b022cece775c8aaad4eb185afa/LICENSE) |
| [mos9527/SonyHeadphonesClient](https://github.com/mos9527/SonyHeadphonesClient) (`v1-compat`, default branch), includes `libmdr` | [`fd8e790`](https://github.com/mos9527/SonyHeadphonesClient/tree/fd8e79087a10b568f98d620a73daae1316161618), 2026-11-04 | [MIT](https://github.com/mos9527/SonyHeadphonesClient/blob/fd8e79087a10b568f98d620a73daae1316161618/LICENSE) |
| [Plutoberth/SonyHeadphonesClient](https://github.com/Plutoberth/SonyHeadphonesClient) (original, effectively superseded) | [`5620e8e`](https://github.com/Plutoberth/SonyHeadphonesClient/tree/5620e8ed5deccb957338b54e371b215146080819), 2025-07-19 | [MIT](https://github.com/Plutoberth/SonyHeadphonesClient/blob/5620e8ed5deccb957338b54e371b215146080819/LICENSE) |
| [fmtlib/fmt](https://github.com/fmtlib/fmt) 12.1.0 (libmdr's only build dependency) | tag `12.1.0` | [MIT](https://github.com/fmtlib/fmt/blob/12.1.0/LICENSE) |
| Sony, ["Sony \| Sound Connect" app compatible models](https://www.sony.ca/en/electronics/support/articles/00346846) (Sony Canada, "As of September 2026") | read 2026-11-04 | n/a |
| Samsung Newsroom, [Galaxy Buds4 series announcement](https://news.samsung.com/global/samsung-unveils-all-new-galaxy-buds4-series-with-ultimate-sound) | read 2026-11-04 | n/a |

Shorthand below: `GBC:` links into GalaxyBudsClient at `754b6fd`, `SHC:`
into mos9527/SonyHeadphonesClient at `fd8e790`.

### Licensing facts (not legal advice)

- **GalaxyBudsClient is GPL-3.0; this repo is MIT.** Do not copy, port
  line by line, or link its C# code, generated enums, or tables into
  this repo or into a Samsung extension we intend to ship under MIT.
  What we can use is factual protocol knowledge (UUIDs, framing bytes,
  CRC choice, message IDs, field offsets) reimplemented independently
  from documentation and our own captures, with an attribution note.
  Whether specific tables cross from "fact" into "expression" is a
  question for a lawyer, not this document; keep the Samsung extension
  a clean reimplementation and record where each fact came from.
- **libmdr (SHC) is MIT**, as is its only build dependency, fmt. It can
  be compiled into an independently versioned Sony helper. MIT requires
  keeping the copyright and permission notice; ship both `LICENSE`
  files in the Sony helper's `Contents/Resources/`.

## Samsung Galaxy Buds

### Eligible model inventory

Scope rule: mainline Galaxy Buds, excluding Fan Edition (FE) models.
Model codes and device IDs come from GalaxyBudsClient's model table
([GBC: `Model/Constants.cs`](https://github.com/timschneeb/GalaxyBudsClient/blob/754b6fdfb1c151b022cece775c8aaad4eb185afa/GalaxyBudsClient/Model/Constants.cs)),
which is upstream reverse-engineering, not Samsung documentation. Buds4
and Buds4 Pro are confirmed as products by the
[Samsung Newsroom](https://news.samsung.com/global/samsung-unveils-all-new-galaxy-buds4-series-with-ultimate-sound)
(pre-orders from 2026-02-25, general availability 2026-03-11).

| Model | Code (upstream) | Device IDs (upstream, colour variants) | SPP service UUID (upstream) | Frame markers | In scope |
| --- | --- | --- | --- | --- | --- |
| Galaxy Buds (2019) | SM-R170 | 257, 14336 | `00001102-0000-1000-8000-00805f9b34fd` ("SppLegacy") | `0xFE` / `0xEE`, 2-byte legacy header | Yes |
| Galaxy Buds+ | SM-R175 | 258 to 266 | `00001101-0000-1000-8000-00805F9B34FB` (standard SPP) | `0xFD` / `0xDD` | Yes |
| Galaxy Buds Live | SM-R180 | 278 to 284 | standard SPP | `0xFD` / `0xDD` | Yes |
| Galaxy Buds Pro | SM-R190 | 298 to 301 | standard SPP | `0xFD` / `0xDD` | Yes |
| Galaxy Buds2 | SM-R177 | 313 to 321, 14337 | `2e73a4ad-332d-41fc-90e2-16bef06523f2` ("SppNew") | `0xFD` / `0xDD` | Yes |
| Galaxy Buds2 Pro | SM-R510 | 325 to 328 | SppNew | `0xFD` / `0xDD` | Yes |
| Galaxy Buds3 | SM-R530 | 333, 334 | SppNew | `0xFD` / `0xDD` | Yes |
| Galaxy Buds3 Pro | SM-R630 | 340, 341 | SppNew | `0xFD` / `0xDD` | Yes |
| Galaxy Buds4 | SM-R540 | 355, 356 | SppNew | `0xFD` / `0xDD` | Yes |
| Galaxy Buds4 Pro | SM-R640 | 359 to 361 | SppNew | `0xFD` / `0xDD` | Yes |
| Galaxy Buds Core | SM-R410 | 322, 323 | SppNew | `0xFD` / `0xDD` | **Needs a product decision**: not FE, but a budget line rather than a numbered mainline model |
| Galaxy Buds FE | SM-R400N | 330, 331 | SppNew | | No (FE) |
| Galaxy Buds3 FE | SM-R420 | 347, 348 | SppNew | | No (FE) |

Per-model UUID and marker assignments: GBC
[`Model/Specifications/*DeviceSpec.cs`](https://github.com/timschneeb/GalaxyBudsClient/tree/754b6fdfb1c151b022cece775c8aaad4eb185afa/GalaxyBudsClient/Model/Specifications).
Marker constants (`Som 0xFD`, `Eom 0xDD`, `LegacySom 0xFE`,
`LegacyEom 0xEE`, plus an alternate "SMEP" mode `0xFC`/`0xCC` on UUID
`f8620674-a1ed-41ab-a8b9-de9ad655729d`): GBC
[`Message/SppMessageEnums.cs`](https://github.com/timschneeb/GalaxyBudsClient/blob/754b6fdfb1c151b022cece775c8aaad4eb185afa/GalaxyBudsClient/Message/SppMessageEnums.cs).
The "SppLegacy" UUID really does end in `34fd`, not the Bluetooth base
`34fb`; reproduce it exactly.

### Protocol generations (as upstream models them)

One message format, three variants, all over RFCOMM (GBC
[`Message/SppMessage.cs`](https://github.com/timschneeb/GalaxyBudsClient/blob/754b6fdfb1c151b022cece775c8aaad4eb185afa/GalaxyBudsClient/Message/SppMessage.cs)):

- **S1 legacy (Buds 2019)**: SOM `0xFE`, 1-byte type, 1-byte size,
  message ID, payload, CRC16, EOM `0xEE`.
- **S2 (Buds+ onward)**: SOM `0xFD`, 16-bit little-endian header (size
  in the low 10 bits, `0x1000` request/response flag, `0x2000`
  fragment flag), message ID, payload, CRC16-CCITT over ID and payload,
  EOM `0xDD`.
- **Service UUID split** within S2: standard SPP for Buds+/Live/Pro,
  vendor `SppNew` UUID from Buds2 onward.

Feature content differs per model and is gated by firmware-reported
revision numbers, not by framing alone (see below). Do not assume a
setting's payload layout is identical across models even where the
message ID is shared: GBC's decoders carry per-model field attributes
(`[Device(Models.BudsPlus, Selector.GreaterEqual)]` etc.) in
[`ExtendedStatusUpdateDecoder.cs`](https://github.com/timschneeb/GalaxyBudsClient/blob/754b6fdfb1c151b022cece775c8aaad4eb185afa/GalaxyBudsClient/Message/Decoder/ExtendedStatusUpdateDecoder.cs).

### Identification and capability discovery

1. **Pre-connect, from SDP (no control channel needed).** GBC's
   [`DeviceSpecHelper.FindByDevice`](https://github.com/timschneeb/GalaxyBudsClient/blob/754b6fdfb1c151b022cece775c8aaad4eb185afa/GalaxyBudsClient/Model/Specifications/DeviceSpecHelper.cs)
   looks for the `SppNew` UUID, then for a service UUID beginning
   `d908aab5-7a90-4cbe-8641-86a553db` whose trailing bytes encode the
   device ID (its comment cites `DeviceManager.getWearableDeviceFromBudsUUID()`
   in Samsung's Wearable app). Caveat: the parsing loop at line 51 reads
   bytes from the prefix constant instead of the suffix, so in practice
   this path likely never matches and the code falls through to the name
   heuristic. Treat the encoding (byte order, width) as unverified until
   we read real SDP records on macOS.
2. **Fallback heuristics upstream uses**: LE Audio (`0x184E`) plus
   Hands-Free UUIDs implies Buds2 Pro; otherwise `SppNew` implies
   Buds2; older models by Bluetooth name substring. Since Buds2 the buds
   can be renamed, so names are weak hints only.
3. **Post-connect confirmation**: `EXTENDED_STATUS_UPDATED` (ID 97)
   payload byte 0 is a revision number, and the same message carries the
   device colour ID (the device-ID table above). `VERSION_INFO` (99)
   carries firmware versions; firmware strings follow the `FwPattern`
   prefixes in the model table (e.g. `R630`).
4. **Capabilities** are a static per-model feature set plus optional
   minimum extended-status revisions (`FeatureRule`) in GBC's
   [`IDeviceSpec.cs`](https://github.com/timschneeb/GalaxyBudsClient/blob/754b6fdfb1c151b022cece775c8aaad4eb185afa/GalaxyBudsClient/Model/Specifications/IDeviceSpec.cs).
   The device does not advertise a feature bitmap in this model. Our
   extension should therefore ship a declarative per-model rule table
   and resolve it against the reported revision at session start.

### macOS feasibility

GalaxyBudsClient ships a macOS backend built on IOBluetooth RFCOMM
([GBC: `Platform.OSX/Native`](https://github.com/timschneeb/GalaxyBudsClient/tree/754b6fdfb1c151b022cece775c8aaad4eb185afa/GalaxyBudsClient.Platform.OSX/Native)),
which is evidence the transport works on macOS. It is the same
transport class our host already brokers for Maestro, so the existing
`RFCOMMTransportAdapter` rules (async close, write timeout, cancellation
handlers) apply unchanged. Samsung also uses this channel for firmware
updates; firmware flashing is out of scope and the extension manifest
must not request it.

### Minimum implementation approach (Samsung)

1. Clean-room Swift framing codec for S1 and S2 (SOM/EOM, header bits,
   CRC16-CCITT, fragment reassembly) with unit tests from our own
   synthetic vectors.
2. Read-only first: battery (L/R/case), wear state, firmware version,
   noise-control state, from `STATUS_UPDATED` / `EXTENDED_STATUS_UPDATED`.
3. Then writes for common contracts (noise control, ambient level, EQ
   preset, touch lock, find-my-earbuds start/stop as a non-replayable
   action), one model at a time, gated by verified hardware captures.
4. Start with one SppNew model (the first one physically available);
   the S1 Buds 2019 is the most divergent and lowest priority.

## Sony WH and WF series

### Eligible model inventory

Scope rule: every WH-* and WF-* model, not only 1000X. The list below is
the WH/WF subset of Sony's official
[Sound Connect compatible-models page](https://www.sony.ca/en/electronics/support/articles/00346846)
("As of September 2026"). Sony notes its regional pages differ
slightly, and that Sound Connect compatibility does not mean every app
feature exists on every model. WI-* neckbands and SRS speakers on the
same page are out of scope.

- **1000X**: WH-1000XM2, WH-1000XM3, WH-1000XM4, WH-1000XM4C,
  WH-1000XM5, WH-1000XM6, WH-1000XX (1000X THE COLLEXION), WF-1000X,
  WF-1000XM3, WF-1000XM4, WF-1000XM5, WF-1000XM6
- **LinkBuds**: WF-L900 (LinkBuds), WF-L900UC (LinkBuds UC), WF-L910
  (LinkBuds Open), WF-LC900 (LinkBuds Clip), WF-LS900N (LinkBuds S),
  WF-LS910N (LinkBuds Fit)
- **Everyday / C and CH**: WF-C500, WF-C510, WF-C700N, WF-C710N,
  WH-CH520, WH-CH530, WH-CH700N, WH-CH720N, WH-CH730N
- **h.ear**: WF-H800, WH-H800, WH-H810, WH-H900N, WH-H910N
- **Sports / Extra Bass / ULT**: WF-SP700N, WF-SP800N, WF-SP900,
  WH-XB700, WH-XB900N, WH-XB910N, WH-ULT900N (ULT WEAR)
- **INZONE (listed under Gaming Headphones)**: WF-G700N (INZONE Buds),
  WH-G910N (INZONE H9 II)

Older WH/WF models that predate this app's compatibility list are not
included, and nothing here should be read as a claim they speak MDR.

### Protocol generations

libmdr implements two Sony "MDR" protocol families, each with two
command tables (T1, T2): `ProtocolV1T1/V1T2/V2T1/V2T2` in
[SHC: `libmdr/include/mdr`](https://github.com/mos9527/SonyHeadphonesClient/tree/fd8e79087a10b568f98d620a73daae1316161618/libmdr/include/mdr).
Both use the same byte framing (start `0x3E`, end `0x3C`, `0x3D` escape
for 60/61/62, type + sequence + 4-byte length, 8-bit additive checksum;
[SHC: `libmdr/src/Command.cpp`](https://github.com/mos9527/SonyHeadphonesClient/blob/fd8e79087a10b568f98d620a73daae1316161618/libmdr/src/Command.cpp)).
The families are distinguished by the RFCOMM service they are reached
on ([SHC: `mdr-c/Base.h`](https://github.com/mos9527/SonyHeadphonesClient/blob/fd8e79087a10b568f98d620a73daae1316161618/libmdr/include/mdr-c/Base.h#L47-L53)):

| Family | Transport | UUID | Upstream comment |
| --- | --- | --- | --- |
| MDR V1 | RFCOMM (SDP) | `96CC203E-5068-46AD-B32D-E316F5E069BA` | "XM4s and older" |
| MDR V2 | RFCOMM (SDP) | `956C7B26-D49A-4BA8-B03F-B17D393CB6E2` | "XM5s and newer" |
| MDR V2 | BLE GATT | `5B833E20-6BC7-4802-8E9A-723CECA4BD8F` | "XM5s and newer" |

The "older / newer" split is a 1000X-centric upstream heuristic, not a
per-model mapping. SHC's own client does not decide by model: in auto
mode it tries the V2 UUID, then falls back to V1
([SHC: `client/Client.cpp`](https://github.com/mos9527/SonyHeadphonesClient/blob/fd8e79087a10b568f98d620a73daae1316161618/client/Client.cpp#L1110-L1130)).
Our extension should do the same from SDP: whichever MDR UUID the
paired device's SDP record exposes selects the family, and the protocol
version reported at handshake is recorded per model profile.

### Upstream per-model evidence (not our support)

From SHC's [`docs/device-support`](https://github.com/mos9527/SonyHeadphonesClient/tree/fd8e79087a10b568f98d620a73daae1316161618/docs/device-support)
and README. Only rows with a reported protocol value are mapped; the
rest have no reliable family mapping yet.

| Model | Upstream status | Family / reported protocol |
| --- | --- | --- |
| WH-1000XM3 | Tested, fw 4.5.2, replay capture in `tests/` | V1, `0x4010` |
| WH-1000XM4 | README: tested by a maintainer | V1 (per UUID comment) |
| WH-1000XM2 | README: pending retest | Unknown |
| WH-1000XM5 | User reports | V2 (per UUID comment) |
| WH-1000XM6 | Maintained mainline | V2 (per UUID comment) |
| WF-1000XM5 | Maintained mainline, capture `WF-1000XM5-6.1.0` | V2 |
| WF-1000XM6 | User report | V2 (per UUID comment) |
| WF-C700N | Tested fw 2.0.5 and 2.0.7, series `NO_SERIES` | V2, `0x03000015` |
| WF-LC900 | Tested fw 2.0.3, series `LINK_BUDS` | V2, `0x03003015` |
| WF-C510, WF-L910, WF-LS900N, WH-CH720N | User reports | Not stated |

WF-C700N's notes record that firmware 2.0.5 acknowledges noise-control
writes without acting on them and 2.0.7 fixes this. This is exactly why
our matrix must be per model **and firmware**.

### Identification and capability discovery

1. **Pre-connect**: the MDR V1/V2 SDP UUIDs above identify "Sony MDR
   device" and the family. The Bluetooth name is a weak hint (WH/WF
   model strings are usually the default name but users can rename on
   some hosts).
2. **Handshake**: `CONNECT_GET_PROTOCOL_INFO`, `CONNECT_GET_CAPABILITY_INFO`,
   `CONNECT_GET_DEVICE_INFO` (model name string, model series byte, e.g.
   `LINK_BUDS = 0x60`), and `CONNECT_GET_SUPPORT_FUNCTION`
   ([SHC: `ProtocolV2T1Enum.hpp`](https://github.com/mos9527/SonyHeadphonesClient/blob/fd8e79087a10b568f98d620a73daae1316161618/libmdr/include/mdr/Generated/ProtocolV2T1Enum.hpp),
   [`ModelSeries`](https://github.com/mos9527/SonyHeadphonesClient/blob/fd8e79087a10b568f98d620a73daae1316161618/libmdr/include/mdr/ProtocolV2T1.hpp#L1108-L1122)).
3. **Capabilities are device-advertised**: the support-function list is
   a feature bitmap the device sends. libmdr exposes the result as
   `mdrHeadphonesGetFeature(…, MDRFeature, MDRFeatureAvailability*)`
   over 35 `MDR_FEATURE_*` IDs (battery single/LR/case, noise
   cancelling, ambient, adaptive ambient, speak-to-chat, EQ, DSEE,
   multipoint/paired devices, assignable controls, auto power off,
   wearing detection, voice guidance, etc.;
   [SHC: `mdr-c/Headphones.h`](https://github.com/mos9527/SonyHeadphonesClient/blob/fd8e79087a10b568f98d620a73daae1316161618/libmdr/include/mdr-c/Headphones.h)).
   Advertised does not mean implemented: the WH-1000XM3 notes list
   functions the device advertises (`AUTO_NC_ASM`, `SOUND_POSITION`,
   `VPT`) that libmdr does not request yet.

### macOS feasibility

SHC lists macOS (Universal) as fully supported. Its macOS backend
resolves the RFCOMM channel from the SDP record for the MDR UUID and
opens it with `openRFCOMMChannelAsync`
([SHC: `libmdr-bt/src/MacOS/ConnectionMacOS.mm`](https://github.com/mos9527/SonyHeadphonesClient/blob/fd8e79087a10b568f98d620a73daae1316161618/libmdr-bt/src/MacOS/ConnectionMacOS.mm)),
the same pattern our host uses. We would **not** use `libmdr-bt`: the
host owns IOBluetooth and brokers the channel. BLE GATT is optional
and not needed for the first models.

## Packaging libmdr inside an independently versioned Sony helper

Feasible. libmdr is a platform-agnostic C++20 state machine with a C
ABI, and it takes I/O through a caller-supplied vtable, so it never
needs IOBluetooth.

**Seam.** `MDRConnection` is a struct of non-blocking callbacks
(`connect`, `disconnect`, `recv`, `send`, `poll`, `getDevicesList`,
`freeDevicesList`, `getLastError`;
[SHC: `mdr-c/Connection.h`](https://github.com/mos9527/SonyHeadphonesClient/blob/fd8e79087a10b568f98d620a73daae1316161618/libmdr/include/mdr-c/Connection.h)).
The developer guide states none may block and that downstream consumers
may supply their own vtable; libmdr only advances when
`mdrHeadphonesPoll` is called
([SHC: `DEVELOPER.md`, "Non-blocking IO"](https://github.com/mos9527/SonyHeadphonesClient/blob/fd8e79087a10b568f98d620a73daae1316161618/DEVELOPER.md)).

**Wrapper the Sony helper needs:**

1. `BrokeredMDRConnection` (Swift or a thin C shim): `connect` is a
   no-op returning OK because the host already opened the brokered
   channel; `send` enqueues bytes to the helper's channel-write
   message; `recv` drains an inbound ring buffer fed by host
   channel-data events; `poll` reports readiness from that buffer;
   `getDevicesList` returns an empty list. `getLastError` must never
   return NULL.
2. A session driver: pick `MDR_PROTOCOL_V1` or `V2` from the UUID the
   host granted, call `mdrHeadphonesCreate(MDR_ABI_VERSION, conn,
   protocolVersion, &hp)` (ABI version is 9 at this revision), then
   `mdrHeadphonesRequestInit`, and run a poll loop translating
   `MDREvent`s into SDK state events and SDK commands into
   `mdrHeadphonesSet…` + `mdrHeadphonesRequestCommit`.
3. A capability mapper from `MDR_FEATURE_*` availability plus the
   extension's own per-model/firmware verification table into SDK
   capability descriptors. Only features in our verified table are
   presented as Verified; libmdr availability alone is at most
   Experimental.

**Build steps (inside the Sony extension's own repo, never the host):**

```sh
git submodule add https://github.com/mos9527/SonyHeadphonesClient Vendor/SonyHeadphonesClient
git -C Vendor/SonyHeadphonesClient checkout <pinned SHA>
cmake -S Vendor/SonyHeadphonesClient -B build/libmdr -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DMDR_BUILD_BT=OFF -DMDR_BUILD_CLIENT=OFF \
  -DMDR_BUILD_TESTING=OFF -DMDR_BUILD_SHARED=OFF \
  -DMDR_BUILD_CODEGEN=OFF
cmake --build build/libmdr --target mdr
```

- Requirements from the upstream guide: CMake 3.31+, C++20, Xcode 14+.
  With BT, client and testing off, the only fetched dependency is fmt
  12.1.0 via `FetchContent` (SDL and ImGui are pulled only by the
  client). For reproducible, offline-capable CI, pre-populate fmt with
  `-DFETCHCONTENT_SOURCE_DIR_FMT=<vendored fmt>`.
- `MDR_BUILD_CODEGEN=OFF` uses the checked-in generated sources, so no
  LLVM/libclang is needed.
- Exceptions are off by default (`MDR_NO_EXCEPTIONS=ON`), which suits
  linking into a Swift executable.
- Expose to Swift either as an `.xcframework` binary target wrapping
  `libmdr.a` + `mdr-c` headers, or as a SwiftPM C target with a
  `module.modulemap` over `libmdr/include/mdr-c`. The static library is
  linked into the helper executable, which keeps signing to the single
  helper binary (no embedded dylib).
- To validate the vendored revision, also build once with testing on
  (`-DMDR_BUILD_TESTING=ON -DMDR_BUILD_SHARED=ON`) and run
  `ctest`; upstream ships replay captures for WH-1000XM3, WF-1000XM5
  and WF-LC900 in `tests/`.
- Bump policy: a libmdr update is a Sony extension release. Check
  `MDR_ABI_VERSION` at build time (a static assert in the shim) since
  upstream bumps it on any C ABI break.

## How an installed extension declares per-model support without a host rebuild

The host never contains a Samsung or Sony model list. Each extension
release ships a declarative catalog (shape sketched in
`manufacturer-coverage.json`) with, per model profile:

- **Stable profile ID**, e.g. `samsung.galaxy-buds3-pro`,
  `sony.wf-1000xm5`, independent of display name.
- **Match rules**, evaluated by the host on its neutral inventory
  without opening a channel, in strength order:
  1. SDP service UUID presence (`SppNew`, Sony MDR V1/V2 UUID).
  2. Vendor-encoded identity in SDP if verified (Samsung device-ID
     UUID prefix `d908aab5-7a90-4cbe-8641-86a553db`).
  3. Name pattern, flagged `weak: true`.
- **Post-connect confirmation**, performed by the extension and reported
  back: Samsung revision + colour/device ID + firmware prefix; Sony
  model name, series byte and protocol version from the handshake. A
  mismatch downgrades the session to the generic family profile rather
  than pretending to be the matched model.
- **Requested services** the manifest is allowed to open (the UUIDs).
- **Feature matrix** per firmware range: `verified`, `experimental`,
  `unsupported`, `untested`, each with evidence (who, firmware, date).
- **Artwork references** and component topology (left/right/case or
  single headset).

Adding a model, a firmware range or a feature mapping is then an
extension and catalog release only. A genuinely new control kind needs a
renderer primitive and may require a
compatible host release, declared in compatibility metadata. Which
Samsung and Sony controls fit the initial renderer set is a design
task, not settled here.

## Unknowns to resolve with hardware

- Exact SDP records macOS sees for each family (IOBluetooth caches SDP;
  confirm `getServiceRecordForUUID` works for the vendor UUIDs without
  a fresh inquiry).
- Samsung device-ID UUID encoding (byte order and width), given the
  upstream parsing caveat.
- Whether Sony 1000X models expose both V1 and V2 UUIDs on some
  firmwares, and which one Sound Connect prefers.
- MDR family for every non-1000X WH/WF model on Sony's list (h.ear,
  XB, CH, SP, INZONE). Unknown until each is observed or upstream
  reports a protocol value.
- Coexistence with the iPhone or Android companion app holding the same
  RFCOMM service on a multipoint link (analogous to the Pixel
  half-dead-link case).
- Whether Galaxy Buds Core is in scope (product decision, above).
- Whether INZONE models belong in the Sony headphone extension or a
  future gaming profile; they appear on Sony's Sound Connect list.

## Recommended first steps

1. Samsung: clean-room S2 codec + read-only status for one SppNew
   model, using our own captures. No GPL code in tree.
2. Sony: vendor libmdr at a pinned SHA in the Sony extension repo,
   implement `BrokeredMDRConnection`, target one V2 model first
   (upstream's best-covered are WF-1000XM5 and WH-1000XM6), then one V1
   model (WH-1000XM3/XM4 have upstream captures and tests).
3. Keep every catalog row at `implementation: none` until the
   corresponding hardware run is recorded.
