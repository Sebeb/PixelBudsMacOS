# Manufacturer extension API version 1

The four foundation libraries have no IOBluetooth or manufacturer-protobuf dependency. `HeadphoneCore` holds the Codable presentation and state models. `ExtensionProtocol` defines symmetric pipe requests/events and framing. `ManufacturerSDK` provides the executable entry point. `ExtensionRuntime` owns helper processes and installation policy.

## Host and presentation

`ModelProfile` is the catalog row and device capability source: model/manufacturer names, firmware range, verification, component topology, feature descriptors, input descriptors and artwork. Both the profile and each component have menu-bar and popup artwork references. References are bundle-relative resource paths; the validated installer resolves them without allowing escape. No helper or device connection is needed to read profiles.

Popup artwork may be supplied per component or as one complete product image.
Component artwork uses canonical left/right identities. The host exchanges the
two earbud images in the popup so they face inward, while battery values, labels,
status symbols and commands keep their original component identity. Providers
must not pre-swap popup references. Case and headset images are not exchanged.
For a three-component left/case/right topology, the popup places the case between
the buds regardless of the provider's descriptor order. Other topologies retain
their descriptor order.
When every component omits `popupArtwork`, the host renders the profile's
`popupArtwork` once, with compact component batteries below it. Supplying
component photos keeps the separate-component layout. Visual variants follow
the same rule. Battery bars never exceed the rendered photo or its allotted
component column. Menu-bar references should be monochrome template silhouettes
that remain recognizable at 18 points.

Noise-mode IDs are provider-owned strings and must be unique within a feature.
Shared selection keys use these IDs, not legacy numeric ANC values. The standard
semantic categories are `off`, `cancellation`, `transparency` and `adaptive`.
For example, a provider ID `noiseCancelling` must declare category `cancellation`;
the ID itself is not a category. Categories select shared status/popup symbols,
while each descriptor's name distinguishes modes such as wind reduction.


`FeatureDescriptor.editor` explicitly identifies the editor even when no value has arrived. `verification`, `access`, and live `FeatureState.availability` are distinct. A write-only field can have nil value and still be writable. `FeatureValue` covers booleans, numbers, choices, multiple choices, EQ band gains, gesture assignments and text. `choices` on an equalizer descriptor supplies native presets; `eqBands` supplies independently editable gains. Common semantic IDs are in `CommonFeature`; additional IDs start with the extension ID and a dot. A manufacturer's read-only field must remain read-only even if another model exposes a writeable equivalent.

`DeviceSnapshot` carries a full profile, components, features, context and revision. Component battery zero is valid; missing charging/wearing remains unknown. A profile is not inferred from artwork or user-assigned names. `MatchRule` matches verified manufacturer/product/service identifiers only, comparing them case-insensitively. Use lowercase zero-padded four-digit hexadecimal SDP manufacturer/product values and lowercase full hyphenated service UUIDs in inventory.

`SessionContext(instanceID:sessionID:deviceID:)` is unique for every open, including A/B/A selections. The host calls `peer.setSession(context)` before session open. Send `OpenSession(context:device:modelID:)` as a session-less `session.open` request, receiving a `DeviceSnapshot`. Subsequent commands carry the context. Close via `session.close` with an `Empty` payload. A new open replaces the old session.

`DeviceOperation` supports typed setting writes, find start/stop and feature refresh. `CommandResult.status` distinguishes accepted from confirmed, rejected, timedOut, cancelled and superseded. A device byte write must not be reported as confirmed without provider-specific evidence. The host coordinator remains responsible for UI command ordering/coalescing and result ownership.

`CommandResult.retryable` is an optional version-one wire field, defaulting to false when an older helper omits it. Providers can flag a temporary precondition or unavailable state without exposing protocol status numbers to the host. The hint applies only to idempotent setting retries in the same live session, subject to caller deadlines and latest-choice ownership; it does not authorize replaying Find or other action commands after failure or reconnect.

## Provider executable

Implement `ManufacturerProvider.open(_:client:)`, `command(_:context:)`, and `close(_:)`. Enter with `try await ExtensionServer.run(manifest:provider:)`. Standard output belongs exclusively to IPC. The SDK parses `--extension-instance UUID`, performs a negotiated handshake, dispatches sessions/commands and returns on input EOF. Providers must stop their own tasks/channels on close, respect cancellation, and must not spawn detached daemon processes that inherit the pipes.

`ExtensionClient` opens a declared transport service, sends bytes, closes channels, and publishes snapshots or `SessionStatus` (loading, ready, failed, closed). Subscribe to `client.peer.events` for `transport.bytes` and `transport.lost` events. There is one stream consumer per peer; fan out inside the coordinator if several components need events. A terminal device-stream failure must publish failed status rather than leaving stale live state. Broker byte payloads use `TransportBytes`; lost-channel payloads use `TransportChannel`.

The host implements `HostTransportBroker`. It authorizes the selected context and service, owns platform channels, enforces passive/explicit-connect policy, serializes writes and closes all session channels on loss. A helper cannot request active baseband connect. `ExtensionProcess.launch` takes the verified executable URL, manifest, host compatibility and optional broker. `stop()` closes pipes and terminates the owned child, escalating to SIGKILL after one second. Never use an unvalidated import URL as the executable argument.

## Wire contract

Frames are a four-byte unsigned big-endian length followed by UTF-8 JSON. Maximum JSON length is 1 MiB. `WireEnvelope` has version (currently 1), instanceID, optional context, UUID request ID, kind, method, optional deadline and revision, payload, optional error and optional errorCode. Stable error codes include timedOut, staleSession, cancelled, incompatible and overloaded; unknown codes retain the diagnostic error string. Payload is base64 of UTF-8 JSON encoded by the matching Codable request/result type. Dates use Foundation JSON seconds relative to 2001-01-01 UTC. UUIDs are UUID strings. Binary transport data is also base64. Swift enum values use synthesized Codable tagged objects; freeze fixtures before adding another language SDK.

Requests may run concurrently. Responses echo IDs and context. Unknown methods receive an error. Unknown/duplicate responses are ignored. Unknown optional JSON keys are ignored by Codable; unknown required vocabulary fails decoding. Handshake selects an intersection of supported versions and checks identity/version/required services. The initial implementation supports only protocol 1.

The peer bounds pending requests, incoming handlers, queued writes and buffered events to 128 each. A slow event consumer or writer overflow closes the peer. Frames with wrong protocol/instance or malformed JSON close it. Stale contexts and duplicate/nonincreasing per-method event revisions are discarded. EOF, truncated EOF, process exit and explicit stop fail pending callers. The receiver independently enforces the request deadline (ten seconds if omitted), even when a caller never sends cancellation. Deadlines and caller cancellation send cancellation, complete the caller once and discard late replies; cancellation cannot undo physical effects. Session replacement cancels pending operations. Do not replay find actions or commands after restart.

Assistant input phases and host action mappings are reserved data definitions only. This foundation neither initializes an assistant transport nor invokes any host action. Launching an app and starting its listening mode remain separate future actions.

## Verification and limits

`ExtensionFoundationTests` contains neutral topology/unknown-state fixtures, compatibility checks, fragmented/coalesced framing and real owned child handshake/session/deadline/crash/stop checks. `ExtensionFixture` is a hardware-free test helper, not a manufacturer package. Native process isolation contains crashes, but is not a sandbox against trusted installed code reading files or using the network.

## Installed extensions and catalog

`ExtensionManager(root:compatibility:trust:)` is an actor owned once per application store. `records()` returns persisted activation rows including enabled/removed choice and highest installed version. `activeBundle(id:)` returns a revalidated `ValidatedBundle` with manifest, executable URL and resource resolver. `installedBundles()` includes all nonremoved providers, including disabled ones, with their validated manifest/resource ownership. `installedProfiles()` flattens those profiles for a catalog table. To inject live providers, enumerate nonremoved enabled records and adapt their `activeBundle` values into the host registry.

`install(from:healthCheck:)` imports a local `.app` directory. The manifest lives at `Contents/Resources/extension-manifest.json`; Info.plist must agree on CFBundleIdentifier and CFBundleExecutable and declare APPL. The manager verifies before copying, verifies the staged copy, moves it into an immutable version directory, checks startup health, then atomically replaces registry.json. Default health verification launches only the helper handshake and stops it; it does not open Bluetooth. An explicit health closure is available for fixture and host-specific verification. Registry replacement is the activation commit point. On failed activation, the previous active record remains unchanged. Startup recovery removes uncommitted journal versions and incomplete staging directories.

`setEnabled(_:id:)`, `uninstall(id:)`, and `rollback(id:healthCheck:)` persist user choices. Uninstall removes executable versions but retains ExtensionData and DeviceHistory. Rollback explicitly selects the previous trusted compatible version; normal installs reject versions below the recorded high-water mark. A disabled extension stays disabled during update. `shouldInstallSeed` prevents seeding over a removed/disabled extension or newer installed version. The coordinator must fence new opens and stop active sessions before disable, uninstall or activation, then replace its provider registry and release the fence afterward, including on failure. The storage manager does not own the application's live sessions.

Uninstall validates its managed path before changing the registry, journals a move into private staging, then commits the removed record. A failed registry write restores the original executable directory. Startup recovers a pre-commit move before cleaning staging; a committed removal is never resurrected. Post-commit trash cleanup can be retried without making an uninstalled provider executable again.

`ReleaseBundleTrust` binds approved publishers to signing teams and optionally pins individual extension IDs to publishers. An approved publisher may add an extension ID without a host rebuild; a conflicting explicit ID binding still rejects it. It checks platform code signatures/all architectures/hardened runtime, and requires a successful Gatekeeper execute assessment. It never strips quarantine. `DeveloperFixtureTrust(allowedRoots:)` is an explicit unsigned development policy limited to caller-selected source and managed-store roots; do not configure broad user-home or download-directory roots. Release signing credentials and clean-machine notarization evidence are absent in this environment, so no release-distribution success is claimed.

`CatalogStore` takes an optional `CatalogSource` plus a `CatalogAuthenticator`. With no configured feed, `refresh()` throws catalogUnavailable; a previously authenticated cache remains readable with an explicit expired flag. `Ed25519CatalogAuthenticator` verifies externally provisioned keys. Refresh rejects sequence replay and inconsistent same-sequence payloads. An unexpired `VerifiedCatalog.release` produces a `VerifiedRelease`; `manager.update(from:release:)` binds both the original and staged package to its signed manifest and canonical directory SHA256 digest, then uses the same install transaction. This is an unpacked app-package API, not a ZIP extraction/download implementation. No publisher URLs or production trust keys are embedded.

## Process cleanup and bounded failure

The host process owner closes every broker session observed during helper requests when the pipe closes or the helper exits. An in-flight transport open that finishes after shutdown is immediately closed. The host coordinator still closes session channels during normal selection changes. Process ownership never relies on a child automatically exiting with its parent.

The SDK executable entry point starts a two-second EOF cleanup watchdog. This permits cooperative provider cleanup but exits the helper even if cleanup hangs. Embedded `ExtensionServer.run()` instances do not exit the embedding process; only the executable entry point installs that watchdog. The peer duplicates read/write descriptors at construction, gives each queue ownership of its descriptor, and uses bounded poll loops so shutdown cannot access closed FileHandles or accidentally operate on reused descriptors.

Foundation tests additionally cover caller cancellation, receiver-only deadline enforcement, A/B/A context replacement, stale/duplicate/out-of-order events, process-loss broker cleanup and a real helper whose cleanup hangs after stdin EOF. Assistant definitions remain non-operational. Full hardware, release signing/notarization and clean-machine distribution checks are separate gates.

## Inspection and repair

`inspections()` returns every registry record with an optional freshly validated bundle and a typed issue (`missing`, `incompatible`, `untrusted`, or `invalid`). Removed records remain visible without an execution bundle. `installedBundles()` returns the valid subset, so a broken provider does not suppress healthy providers. Execution registries must additionally require `record.enabled && !record.removed`. `ExtensionRecord.lastKnownManifest` is optional display metadata only; absent or undecodable display metadata falls back to the record ID and never authorizes code or artwork loading.

For UI imports, use `install(from:expectedManifest:prepareActivation:healthCheck:)`. The manager verifies eligibility, trust, selected metadata and the staged copy before calling `prepareActivation`. It binds that copy's manifest and digest across the callback and revalidates before activation. A rejected preflight must not tear down a live session. The original `install(from:healthCheck:)` overload remains available. Updating to a trusted retained version after rollback reuses and revalidates that immutable package; only unreferenced leftover directories can be replaced. Uninstall journaling and the version high-water rule remain unchanged.

`validatePackage(from:expectedManifest:)` validates trust and exact metadata for local available-package previews. The developer catalog passes only validated bundles to image decoding, with artwork paths constrained to the bundle's resource directory. Display-only metadata from broken records has no artwork authority.

Catalog replay protection is persisted separately from the replaceable signed-cache file as a `.highwater` sidecar containing the authenticated sequence and payload digest. A damaged cache or a retired cache-signing key can be replaced by a fresh authenticated feed response without resetting this accepted sequence. A damaged high-water record fails closed. Legacy valid caches establish the sidecar when read; an already unreadable legacy cache cannot supply an otherwise unrecorded historical sequence.

## Audio presentation

`FeatureDescriptor.section` optionally places a feature in Audio or Controls.
`groupID` optionally groups related editors into one section. These are visual
hints only and never change access, support, device identity or command routing.
An absent hint uses the host's common-feature and editor defaults; an unknown
future section is ignored by older hosts.

Equalizer descriptors belong in Audio, including provider-specific equalizers.
Use `groupID: CommonFeature.equalizer` for a preset selector, editable bands and
additional EQ properties such as Clear Bass. Extra numeric properties remain
sliders beneath the graph. Supply actual center frequencies in `frequencyHz`
when known, along with the device's gain bounds, step and unit. Unknown center
frequencies retain named evenly spaced bands; the host must not invent Hz or dB.
Preset-only devices retain their advertised selector without simulated editable
bands. A drawn interpolation connects band settings; it is not a measured
acoustic frequency response.

## Setting descriptions

`FeatureDescriptor.summary` is an optional short sentence describing the setting's
actual effect. `EQBandDescriptor.summary` is an optional band hint, exposed through
the graph tooltip and accessibility hint rather than permanent labels. Both default
to nil and decode older manifests without either field. No protocol version changes.

The host displays feature summaries as secondary captions while retaining separate
loading, blocked and error feedback. Provider text takes precedence over
`CommonFeatureDescriptions.summary(for:)`, whose neutral defaults also support
older installed extensions. An explicit empty summary suppresses the fallback.
Unknown provider features get no invented description. Conversation detection has
no common fallback because its playback behavior differs between providers.
Read-only fields do not receive common fallback captions.

Keep summaries simple, factual and brief. Preset-only EQ says “Choose a sound
preset.” Editable bands describe their effect on sound. Frequency hints use only
provider-declared frequencies; missing frequencies remain unknown. The shared
`bandSummary(frequencyHz:)` helper explains broad sound regions in simple language
without claiming an exact acoustic response.

Copy references: Google's [Pixel Buds settings](https://support.google.com/googlepixelbuds/answer/7685360?hl=en)
describe Conversation Detection and Volume EQ. Sony documents
[Speak-to-Chat on XM4](https://helpguide.sony.net/mdr/wh1000xm4/v1/en/contents/TP0002754732.html),
[automatic ambient levels](https://helpguide.sony.net/mdr/2984/v1/en/contents/TP1001872735.html),
[DSEE high frequency compensation](https://helpguide.sony.net/mdr/hpc/v1/en/contents/TP0002935922.html),
[Focus on Voice](https://electronics.sony.com/audio-accessibility/) and
[Clear Bass](https://www.sony.com/electronics/support/articles/00286844).
Sony's automatic ambient setting does not claim phone location or activity tracking.
These references explain copy, not hardware verification of this extension.
