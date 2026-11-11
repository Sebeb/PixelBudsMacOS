# Architecture

The application supplies native presentation and connection coordination.
Manufacturer extensions supply device identity, capabilities, protocol sessions,
and artwork. A new manufacturer or model should normally require an extension
release rather than a host release.

```text
PixelBudsBar: SwiftUI / AppKit
  selection, status item, popup, preferences, notifications, automation
        | normalized snapshots and commands
HeadphoneCore + ExtensionProtocol
        | private, framed JSON pipes
ExtensionRuntime                ManufacturerSDK
  installation and trust          provider executable
  owned helper process            model / firmware profiles
  session fencing                 protocol translation and recovery
        |                               |
        +-------- BluetoothIO broker ---+
                    IOBluetooth RFCOMM
```

The broker runs in the host. Extensions request channels for the selected
device and their declared service UUIDs; they receive bytes through IPC. A
provider does not receive unrestricted host Bluetooth objects. Provider helpers
are separate processes, not dynamically loaded code. This isolates crashes and
allows independent package replacement. It is not an operating-system sandbox:
installation still requires publisher trust.

## Modules and ownership

| Module | Responsibility |
|---|---|
| `HeadphoneCore` | Identity, component topology, capabilities, values, commands, artwork and verification |
| `ExtensionProtocol` | Versioned messages, framing, deadlines, cancellation and session context |
| `ManufacturerSDK` | Executable entry point, provider callbacks, publication and broker client |
| `ExtensionRuntime` | Bundle validation, trust, installation, registry, catalog authentication and child lifecycle |
| `BluetoothIO` | Paired-device inventory, constrained RFCOMM broker and cancellable native transport |
| `PixelBudsBar` | Shared presentation, selection, command entry points and reconnect scheduling |
| `GoogleProvider` / `GoogleExtension` | Google profiles, Maestro/GFPS sessions, exact-color artwork and wire conversions |
| `Maestro` | Pure Swift HDLC, Pigweed RPC and Google protobuf stack |
| `MaestroIOBluetooth` | Compatibility bridge used by existing Google diagnostic CLIs |
| `Providers/Samsung` | Independent Galaxy Buds executable and clean-room Samsung protocol implementation |
| `Providers/Sony` | Independent Sony executable and broker adapter for the MIT libmdr library |

The host must not import Maestro protobuf types or infer capabilities from
Google generation names, Bluetooth display names, or artwork choices. Google
protocol changes belong in `GoogleProvider` and `Maestro`. Each independent
provider package consumes the SDK products, currently through a local package
dependency suitable for development in this repository.

## Device contract

`ModelProfile` describes components, features, physical inputs, matching rules
and artwork. Components can be left/right/case, a headset, or other declared
roles. The popup and menu bar iterate descriptors instead of creating three
mandatory slots. Providers can supply individual component photos or one
whole-product photo with compact component batteries. Status silhouettes remain
component-specific, and battery bars are bounded by artwork/column width.
Noise controls key on stable provider IDs and use canonical categories for
shared glyphs; manufacturer wire IDs never act as SwiftUI row identity.

Features have stable namespaced IDs and typed descriptors. Shared editors cover
toggles, choices, ranges, equalizers, gesture assignments and actions. A provider
describes bounds, choices, dependencies and access; it translates values to its
own protocol. Similar marketing names alone do not establish equivalent behavior.
Manufacturer-specific IDs can use shared editors without manufacturer branches
in the host.

Support, verification, read/write access and current availability are distinct.
An unread value is not an unsupported feature. A temporary device precondition
does not turn a connected session into a connection failure. Catalog metadata
describes potential support; only session telemetry establishes live state.

`DeviceSnapshot` carries its session context and revision. Artwork variants are
visual-only metadata: choosing a color cannot change topology or capabilities.
Verified identity and provider profile selection remain separate from the
Bluetooth name and local appearance preference.

## Connection and command lifecycle

Bluetooth authorization is a host prerequisite, separate from device connection
state. Preflight CoreBluetooth authorization before touching IOBluetooth.
An explicit Allow action uses an asynchronous central-manager callback without
scanning or connecting. Inventory, notification registration and native broker
opens remain gated until access is allowed. Permission changes pause/restart
monitoring without discarding the saved device choice. Extension installation
and catalog browsing do not depend on permission. This avoids blocking the main
thread inside IOBluetooth while macOS waits for a consent prompt, observed during
ad-hoc build validation.

The host retains selection, passive monitoring, reconnect backoff and serialized
teardown. A native disconnected-to-connected transition selects that supported
device across status, popup, settings and automation. Inventory refreshes track
native connection edges independently of the installed-provider catalog, so
unchanged connections and catalog reloads do not override manual selection.
Selection choice tokens and connection generations are different
identities, including for an A/B/A switch. Every completion must still belong to
its provider instance, session and device before changing current state.

The provider owns readiness, subscriptions, hydration, command confirmation,
liveness and protocol-specific recovery. A terminal status or process exit ends
the session. EOF closes owned broker channels; SDK helpers also exit when their
host disappears. Replacement sessions wait for old teardown before opening.

Background monitoring only opens channels for devices already connected to this
Mac. Explicit Connect authorizes one proactive attempt. Selection changes or
cancellation revoke that permission. IOBluetooth offers no atomic
open-only-if-connected API, so a baseband disconnect racing the last native
connection check remains a platform limitation.

Popup controls, settings, shortcuts and Raycast use the same provider command
boundary. Commands retain individual results. Latest-choice noise control may
coalesce pending idempotent settings, and providers may mark temporary failures
retryable. A retry hint does not authorize replaying Find or other actions.
Canonical state stays separate from a pending choice. Device rejections appear
as write errors, without poisoning connection state.

The configurable noise-control shortcut starts unassigned and cycles the live
provider's advertised modes in descriptor order, ignoring presses while all
listening components are docked. Separate configurable shortcuts select Off,
Ambient or ANC directly through the provider's `off`, `transparency` and
`cancellation` categories. They use the first advertised selectable mode in the
requested category, as automation does, and remain inactive if that category is
unavailable. A direct choice can be written while its current value is unread;
cycling requires the current mode. All shortcuts use the same queue and confirmed
notification behavior. Rapid presses advance from the
latest pending choice through the shared queue. A confirmed provider result or a
newer matching canonical snapshot is required before displaying HUD feedback; an
accepted transport write alone is insufficient. This feedback confirmation runs
independently of queue completion so accepted writes never delay later choices
or change picker and automation error behavior. Session replacement cancels
pending feedback. When the main popup is closed, shortcut confirmation presents
a capsule-shaped HUD with the shared mode glyph and provider name, highlights
the status item and dismisses after two seconds. New feedback restarts that timer.
Opening the main popup dismisses the HUD; clicking the HUD opens the popup.
Shortcut presses while the main popup is open keep it open without a second HUD.

## Google invariants

The Google provider preserves these hardware constraints:

- Open mandatory Maestro first and optional GFPS afterward. GFPS loss removes
  Find availability without taking down working Maestro telemetry.
- Maintain exactly one runtime subscription per Maestro channel. The liveness
  probe is unary `GetSoftwareInfo`, never a runtime re-subscription.
- Hydrate optional settings progressively. After an awaited read, recheck session
  identity and whether a newer subscription already filled the value.
- Coalesce hydration per session. Hydration finishing does not end streaming.
- Keep the 15-second heartbeat and bounded transient underrun tolerance.
  A half-dead multipoint link may leave streams open but silent.
- Keep OOBE head events disabled because they can freeze runtime/settings.
- Interpret RPC status 9 and 14 inside the provider. The host consumes typed
  retry advice, not Google error strings.
- Confirm GFPS ringing from its ACK or device report. A channel write is not
  evidence of ringing. Case ringing requires an unimplemented authenticated
  Find Hub path and is not exposed.

The neutral transport retains cancellation-aware open/write continuations,
serialized writes, a five-second write timeout, and asynchronous close
acknowledgement with a two-second safety timeout. These prevent wedged native
writes or late closes from deadlocking replacement sessions.

`RpcConnection.unary` registers its waiter before sending. A brokered or mock
transport can deliver a reply before the send call returns.

## Installation and updates

A manufacturer package is a background `.app` with
`Contents/Resources/extension-manifest.json`, an executable, resources and license
notices. The runtime checks package paths, identity, compatibility, executable,
artwork paths and trust before activation. Release trust requires an approved
publisher and valid release signature. Developer trust is an explicit,
root-restricted policy for local fixture packages.

The manager stages a copy, validates and health-checks its actual helper, and
atomically activates its registry entry. Updates can retain a previous version
for explicit rollback. Uninstall removes executable packages while retaining
device history and preferences. Its journal recovers interrupted moves before
startup staging cleanup. Damaged or incompatible installations remain visible
and removable; only validated enabled packages enter the session registry.

The signed catalog API supplies authentication, sequence/digest replay checks,
cached metadata and package checksums. No public catalog URL, publisher keys or
download service is configured. Local package import and replacement are the
usable installation path. A release feed requires separate configuration.

## Presentation and developer tools

The executable starts `NSApplication` directly and retains `AppDelegate` across
the application run loop. The delegate owns the Settings, Close, Quit and
Developer menus and presents the preferences window on request.

The host owns one `NativeMenuBarController` from launch until termination.
AppKit lays out its `NSStatusItem`; an arrowless `NSPanel` provides rounded menu
glass on macOS 26 and later, with visual-effect material on older systems,
without relying on SwiftUI window internals. The compact noise notification uses
clear glass in a 64-point capsule, a 24-point mode glyph and 13-point semibold
system text. It sits 15 points below the status button and uses a thin graduated
light rim instead of the dark perimeter added by a borderless window's shadow. Glass
owns its content through `NSGlassEffectView.contentView`; the hosting view stays
inside that content container so it renders above the glass. The status item
embeds a native button view which paints its selected capsule explicitly. This
keeps passive notifications highlighted without requiring a system menu-tracking
session. Selection follows either surface being visible, independently of the
transient pressed state. Template glyphs follow the menu-bar appearance, while
colored battery composites retain their colors. Status clicks toggle on mouse-down.
Outside-click monitoring uses the captured event position and excludes the status
button to prevent a delayed close-and-reopen race, including across displays. Popup position is computed
from the current status button in screen coordinates, with a three-point gap.
Content resizing keeps the top edge anchored. The controller mounts content only
while visible and removes it on dismissal so the popup's connection ticket is
acquired and released once per presentation. Outside clicks and Escape dismiss
the popup; child menus and device pickers retain their normal interaction.

Popup, status item and preferences consume component and feature descriptors.
Unavailable readings stay dim or unknown; retained history does not become live
telemetry. Shared low-battery and visibility rules apply per available component.
Disabling an extension tears down its session before replacing the registry.

Extensions settings expose install, enable/disable, update, uninstall and version
restoration. The developer catalog lists models by provider/version, separate
menu-bar and popup artwork, firmware scope and feature verification. Browsing
metadata must not connect to devices. Missing artwork has a neutral fallback.
Product photos are transparent cutouts. Prefer verified manufacturer front views
when available; never infer a device's identity or capabilities from its image.
Provider source records distinguish original image hashes from shipped edits.
A PNG alpha channel alone does not prove a clean cutout: native light/dark sheets
also check for opaque rectangles, erased light parts and edge halos.
Experimental profiles stay visibly untested until hardware evidence justifies
changing their verification.

Assistant remapping is unavailable. Its placeholder has no enable toggle or
invocation path. Future boundaries and pseudocode are in
[`AssistantRemapping.md`](Documentation/Extensions/AssistantRemapping.md).
The experimental assistant branch is not a production dependency.

## Verification

Run `swift build`, `swift test` and `Scripts/build-app.sh` for host changes.
Independent provider packages have their own test and bundle commands.
Process tests launch actual helpers with simulated broker bytes; they prove
IPC/protocol behavior, not physical-device compatibility.

Native fixtures render SwiftUI in AppKit windows without Bluetooth. Inspect both
appearances, missing artwork, component topologies and feature availability, then
inspect the assembled running app. Hardware and multipoint claims need physical
evidence. Release signing/notarization needs a real Developer ID identity and
clean-machine validation.

See [the SDK API](Documentation/Extensions/API.md) for concrete messages and
installer APIs, and [manufacturer coverage](Reference/MANUFACTURER_SUPPORT.md)
for model/protocol evidence and licensing boundaries.

## Equalizer and optional spectrum

The Audio pane groups equalizer presets, a shared band graph and related numeric
properties from neutral descriptors. Providers may declare optional section and
group metadata without introducing manufacturer branches in the host. Node edits
preview locally and send a completed value after the gesture ends. Device reports
remain canonical, and device/session changes discard drafts.

The optional system-audio spectrum is host-owned analysis, independent of device
commands and provider protocols. It requires an explicit start and macOS audio
capture permission. It does not apply software EQ, route audio or capture the
microphone. It represents system output before headphone hardware processing,
not an acoustic measurement or proof of the headphone's actual response.
