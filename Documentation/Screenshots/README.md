# README screenshot sources

Captured on 2026-12-01 from the repository's existing native fixture tests.
These are actual SwiftUI/AppKit windows, captured by macOS WindowServer.
The tests use synthetic state and open no headphone Bluetooth sessions.

| Files | Fixture | Data |
| --- | --- | --- |
| `pixel-buds-pro2-light.png`, `pixel-buds-pro2-dark.png` | `ProviderPopupArtworkTests/testNativeProviderPopupArtwork` | Google provider manifest and artwork, synthetic component batteries and a selected noise mode |
| `audio-light.png`, `audio-dark.png` | `AudioSettingsNativeTests/testIntegratedAudioPaneWithSpectrum` | Generic fixture profile with custom EQ, Clear Bass and a synthetic spectrum |

The README also uses existing Samsung and Sony captures documented in
[the artwork audit](../Artwork/README.md). None of these fixtures establishes
hardware support or verifies that a setting takes effect on a physical device.
Product-image provenance remains in the provider resource ledgers.

## Reproduce

From the repository root, on an unlocked macOS desktop with screen capture access:

```sh
./Scripts/build-app.sh
EQ_SETTINGS_EVIDENCE="$PWD/Documentation/Screenshots" \
  swift test --filter AudioSettingsNativeTests/testIntegratedAudioPaneWithSpectrum
PROVIDER_POPUP_RESOURCES="$PWD/build/GoogleExtension.app/Contents/Resources" \
PROVIDER_POPUP_EVIDENCE="$PWD/build/readme-google-captures" \
  swift test --filter ProviderPopupArtworkTests/testNativeProviderPopupArtwork
```

The Google test exports all declared profiles in both appearances. Copy
`com.pixelbuds.google.pro2-{light,dark}.png` from the output directory to
`pixel-buds-pro2-{light,dark}.png` here. Fixture windows establish layout without
requiring a connected device; they do not start the production app.
