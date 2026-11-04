# Samsung product artwork

The ten mainline Galaxy Buds models have exact-model Samsung product photographs and provider-owned, hand-authored SVG status silhouettes. FE and Core are outside this catalog's scope. Unconfirmed service families retain neutral placeholders. Artwork is presentation metadata and does not establish identity, capability support or hardware verification.

## Sources and attribution

[The source ledger](../../Resources/Artwork/sources.json) records the manufacturer product/support page, exact image URL, local filename and SHA-256 for each photograph. Images were downloaded on 2026-11-04 using Samsung's original PNG delivery preset, without local pixel edits. Photographs are copyright Samsung Electronics and retain their existing rights; public availability is not a claim of an open-source license or redistribution permission. This repository's code license does not relicense these photographs. Review distribution rights before publishing them.

Buds, Buds+, Buds Live, Buds Pro and Buds2 use official pair views. Buds2 Pro, Buds3, Buds3 Pro, Buds4 and Buds4 Pro use official charging-case product views. The Buds Pro source includes a white backdrop; it is preserved rather than artificially removed. These are representative verified colors, not live color identification.

The status SVGs are new vector drawings informed by those manufacturer references, simplified to filled monochrome shapes with transparent apertures. Original Buds and Buds+ preserve their winged bodies; Live preserves the bean shape; Pro, Buds2 and Buds2 Pro use their respective rounded shells; Buds3 and Buds4 use distinct stem shapes with Pro ear tips. The left/right glyphs mirror the simplified silhouette, not photographs. Case icons simplify the pill, rounded-square and stem-generation case forms and are not engineering drawings. All SVGs declare a native 24 x 24 size and use template rendering.

## Presentation

Known models set a single non-template `profile.popupArtwork` photo. Their component `popupArtwork` references are nil, allowing the host's shared product-hero layout to render the photograph once above battery rows. Each component retains its own template `menuBarArtwork`. Never assign a pair or complete product photo to each component slot.

## Verification

[The contact sheet](contact-sheet.png) shows every model's product photo and all thirty icons rendered through AppKit at 18 px. Each icon appears at native size and at 3x nearest-neighbor scale for inspection. Every model was visually inspected. This validates resource decoding and design readability, not the parent-owned popup layout or physical hardware behavior.

`ArtworkTests` checks ten-model coverage, unique product references, distinct model earbud SVGs, component references, native image decoding, template flags, the single-hero contract, neutral family fallbacks and source-image checksums. Existing manifest tests validate regenerated resource drift and all artwork reference paths. Provider packaging checks the assembled helper and IPC handshake.

Validation on 2026-11-04: `swift test --package-path Providers/Samsung` passed all 32 XCTest cases (15 provider and 17 protocol). `Scripts/build-manufacturer-extensions.sh --samsung --debug` passed, producing an arm64/x86_64 helper bundle with signature verification and the packaged-helper handshake check. The initial test run caught expected stale generated manifest references; regeneration resolved it. The final working tree was clean after committing. Host layout verification belongs to the integrating change.
