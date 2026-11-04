# Sony product artwork

All 41 confirmed WH/WF catalog models have exact-model Sony product photography and provider-owned, hand-authored monochrome SVG status artwork. Unconfirmed MDR families keep neutral placeholders. Artwork does not assert runtime capability or physical-device verification.

## Sources and attribution

[Sources.json](../Resources/Artwork/Sources.json) records the original manufacturer page, exact downloaded image URL including format/size parameters, gallery API where available, SHA-256 digest, dimensions, transparency, presentation and attribution for every photo. Sony retains copyright in its product photographs. These photographs are not covered by libmdr's or fmt's MIT licenses, and no open-source artwork license or redistribution permission is asserted.

Images are original manufacturer-served bytes. No raster background removal, compositing, recoloring, generated product imagery or identity reconstruction was performed. Sony Japan's official product gallery supplied most images. The newest models use original Sony Scene7 gallery imagery. WH-1000XM4C and WH-1000XX use Sony UK product pages and their linked CDN images.

WH-CH530, WH-CH730N and WH-G910N have real source alpha. Other images retain their original opaque backdrops, including WH-1000XM4 and WH-1000XM5. Merely asking Scene7 for `fmt=png-alpha` does not establish transparency. The recorded `hasTransparency` field comes from the downloaded alpha channel. WH-1000XM4C retains Sony's three-color product overview. WH-H810 and WH-H910N retain Sony's whole-device color overviews because the available clean single-color images crop the product to an earcup and short headband section. These overview products are never treated as battery components.

The color depicted is a catalog representative, not a claim about the connected device's actual color. Sony's regional WF-C700 filename is retained in provenance for the confirmed WF-C700N page. Product-name slugs such as LinkBuds, ULT_WEAR and INZONE_H9II are resolved through their official product pages, without substituting a neighboring model.

## Status drawings

The filled, monochrome 24-point SVGs are original vector interpretations of verified product-gallery geometry, with open negative spaces rather than thin outline drawings. They were rendered by AppKit at 18 pixels and inspected in light and dark treatments. Charging-case references are recorded alongside the photos where available. Left and right icons mirror the same simplified projection; they are presentation silhouettes, not precision mechanical diagrams.

The WH-1000XM4 uses the older wide band and folding yoke; the XM5 uses its slim continuous arch and smoothly suspended cups. Open-ring LinkBuds, LinkBuds Open supports, Clip loops, sports fins, on-ear cups, large ULT cups and the INZONE boom remain visually distinct. WH-1000XM4C shares XM4 status geometry because Sony describes and depicts the retained classic design. LinkBuds UC shares the original LinkBuds earpiece and case geometry; its USB transceiver is not a battery component. These are the only exact model-to-model status file duplicates.

## Shared presentation contract

Known headset profiles use one component photo. Known earbuds profiles place the whole-product photograph in `ModelProfile.popupArtwork` and leave all component popup artwork nil. The shared host displays that photograph once above compact battery rows. The photograph is never repeated for left, right and case. Every battery component still supplies its own template status silhouette.

`Catalog.components(headset:caseBattery:model:)` accepts confirmed identity only to choose appearance. Discovery remains authoritative for topology and case availability. A missing identity, or a discovered topology that does not match the catalog form factor, keeps neutral component artwork. Runtime integration must pass the confirmed model when applying discovered topology.

## Visual evidence and validation

- [All 41 product photos](ArtworkProductContactSheet.jpg).
- [All model status silhouettes, enlarged and at 18 pixels in light/dark treatments](ArtworkStatusContactSheet.jpg).
- `ArtworkTests` verifies model-specific paths, native image decoding, popup single-photo references, discovery topology independence, XM4/XM5 separation and source-byte hashes.
- Sony's package tests and helper packaging validate resource references. Replay/IPC tests do not establish physical Bluetooth support.

No application lifecycle, Bluetooth, device, audio or hardware operations are needed to inspect these resources. The parent integration owns running-host popup validation.

Local validation: all 16 Sony package tests passed, including the four artwork tests. AppKit decoded all product and status resources. All model silhouettes were rendered and inspected at 18 pixels. A Paseo browser attempt to inspect Sony's source page timed out because its browser host did not register; source retrieval used the official page/CDN URLs and local native image inspection instead. This does not claim running-host UI verification.
