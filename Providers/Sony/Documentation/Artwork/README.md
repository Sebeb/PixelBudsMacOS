# Sony artwork evidence

## Current component artwork (0.1.5)

All 20 confirmed earbud models now supply separate 512-pixel left, right and case
photographs. Their batteries use the shared component layout. The source ledger
is `../../Resources/Artwork/ComponentSources.json`; each entry records source URLs,
input hashes and the three exported hashes. See the [complete audit](../../../../Documentation/Artwork/README.md)
for preparation, projection limits and verification. No new AI image generation
was used for these component assets.

WH-1000XM4C, WH-H810 and WH-H910N now use single-headset manufacturer cutouts
instead of color overview compositions. Their raw input ledger is
`../../Resources/Artwork/HeadsetSources.json`; the existing `Sources.json` records
the resulting product image and the new original source.

[Sheet 1](components-1.png), [sheet 2](components-2.png) and [sheet 3](components-3.png)
show every earbud set in popup order, plus enlarged and 18-pixel status symbols,
in both appearances. Silicone-tip icons now keep clear space between tip and
body; ring and clip models retain their actual openings. Unknown identities
continue to use neutral placeholders. Hardware verification remains unchanged.

## Previous whole-product audit (0.1.4)

Sony extension 0.1.4 replaces every confirmed-model popup image with a transparent
PNG. All 41 previous assets had visible backgrounds: 38 were fully opaque and
three had transparent padding around opaque white photographs. PNG alpha presence
alone did not establish a valid cutout.

## Sources and provenance

`../../Resources/Artwork/Sources.json` identifies each exact model, official Sony
source page, image URL, original source SHA-256, byte count and dimensions. Its
`sha256`, `bytes` and `dimensions` describe the bundled edited output instead.
Every image was individually inspected before editing and extracted with the
built-in OpenAI `image_gen` tool using `transparent_background: true`. No manual
raster background removal or thresholding was used. Sony retains the photograph
copyright; no open-source artwork license is asserted.

Official Sony gallery front photographs were selected for WH-1000XM2, XM3, XM4,
XM5, XM6, CH520, CH700N, CH720N, H800, XB700, XB900N, XB910N and ULT900N.
Their complete headbands and product proportions come from those actual images.
Other models retain their source perspective. WH-H900N's apparent front option
was a half-product crop and was rejected. No missing projection was synthesized.
WH-1000XM4C originally retained the three exact side views supplied by its official source; 0.1.5 replaces that overview with a manufacturer front view.
WH-H810 and WH-H910N originally retained their official multi-color compositions; 0.1.5 replaces them with single-headset manufacturer views.

All intermediate Sony CDN `png-alpha` conversions of the Japanese JPEG assets
were rejected: they merely padded white photographs with alpha. None are bundled.

Fourteen headset status SVGs now follow the official frontal photographs with
inward cup angles, different band/yoke thicknesses and model proportions. XM4
uses broad integrated yokes; XM5 uses a slender band and exposed stems. Model-specific earbud, ring, clip, case and microphone silhouettes are retained,
with the SP800N/SP900 sport profiles refined against their source photos.
The LinkBuds UC models intentionally share the same physical earbud geometry.
Status SVGs remain 24-point monochrome templates, rendered at 18 points by the host.

## Presentation and identity rules

Known headset profiles use one component photo. Known earbud profiles declare
individual component photos and retain the whole-product profile photo as fallback
metadata. The shared host places the case between the buds, exchanges the two bud
images for popup presentation, and keeps batteries attached to their component
IDs. Every battery component retains its own template status silhouette.

`Catalog.components(headset:caseBattery:model:)` uses confirmed identity only for
appearance. Discovery controls topology and case availability. Missing identity,
or a discovered topology inconsistent with the catalog form factor, keeps neutral
component artwork. Runtime integration passes confirmed identity when applying
discovered topology. Representative photo color does not identify the connected
device's actual color or change its capabilities.

Sony's regional WF-C700 filename belongs to the confirmed WF-C700N product page.
Product-name slugs such as LinkBuds, ULT WEAR and INZONE H9 II resolve through
official model pages, without substituting neighboring models. Source photographs
are not covered by libmdr's or fmt's MIT licenses; no redistribution permission is
asserted by this repository.

WH-1000XM4C follows the retained classic XM4 physical design Sony describes and
depicts, which justifies the related status geometry. LinkBuds UC shares the
original LinkBuds earpiece and case geometry, which justifies its identical status
files. Its USB transceiver is not a battery component. Left/right icons mirror a
consistent simplified projection rather than claiming precision mechanical views.

WF-SP800N and WF-SP900 use elongated angled bodies, visible silicone tips and
rounded sport-support projections from their actual photographs. The SP900 body
is narrower and longer; the SP800N has a broader rounded housing. Their supports
are short curved projections rather than pointed leaf shapes.

## Native verification

The five `sony-*.png` sheets cover every model. Each row shows the product against
a checker and dark background, followed by enlarged 72-point and exact 18-point
status silhouettes in black and white. They are generated by:

```sh
swift Providers/Sony/Scripts/render-artwork.swift Providers/Sony/Resources Providers/Sony/Documentation/Artwork
```

The fixture uses AppKit's native PNG/SVG decoding and preserves photo aspect ratio.
It draws status artwork into an independent bitmap before tinting to avoid
context-dependent lazy-image compositing. All sheets were visually inspected.
White/light product surfaces, LinkBuds ring openings, gaps between multiple
products and complete headband openings remain visible and correctly transparent.

Verification completed with 24 passing Sony package tests and a successful
`Scripts/build-manufacturer-extensions.sh --sony --debug --test` run. The packaged
helper is universal arm64/x86_64, ad hoc signed, and passes its bundled SDK
handshake/EOF check. Release trust and notarization remain separate.

The Sony package tests verify every resource, product/source hashes, 18-point
status rendering, cutout alpha occupancy, retained light materials and a known
LinkBuds opening. Alpha occupancy samples the image interior so transparent
padding around a white rectangle cannot pass. It is a regression guard alongside
visual inspection, not proof of segmentation quality by itself.

These fixture renders do not establish behavior in a running host application or
physical-device support. No application lifecycle or Bluetooth actions were taken.
Host packaging and actual popup checks belong to the integrating parent agent.

## Editing prompt set

Each call edited one distinct model image. The prompts below interpolate `MODEL`
with the exact model code. Invariants were preserved rather than requesting new
product geometry. All calls used actual transparent output.

For the first five frontal models, XM2 through XM6:

> Use case: background-extraction. Edit target: exact Sony MODEL official frontal product photograph supplied. Remove only white background to true transparent alpha, including the entire empty opening inside the headband and between cups. Preserve exact front projection, complete headband outline, cup angles, hinges, proportions, black material, logos and all product edges. Do not redesign or change pose. No shadows, background or white rectangle. One transparent cutout.

For CH520, CH700N, CH720N and H800 frontal photos:

> Use case: background-extraction. Edit target: exact Sony MODEL official frontal photograph supplied. Remove only white background to actual transparent alpha, including empty headband opening and spaces between cups. Preserve exact front projection, cup angles, complete headband, hinges, proportions, colors, textures, logos, all edges. White/light device surfaces remain opaque. Do not redesign, change pose or add shadows. One transparent product cutout.

For XB900N, XB910N and ULT900N frontal photos:

> Use case: background-extraction. Exact Sony MODEL supplied official frontal photograph. Remove only white background and empty headband opening to true transparent alpha. Preserve exact frontal projection, inward cup angles, hinges, complete headband, all product edges, proportions, black material and logos. Do not redesign product, change pose or add shadow. One transparent cutout.

For XB700's frontal photo:

> Use case: background-extraction. Exact Sony WH-XB700 supplied official front photograph. Remove only white background to true transparent alpha, including entire empty headband opening and space between cups. Keep exact original frontal geometry, headband, yokes, inward cup angles, cushion texture, materials, complete edges and proportions. No redesign, shadow or background.

For WF-1000X, WF-1000XM3/4/5 and the LinkBuds models:

> Use case: background-extraction. Edit target: exact Sony MODEL manufacturer photograph supplied. Remove only white background to actual transparent alpha, including all internal ring openings, loops and space between separate items. Preserve every exact supplied product and accessory, perspective, proportions, colors, textures, logos, ear tips and edges. White/light device material must stay opaque. Do not invent geometry, change projection, rearrange products or add shadows. Output one clean transparent cutout.

For WF-1000XM6 and WH-1000XX:

> Use case: background-extraction. Edit target: exact Sony MODEL manufacturer photograph supplied. Remove only white background to actual transparent alpha, including all openings inside the product. Preserve exact product, perspective, proportions, color, texture, logos, hinges, ear tips and all edges. Keep white/light device material opaque. Do not invent geometry, change projection or add shadows. Output one transparent cutout of the complete supplied product.

For the C-series earbuds, WF-H800 and WH-H810:

> Use case: background-extraction. Edit target: exact Sony MODEL manufacturer photograph supplied. Remove only white background to actual transparent alpha, including all openings inside headbands and space between separate items. Preserve every exact supplied product, perspective, proportions, colors, textures, logos, hinges, ear tips and edges. White/light device material must stay opaque. Do not invent geometry, change projection, rearrange products or add shadows. Output one clean transparent cutout.

WH-H900N used the same wording below, with the explicit loop preservation clause,
as did WH-H910N, WF-SP700N/800N/900, WF-G700N:

> Use case: background-extraction. Edit target: exact Sony MODEL manufacturer photograph supplied. Remove only white background to actual transparent alpha, including all openings inside headbands, loops and space between separate items. Preserve every exact supplied product, perspective, proportions, colors, textures, logos, hinges, ear tips and edges. White/light device material must stay opaque. Do not invent geometry, change projection, rearrange products or add shadows. Output one clean transparent cutout.

For WH-1000XM4C:

> Use case: background-extraction. Edit target: exact Sony WH-1000XM4C photograph supplied. Remove all three colored rectangular background panels to actual transparent alpha. Preserve the three exact side-view headphone products, original composition and perspective, black, lavender and white materials, all logos, contours and complete product detail. Keep white/light product surfaces fully opaque. Do not invent geometry or add headbands that were not visible. No replacement background, shadows or white rectangles.

For CH530, CH730N and G910N:

> Use case: background-extraction. Exact Sony MODEL supplied photo. Remove the white rectangular background and empty headband openings to genuine transparent alpha. Keep complete original exact headphones, microphone if present, perspective, shape, all edges, materials, proportions and logos unchanged. Do not invent geometry or change projection. No shadow or replacement background. One transparent product cutout.
