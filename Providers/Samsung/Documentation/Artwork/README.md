# Samsung product artwork

## Current component artwork (0.1.5)

All ten mainline models now supply separate left, right and case photographs.
`../../Resources/Artwork/ComponentSources.json` records exact source URLs, input
hashes and exported component hashes. Existing product photographs remain as
profile fallback metadata. The [complete audit](../../../../Documentation/Artwork/README.md)
describes preparation, provenance and native verification. No new AI image
generation was used for these component assets.

[Sheet 1](components-1.png) and [sheet 2](components-2.png) show popup photo order
and enlarged/native-size status symbols in both appearances. Silicone-tip models
use separate tips and bodies with clear space at 18 pixels. Buds Live, Buds3 and
Buds4 retain their open-fit forms. Left/right symbols use mirrored geometry.
Unconfirmed families retain neutral fallback artwork.

## Retained whole-product sources

The ten mainline Galaxy Buds models have exact-model Samsung product photographs and provider-owned, hand-authored SVG status silhouettes. FE and Core are outside this catalog's scope. Unconfirmed service families retain neutral placeholders. Artwork is presentation metadata and does not establish identity, capability support or hardware verification.

## Sources and attribution

[The source ledger](../../Resources/Artwork/sources.json) records the manufacturer product/support page, exact image URL, local filename and SHA-256 for each photograph. Original photographs use Samsung's PNG delivery preset. The initial download was 2026-11-04; five pair views were refreshed from the same exact-model Samsung galleries on 2026-11-06. `sha256` always identifies the shipped file. For the edited Buds Pro cutout, `sourceSHA256` separately identifies the downloaded original, and `edit` records the transformation. Photographs are copyright Samsung Electronics and retain their existing rights; public availability is not a claim of an open-source license or redistribution permission. This repository's code license does not relicense these photographs. Review distribution rights before publishing them.

All ten models now use front-facing pair views. Buds2 Pro, Buds3, Buds3 Pro, Buds4 and Buds4 Pro were replaced with official pair photographs linked from their exact-model product galleries, improving projection consistency with the status glyphs. Buds, Buds+, Buds Live and Buds2 retain their existing transparent pair photographs. The Buds Pro original had an opaque white rectangle inside transparent letterboxing. Built-in `image_gen` removed that backdrop on 2026-11-06; its generated alpha is preserved without manual raster editing. The cutout retains the silver shell, white tips and grille arrangement, but generative extraction is not a pixel-identical archival reproduction. These are representative source colors, not live color identification.

The status SVGs are new vector drawings informed by those manufacturer references, simplified to filled monochrome shapes with transparent apertures. Original Buds and Buds+ preserve their winged bodies; Live preserves the bean shape; Pro, Buds2 and Buds2 Pro use their respective rounded shells; Buds3 and Buds4 use distinct stem shapes with Pro ear tips. Buds Pro and Buds2 Pro now have smooth frontal shells, protruding tips and distinctive grille apertures; Buds3 has angular stems and Buds4 has rounded flat stems. Pro stem models retain their ear-tip bulges. The left/right glyphs mirror the simplified silhouette, not photographs, and their orientation does not assert physical left/right identification from the gallery image. Case icons simplify the pill, rounded-square and stem-generation case forms and are not engineering drawings. All SVGs declare a native 24 x 24 size and use template rendering.

## Presentation

Known models retain a non-template `profile.popupArtwork` photo and declare separate non-template component photos. The shared popup displays left, case and right columns, exchanges only the two bud images, and keeps each battery attached to its original component ID. Each component retains its own template `menuBarArtwork`. Never assign an entire pair photograph to a component slot.

## Verification

[The light contact sheet](contact-sheet-light.png) and [dark contact sheet](contact-sheet-dark.png) show every model's product photo and all thirty icons rendered through AppKit at 18 px. Each icon appears at native size and at 3x nearest-neighbor scale for inspection. Every photo and all thirty component glyphs were visually inspected in both appearances on 2026-11-06. Regenerate with `swift Providers/Samsung/Scripts/render-artwork.swift`. The renderer uses AppKit offscreen images and does not launch the host or access Bluetooth. This validates resource decoding and design readability, not the parent-owned popup layout or physical hardware behavior.

`ArtworkTests` checks ten-model coverage, unique product references, distinct model earbud SVGs, component references, native image decoding, template flags, the single-hero contract, neutral family fallbacks source-image checksums, edited-source provenance and actual exterior alpha. The alpha regression was first observed failing against the original Buds Pro backdrop, then passed with the cutout. Transparent file padding alone cannot satisfy it. Existing manifest tests validate regenerated resource drift and all artwork reference paths. Provider packaging checks the assembled helper and IPC handshake.

## Buds Pro extraction prompt

Tool: built-in `image_gen`, `transparent_background: true`. The accepted second result is shipped as `Resources/Artwork/BudsPro-Product.png`. The first result was rejected for a soft surrounding halo. The original manufacturer URL and digest remain in the source ledger.

> Use case: background-extraction. Precisely cut out the two Samsung Galaxy Buds Pro earbuds from the input photograph. Output a clean actual-alpha transparent PNG of ONLY those same two silver earbuds. Absolutely no glow, no halo, no shadow, no fading or translucent cloud surrounding the earbuds. All background pixels, including between the earbuds and outside their contours, must have alpha zero. Product interiors must stay opaque, including the white silicone tips and white reflections. Keep the original front view, proportions, grilles, metallic surfaces and placement. Do not beautify or redesign. This is a simple hard-edge product photo cutout for display on both white and dark UI backgrounds.

## Validation

`swift test --package-path Providers/Samsung` passed all 36 XCTest cases (19 provider, 17 protocol). `Scripts/build-manufacturer-extensions.sh --samsung --debug` passed universal arm64/x86_64 packaging, ad-hoc signature verification and the packaged-helper handshake test. `git diff --check` passed. Samsung is version 0.1.4 so the artwork update can replace an installed 0.1.3 package. No app lifecycle, Bluetooth, device writes, audio capture or privacy actions were performed. Root owns integration, host packaging and actual running-app verification. The contact sheets validate resource decoding and appearance, not live SwiftUI layout or physical-device behavior.


| Model | Photo audit | Status audit at 18 px, both appearances |
|---|---|---|
| Buds | Existing transparent official pair retained | Winged bodies and pill case retained |
| Buds+ | Existing transparent official pair retained | Winged bodies and pill case retained |
| Buds Live | Existing transparent official pair retained | Bean bodies and rounded-square case retained |
| Buds Pro | White rectangle removed using accepted imagegen cutout | Frontal shells, tip bulges and grille openings refined; case retained |
| Buds2 | Existing transparent official pair retained | Rounded shells and rounded-square case retained |
| Buds2 Pro | Official transparent pair replaces angled case view | Smooth shells, side tips and upper grille openings refined; case retained |
| Buds3 | Official transparent pair replaces upright case view | Angular stems aligned to frontal photo; case retained |
| Buds3 Pro | Official transparent pair replaces upright case view | Angular stems with tip bulges aligned to frontal photo; case retained |
| Buds4 | Official transparent pair replaces angled case view | Rounded flat stems aligned to frontal photo; case retained |
| Buds4 Pro | Official transparent pair replaces angled case view | Rounded flat stems with tip bulges aligned to frontal photo; case retained |
