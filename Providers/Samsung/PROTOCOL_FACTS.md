# Galaxy Buds protocol facts used by this extension

This extension is an independent MIT implementation. It contains no code, generated
tables or line-by-line ports from GalaxyBudsClient (GPL-3.0). The facts below (byte
values, offsets, message numbers, bit meanings) were read from that project's source at
[`754b6fd`](https://github.com/timschneeb/GalaxyBudsClient/tree/754b6fdfb1c151b022cece775c8aaad4eb185afa)
and re-expressed here in our own words and structure. Whether any table crosses from
fact into expression is a legal question, not settled by this note.

**Evidence level:** upstream reverse engineering only. No fact below has been observed
by this project on a device. All unit-test vectors are synthetic frames we built from
these facts; they prove our codec is self-consistent, not that a device agrees.

Shorthand: `GBC:` is a path under `GalaxyBudsClient/` at the pinned revision.

## Transport and framing

| Fact | Source |
| --- | --- |
| Galaxy Buds (2019) use service `00001102-0000-1000-8000-00805f9b34fd` (ends in `34fd`) | `GBC: Model/Specifications/BudsDeviceSpec.cs` |
| Buds+, Buds Live, Buds Pro use the standard SPP UUID `00001101-...-34fb` | `GBC: Model/Specifications/Buds{Plus,Live,Pro}DeviceSpec.cs` |
| Buds2 and newer use `2e73a4ad-332d-41fc-90e2-16bef06523f2` | `GBC: Model/Specifications/Buds2DeviceSpec.cs` and later specs |
| Start/end bytes: legacy `0xFE`/`0xEE`, standard `0xFD`/`0xDD` | `GBC: Message/SppMessageEnums.cs` (`MsgConstants`) |
| Legacy header: one type byte then one size byte | `GBC: Message/SppMessage.cs` (`Encode`, `Decode`) |
| Standard header: 16-bit little endian; size in bits 0 to 9, `0x1000` type flag, `0x2000` fragment flag | `GBC: Message/SppMessage.cs` |
| Size counts message ID + payload + 2 CRC bytes | `GBC: Message/SppMessage.cs` (`Size`) |
| CRC is the 0x1021 table CRC (CRC-16/XMODEM) over message ID and payload, stored low byte first | `GBC: Utils/Crc16.cs`, `Message/SppMessage.cs` |

Upstream's encoder sets `0x1000` for responses while its decoder reads a set bit as a
request, so we record the bit but give it no meaning. Upstream also notes it has no
support for the fragment flag; we surface fragments and never merge them.

## Model identity

Device IDs per model (colour variants) and the model order follow `GBC: Model/Constants.cs`
(`Models`, `DeviceIds`). EXTENDED_STATUS_UPDATED carries left and right device IDs as
little-endian 16-bit values at payload offsets 14 and 16 for Buds Live and newer, 15 and
17 for Buds+ (`GBC: Message/Decoder/ExtendedStatusUpdateDecoder.cs`). We refine a
service-UUID match to a concrete model from these IDs; FE and Core IDs end the session.

## Messages read

| ID | Name | Fields used (payload offsets) | Source |
| --- | --- | --- | --- |
| 97 | EXTENDED_STATUS_UPDATED | 0 revision; 2, 3 battery L/R; 6 placement L (high nibble) / R (low nibble); 7 case battery. Buds+: 8 ambient on, 9 ambient volume, 11 EQ mode, 12 touch locked, 15/17 device IDs. Buds Live and newer: 9 EQ mode, 10 touch byte, 12 noise (Live: ANC bool; Pro and newer: mode), 14/16 device IDs; Pro and newer: 23 ambient volume. Buds (2019): 6 wear state (`0x10` left, `0x01` right), 7 ambient on | `GBC: Message/Decoder/ExtendedStatusUpdateDecoder.cs` |
| 96 | STATUS_UPDATED | Buds+ and newer: 0 revision, 1, 2 battery, 5 placement, 6 case battery, 7 charging bits (`0x10` left, `0x04` right) where charging state is supported. Buds (2019): 1, 2 battery, 5 wear state | `GBC: Message/Decoder/StatusUpdateDecoder.cs` |
| 66 | UNIVERSAL_MSG_ID_ACKNOWLEDGEMENT | 0 acknowledged message ID; for 120, 132, 134, 152 byte 1 echoes the value | `GBC: Message/Decoder/AcknowledgementDecoder.cs` |
| 119 | NOISE_CONTROLS_UPDATE | 0 mode | `GBC: Message/Decoder/NoiseControlUpdateDecoder.cs` |
| 129 | AMBIENT_MODE_UPDATED | 0 enabled | `GBC: Message/Decoder/AmbientModeUpdateDecoder.cs` |
| 161 | FIND_MY_EARBUDS_STOP (from device) | ringing stopped | `GBC: Message/SppMessageReceiver.cs` |

Placement values 0 disconnected, 1 wearing, 2 out of ear, 3 in case, 4 case closed;
noise modes 0 off, 1 noise reduction, 2 ambient (`GBC: Model/Constants.cs`). The buds
push 97 on connect and on state changes (`GBC: App.axaml.cs`, `OnExtendedStatusUpdate`).

## Messages written

| ID | Name | Payload | Models | Source |
| --- | --- | --- | --- | --- |
| 120 | NOISE_CONTROLS | mode byte | Pro and newer | `GBC: Interface/ViewModels/Pages/NoiseControlPageViewModel.cs` |
| 128 | SET_AMBIENT_MODE | bool | Buds+ | same |
| 152 | SET_NOISE_REDUCTION | bool | Buds Live | same |
| 132 | AMBIENT_VOLUME | level byte | models listing a plain ambient volume | `GBC: .../AmbientCustomizePageViewModel.cs` |
| 134 | EQUALIZER | 0 off, else preset index + 1 | Buds+ and newer | `GBC: Message/Encoder/SetEqualizerEncoder.cs` |
| 144 | LOCK_TOUCHPAD | simple: locked bool. Advanced: touch enabled, single, double, triple, hold, then double-tap-call and hold-call where supported | per revision rule | `GBC: Message/Encoder/LockTouchpadEncoder.cs`, `.../TouchpadPageViewModel.cs` |
| 160 / 161 | FIND_MY_EARBUDS_START / STOP | empty | Buds+ and newer | `GBC: .../FindMyBudsPageViewModel.cs` |

The advanced touch byte read in 97 is: bit 0 hold, 1 triple, 2 double, 3 single, 4
double-tap for calls, 5 hold for calls, 6 swipe, 7 set when touch is not locked.

## Revision rules (from per-model specs)

Buds2: advanced touch lock from revision 4, call bits from 7, charging bits from 10.
Buds2 Pro, Buds3, Buds3 Pro, Buds4, Buds4 Pro: all three unconditionally. Buds Pro and
older: none. Ambient volume maxima: Buds+ 2, Pro 3, Buds2/3/4 2, Buds4 Pro 4. Buds2 Pro
and Buds3 Pro list no plain ambient volume. Source: `GBC: Model/Specifications/*DeviceSpec.cs`.

## Deliberately not used

Firmware/debug/factory/FOTA/reset messages, MANAGER_INFO (upstream sends it after each
status report; we have not shown it is needed and do not impersonate a phone), custom EQ
tables, adaptive noise mode (no upstream model enables it), touch gesture reassignment,
spatial audio, and the alternate "SMEP" framing. Firmware version is not decoded because
the only upstream decoder relies on a debug request.
