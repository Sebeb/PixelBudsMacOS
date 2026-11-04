# Architecture

Audience: developers (human or AI) extending the app or porting it to a
different language.

## At a glance

```
┌─────────────────────────────────────────────────────────────────────┐
│  PixelBudsBar (SwiftUI / AppKit menu-bar app)                       │
│  ├── AppDelegate         Monitoring, status artwork, settings      │
│  ├── BudsViewModel       @Published state, reconnect loop, setters  │
│  ├── BudsConnection      one session: Maestro + (optional) GFPS     │
│  ├── BudsPopoverView     batteries, ANC picker, Find menu           │
│  ├── SettingsView        Form with all advanced settings            │
│  ├── LoginItemManager    SMAppService wrapper                       │
│  └── GFPSChannel         Fast Pair Message Stream → Ring command    │
└─────────────────────────────────────────────────────────────────────┘
                                    ▲
                                    │ MaestroService API + GFPS frames
                                    │
┌─────────────────────────────────────────────────────────────────────┐
│  MaestroIOBluetooth (macOS / IOBluetooth bridge)                    │
│  ├── MaestroChannelOpener   find paired buds by CoD                 │
│  └── RFCOMMTransportAdapter open / write / read RFCOMM (any UUID)   │
└─────────────────────────────────────────────────────────────────────┘
                                    ▲
                                    │ raw bytes in/out (AsyncStream)
                                    │
┌─────────────────────────────────────────────────────────────────────┐
│  Maestro (pure Swift, no IOBluetooth)                               │
│  ├── HDLC/        Pigweed-style framing (CRC32, varint, escape)     │
│  ├── PwRPC/       Pigweed RPC client, channel resolution, addresses │
│  ├── Protos/      maestro_pw.proto, pw.rpc.packet.proto             │
│  └── Services/    MaestroService: typed RPC calls + setting getters │
└─────────────────────────────────────────────────────────────────────┘
```

The package boundary matters: **Maestro has zero IOBluetooth dependency**,
so it can be unit-tested with a mock transport (and is — see
`Tests/MaestroTests/`). All platform code lives in `MaestroIOBluetooth`
and `PixelBudsBar`.

## Protocol stack

Two RFCOMM channels share the same Bluetooth Classic link to a single pair
of buds. They are independent — one can drop without affecting the other.

### Maestro — primary channel

```
   Maestro RPC call (e.g. SetAncState)
              │
              ▼
   Protobuf encoded payload
              │
              ▼
   Pigweed RPC packet  (channel id, method hash, payload)
              │
              ▼
   HDLC U-frame  (start 0x7e, address, control 0x03, data, CRC32, end 0x7e)
              │
              ▼
   RFCOMM channel (UUID 25e97ff7-24ce-4c4c-8951-f764a708f7b5)
```

Key bits:

- HDLC uses **CRC32** (not CRC16 as some older notes suggest). The
  encoder/decoder lives in `Sources/Maestro/HDLC/`.
- Channel ID resolution is dynamic. We try a list of candidate channels by
  sending `GetSoftwareInfo` on each and seeing which one answers — that's
  the Maestro channel for the active bud. See
  `Sources/Maestro/PwRPC/ChannelResolver.swift`.
- `MaestroService` exposes typed getters/setters on top of the RPC client.
  Adding a new setting boils down to adding `getFoo()`/`setFoo()` that
  wrap `readSetting(.allegroFoo)` / `writeSetting(...)`.

### GFPS — secondary channel

```
   Ring command
        │
        ▼
   Message Stream frame  (group 0x04, code 0x01, length 2B BE, target + optional timeout)
        │
        ▼
   RFCOMM channel (UUID df21fe2c-2515-4fdb-8886-f12c4d67927c)
```

Earbud ringing uses the local RFCOMM Message Stream through
`GFPSChannel.swift` and the existing `RFCOMMTransportAdapter`. The
`GFPSRinging` actor reassembles fragmented/coalesced frames, serializes ring
requests, and waits for the matching action ACK or NAK. A transport write
alone never starts the UI animation. ACK state and incoming Ring events
supply the canonical component bitmask; remote Ring events are acknowledged.
A NAK reports failure while preserving its supplied current state. Unrelated
ACKs are ignored. Bare ACKs confirm the accepted pending target, unless a newer device report
has arrived since that request started. A report revision prevents a late bare
ACK from resurrecting a target already stopped remotely.

Start requests retain the original one-byte target payload. Live comparison
on both Pro generations showed that the optional timeout byte documented by
the spec causes the firmware to ignore the entire start request, while the
one-byte form receives an ACK and remote state report. Only device-reported
timeouts bound the local indicator. Reports without a timeout stay active
until a subsequent state report or channel loss; no local timer claims that
the device has stopped without evidence. Missing ACKs after one second retire
the logical ring channel because the wire format has no request IDs and a
late ACK could otherwise complete a later command. Cancellation, transport
failure, GFPS closure, and session teardown clear current ring knowledge;
old-session observers cannot modify a replacement connection. Ring failures
use the shared write-error banner, not Maestro connection state.

The popup ring menu offers both buds together or either bud individually. Confirmed
ringing replaces the popup menu with a direct Stop button. The active bell glows blue and wiggles, with motion
suppressed for Reduce Motion; hover displays a red slashed bell. The global
shortcut and Raycast ring-both API remain available.

Case ringing is deferred. The case bit belongs to the authenticated BLE
Find Hub Beacon Actions protocol, not the documented RFCOMM Device Action
command. This app has no Find Hub ring key or provisioning flow, so it does
not send an assumed case bit or expose a nonfunctional case action, even for
Pro 2. Primary specifications:

- [Device Action](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceaction)
- [Acknowledgements](https://developers.google.com/nearby/fast-pair/specifications/extensions/acknowledgement)
- [Find Hub authentication and ring operation](https://developers.google.com/nearby/fast-pair/specifications/extensions/fmdn)

`GFPSRingingTests` covers framing, device-confirmed state, remote stop,
ACK/NAK matching, retry after rejection, timeout, cancellation, and closure.

One reader drains the inbound stream and parses Device Information model ID
frames (group `0x03`, code `0x01`, three big-endian bytes). It buffers the
latest ID before session setup begins listening, preserving early identity
notifications without creating another RFCOMM reader. Battery and ANC events
still come from Maestro. The optional identity observer never ends the primary
session and only updates the connection that created it.

### Exact device artwork

`DeviceArtwork.swift` maps verified Fast Pair IDs to bundled, unmodified Google
component PNGs through `Resources/DeviceArtwork.json`. The ID establishes both
model and color, even with a personalized or misleading Bluetooth name. Recognized model
identification updates the snapshot's existing generation capabilities; an unknown
artwork ID preserves a generation already established by SDP. Manually
selected artwork never enables controls. Older Pixel Buds and A-Series imagery
is available when an exact ID is recognized, without adding control support.

`BudsDisplayState` retains reported IDs and optional manual selections under the
Bluetooth address, alongside display history. A reported ID takes precedence
over manual selection and name inference. An unrecognized ID uses neutral
system symbols, including after a previously recognized session. No reported ID
and no selection also uses neutral symbols instead of assuming Charcoal or Hazel.
When no ID has been reported, General settings offers a concise Device color
picker. Its selection is local to that device; known Pro generations restrict
the choices to compatible artwork. Automatic clears the fallback selection.

The catalog currently contains 24 verified device entries. Five published metadata
records have component images inconsistent with their stated model, so those IDs
are deliberately excluded. Moonstone Pro 2 has authentic bud images but its metadata points to an original
Pro case, so only that component uses a neutral symbol. Missing future IDs, colors without verified artwork,
and unsupported models stay neutral. The catalog is bundled and never fetches
artwork or sends device identifiers over the network at runtime. See
`Reference/DEVICE_IMAGES.md` and `Reference/DEVICE_ARTWORK_SOURCES.json` for
source URLs, metadata variants, exclusions, and exact SHA-256 hashes.

`DeviceArtworkTests` covers frame fragmentation/coalescing, endianness, identity
precedence, renamed devices, address isolation, history compatibility, and asset
decoding. The opt-in `POPUP_FIXTURE_DIRECTORY` ImageRenderer harness captures
all retail choices and disconnected/unknown states without opening Bluetooth.

## Connection lifecycle

`BudsViewModel` owns the entire session. Three pieces work together:

### 1. Observer counting

Multiple UI surfaces (popover + settings window) can both want the
connection alive. The view model exposes `acquireConnection()` and
`releaseConnection()`; first acquire opens the session, last release
tears it down. This is what keeps the RFCOMM channel from churning when
you click the gear button:

```
   popover.onAppear         → acquireConnection()  (count 0 → 1, open)
   gear → settings opens    → acquireConnection()  (count 1 → 2)
   popover.onDisappear      → releaseConnection()  (count 2 → 1)
   settings window closes   → releaseConnection()  (count 1 → 0, close)
```

### 2. Session driver

`runLiveSession()` is a `while !Task.isCancelled` loop. Each iteration:

1. Calls `runOneSession()`: opens the connection, publishes initial runtime,
   subscribes to runtime + settings change streams, and runs sequential optional
   hydration plus a liveness heartbeat. Returns on a stream end or heartbeat
   failure; completing hydration leaves the session running.
2. Tears down the dead connection.
3. Computes a backoff (1s, 2s, 4s, 8s, 10s cap) and sleeps.
4. Loops.

A failure budget (5 attempts) only counts attempts that never published a
snapshot. Once a session shows real data, the counter resets — a healthy
session can recover from intermittent drops indefinitely.

**Liveness heartbeat.** Inside `runOneSession` a third task in the stream
group sends a unary `GetSoftwareInfo` every 15s. `SessionHeartbeat` tolerates
up to two consecutive RFCOMM data-underrun failures, since a brief radio pause
must not discard working subscriptions. A successful probe resets that budget.
The third consecutive underrun, a write timeout, or another error ends the task
group and rebuilds the session. Mandatory stream closure still triggers immediate
recovery. This
exists because of a multipoint failure mode: when audio focus moves to the
phone, the RFCOMM link goes *half-dead* — the subscription streams stop
delivering but never **end**, so without an active probe the session would
look "connected" forever. The heartbeat must be a **unary**, never a
runtime re-subscribe: the firmware permits only one `SubscribeRuntimeInfo`
per channel, so a second one terminates the primary runtime stream. An
earlier "refresh runtime every 30s" poll did exactly that and silently
forced a full reconnect every 30 seconds (see the catalog at the bottom).

### 3. Snapshot pattern

`BudsSnapshot` is a single `Equatable` struct holding everything we want
to render. The view model never mutates it in place from the UI; setters
are pessimistic (write succeeds → patch snapshot → publish) or rely on
the device's settings subscription to push the canonical value back. If a
write is rejected by the firmware (status 9 "not allowed in current
state", which Pixel Buds Pro use for "put them in your ears first"), the
optimistic UI snaps back when the device echoes the old value, and the
user sees a transient banner.

The popup noise selector keeps its pending choice separate from the snapshot's
confirmed ANC value. `NoiseControlQueue` coalesces selections to the latest mode
and serializes writes. Both buds being docked pauses writes; undocking either
bud permits an immediate attempt. Pending selection stays highlighted through
settings echoes and popover refreshes; the menu-bar icon uses confirmed telemetry.
A disconnect or device switch cancels and clears the queue, and old completions
cannot update a replacement session.

The session intentionally does not subscribe to OOBE head events: that stream
can freeze runtime and settings updates on supported firmware. Wearing state is
therefore not a reliable write gate. While an undocked choice is pending,
firmware status 9 (precondition), status 14 (temporarily unavailable), and RFCOMM
write errors keep it queued and retry after two seconds. A successful write
clears the pending choice. Permanent errors use the normal write-error banner;
the existing session heartbeat detects dead links. Retry tasks stop when no
choice is pending, pause while docked, and cancel on session teardown. The
selector stays enabled throughout a connected session, even when the current
mode is unreadable while docked. Raycast commands continue to await their own
immediate device result.

Importantly, **write errors don't poison `connectionState`**. That
distinction landed after an early bug where a rejected hold-gesture write
flagged the whole connection as `.error` and the only way out was to
close and reopen the app. Write errors now live in
`lastWriteError: String?`, dismissible from the UI.

### 4. Resilience & recovery

The reconnect loop above handles ordinary drops. These mechanisms handle
the nastier failure modes (mostly multipoint: the buds are connected to
both the Mac and a phone, and focus moves between them):

- **Manual reconnect — `BudsViewModel.forceReconnect()`.** Reproduces a
  quit-and-relaunch in-process: cancels the live task, awaits its full
  exit, closes the connection, then starts a fresh live task. Teardown is
  chained through `pendingClose` (which the new `runLiveSession` awaits
  before reopening) so the old RFCOMM channel's release can't race the new
  open on the same channel ID. Exposed in the popup's More menu.
  Background monitoring always holds a connection ticket.

- **Automatic reconnect on baseband re-connect.** `AppDelegate` registers
  `IOBluetoothDevice.register(forConnectNotifications:)`. When the buds
  re-establish their ACL link (e.g. phone hands focus back) we call
  `forceReconnect()` — but only when state is `.idle` or `.error`. We must
  not interrupt an in-progress `.connecting` (that includes the first
  connect at launch, which races this notification) or a healthy
  `.connected` session.

- **Cancellation-safe transport.** Both `RFCOMMTransportAdapter.open()`
  and `.write()` wait on `CheckedContinuation`s that IOBluetooth only
  resumes via a delegate callback (open-complete) or a blocking `writeSync`
  return. A plain checked continuation does **not** resume on task
  cancellation, so a cancelled open/write used to leave a child task
  suspended forever — and `withThrowingTaskGroup` won't return until all
  children finish, deadlocking teardown. Both paths now use
  `withTaskCancellationHandler` plus a lock-guarded resume (the open
  continuation directly, writes via `WriteContinuationBox`). This mirrors
  the pattern `RpcConnection.unary` already used for its waiters.

- **Write timeout.** `writeSync` is a blocking IOBluetooth call that has
  been observed to hang for 60+ seconds on a half-dead link. `write()`
  races the actual write against a 5s timeout; on timeout it closes the
  channel (which aborts the stuck `writeSync`) and throws, so the session
  tears down and reconnects on a fresh channel instead of hanging.

- **SDP refresh on miss.** Right after a device (re)connects, the Maestro
  SDP service record can be momentarily absent. `open()` forces a fresh
  `performSDPQuery` and polls ~3s before failing, so a transient miss
  doesn't burn a connect attempt. GFPS opts out (`refreshSDPIfMissing:
  false`) — Ring is optional and should fail fast.

## State diagram

```
   .idle ────acquireConnection()──→ .connecting
                                         │
                                         ▼
                              ┌── runOneSession ──┐
                              │                   │
                       success│                   │failure (budget!)
                              ▼                   ▼
                        .connected            .error(msg)
                              │                   │
                stream drops /│                   │ forceReconnect() /
                heartbeat fail│                   │ baseband re-connect
                              ▼                   │
                          backoff + retry ◄───────┘
                              │
                              ▼
                       (loop until cancelled or budget exhausted)
```

`forceReconnect()` (manual button, or automatic on baseband re-connect)
tears the current session down and re-enters `.connecting` from any state.

## Module boundaries (Swift Package targets)

| Target | What lives here | Depends on |
|--------|-----------------|------------|
| `Maestro` | HDLC, Pigweed RPC, protobuf-generated types, `MaestroService` | swift-protobuf |
| `MaestroIOBluetooth` | RFCOMM transport adapter, paired-device finder | `Maestro`, IOBluetooth.framework |
| `BudsSpike` | Phase 0 probe (CLI) | IOBluetooth.framework |
| `BudsRead` | End-to-end CLI tester | `MaestroIOBluetooth` |
| `PixelBudsBar` | The menu-bar app (SwiftUI + AppKit) | `MaestroIOBluetooth`, SwiftUI, AppKit, ServiceManagement |

Tests live in `Tests/MaestroTests/` and only exercise the pure-Swift
`Maestro` target — that's the layer where we have real algorithms (CRC,
varint, HDLC roundtrip, Pigweed hash, RPC packet construction).

## Build pipeline (`Scripts/build-app.sh`)

`swift build` produces a CLI-shaped executable. To make it a proper macOS
app the script:

1. Builds release (`swift build -c release --product PixelBudsBar`).
2. Creates `build/PixelBudsBar.app/Contents/{MacOS,Resources}`.
3. Copies the executable in.
4. Copies a hand-written `Resources/PixelBudsBar/Info.plist` (with
   `LSUIElement=YES` so it's menu-bar only, `LSMinimumSystemVersion=14.0`,
   `NSBluetoothAlwaysUsageDescription`).
5. Copies the flat resources from `Sources/PixelBudsBar/Resources/` into
   `Contents/Resources/`. Also copies every SwiftPM-generated resource bundle
   from the binary directory into `Contents/Resources/`, where generated `Bundle.module`
   accessors look. This includes KeyboardShortcuts localization resources;
   omitting that dependency bundle crashes the recorder when Settings opens.
6. Compiles `Resources/PixelBudsBar/AppIcon.icon` with Apple's `actool`
   (Xcode 26 or newer), producing a layered `Assets.car` for modern macOS
   and `AppIcon.icns` for older releases. Merges the generated icon metadata
   into the bundled Info.plist. The Icon Composer document uses the original
   Pixel Buds Pro case photo on a graphite gradient, with native glass effects.
   `Resources/PixelBudsBar/icon-source.png` is a rendered preview; edit the
   `.icon` document in Icon Composer to change the actual app icon.
7. Ad-hoc signs (`codesign --sign -`).

The result is a self-contained, drag-to-/Applications bundle that macOS
will run after the first Gatekeeper prompt.

## Threading model

- **`BudsViewModel`** is `@MainActor`. Setters are sync (they kick off a
  `Task` internally for the RPC); state updates always happen on main.
- **`MaestroService`** is an actor.
- **`RpcConnection`** is an actor.
- **`RFCOMMTransportAdapter`** uses a dedicated serial `DispatchQueue` for
  writes (IOBluetooth's `writeSync` isn't thread-safe).
- **`GFPSChannel`** drains its inbound stream on a `Task.detached`. It's
  not actor-isolated; its `GFPSRinging` actor owns the protocol state.

Cancellation propagates through `Task.isCancelled` checks at every await
point in `runLiveSession` / `runOneSession`. When the user closes the
popover and the consumer count drops to zero, the live task is cancelled
and the next checkpoint exits cleanly.

Cancellation must also reach the leaf continuations that wrap IOBluetooth
callbacks — `RFCOMMTransportAdapter.open()` and `.write()`. Those wait on
`CheckedContinuation`s that only resume from a delegate or a blocking
`writeSync`, which cancellation does not interrupt on its own. Each is
wrapped in `withTaskCancellationHandler` with a lock-guarded single resume
(`openLock` / `WriteContinuationBox`), and `RpcConnection.unary` does the
same for its RPC waiters. Skipping this deadlocks teardown: a parent
`withThrowingTaskGroup` never returns while a child continuation is still
suspended.

## Things that have bitten us before

Cataloging these here so the next maintainer (or AI assistant) can find
them quickly:

- **Stuck "Connecting…" on popover reopen.** The fix was making
  `RFCOMMTransportAdapter.close()` actually wait for IOBluetooth's
  `rfcommChannelClosed` delegate to fire before returning (it's async).
- **`kIOReturnNotOpen` (`0xE00002CD`) on write.** The peer closed the
  RFCOMM channel but we still held the `IOBluetoothRFCOMMChannel*`. Fix:
  nil out the reference in `rfcommChannelClosed`.
- **Status 9 ("FAILED_PRECONDITION") on settings writes.** Pixel Buds Pro
  can reject operations such as noise-control changes when docked. This
  is not a blanket restriction on device settings. We surface a
  friendly message (see `RpcError.statusName`) and rely on the settings
  subscription to push the canonical value back so the UI reverts.
- **Stuck "Error" state after a single failed write.** Old code wrote
  rejection errors into `connectionState`. We now have a separate
  `lastWriteError` field; the connection state only reflects RFCOMM/RPC
  health.
- **Settings crashes in KeyboardShortcuts resource loading.** The recorder
  uses its own `Bundle.module`, even though app resources also exist flat in
  `Contents/Resources/`. The app builder must include dependency bundles in
  `Contents/Resources/` before signing. A packaging assertion checks the recorder bundle.
- **Menu-bar icon rendered huge.** `NSImage(contentsOf:)` reports the
  PNG's native size. Set `img.size = NSSize(width: 18, height: 18)`
  explicitly before assigning.
- **Self-inflicted reconnect every 30 seconds.** A "refresh runtime every
  30s" poll called `currentRuntimeInfo()`, which opens a *second*
  `SubscribeRuntimeInfo` stream. The firmware allows only one runtime
  subscription per channel, so the poll terminated the primary stream
  ~260ms later, which the session driver saw as a drop and fully
  reconnected — re-resolving the channel and re-reading all settings, twice
  a minute, forever. Replaced with a unary `GetSoftwareInfo` heartbeat that
  never touches the runtime subscription. **Never refresh runtime by
  re-subscribing while the main stream is live.**
- **`writeSync` hangs for 60+ seconds on a half-dead link.** After a
  multipoint handoff to the phone, the channel still reports "open"
  (`rfcommChannelOpenComplete: ok`) but the first `writeSync` blocks until
  IOBluetooth's own internal timeout (~75s observed). The 0.5s
  channel-resolution timeout and 15s connect timeout couldn't cancel it
  because the write continuation wasn't cancellation-aware. Fix: a 5s write
  timeout that closes the channel, plus cancellation-aware
  open/write continuations.
- **Teardown deadlock from a leaked continuation.** Cancelling a session
  mid-open left `RFCOMMTransportAdapter.open()`'s checked continuation
  suspended; `withThrowingTaskGroup` then blocked forever waiting on that
  child, so `forceReconnect`/`releaseConnection` hung at `await
  pendingClose`. Any `CheckedContinuation` that's resumed by an external
  callback (delegate, dispatch-queue work) MUST be wrapped in
  `withTaskCancellationHandler` with a lock-guarded single resume.
- **Multipoint "half-dead" link looks connected.** When focus moves to the
  phone, subscription streams stop delivering but never `finish`, so the
  session has no signal that it's dead. The 15s heartbeat is what detects
  it; without an active probe the UI sits on a stale "connected" forever.


## Settings window and status display

`PixelBudsBarApp` starts AppKit directly. `AppDelegate` owns one lazily created,
reusable settings window. There is no empty SwiftUI Settings scene: both the
application menu's Command-comma shortcut and the popover's settings action open
that same window. The File menu routes Command-W through the responder chain's
`performClose:` action. Popover requests defer to the main actor so the SwiftUI button
action can finish before AppKit switches surfaces. The settings connection ticket
is acquired before closing the popover.

The settings window uses an `NSTabViewController` with native toolbar tabs and
preference toolbar styling. General, Controls, Audio, and About each have an
icon and label, and the window title follows the selected pane. Each pane hosts
`SettingsView(tab:)` and shares the model, login-item manager, and stored
application preferences. All panes use the same fixed 600 by 520 content
size; their borderless settings cards scroll within that area.

The window has native title and close controls. Resizing and full screen are
disabled, and the window centers on every presentation. After attaching the tab
controller, AppKit reapplies the fixed content size with matching minimum and
maximum sizes. Each hosting controller disables automatic fitting-size updates
and declares the same preferred content size to prevent tab-switch geometry
changes.

`BudsDisplayState` separates display history from live settings. Battery readings
and the last known noise mode are persisted per Bluetooth address. Unknown
telemetry does not replace a remembered percentage with zero. The live snapshot
is cleared when a session becomes unavailable; cached charging flags, codecs,
settings values, and ring capability never authorize actions.

`DeviceSelection` owns the shared Bluetooth address for the popup, status item,
settings, and Raycast. A valid saved `pixelBudsBar.selectedDeviceAddress` wins at
launch, even when disconnected; otherwise a connected paired set is preferred.
With multiple pairs, the popup name opens a custom SwiftUI popover with left-bud
images, personal names, model names, and the same connection-pill component as
the header. Unselected rows report native Bluetooth connectivity; the selected
row reports the app's control-session state. Discovery uses cached SDP identity
or the existing name/class fallback and does not open channels for unselected pairs.

Switching immediately clears the live snapshot and loads only that address's
history. The selected address is passed explicitly to every connection attempt;
baseband notifications for other pairs cannot change the target. Teardown remains
serialized through `pendingClose`. Selection generations invalidate pending
Raycast commands even for A/B/A switches, while connection-identity checks prevent
old reads, streams, codec probes, GFPS observers, and setting writes from updating
a replacement session. A command already sent over Bluetooth cannot be recalled;
its completion cannot patch the newly selected pair or retry against that pair.

`PopupPresentation` combines that history with the current snapshot. The popup
always shows left, case, and right cards, using the official Android Fast Pair
component PNGs documented in `Reference/DEVICE_IMAGES.md`. Each card puts the
status below its image and its percentage inside its battery bar. Unavailable
components retain their last reading in a gray bar and desaturate their image;
a component with no historical reading shows a dash. The protocol has no case-lid
field, so the UI does not infer “Open” from an open-case photograph or from battery
telemetry. Bud placement and charging are current signals, not cached claims.

Bluetooth connectivity and the Maestro control session are separate signals.
The monitoring loop refreshes the published paired-device connection status on
every recovery attempt and while waiting for the system to reconnect. When
Bluetooth is connected but no live control snapshot is available, the popup
shows "Syncing…", retains historical readings as unavailable, and hides the
Connect action. The status tooltip also says syncing, and "hide disconnected"
does not hide an otherwise visible item for a connected Bluetooth device.
Settings and ring controls still require current control telemetry.

The connection pill puts right-aligned state and optional current codec text to
the left of its dot. The popup has no refresh, quit, or last-update controls. Its
appearance requests a safe unary settings refresh; the existing runtime stream
remains the sole live battery source. No second runtime subscription is opened.
Find and Settings remain available as appropriate; ring requires current GFPS
availability. The contextual menu retains Quit and manual Reconnect.

`StatusDisplay` uses distinct SVG silhouettes for original Pixel Buds Pro,
Pixel Buds Pro 2, Pixel Buds (2020), and A-Series.
The silhouettes follow the official Fast Pair component images, retaining their
tip angles and shell orientation. The left and right images are swapped so tips
point inward, while battery readings and labels retain their physical identity.
Each ear tip sits behind an intact housing silhouette. A mask clips only the
tip against an expanded housing outline, leaving transparent clearance on the
tip side of their overlap without cutting into the body. Accent-color seams, microphone
and vent cutouts are omitted. All families share the original
open-case symbol. Verified artwork identity
selects the physical family independently of Maestro feature support; unknown
hardware uses neutral earbud outlines. The empty status item uses the same case
symbol. Cached SDP Device ID records identify Google vendor `0x00E0`
with product `0x3004` (Pro) or `0x3005` (Pro 2), including while disconnected.
Missing or unrecognized product IDs keep the model explicitly unknown; personal
names and class of device do not establish generation. Cached readings remain in
the popup only. The menu bar omits unavailable components and their battery slots.
When none are available, a case silhouette without a battery slot remains as the
placeholder, including during connection. A known zero is a real reading, not an
absence sentinel.

New installations default to vertical battery bars. Stored battery choices remain
unchanged. Horizontal bars sit under their icons within the 22-point status item;
percentage, vertical bar, and hidden modes remain available. Low-battery tint is always enabled strictly below 15 percent. It colors only
the affected available component's battery bar or percentage when visible, or
its device icon when battery display is hidden. Other components and noise
status retain their normal tint. Stale readings never trigger red warnings. Composites
with red indicators explicitly tint all other glyphs for the menu-bar appearance;
otherwise native template rendering supplies dark/light and selection tinting.

The optional disconnected-icon setting hides the status item in idle/error
states. Connecting keeps a target visible through a transient reconnect. General
shows its relaunch-to-preferences explanation only while hiding is enabled.
Launching an already running app opens the reusable preferences window.

Background monitoring is unconditional, including for users with a legacy false
preference. A permanent connection ticket keeps the existing retry loop alive.
The former monitoring toggle and compatibility setter are removed.

`NoiseControlIcon` maps cancellation, off, transparency, and adaptive modes to
shared ear-and-ring SVGs. Disabling the menu-bar noise icon removes its layout
slot without affecting the popup controls. The popup's noise group has capsule
ends, no section title or divider, and preserves a discernible selected mode
while disabled because of disconnection or both buds being docked.

Preferences use `SettingsPage` and `SettingsSection`: rounded filled cards with
interior row separators, no outer strokes, and section headings above. General
and About never display a blanket case warning. The Gestures section groups the
touch toggle, per-ear hold actions, and noise cycle. Turning touch controls off
hides the latter two; the cycle also requires at least one ANC hold action. Its
shared mode-icon toggles prevent deselecting an enabled mode when only two
supported modes remain, including a binding-level guard. Other device settings
remain usable while connected in the case; firmware rejections use the existing
write-error banner rather than an unproven blanket prohibition.

Tests cover retained identity and unknown readings, model resources, each battery
layout, per-component red thresholds and unavailable-component omission,
transient reconnect visibility, gesture dependencies and cycle limits, official
photo loading, current-versus-retained popup state, and selected disabled noise
controls. Stateless popup fixtures exercise charging, disconnected, unknown, and
partially available states without opening Bluetooth channels.

`PixelBudsBarApp` uses SwiftUI `MenuBarExtra` with the `.window` style to host
the existing `BudsPopoverView`. SwiftUI owns the status button, popup placement,
resizing, dismissal and selected highlight. No application code paints a status
button background, so macOS supplies the native highlight and its appearance.
`AppDelegate` publishes the composite status image, accessibility description and
insertion state. The label's color scheme selects the drawing appearance for
images with red low-battery indicators; ordinary images remain templates.
The existing battery visibility timer drives scene insertion and artwork updates.
Insertion binding writeback ignores unchanged values to avoid a scene update
loop. Appearance changes are deduplicated, and defaults observation only reacts
to status-display preferences rather than SwiftUI's own menu-bar bookkeeping.
While connected, the menu bar keeps the last known noise mode visible and dims
only its icon when the live noise mode is unavailable or both buds are docked.
In-ear fields cannot drive dimming because the OOBE event stream is disabled.
Retained selection continues
to appear disabled in the popup.

The popup's More menu exposes Reconnect, Check for Updates and Quit in place of
the former right-click menu. Ring and Settings remain in the footer. The
SwiftUI dismiss action closes the popup before the settings window is shown.
Escape closes the device picker first when it is open, then dismisses the main
popup on the next press.
Connection tickets still follow popup appearance and disappearance, while
background monitoring holds its permanent ticket. Automatic popup opening on
launch and its preference were removed because `MenuBarExtra` has no public
presentation binding; `isInserted` controls icon presence, not popup visibility.

Preference menus use `SettingsPicker`: a leading row label and a trailing,
content-sized native borderless menu, rather than a stretched popup-button well.
Battery style, both hold actions and EQ presets share this presentation. Native
menu selection, keyboard handling and disabled state still come from `Picker`.
The popup noise selector shares one matched-geometry capsule between selected
buttons. Canonical model selection changes animate over 220 ms; Reduce Motion
disables this animation. There is no separate optimistic selection state.

Menu-bar battery autohide is opt-in and disabled while the battery style is
Hidden. `StatusBatteryVisibility` tracks selected-device identity and current
component availability using monotonic uptime. A connection, target switch or
newly available component reveals batteries for 30 seconds; redraws and battery
updates do not extend that window. An available component strictly below 15%
keeps batteries visible. Expiry schedules one cancellable main-actor task so the
battery hides even if no telemetry arrives at the deadline. Changing preferences
or disconnecting cancels or reschedules that task. The stored battery style is
never overwritten by the temporary visibility decision.

Noise status precedes the left/case/right component slots. Status composites
are 22 points tall with larger vector glyphs and 12-point percentage text.
Horizontal bars remain beneath their associated icons. SVGs are tinted directly
in isolated transparency layers in the destination drawing context, preserving
vector sharpness at the larger size without nested image focus changes.

### Progressive session startup

The first runtime read publishes battery and placement immediately and marks the
control session connected. ANC and optional settings do not gate that publication.
A finite hydration child reads missing fields sequentially alongside the primary
runtime and settings subscriptions. Hydration completion does not end the session;
only stream termination or heartbeat failure does. Initial hydration, popover
refresh, and undocking refresh share a per-connection coordinator. Requests arriving
during a pass coalesce into one pending followup pass, so undocking retries earlier
failed fields. Cancellation or a replacement connection discards pending work.
Each optional result
rechecks connection identity, cancellation, and whether its field is still missing,
so subscription updates and user actions take precedence over an in-flight read.

While connecting to a natively connected pair, popup components show Updating
with any address-scoped cached
levels dimmed. A natively connected selected pair shows Syncing in the header;
that OS connection does not enable controls or establish live component state.
Pairs without a native connection retain Disconnected component labels.


### Passive Bluetooth monitoring

Monitoring never intentionally establishes a disconnected Bluetooth baseband
link. Startup, popover/settings consumers, device selection, status refresh,
Raycast commands, and the menu's Reconnect action only recover Maestro on a
device already connected to this Mac. The live-session loop checks current
paired-device connection state before each attempt and waits in Disconnected
while the target is absent. A system baseband-connect notification still
accelerates recovery when the buds return.

The large capsule Connect button below the device name and status row, above
the device images, is the only proactive app entry point. It authorizes one initial Maestro open for the selected device, then
consumes that permission before awaiting the result. A failed explicit attempt
does not authorize subsequent retries. Selection changes and session cancellation
invalidate that attempt through the existing serialized teardown. The button is
hidden while connecting and while connected; the status pill shows progress.

Both Maestro and optional GFPS pass `requireConnected` to the RFCOMM adapter
(the explicit initial Maestro attempt alone opts out). The adapter checks before
SDP refresh and immediately before RFCOMM open, including after asynchronous SDP
polling. These operations can otherwise implicitly establish a baseband link.
IOBluetooth exposes no atomic open-only-if-connected RFCOMM API, so an OS-level
disconnect racing the final check remains a platform limitation. Cancellation
continuations, the five-second write timeout, unary heartbeat, and channel-close
serialization remain intact. Diagnostic CLIs retain their explicit active-open
behavior.

`PassiveConnectionTests` covers passive lifecycle entry points, explicit one-shot
permission, and monitoring of connected devices using an injected session attempt.
`PassiveConnectionNativeTests` optionally renders the production popup in native
AppKit windows when `C1_NATIVE_EVIDENCE` names an output directory. It does not
open Bluetooth channels or exercise physical multipoint handoff.
