# Official device component images

Retrieved 2026-11-04 from Google Fast Pair public release metadata and its Google-hosted image CDN. These are the component images supplied for Android/Fast Pair, not Google Store marketing crops or generated artwork. No account sign-in or user device data was used.

## Source and identity

The public model catalog was used only to locate model IDs: [WhisperPair model_ids.csv](https://github.com/KULeuven-COSIC/WhisperPair/blob/main/model_ids.csv). Google's own metadata response then confirmed each model name, variant, and component URL.

| Resource prefix | Generation | Google model ID | Google metadata name | Google variant | Appearance |
| --- | --- | --- | --- | --- | --- |
| `PixelBudsPro` | `gen1` | `7265015` (`0x6EDAF7`) | Pixel Buds Pro | A10 Carbon | Charcoal, original wingless Pro |
| `PixelBudsPro2` | `gen2` | `195735` (`0x02FC97`) | Pixel Buds Pro 2 | Dark Haze | Hazel, Pro 2 stabilizer |

Metadata endpoint: `https://nearbydevices-pa.googleapis.com/v1/device/{decimalModelID}?mode=MODE_RELEASE&key={publicClientKey}`. The public client key and request construction are published in [Google Nearby FastPairClientImpl](https://chromium.googlesource.com/external/github.com/google/nearby-connections/+/af790d0103ef64a77d47e152aa3dc453d8c8463e/fastpair/server_access/fast_pair_client_impl.cc). Only the read-only observed-device endpoint was queried.

The response field `device.trueWirelessImages` provides `leftBudUrl`, `caseUrl`, and `rightBudUrl`. Android defines these as left bud, charging case, and right bud imagery in [FastPairDeviceMetadata](https://android.googlesource.com/platform/prebuilts/fullsdk/sources/+/refs/heads/androidx-tv-material-release/android-34/android/nearby/FastPairDeviceMetadata.java). This establishes official Fast Pair provenance; no claim is made that every Android app version displays the same cached assets.

## Files

All six files retain the exact downloaded PNG bytes, including native alpha and original transparent margins. No crop, rescale, recoloring, background removal, mirroring, or repainting was performed. Each is 512 x 512 pixels, RGBA, with alpha ranging from 0 to 255. Buds are distinct source images for each side. Cases are open and empty. Google retains ownership of the original imagery.

Paths below are relative to `Sources/PixelBudsBar/Resources/`.

### `PixelBudsPro-Left.png`

- Metadata: model `7265015`, `leftBudUrl`.
- Source: https://lh3.googleusercontent.com/cnTKpC4ON81TYYKViWKk3TPwJzvqt6W460Fh6dNLeGlVoY_qFzhxohNEYaKoT4aqEkx1oz1QIWwI6hVqax_91VY
- SHA-256: `88edac88f7010f6e626c1508108b03660803210fb1eddc20770a0fae323b9d97`
- Size: 103,505 bytes; 512 x 512; RGBA PNG.

### `PixelBudsPro-Case.png`

- Metadata: model `7265015`, `caseUrl`.
- Source: https://lh3.googleusercontent.com/oxm9uEY9b06k0gadu9ZlMOulPx4Kt8iRrcXRuTVrFGLHxHpUiVH9PDq0XP3eDQqhxTR4aH3fSWs6z0yttCvt
- SHA-256: `427cdbfdacfedfecce965fe0b6b6231b7e91ddcacc24733c522de0eb05c5fd1e`
- Size: 235,852 bytes; 512 x 512; RGBA PNG.

### `PixelBudsPro-Right.png`

- Metadata: model `7265015`, `rightBudUrl`.
- Source: https://lh3.googleusercontent.com/k8KzCbfcE5XzCAet_uLDTtX7Z3Iyh4CADGGEcTUST0V_Rf8gM6wDfFbsiBX1rP1BVACIUZu67AbrI6N_dviX
- SHA-256: `eddc84abb32a3aef610358ab6d4761d8c7bc477b85087efe94ada5d63bdb74f5`
- Size: 102,393 bytes; 512 x 512; RGBA PNG.

### `PixelBudsPro2-Left.png`

- Metadata: model `195735`, `leftBudUrl`.
- Source: https://lh3.googleusercontent.com/3aIc4MVrNK-bHA_g2Jz4v_zzvKEN9kfogqBJgpQ-cS3b-r9y9im0Mzk9teMdpcOTHJrY8JTN_p6t-k79dhMTdw
- SHA-256: `1543bbdc94ecdaa7aa89e913f5bbc66b40064d627b923ac59d95efd02e18796b`
- Size: 342,705 bytes; 512 x 512; RGBA PNG.

### `PixelBudsPro2-Case.png`

- Metadata: model `195735`, `caseUrl`.
- Source: https://lh3.googleusercontent.com/qysZ-flDsLd0x2V4t4A1r2WX_bJXZoVWrl3bTLUSK1AitDBHc1s93Dxa9rrbBLF63r8tj8keLM3hGQ2BopwrpA
- SHA-256: `76af7b8b0cb83da81b80dbebf63c64cb61ef64166402dd7bd2bbf7cc7c65f696`
- Size: 78,717 bytes; 512 x 512; RGBA PNG.

### `PixelBudsPro2-Right.png`

- Metadata: model `195735`, `rightBudUrl`.
- Source: https://lh3.googleusercontent.com/jdUsfKAflE1VVy29t9dHF4BYLMxkuLpVTB2pSQvlwzfVPqdUxSusLKSMkyEho7jnq6f_ttWpgXCK5d-7q4Y5ZQ
- SHA-256: `1ed0beed5ac4fdf3ebff65c080ff90b02b25fe2c9a85abf434dc4474d93141f8`
- Size: 335,217 bytes; 512 x 512; RGBA PNG.

## Validation

All six PNGs were decoded and visually inspected individually. Alpha extrema and transparent corner pixels were checked. Combined size: 1,198,389 bytes, below 2 MiB. The different original margins are intentional; size and alignment belong to the consuming UI.

## Exact model and color catalog

`DeviceArtwork.json` now supplies 24 verified device entries by Fast Pair ID. The
tracked [source manifest](DEVICE_ARTWORK_SOURCES.json) records each decimal ID,
Google's metadata name and `displayName` variant, original component URLs, and
SHA-256 hashes. All downloaded bytes are unchanged. Identical image bytes share one
bundled file. The original six filenames remain for compatibility with existing
consumers; they must not be used as a default for an unidentified device.

The catalog seeds came from the public model list above, then every entry was
queried against Google's public release endpoint. The ID stream format is
specified in [Google Device information](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceinformation).
No undocumented Maestro hardware integer or serial-number convention was used
to infer color. Retail labels were compared with Google's
[Pro replacement colors](https://store.google.com/product/replacement_pixel_buds_pro_earbuds?hl=en-US),
[Pro 2 launch artwork](https://partnermarketinghub.withgoogle.com/brands/google-pixel-wearables/pixel-buds-pro-2/overview/),
[Moonstone announcement](https://blog.google/products-and-platforms/devices/pixel/new-for-pixel-buds-pro-2/),
and [A-Series launch](https://blog.google/products-and-platforms/products/pixel-buds/introducing-a-series/).
The mapping from internal variant names to retail labels was verified visually
against those official product images. Internal labels remain in the manifest.

Visual inspection found five released records whose images do not match the
claimed generation: `5912229`, `14187070`, `13165096` show older winged buds
under the Pro name; `381966` and `12686327` show first-generation Pro images
under Pro 2. They are excluded rather than misrepresented. The remaining 24
entries were inspected on contact sheets for each component and decoded at
512 x 512 in unit tests. A second case-specific inspection found that Moonstone
ID `14298545` supplies an original Pro case (identical bytes to the Pro case),
despite genuine Pro 2 Moonstone buds. That entry retains both authentic bud
images but sets the case to `Unknown-Case`, a neutral system symbol. The source
manifest records the rejected case asset under `componentExclusions`; it remains
bundled for the original Pro entries where it is correct.

The public catalog does not establish an ID/image mapping for every newer
variant (for example Olive Pro 2 or Buds 2a). These remain neutral when reported
with an unknown ID. We do not recolor a similar model or substitute a different
color. Manual choices are limited to verified retail artwork, and automatic
identity always takes precedence. A firmware that never supplies a model ID
requires the per-address Appearance fallback to show a verified color.
