# Assistant remapping integration outline

Assistant remapping is not implemented in this rewrite. The application displays
an unavailable placeholder; existing device-side assistant gesture assignments
remain a separate, functional setting where a provider supports them.

Do not initialize an assistant service, route gesture events, launch an assistant,
decode audio, or create a virtual microphone from this placeholder.

## Future ownership

A manufacturer provider would identify supported physical inputs, establish their
device provenance, and translate its protocol into session-scoped events. The
host would own explicit per-device input mappings and supported Mac actions.
Shared UI would use the same mapping editor across providers while respecting
their available input phases and prerequisites.

Opening an application, starting its listening mode, and supplying microphone
audio are different operations. An installed assistant app does not establish
that any particular voice invocation API exists. A provider that reports only
activation cannot claim press-to-talk behavior without reliable release events.

## Pseudocode only

```text
on future provider input(event):
    if assistant implementation is unavailable:
        return
    if event.device != selectedDevice:
        return
    if event.session != currentSession or event.instance != currentProvider:
        return
    if event is duplicate or older than the accepted event sequence:
        return
    if event.phase is preparation or event is unrelated to assistant activation:
        return

    mapping = explicitMapping(device: event.device, input: event.input)
    if mapping is disabled or its target is unavailable:
        return
    if target does not support mapping.action and its required audio path:
        report unavailable action
        return

    dispatch activation once for this interaction
    route release/cancel only if this provider and action support those phases

on device switch, disconnect, provider restart/update, or mapping disable:
    discard pending input and interaction state
    never replay an earlier activation on the replacement session
```

The host must not treat preparation, cancellation, ordinary media keys, or noise
control as assistant activation. A user mapping cannot be transferred to another
device merely because it belongs to the same manufacturer.

## Research context

The separate `feat/assistant-gesture` branch preserves experimental Google work.
Its stable handoff revision was
`561e1cf4bf0b69ae344cabc11cdc702199100f22`. At that revision,
`Reference/ASSISTANT_GESTURE.md` records successful GSound activation/completion
events and inbound audio on original Pixel Buds Pro firmware 5.11.

Controlled experiments also found that opening the normal physical buds
microphone cancels an active GSound session. Closing normal input restored
activation in the same session. Immediate Maestro recovery repeatedly failed,
and fresh runtime/settings-stream coexistence remained unverified. Control
framing evidence did not establish audio framing or intelligible decoding.

These findings justify preserving the provider/host boundary, but do not justify
enabling a production voice feature. Subsequent experimental work stays separate
from this rewrite and must be reviewed on its own evidence.

## Current UI and verification

Show `Assistant action` with `Unavailable` or `Not implemented`. Do not expose an
enable toggle, assistant picker, recording indicator, or active invocation button.
The developer catalog must distinguish native assistant assignments from host
remapping and mark the latter as not implemented.

Verify that displaying the placeholder starts no helper voice channels, invokes
no assistant, changes no device assignments, and requests no microphone or input
automation permission. No live GSound experiment is required to verify this UI.
