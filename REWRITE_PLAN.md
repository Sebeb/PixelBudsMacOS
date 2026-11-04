# Manufacturer extension rewrite plan

Status: Proposed architecture and implementation sequence. No rewrite has started.

## 1. Outcome and scope

Turn the Pixel-only menu-bar app into a native macOS headphone companion. Keep the existing Pixel experience, expose equivalent functionality on other supported devices, and accommodate additional device-specific features. Manufacturer support must install and update independently of the main app.

The main app owns the macOS experience. Manufacturer extensions own identification rules, device protocols, model and firmware differences, and feature semantics. Shared code must not import manufacturer wire types or branch on manufacturer names.

Initial scope includes Google, Samsung, and Sony extension architecture, migration of current Google support, implementation of assistant key/gesture remapping being developed in `feat/assistant-gesture`, and implementation of specific Samsung and Sony models after protocol and hardware validation. Extend assistant remapping to other providers' devices wherever a reliable, device-attributable trigger can be implemented. Architecture support does not imply that every model or feature is implemented. Support is tracked per model, firmware, and feature.

Include a developer page listing all supported device models in a table with their names, menu-bar icons, popup pictures, and supported features. The page reads the same extension-owned model profiles and resources as production presentation, so new devices appear through extension/catalog updates without a host release.

Preserve macOS 14 as the initial minimum. Preserve one selected control device, the existing device picker, passive background monitoring, and explicit Connect behavior. Supporting multiple paired manufacturers does not require simultaneous control sessions for every paired device.

Use the existing direct-download distribution model. App Store distribution, firmware flashing, cloud accounts, and a public extension marketplace are outside this rewrite's initial scope. Product naming remains a separate decision; internal module names can become neutral without prematurely changing the shipped bundle identity.

## 2. Existing boundaries to replace

| Current location | Coupling | Replacement |
| --- | --- | --- |
| `Sources/MaestroIOBluetooth/MaestroChannelOpener.swift` | Paired-device inventory filters Google identity and Pixel names | Neutral inventory plus extension matching rules |
| `Sources/PixelBudsBar/BudsConnection.swift` | Connection means Maestro plus optional GFPS; model means Pixel generation | Host session handle plus Google extension session |
| `Sources/PixelBudsBar/BudsViewModel.swift` | Application state, protocol messages, hydration, recovery, settings writes, and command routing share one owner | Shared coordinator and state store consuming extension events |
| `Sources/PixelBudsBar/NoiseControlQueue.swift` | Useful command revision tracking includes Maestro errors and docked-bud policy | Shared command scheduling with extension readiness and retry policy |
| `Sources/PixelBudsBar/PopupPresentation.swift` | Fixed left/case/right components and Pixel noise modes | Capability-driven presentation models |
| `Sources/PixelBudsBar/SettingsView.swift` | Protobuf bindings, fixed EQ bands, fixed gesture actions | Shared typed editors driven by device descriptors |
| `Sources/PixelBudsBar/DeviceArtwork.swift` | Artwork identity participates in functional model selection | Independent hardware identity, model profile, and artwork selection |
| `Sources/PixelBudsBar/BudsDisplayState.swift` | Persisted history contains Pixel model and ANC representations | Versioned device-scoped neutral history with legacy migration |
| `Sources/PixelBudsBar/RaycastExtensionSync.swift` and command handling | Feature policy is repeated outside the UI | Common command catalog and dispatcher |
| `feat/assistant-gesture`: diagnostic tools, GSound stack, and investigation notes | Assistant-event detection is in development and currently Google-specific | Provider-owned input detection plus shared Mac action routing and remapping UI |
| `Scripts/build-app.sh` and `.github/workflows/release.yml` | One app build contains all manufacturer behavior | Separate host, SDK, and manufacturer build and release pipelines |

Retain the existing pure-Swift Maestro protocol stack inside Google support. Extract the reusable RFCOMM implementation while preserving its continuation cancellation, serial writes, write timeout, and asynchronous close behavior.

## 3. Extension execution model

### Separately installed executable bundles

Each manufacturer extension is a signed, notarized, background-only macOS `.app` bundle containing a helper executable, a declarative manifest, localized resources, and model artwork. The host launches its executable as an owned child process with private standard-input/output pipes. Standard error carries bounded diagnostics, never protocol frames.

Use Foundation `Process` and a versioned, length-prefixed JSON message protocol. The protocol, rather than Swift ABI or linked host classes, is the compatibility boundary. Each executable includes its own protocol libraries and runtime dependencies. Swift is the reference SDK language; the wire specification remains language-independent.

Do not load extension dylibs, SwiftUI views, or frameworks into the host process. This keeps extension crashes separate from the app and avoids requiring the host to disable library validation for third-party code. Apple's hardened runtime restricts in-process library loading by signing identity; this motivates the process boundary rather than proving a sandbox guarantee. See [Apple library validation documentation](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.disable-library-validation).

This is an application extension system, not a macOS System Extension or kernel driver. It does not require an extension-specific login item or privileged daemon. Implement pipe-EOF handling and owner-liveness shutdown so extensions stop after unexpected host exit; ordinary child-process creation alone does not guarantee this cleanup.

### Trust boundary

The first release accepts approved publishers through a signed catalog. Maintain distinct extension IDs, package-signing identities, and update-signing keys so independently maintained extensions can be added without rebuilding the host. Use manufacturer names to describe device compatibility, without implying manufacturer endorsement.

Treat extension executables as trusted installed code. Process separation contains ordinary crashes; it does not, by itself, prevent a native executable from accessing user files or the network. Host API restrictions limit brokered operations but are not an OS sandbox. Arbitrary untrusted extensions require a separate sandbox design and verification before being supported.

Keep the host hardened runtime enabled. Verify release signatures, publisher identity, notarization policy, and compatibility before launch. Do not strip quarantine or bypass Gatekeeper to make installation work. An explicit local development mode may run developer builds from a chosen directory; it is separate from production installation and updates.

### Storage and lifecycle

Use a managed extension store outside the signed main app bundle:

```text
Application Support/<stable application namespace>/
  Extensions/<extension-id>/<version>/ManufacturerSupport.app
  ExtensionRegistry/
  DeviceHistory/
  ExtensionData/<extension-id>/
```

Installed version directories are immutable. The host owns activation records and an installation journal; mutable extension data is outside signed bundles. Never modify the installed main app to update manufacturer support.

Run one supervised process per active extension version, with protocol support for multiple session IDs. Initially only the selected device gets a control session. Session startup, shutdown, and transport release are bounded. A crashed or hung extension loses its channels, pending commands, and live state; the host remains responsive and applies bounded restart backoff. Repeated startup failures stop automatic restart and expose Retry or rollback.

## 4. Code and repository structure

Use these logical modules, with names finalized during implementation:

| Module | Responsibility | Allowed dependencies |
| --- | --- | --- |
| `HeadphoneCore` | Identity, components, capabilities, normalized state, commands, errors | Foundation |
| `ExtensionProtocol` | Wire envelopes, schema, version negotiation, generated/reference DTOs | Foundation; maps to core through host adapters |
| `ExtensionRuntime` | Installation registry, process supervision, IPC, catalog, updates, resource access | Core, protocol, platform signing APIs |
| `BluetoothIO` | Paired inventory, native connection notifications, scoped RFCOMM transport | Foundation, IOBluetooth |
| `HeadphoneApplication` | Selection, session coordination, command dispatch, persistence, notifications | Core, runtime, BluetoothIO |
| `HeadphoneUI` | Shared SwiftUI/AppKit presentation and feature editors | Core and application presentation interfaces |
| `ManufacturerSDK` | Helper process entry point, protocol client, transport client, feature descriptors, test harness | ExtensionProtocol; no host application target |
| Google extension | Maestro/GFPS, Google profiles, mappings, diagnostics | SDK and Google protocol modules |
| Samsung extension | Samsung protocols and model profiles | SDK and Samsung protocol modules |
| Sony extension | Sony protocols and model profiles | SDK and Sony protocol modules |

Keep the host as the native menu-bar executable. UI integrations such as Sparkle, login items, global shortcuts, and Raycast stay in the host. Drivers do not create windows, register hotkeys, manage login items, or update themselves.

Extract the SDK into an independently tagged package and publish the wire schema and conformance fixtures. Each manufacturer extension gets its own buildable package, release version, changelog, signing configuration, and release pipeline. Separate repositories are the recommended final arrangement; temporary workspace co-location is acceptable only if CI proves the host has no source dependency on an extension.

The host can ship a compatible Google extension seed for offline migration. Treat it as a separately built release artifact, not a linked module. On first launch copy it to the managed store after verification. Never replace a newer installed version or restore an extension the user deliberately disabled or removed. The signed seed list is distribution configuration, not Google-specific application logic.

## 5. Manifest, matching, and compatibility

The signed bundle manifest declares:

- Stable extension ID, publisher, display name, version, and supported manufacturers.
- Supported wire protocol versions, manifest schema, minimum host version, OS version, and architectures.
- Required host services and optional protocol vocabulary or renderer versions.
- Declarative device matching rules, model profile IDs, and supported transports/services.
- Resource index, localization information, release notes, and capability documentation.

Publish a versioned, declarative device catalog alongside each extension release: stable model/profile IDs, manufacturer and model names, relevant firmware ranges, component topology, menu-bar and popup resource references, and per-feature implementation/verification status. Generate it from the extension's model profiles and validate it against those profiles in extension CI. The authenticated catalog can deliver metadata and verified artwork resources separately from executable installation, allowing the developer page to cover supported models whose extension is not installed. No helper process or Bluetooth connection is needed to enumerate these profiles.

The trusted catalog binds each extension ID to its publisher, accepted signing identities, update keys, releases, checksums, compatibility metadata, and package URLs. Installed manifests do not get to redirect updates to arbitrary feeds. Key rotation must be authenticated by the existing trust chain.

The host inventories paired devices without opening control channels. Match using verified service/manufacturer/product information where available. User-assigned names are display values or weak hints, not proof of identity or capability. Identify unknown models honestly.

Matching produces candidate extension and model profiles with evidence. Resolve ambiguity deterministically and allow a device-scoped user choice when needed. Installing an extension re-evaluates inventory; it does not proactively connect every matching device.

During process handshake, negotiate a mutually supported protocol version and required services. Reject incompatible packages before activation with an actionable status such as Requires app update. An optional unknown field or feature may be ignored; an unknown required behavior must not silently degrade.

Publish explicit backward-compatibility tests. Supporting a new model or mapping an existing feature should require only an extension release. Introducing a genuinely new host primitive or renderer can require an app update, declared through compatibility metadata. Independent extension updates cannot promise unlimited new host behavior.

## 6. Host and extension protocol

Define and freeze an initial wire contract before moving production code:

| Message family | Purpose |
| --- | --- |
| Handshake | Identity, supported versions, required services, startup health |
| Session | Open selected device, initial descriptors, readiness, close, terminal failure |
| Transport | Request scoped service channel, send bytes, receive bytes, channel failure, close |
| State | Initial full snapshot, incremental feature/component updates, availability changes |
| Input | Attributable assistant/button/gesture events, available activation/release/cancel phases, sequence and source identity |
| Command | Typed operation, target, request ID, deadline, cancellation, result, confirmation |
| Refresh | Request a safe feature refresh without prescribing subscriptions or polling |
| Diagnostics | Bounded structured logs and extension/session health |

Every applicable message includes extension instance, device/session identity, and request or event revision. Reject events from replaced sessions, including A/B/A device switches. State events carry monotonically ordered revisions; async hydration must not overwrite newer subscription events or user-command results. On restart obtain a fresh full state instead of continuing an old event sequence.

Transport bytes use explicit binary encoding within JSON. Bound frame sizes, outstanding requests, inbound buffering, and write queues. Specify behavior for malformed frames, process EOF, unknown requests, duplicate replies, slow consumers, and timeout. Treat the wire boundary as external input even though internal Swift code trusts its callers.

Commands distinguish accepted, confirmed, rejected, timed out, and cancelled outcomes. Define per-operation confirmation semantics; a successful byte write alone is never proof of device acceptance. Cancellation cannot recall a command already sent over Bluetooth. Such a completion must not update a replacement session or be retried against a different device.

The host owns command ordering and caller results across popup, settings, shortcuts, and Raycast. Coalesce appropriate latest-value settings while retaining individual completion semantics, including an explicit superseded result. Extensions own protocol transactions, readiness checks, safe retry decisions, and confirmation methods. Preserve one final RPC per slider gesture unless a particular feature explicitly needs bounded live updates.

Do not automatically replay non-idempotent actions such as starting a ring or invoking an assistant after a process crash or connection change. A reconnect starts a new command context. Define input events separately from outbound commands: an extension emits an attributable assistant request or gesture event; the host applies the user's mapping and executes the Mac action. An extension cannot request arbitrary app launches or shell execution through its event payload.

## 7. Bluetooth transport ownership

The host retains IOBluetooth objects, permission ownership, channel handles, and native baseband observations. Extensions receive a neutral device descriptor and broker-issued channel IDs, never platform object references.

An extension can request only services declared by its approved manifest, on the selected device and current session. Opening an optional service does not authorize an active baseband connection. The coordinator grants a one-shot explicit Connect permission; passive startup, refresh, commands, and recovery continue to require an already connected device.

The RFCOMM broker preserves cancellation-aware continuations, serialized writes, the existing bounded write timeout, and close completion before reopening. A transport-channel loss is distinct from device-session failure. For example, losing Find support may disable ringing without ending noise-control and battery support.

The extension owns framing, checksums, handshakes, subscriptions, hydration order, firmware quirks, and protocol health probes. The host owns lifecycle cancellation, device/session fencing, reconnect scheduling, and user-visible connection status.

Do not force every manufacturer to use Google's two streams or its health RPC. The Google extension retains the single-runtime-subscription rule, unary `GetSoftwareInfo` heartbeat, best-effort GFPS channel, safe settings hydration, and alternate-bud-channel handling.

Initial broker implementation is RFCOMM. Define transport kinds in the contract without claiming BLE support. If a selected model needs GATT, implement and verify a separate CoreBluetooth broker service with explicit identity association and permissions before marking that model supported.

Retain the known IOBluetooth limitation: the connected check and RFCOMM open are not an atomic platform operation. The rewrite must not weaken the current checks or claim to eliminate that race.

## 8. Per-device feature model

Separate three concepts rather than using an optional value for everything:

1. Capability: support, read/write access, choices, ranges, constraints, and dependencies.
2. State: confirmed value or unknown, source, revision, and freshness.
3. Availability: loading, ready, temporarily blocked with reason, or failed.

An unsupported control is absent. A supported unread control can load or remain unknown. A temporarily unavailable control retains its known value while explaining a real restriction when necessary. A read failure does not establish unsupported status, especially for Pixel settings that can be written before a readable value arrives.

Capabilities are resolved per model, firmware, protocol discovery, and current session. A secondary channel disappearing changes availability, not the device's permanent model profile. Separate verified hardware identity from artwork, personal name, and feature negotiation.

Use explicit common feature contracts plus namespaced extension features. Shared code recognizes common semantic IDs, while extension-owned IDs remain stable and collision-free. Each extension maintains a model/firmware/feature matrix distinguishing verified, experimental, unsupported, and untested behavior. Untested capability must not be presented as verified support.

| Feature family | Neutral contract | Device-specific detail |
| --- | --- | --- |
| Components and battery | Component collection with stable IDs, roles, optional percentage, charging, placement, wearing state, freshness | Single headset, separate buds/case, missing case telemetry, protocol sentinels |
| Noise control | Supported mode descriptors with semantic categories, selected mode, optional levels | Native mode IDs, ambient intensity, adaptive variants, allowed transitions |
| Conversation detection | Typed behavior and enable state when semantics match | Pause/attenuation behavior, sensitivity and return delay where supported |
| Wearing detection | Auto-pause setting separate from live wearing telemetry | Available sensors and unknown state |
| Multipoint | Device setting for concurrent connectivity when available | Restrictions, companion device management, distinct auto-switch behavior |
| Input controls | Supported gesture/button inputs, assignments, action choices, dependencies | Touch, hold, swipe, pinch, physical buttons, per-side or shared assignments |
| Assistant key remapping | Device-attributable input descriptors/events, supported phases, per-device mapping to a host-owned Mac action | GSound, vendor-specific button/gesture events, or attributable HID; trigger-only versus press/release; native assistant-assignment prerequisites |
| Noise cycle | Ordered/subset mode configuration with declared constraints | Minimum selections and interaction with assigned gestures |
| Equalizer | Editable band descriptors and/or native preset choices; ranges, steps, units | Band counts/frequencies, preset-only models, additional bass controls |
| Balance | Normalized left/right value with declared precision | Pixel's parity-based encoding or another manufacturer's format |
| Mono audio | Device-side mono setting where available | No silent substitution with the Mac's global accessibility setting |
| Loudness and hearing | Typed common behavior where equivalent, additional settings otherwise | Volume EQ, exposure alerts, sensitivity, or unique enhancements |
| Find | Supported component targets, start/stop, confirmed active state | GFPS or proprietary protocol, ACKs, reported timeout, absent case ringing |
| Device information | Optional component-scoped firmware, serial, model, manufacturer | Available identifiers and per-component versions |
| Host audio information | Associated CoreAudio device/profile and verified codec when obtainable | Unknown codec stays unknown; sample rate alone is not cross-vendor codec proof |

Keep cached history separate from live settings and capabilities. A missing component reading does not imply the physical component is absent. A known battery zero remains a valid reading. Unknown wearing or charging state must not become false merely because another manufacturer omits a field.

### Assistant key and gesture remapping

Treat assistant remapping as a first-class implementation outcome in the rewrite, not merely an interface reserved for future work. Carry forward `feat/assistant-gesture` through its verified behavior, tests, protocol findings, and remaining investigation. Review and port its relevant changes at integration time rather than blindly replacing shared files with the branch's older application versions.

At planning time, branch revision `f7b33bc` records one successful initialized GSound session receiving an assistant request/completion sequence and audio on an original Pixel Buds Pro pair. It also records unresolved repeated Maestro recovery failures, unproven ongoing runtime/settings delivery, and a failed assistant hold while the normal microphone was active. It has not delivered a production remapping UI or a working Mac assistant integration. Re-read `Reference/ASSISTANT_GESTURE.md` and `Reference/GSOUND_PROTOCOL.md` from that branch or its successor before implementation; later verified findings supersede this snapshot.

Split implementation responsibilities explicitly:

- The manufacturer extension identifies remappable physical inputs, initializes its input channel if needed, decodes and attributes events, and declares any device-side assignment prerequisites. Google owns GSound and its interaction with Maestro/GFPS; other extensions implement their own available mechanism. A firmware option named Digital assistant alone does not establish Mac remapping support.
- The shared host owns per-device/per-input mappings, the Mac action/assistant target registry, permissions, execution, and user feedback. Resolve installed targets by stable app identity and offer only implemented invocation methods. Opening an assistant app, starting its listening mode, and forwarding headset audio are separate capabilities with separate evidence.
- The input contract includes source device, session/instance, input ID, event ID/sequence, and available phases such as activation, release, or cancel. A provider that exposes only activation must not advertise press-to-talk semantics. Preparation, cancellation, hotword, and noise-control events must not be mistaken for an activation request.
- Deduplicate events within their live session, invoke at most once per activation, and discard pending triggers on device switch, disconnect, extension crash/update, or mapping disable. Never replay an old gesture after reconnect. Accept a supported provider-neutral trigger without requiring Google's exact event sequence.
- Only explicit user mappings can authorize host actions. Preserve the native device behavior when remapping is off; expose any required device-assignment change rather than silently taking over another gesture. Restore an app-owned assignment only if it still matches the app's last written value, so an external change is preserved.

First implement activation routing to supported Mac targets. Do not assume an assistant has a public listening URL, synthesize an undocumented command, or equate foregrounding its window with voice activation. If a selected target needs a user-configured supported shortcut, describe and verify that invocation method and request only its actual required permission. Missing or removed targets produce a local actionable error; they do not fall back to a different assistant.

Normal macOS microphone capture and proprietary assistant audio may contend; the branch's current evidence has not established coexistence. Any input initialization that requires opening/configuring a voice channel needs explicit hardware validation of calls, normal input, audio playback, multipoint, runtime/settings subscriptions, and teardown/recovery before default enablement. Keep audio forwarding/decoding out of ordinary key remapping unless a separately specified assistant integration actually requires it. Do not record audio as part of remapping diagnostics.

For Sony and Samsung launch models, investigate and test remapping as part of their feature matrix. When it works, reuse the same host router and UI. If the hardware exposes no reliable attributable event, report remapping as unsupported or experimental for that model with the specific evidence gap; do not intercept all system media keys as a substitute. Lack of reliable release events can limit interaction style without invalidating a verified single-activation mapping.

## 9. Native UI changes

### Menu bar and popup

Preserve native MenuBarExtra behavior, component-specific low-battery treatment, display modes, and autohide policy. Render the selected device's actual component collection and artwork rather than fixed left/case/right slots. A headset can have one device icon and battery; earbuds retain familiar component ordering. Omit unavailable battery slots without treating stale history as live telemetry.

The device picker spans all supported manufacturers and shows personal name, model, artwork, and status using shared row components. Keep the user's selection stable when another device connects. Unsupported paired audio devices can appear in an explicit Add device flow with Install support or an honest unsupported status; avoid cluttering the everyday picker with every Bluetooth peripheral.

Generate noise controls from declared modes. Use common labels and icons for equivalent behavior, with additional native controls for levels or distinct modes where necessary. Hide noise control on devices without it. Find appears only for supported, currently available targets.

Separate native Bluetooth connectivity, extension availability, and control-session readiness. Use concise statuses such as Disconnected, Syncing, Extension required, or Update required when they explain an actionable state. A device connected at the OS level must not falsely imply that settings are ready.

Retain the explicit Connect action as the only proactive baseband connection entry point. Recovery and extension installation must not take that permission implicitly.

### Preferences

Keep General for application preferences. Put device-specific Controls, Audio, and Device information under a persistent selected-device context. Switching the selected device updates all panes and integrations consistently. Do not present empty unsupported sections.

Build shared native feature editors for toggles, enumerated choices, sliders, EQ bands/presets, gesture assignments, component actions, and read-only values. Preserve keyboard navigation, accessibility labels/values, Reduce Motion, focus order, and existing slider gesture behavior.

Manufacturer extensions provide descriptors, labels, resources, constraints, and state. The host renders them using its component library. Start with declarative groups and dependencies; do not allow arbitrary JavaScript, WebViews, or executable view code. A genuinely new interaction requires an SDK/renderer addition and, where necessary, a compatible host release.

Add assistant remapping within the selected device's Controls pane. Show only the physical inputs the device can reliably expose, alongside their device-side assignment and the chosen Mac action/assistant. Persist mappings per device and input, not globally per manufacturer. Use concise labels such as Assistant action and the installed target's name. Expose an enable/disable control and distinguish app launch from an actually supported listening action. Show unsupported, experimental, permission-required, and temporarily unavailable states honestly; switching devices must never carry a mapping onto the new device. Do not add a voice or recording indicator unless a verified integration actually starts that operation.

Common controls occupy consistent locations across manufacturers. Additional features fit their natural Audio, Controls, or Device section; use a separate clearly named section only when the interaction warrants it. Keep real manufacturer feature names where useful without copying marketing prose into every row.

Add an Extensions pane with Available and Installed views. Each manufacturer entry shows publisher, version, compatible models, and concise state. Provide Install, Update, Enable/Disable, Remove, release notes, update preference, and recovery/rollback actions where relevant. Show download/install progress and distinguish installed from active. Removal closes only affected sessions and preserves user data unless deletion is explicitly chosen.

Implement installation and uninstallation as complete user flows, including installing a local verified extension package as well as an available catalog release. Use the concise Uninstall action for removal, explain which device support is affected before committing it, then close affected sessions and remove the installed package through the extension manager. Preserve mappings, history, and preferences by default, with an explicit separate data-deletion choice if offered. Cancellation and failures must leave the previous installation usable. Refresh installed state, device support, and the developer catalog after install/uninstall without relaunching the app.

Do not add generic instructional banners. Surface concise contextual explanations only for required decisions, real temporary restrictions, or recoverable errors.

### Developer device catalog

Add a Developer page with a Device catalog table. Provide access from preferences; the catalog may open in a separate resizable native window so the existing fixed-size settings panes remain usable. This is a developer/reference view of all supported models, not only paired or currently connected devices.

Each model row shows:

| Column | Content |
| --- | --- |
| Device | Manufacturer, model name, and stable model/profile identity; firmware variant where behavior differs |
| Menu bar | The actual component silhouettes/icons used by the status renderer, including a headset or left/case/right set as appropriate |
| Popup | The actual per-component pictures used in the popup, with correct physical component labels and presentation orientation |
| Supported features | Named feature badges/cells covering implemented capabilities, including noise modes, EQ, gestures, assistant remapping, Find targets, and device-specific features |
| Support source | Extension name/version, installed or available state, profile firmware range, and verification status |

Use a searchable, sortable table with manufacturer and feature filters. Keep icon/picture previews visible in each row. Allow horizontal scrolling or configurable feature columns as the matrix grows, and use a selected-row detail view for full feature constraints, firmware variants, supported values, and artwork at larger scale. Do not reduce the feature column to a count: the supported features must be identifiable directly in the table.

Distinguish Verified, Experimental, Unsupported, and Untested/Unknown feature support with accessible text or symbols and explanations. Separate device hardware capability, extension implementation, and verification evidence: a feature advertised by a manufacturer is not automatically implemented in this app. The catalog's support states are not a connected device's transient Ready or Loading states. Assistant remapping includes its available event phases and supported host action types rather than a misleading blanket voice-support checkmark.

Use the shared production resource resolver and native preview components, with an explicit preview fixture when battery, charging, selection, or appearance values are needed. Preview values must not look like live telemetry. Include light/dark appearance checks and actual menu-bar-size rendering; missing artwork shows a neutral placeholder and a resource issue, without hiding the model. A missing case is different from missing case artwork.

Source installed-version entries from verified installed profiles and available-version entries from authenticated catalog metadata. Label version/firmware differences instead of silently presenting a newer catalog profile as the behavior of an older installed extension. Work offline from the latest verified cache and identify stale metadata when relevant. Do not maintain a second hand-written device/feature list inside the host.

Opening, filtering, or previewing the page must not install or launch an extension, open Bluetooth channels, change real device selection/settings, invoke an assistant, or ring a device. Refreshing catalog metadata is a network-only action. Screen readers must receive model names, component roles, feature names, and support states; color alone cannot communicate support.

### Shortcuts and Raycast

Route every action through the same capability-aware dispatcher as the UI. Generate available command choices from the selected device's known support. Runtime execution checks current availability and returns a caller-specific result. Persisted shortcuts for unavailable features fail clearly rather than targeting another device.

Preserve current command compatibility during migration. Replacing or updating an extension must not re-register unrelated shortcuts, install a new Raycast extension unnecessarily, or change the selected device. Keep external command target tokens across async waits and reject stale A/B/A selections.

## 10. Independent installation and updates

Keep Sparkle responsible for the host app. Add a host-owned extension manager with independent release feeds/catalog entries and no extension self-updater.

Installation and update sequence:

1. Read authenticated catalog metadata and choose a release compatible with host, protocol, OS, architecture, and required renderers.
2. Download into staging with bounded size and verify the signed release metadata and artifact digest before extraction.
3. Extract safely; reject traversal, unexpected executable paths, and invalid package structure. Verify bundle identity, publisher signature, notarization policy, and the signed manifest/resources.
4. Register the immutable version directory. Run only a transport-free handshake/self-test before activation; installation must not open Bluetooth channels.
5. Keep an active session on its current version until a safe transition. Offer Apply now when a user wants immediate activation, then cancel commands and serialize teardown before replacement.
6. Journal the transition and atomically change the activation record. A failed startup restores the previous compatible version and reports the failed release without a crash/restart loop.
7. Retain the last known good version until replacement has passed startup and relevant session health checks. Offline or unavailable hardware does not prove device functionality.

Auto-update policy is host-owned and can be controlled globally and per extension. Install new manufacturers only by explicit user action, apart from the documented existing-user Google migration. Installed support works offline; update network failures do not block normal device use.

Coordinate host updates with extension compatibility. Retain a previous compatible extension when useful; never silently launch an incompatible one. Explicitly requested recovery rollback may select a prior trusted compatible version. Prevent unauthenticated feed replay from silently downgrading users. Persist user disable/remove choices through app and catalog updates.

Store extension settings with a schema version. Migrations must be transactional and preserve rollback readability, or use version-scoped data until a safe commit point. Uninstall and failed updates must not erase device history, selected device, application preferences, or unrelated manufacturer data.

Signing/notarization uses Developer ID, hardened runtime, timestamps, notarization submission, and stapled app tickets under the current Apple distribution workflow. Test the exact downloaded artifact on a clean machine; a local ad-hoc build is insufficient distribution evidence. See [Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) and [packaging guidance](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution).

## 11. Migration and preservation

Implement the rewrite incrementally behind production boundaries. Keep working Pixel support available until its replacement passes the same behavior checks. Do not maintain parallel production paths indefinitely; remove the old one once the extension path is verified.

Before extraction, record the baseline revision and reconcile concurrent feature work. Inventory every shipped setting, gesture, integration, and recovery behavior, including features that land during planning. The preservation list is based on the actual release baseline, not only the current README.

Preserve and test:

- Original Pro and Pro 2 behavior, partial telemetry, model/artwork identification, battery alerts, and menu-bar preferences.
- Noise selection, supported cycles, conversation detection, in-ear detection, multipoint, touch controls, gesture assignments, mono, volume EQ, EQ/presets, balance, hearing notifications, sensitivity settings, and device information where currently implemented.
- Assistant key/gesture remapping from `feat/assistant-gesture`: finish its production integration, preserve verified input attribution, migrate any settings introduced before cutover, and retain its diagnostic and regression evidence. Distinguish existing firmware gesture assignments from the new host action mapping.
- Find confirmations, remote ringing events, missing ACK behavior, optional-channel failure, and current target restrictions.
- Progressive initial state, optional unreadable settings, stream precedence over slow hydration, and safe undocking refresh.
- Passive monitoring, one-shot explicit Connect, pinned selection, cached-history isolation, stale completion rejection, and serialized teardown.
- Login items, updater behavior, shortcuts, Raycast, reusable settings window, native popup dismissal, accessibility, and display preferences.

Migrate saved Pixel selection, artwork, battery history, noise history, and preferences idempotently. Translate persisted Maestro values once into neutral values; retain enough migration evidence or original data to recover from partial migration. New core persistence must not decode Google protobuf enums.

Do not change the bundle identifier, login-item identity, update trust key, or external command identity merely to remove Pixel naming. A public rename needs its own deliberate upgrade path.

Update architecture documentation, contributor instructions, CLI diagnostics, packaging scripts, and screenshots to describe the new boundaries as they become real. Keep existing diagnostics usable with explicit active-connect behavior while adding extension-aware diagnostics that respect passive host policy by default.

## 12. Implementation sequence and dependency graph

Each work package below is a reviewable outcome with verification requirements. These are local planning IDs, not external task records. No Project Board connector is exposed in this session; task records and persisted board dependencies have not been created.

| ID | Deliverable | Prerequisites | Acceptance evidence |
| --- | --- | --- | --- |
| P0 | Baseline feature inventory and behavior preservation matrix | None | Baseline revision, shipped/in-flight feature reconciliation, existing test/build results, identified hardware checks |
| P1 | Extension wire specification, SDK contract, neutral domain types, compatibility rules | P0 | Schema fixtures, non-Pixel examples, unknown/unsupported cases, ownership and version review |
| P2 | Distribution and process prototype | P1 | Independently built signed helper installs outside app; handshake/restart works with library validation enabled; clean-machine Gatekeeper and permission evidence |
| P3 | Neutral Bluetooth inventory and scoped transport broker | P1 | Mock transport lifecycle tests, passive/explicit-connect preservation, cancellation/write-timeout/close checks |
| P4 | Extension supervisor, IPC, session and command coordination | P1, P2, P3 | Real child-process fixtures for crashes, hangs, cancellation, event fencing, ordering, and optional-channel failure |
| P5 | Signed catalog, installer, updates, activation, rollback, and state migration framework | P2, P4 | Interrupted installs, incompatible/tampered packages, offline behavior, failed startup, rollback, disable/remove persistence |
| P6 | Google extension and model profiles; migrated host state and commands | P0, P4 | Existing Pixel behaviors run through independent helper; no Google protocol imports in shared app; device evidence for both Pro generations |
| P6A | Finish and integrate Google assistant gesture support from `feat/assistant-gesture` | P6, P9A; current branch findings | Repeatable attributable activation, release/cancel handling where available, normal stream/audio coexistence and recovery evidence; production routing enabled only for verified model/firmware combinations |
| P7 | Shared component-driven popup, status renderer, device settings, and feature editors | P1 | Fixture-based native UI evidence for earbuds, headset, restricted feature sets, variable EQ, accessibility, and disconnected history |
| P8 | Extension-management UI and onboarding | P5, P7 | Install/update/disable/remove/recovery flows in running app; errors and compatibility states actionable |
| P8A | Developer device catalog and shared model/artwork/feature metadata | P1, P5, P7 | All supported models appear without pairing; table shows names, production menu-bar icons, popup pictures and named feature support; filters, firmware/version differences, missing assets, offline cache, accessibility and no-hardware side effects verified |
| P9 | Automation integration and production cutover | P6, P7 | Popup, settings, shortcuts, and Raycast share command results; preference/history migration passes; old production path removed |
| P9A | Shared assistant action router, target adapters, remapping preferences, and input contract tests | P4, P7 | Fake-provider activation/release/cancel and duplicate tests; per-device persistence; supported target invocation, permissions, missing-target handling, native Controls UI and accessibility evidence |
| P10 | First validated Sony model extension | P4, P7, P9A | Model/protocol investigation, captures, decoder tests, SDK conformance, native app and physical-device feature matrix; implement assistant remapping where a reliable attributable trigger is available and document limits |
| P11 | First validated Samsung model extension | P4, P7, P9A | Same evidence as P10, including actual macOS transport, assistant remapping feasibility and model-specific feature limits |
| P12 | Independent release pipelines, clean-machine upgrade validation, documentation, release readiness | P5, P6, P6A, P8, P8A, P9, P9A, P10, P11 | Host stays byte-identical across extension-only release; downloaded packages and rollback verified; developer catalog and support matrix match released profiles; upgrade instructions include assistant remapping and its verified target actions |

P2 and P3 can proceed independently after P1. P7 can develop against fake extension fixtures while runtime and drivers progress. P5 and P6 share P4 but need not wait on each other. P9A can use fake provider events while Google event detection is completed; it does not depend on P6A. Existing `feat/assistant-gesture` investigation continues independently until its production integration boundary. Sony and Samsung discovery, basic transport, and ordinary features can proceed before P9A; only their remapping integration/final acceptance needs the shared router. Do not serialize unrelated work merely because it shares a milestone.

Define developer catalog metadata with P1 and build its table against fixtures with P7. P8A's final acceptance needs authenticated catalog/install-version handling from P5, but does not depend on live Sony/Samsung sessions. P10/P11 publish their model profiles into the same catalog; P12 verifies the integrated released matrix.

Release boundaries:

1. Architecture proof: P0-P4 and representative P7 fixtures prove independent execution and the capability contract before completing the rewrite.
2. Pixel migration: P5-P9 provide the production replacement without Pixel regressions, with P6A and P9A delivering the assistant remapping outcome once its hardware gates pass. An earlier staged Pixel migration can ship with remapping explicitly incomplete; it cannot be called the completed rewrite or claim Samsung or Sony support.
3. Multi-manufacturer release: P10-P12 prove the contract against real non-Google devices and independent updates.

Avoid a wholesale file rename as the first step. Introduce enforceable module boundaries, move responsibilities, verify behavior, then remove obsolete naming and wrappers. Each coherent package should produce a focused commit; amend small follow-up corrections rather than creating commit noise.

## 13. Verification strategy

### Automated contracts and runtime behavior

Retain pure protocol tests and captured frames. Add SDK conformance suites that every extension runs independently of host source. Exercise fragmented/coalesced IPC, schema compatibility, current and previous supported protocols, process crashes/hangs, malformed inputs, request cancellation, backpressure, command supersession, and session replacement.

Test model profiles and mappings separately from transport. Include unsupported features, write-only/unreadable values, unknown components, out-of-order reads, remote changes, unavailable optional channels, and partial readiness. Use distinct earbud and over-ear fake extensions to expose Pixel assumptions early.

Assistant-specific tests must cover a verified activation invoking exactly the mapped host action once; preparation/cancellation and unrelated ANC/media input invoking nothing; correct release/cancel lifecycle; duplicate/out-of-order event handling; stale session and A/B/A rejection; disabled mappings; unavailable or removed targets; and no invocation after extension restart/update. Verify the same router against at least Google and a non-Google fake provider, then validate each real provider before enabling its capability. Target launch evidence does not satisfy a listening-mode or audio-integration requirement.

Test installer transaction recovery at each transition, signature/publisher mismatch, incompatible versions, disk/download failure, replay/downgrade handling, and data migration rollback. An extension-only release must install and function with the exact same host binary and no host rebuild.

Validate that developer catalog rows and feature states match extension profile fixtures, including an uninstalled manufacturer, multiple firmware variants, a single-headset topology, missing assets, and unknown/experimental features. Prove that a catalog/extension update adds or changes a model without changing the host binary. Verify that opening the page and using search, sorting, filters, and previews produces zero session opens, device writes, assistant invocations, or selection changes.

### Native UI and installed build

Run `swift build`, `swift test`, and the app bundler for relevant production changes. Use native fixtures for deterministic layout and interaction, then verify the installed app itself. Cover keyboard operation, VoiceOver labels and values, selected-device context, long/localized labels, display appearance, Reduce Motion, and settings-window sizing.

Verify the developer table in its running native window with enough models and features to exercise scrolling and resizing. Inspect each model's production status icons at menu-bar scale and popup pictures at preview scale, plus keyboard selection, feature-state accessibility, search/filter behavior, firmware details, missing-artwork placeholders, and offline/version labels.

Use Paseo tools for supported interactive UI checks. Browser automation does not verify SwiftUI/AppKit behavior. Where Paseo cannot inspect or operate native surfaces, retain native AppKit fixtures and recorded human verification rather than calling a browser screenshot equivalent evidence.

Perform live checks on both currently supported Pixel generations and the exact Sony/Samsung launch models. Include multipoint handoff, docking/undocking, explicit connect, passive startup, sleep/wake, device switching during commands, optional-channel loss, extension crash, and update activation. Coordinate hardware access with other work; do not interrupt an ongoing device test.

For assistant remapping, use repeated assistant presses/holds plus ordinary taps and ANC gestures as controls. Check native device identity, physical input phases, exactly-once host invocation, selected target behavior, normal microphone and call coexistence, ongoing runtime/settings pushes, and fresh connection recovery after input-channel closure. Verify both remapping-enabled and remapping-disabled behavior. A successful heartbeat or isolated diagnostic event is insufficient production evidence.

### Completion criteria

The rewrite is complete when the shared app has no manufacturer protocol dependency; existing Pixel functionality is preserved; assistant remapping is implemented through shared host routing and verified provider input support wherever feasible; supported features render and act consistently across verified models; the developer page displays all supported models with their real menu-bar/popup artwork and accurate feature support; manufacturer packages install/update/rollback without replacing the host; and a failed extension leaves the main app usable. Unresolved assistant feasibility or coexistence work remains explicit incomplete scope, with model-specific unsupported outcomes justified by evidence. Installed signed-build and physical-device evidence are required before advertising device support.

## 14. Decisions and discovery still required

The plan uses these defaults: process-based trusted extensions, host-brokered transport, host-rendered native UI, direct distribution, a separately versioned Google seed, and one selected live control device. They are proposed implementation choices rather than already implemented capabilities.

Before P2 closes, prove the exact bundle launch, Gatekeeper/notarization, permissions, and brokered Bluetooth path on the supported OS range. Resolve any distribution constraint before building the rest of the runtime around an untested assumption.

Before committing to P10/P11 model coverage, identify the available physical devices, firmware, protocol families, and usable macOS transports. Existing implementations provide research leads, not proof that this app supports a device: [Galaxy Buds Client](https://github.com/timschneeb/GalaxyBudsClient) and [SonyHeadphonesClient](https://github.com/mos9527/SonyHeadphonesClient). Review licensing before adopting upstream implementation code.

Resolve assistant remapping's event provenance, audio/telemetry coexistence, and real Mac target invocation using the evolving `feat/assistant-gesture` findings. Unsupported device remapping must be separated from an unsupported target action. The shared contract and UI can proceed without assuming every manufacturer exposes the same assistant channel or can start voice input in every installed assistant app.

Select the public product name, catalog hosting, publisher/update-key custody, and initial release models before publication. These do not block defining contracts or migrating the existing Pixel support.
