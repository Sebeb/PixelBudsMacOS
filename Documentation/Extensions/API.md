# Manufacturer extension API version 1

The four foundation libraries have no IOBluetooth or manufacturer-protobuf dependency. `HeadphoneCore` holds the Codable presentation and state models. `ExtensionProtocol` defines symmetric pipe requests/events and framing. `ManufacturerSDK` provides the executable entry point. `ExtensionRuntime` owns helper processes and installation policy.

## Host and presentation

`ModelProfile` is the catalog row and device capability source: model/manufacturer names, firmware range, verification, component topology, feature descriptors, input descriptors and artwork. Both the profile and each component have menu-bar and popup artwork references. References are bundle-relative resource paths; the validated installer resolves them without allowing escape. No helper or device connection is needed to read profiles.

`FeatureDescriptor.editor` explicitly identifies the editor even when no value has arrived. `verification`, `access`, and live `FeatureState.availability` are distinct. A write-only field can have nil value and still be writable. `FeatureValue` covers booleans, numbers, choices, multiple choices, EQ band gains, gesture assignments and text. `choices` on an equalizer descriptor supplies native presets; `eqBands` supplies independently editable gains. Common semantic IDs are in `CommonFeature`; additional IDs start with the extension ID and a dot. A manufacturer's read-only field must remain read-only even if another model exposes a writeable equivalent.

`DeviceSnapshot` carries a full profile, components, features, context and revision. Component battery zero is valid; missing charging/wearing remains unknown. A profile is not inferred from artwork or user-assigned names. `MatchRule` matches verified manufacturer/product/service identifiers only.

`SessionContext(instanceID:sessionID:deviceID:)` is unique for every open, including A/B/A selections. The host calls `peer.setSession(context)` before session open. Send `OpenSession(context:device:modelID:)` as a session-less `session.open` request, receiving a `DeviceSnapshot`. Subsequent commands carry the context. Close via `session.close` with an `Empty` payload. A new open replaces the old session.

`DeviceOperation` supports typed setting writes, find start/stop and feature refresh. `CommandResult.status` distinguishes accepted from confirmed, rejected, timedOut, cancelled and superseded. A device byte write must not be reported as confirmed without provider-specific evidence. The host coordinator remains responsible for UI command ordering/coalescing and result ownership.

## Provider executable

Implement `ManufacturerProvider.open(_:client:)`, `command(_:context:)`, and `close(_:)`. Enter with `try await ExtensionServer.run(manifest:provider:)`. Standard output belongs exclusively to IPC. The SDK parses `--extension-instance UUID`, performs a negotiated handshake, dispatches sessions/commands and returns on input EOF. Providers must stop their own tasks/channels on close, respect cancellation, and must not spawn detached daemon processes that inherit the pipes.

`ExtensionClient` opens a declared transport service, sends bytes, closes channels, and publishes snapshots or `SessionStatus` (loading, ready, failed, closed). Subscribe to `client.peer.events` for `transport.bytes` and `transport.lost` events. There is one stream consumer per peer; fan out inside the coordinator if several components need events. A terminal device-stream failure must publish failed status rather than leaving stale live state. Broker byte payloads use `TransportBytes`; lost-channel payloads use `TransportChannel`.

The host implements `HostTransportBroker`. It authorizes the selected context and service, owns platform channels, enforces passive/explicit-connect policy, serializes writes and closes all session channels on loss. A helper cannot request active baseband connect. `ExtensionProcess.launch` takes the verified executable URL, manifest, host compatibility and optional broker. `stop()` closes pipes and terminates the owned child, escalating to SIGKILL after one second. Never use an unvalidated import URL as the executable argument.

## Wire contract

Frames are a four-byte unsigned big-endian length followed by UTF-8 JSON. Maximum JSON length is 1 MiB. `WireEnvelope` has version (currently 1), instanceID, optional context, UUID request ID, kind, method, optional deadline and revision, payload and optional error. Payload is base64 of UTF-8 JSON encoded by the matching Codable request/result type. Dates use Foundation JSON seconds relative to 2001-01-01 UTC. UUIDs are UUID strings. Binary transport data is also base64. Swift enum values use synthesized Codable tagged objects; freeze fixtures before adding another language SDK.

Requests may run concurrently. Responses echo IDs and context. Unknown methods receive an error. Unknown/duplicate responses are ignored. Unknown optional JSON keys are ignored by Codable; unknown required vocabulary fails decoding. Handshake selects an intersection of supported versions and checks identity/version/required services. The initial implementation supports only protocol 1.

The peer bounds pending requests, incoming handlers, queued writes and buffered events to 128 each. A slow event consumer or writer overflow closes the peer. Frames with wrong protocol/instance or malformed JSON close it. Stale contexts and duplicate/nonincreasing per-method event revisions are discarded. EOF, truncated EOF, process exit and explicit stop fail pending callers. Deadlines and caller cancellation send cancellation, complete the caller once and discard late replies; cancellation cannot undo physical effects. Session replacement cancels pending operations. Do not replay find actions or commands after restart.

Assistant input phases and host action mappings are reserved data definitions only. This foundation neither initializes an assistant transport nor invokes any host action. Launching an app and starting its listening mode remain separate future actions.

## Verification and limits

`ExtensionFoundationTests` contains neutral topology/unknown-state fixtures, compatibility checks, fragmented/coalesced framing and real owned child handshake/session/deadline/crash/stop checks. `ExtensionFixture` is a hardware-free test helper, not a manufacturer package. Native process isolation contains crashes, but is not a sandbox against trusted installed code reading files or using the network.
