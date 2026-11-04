# AGENTS.md

Read this before substantial work. See [ARCHITECTURE.md](ARCHITECTURE.md) and
[the extension API](Documentation/Extensions/API.md) for the current boundaries.

## House style

- Write code, identifiers, comments and documentation in English.
- Comments explain constraints and reasons rather than restating code.
- Avoid defensive boilerplate for impossible internal cases. Validate external
  package, IPC and device data at their boundaries.
- Do not add emoji to files.
- Commit coherent logical changes with imperative subjects under 70 characters.
  Do not rewrite commits already consumed by another worktree.

## Build and verification

```sh
swift build
swift test
./Scripts/build-app.sh
swift test --package-path Providers/Samsung
swift test --package-path Providers/Sony
./Scripts/build-manufacturer-extensions.sh
```

The host bundle is `build/PixelBudsBar.app`. Provider build scripts assemble
independent background helper apps. See their READMEs for options and native
dependencies. Rebuilding does not update an already running app.

UI changes require a clean build, passing tests, successful app packaging and
observed behavior in the running application. Native fixture windows can verify
layout without Bluetooth, but do not establish physical-device functionality.
Coordinate app lifecycle and Bluetooth access with other active agents before
running hardware checks. Never run simultaneous protocol probes against the
same device.

## Repository boundaries

```text
Sources/
  HeadphoneCore/       Neutral device, capability, value and artwork contracts
  ExtensionProtocol/   Versioned private IPC and session fencing
  ManufacturerSDK/     Provider executable API and broker client
  ExtensionRuntime/    Trust, installation, catalog and process lifecycle
  BluetoothIO/         Inventory, broker and native RFCOMM transport
  PixelBudsBar/        Shared native host UI and lifecycle coordination
  GoogleProvider/      Google profiles, sessions, conversion and artwork
  GoogleExtension/     Separately packaged Google executable
  Maestro/             Pure Swift Google protocol stack
  MaestroIOBluetooth/  Compatibility bridge for diagnostic CLIs
Providers/
  Samsung/             Independent package, protocol facts, fixtures and tests
  Sony/                Independent package, pinned native dependencies and tests
```

Keep manufacturer protocol types out of the host. Do not add vendor switches to
shared UI for a feature that can be described by capabilities. Do not infer model
or feature support from a Bluetooth display name or artwork choice.

## Adding a feature

1. Reuse an existing typed common feature when its semantics match. Otherwise
   define a namespaced provider feature and select a reusable editor.
2. Describe access, bounds, choices, dependencies, component scope and
   verification in the provider profile.
3. Translate values and device events inside the provider.
4. Publish canonical state with the current session context and increasing
   revision. Keep support separate from unread, temporarily unavailable and
   failed state.
5. Send commands through the shared provider boundary. Keep device confirmation
   separate from transport-write success.
6. Add protocol/behavior tests where the change needs them. Update the support
   matrix with honest model/firmware evidence.

Continuous controls should send one completed gesture value rather than a
command for every slider tick. Shared controls must accept provider ranges,
bands and supported choices instead of assuming Google's five-band EQ.

## Adding or updating a provider

- Follow the SDK/manifest contract and declare requested service UUIDs.
- Use host-brokered channels; do not create independent IOBluetooth channels.
- Identify devices from verified service/vendor/product information and refine
  identity after opening where the protocol permits. Names are weak hints.
- Keep model/firmware capabilities, identity and visual variants separate.
- Ship artwork, protocol notices and dependency licenses inside the package.
- Mark simulated or source-derived support untested until hardware validates it.
- Preserve cancellation, deadlines, stale-session rejection and process cleanup.
- Keep release trust separate from explicit root-restricted developer fixtures.
  Do not bypass trust to make a local installation succeed.
- Do not fabricate a publisher feed, release key, hardware result or signature.
- Respect upstream licenses. Samsung implementation uses protocol facts, without
  porting GPL GalaxyBudsClient code. Sony's libmdr/fmt dependencies retain MIT
  notices and pinned revisions.

## Lifecycle constraints

- Check Bluetooth authorization before any IOBluetooth inventory, notification
  registration or native broker open. Request permission asynchronously through
  the host access controller; do not let an unanswered consent prompt block the
  main thread. Keep extension management usable without Bluetooth permission.

- Selection choice tokens are distinct from session generations. A/B/A device
  switches must reject the first A session's late completions.
- Await serialized teardown before replacement channels open.
- Passive monitoring must not intentionally establish a disconnected baseband
  link. Explicit Connect grants one attempt, not unlimited active retries.
- A rejected setting belongs in the write-error surface rather than connection
  state. Retry advice applies only to appropriate idempotent settings.
- Browse extension metadata without opening device sessions.
- Before disabling, removing or replacing a selected provider, fence its session
  and await teardown. Only validated enabled packages enter the host registry.
- Failed packages stay visible and removable. Do not let one corrupt package
  hide healthy provider rows.
- Preserve history/preferences during uninstall and recover interrupted package
  transactions without silently changing the active version.

## Google and native transport constraints

These are based on real hardware failures:

- Open mandatory Maestro before best-effort GFPS. GFPS can drop alone; remove
  Find availability while retaining working Maestro.
- Never refresh runtime by opening another subscription. Firmware supports one
  `SubscribeRuntimeInfo` per channel. Liveness uses unary `GetSoftwareInfo`.
- Preserve the heartbeat, transient underrun tolerance and reconnect budget.
  Multipoint links may become silent without ending their streams.
- OOBE head events remain disabled because they can freeze other streams.
- Optional reads may fail or be unreadable on a firmware. Let canonical
  subscription updates fill state; do not equate missing reads with unsupported.
- Hydration rechecks session identity and whether newer state already arrived
  after each awaited read. Coalesce refreshes per session.
- Google status 9 is generally a temporary precondition such as seating buds.
  Provider retry advice handles it without exposing Google wire types to UI.
- `RpcConnection.unary` registers its waiter before sending. Replies may arrive
  before a brokered send returns.
- RFCOMM close is asynchronous. Wait for the native close callback, bounded by
  the existing two-second timeout, before a replacement open.
- Native open/write continuations need cancellation handlers and single-resume
  guards. Otherwise cancelled task groups can deadlock teardown.
- Keep serialized writes and the five-second timeout. `writeSync` can block for
  over a minute on a half-dead multipoint link.
- Baseband-connect notifications accelerate recovery only from idle/error.
  Do not interrupt connecting or healthy sessions.
- GFPS Find requires action acknowledgement or reported state. Missing ACKs
  retire the logical channel to avoid accepting late replies for new actions.
  Do not invent case ringing without authenticated Find Hub support.

## Native UI and resources

Use concise labels and feedback rather than visible implementation guidance.
Topology, feature descriptors and availability drive the shared presentation.
Use neutral fallbacks for missing artwork. Appearance never changes capabilities.

Keep flat host resources in the host bundle and provider resources in their own
helper bundle. Do not put manufacturer images back into shared UI resources.
The host's Raycast archive remains host-owned.

Status images need an explicit native size and template rendering where
appropriate. Low-battery colored composites must preserve native light/dark
contrast. `NSWindowDelegate` callbacks are nonisolated; hop to the main actor
before changing model state. `SMAppService` may require user approval with
ad-hoc signatures.

Constructing test delegates must not initialize Sparkle. The updater is lazy and
starts explicitly during actual application launch.

## Assistant scope

Host assistant remapping is pseudocode and unavailable placeholder UI only.
Do not add live GSound sessions, audio decoding, a virtual microphone, assistant
launching or gesture routing to this rewrite. The experimental
`feat/assistant-gesture` branch is separate and must remain preserved. Device-side
native assistant assignments can remain functional provider settings.
