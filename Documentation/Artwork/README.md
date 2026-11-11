# Component artwork audit

The audit covers the 53 confirmed catalog models: two Google, ten Samsung and
41 Sony models. The Sony catalog includes 20 earbud models and 21 headsets.
Protocol verification and hardware support are unchanged by this artwork work.

All 30 Samsung/Sony earbud models now declare separate left, right and case
photographs. Their batteries use the component layout, with the case between the
buds. The shared popup exchanges the two bud photographs while keeping battery,
status and command identities intact. Providers publish canonical photo references.
Google's references now follow that same contract instead of pre-swapping them.

The Google audit checked all 24 retained visual records. Moonstone Pro 2 now uses
the existing Pro 2 white case photograph instead of a status placeholder. Those
visual records do not add support for older Pixel Buds protocols.

## Sources and preparation

Sony's regional galleries retain matching front views and separate cases for
discontinued models. Samsung's image servers retain the corresponding case
photographs. The exact sources, downloaded-byte hashes and output hashes live in
each provider's `Artwork/ComponentSources.json`. LinkBuds UC uses the original
LinkBuds' physical geometry in grey. Its USB transceiver is not a battery component.

LinkBuds S and the Buds Pro case use the named retailer's transparent product
photographs. The Buds Pro pair retains the previously documented background
extraction. Every other new earbud component comes directly from an actual
manufacturer cutout. No new AI product rendering, reflected lettering, inferred
geometry or background removal was used. Pair crops share one scale and retain
the original manufacturer views. The
LinkBuds Clip gallery mixes inner and outer projections. Its components use the
genuine unlettered outer view, reflected for the opposite side to achieve
symmetry without reversing any lettering or generating geometry. This exception
is recorded explicitly in its source ledger.

Three Sony headset overviews previously displayed several color variants above
one battery. WH-1000XM4C, WH-H810 and WH-H910N now show a single complete headset
from an original manufacturer PNG. Their preparation ledger is
`Providers/Sony/Resources/Artwork/HeadsetSources.json`.

`Scripts/prepare-component-artwork.swift` verifies the recorded input hashes,
trims transparent exterior padding and exports 512-pixel component canvases. It
does not segment backgrounds. Reflection is applied only when explicitly
recorded for an unlettered outside view. Populate a source cache with
the ledger's `file` names and exact recorded bytes, then run:

```sh
swift Scripts/prepare-component-artwork.swift Providers/Sony/Resources/Artwork/ComponentSources.json /path/to/source-cache
swift Scripts/prepare-component-artwork.swift Providers/Sony/Resources/Artwork/HeadsetSources.json /path/to/source-cache
swift Scripts/prepare-component-artwork.swift Providers/Samsung/Resources/Artwork/ComponentSources.json /path/to/source-cache
```

Photograph rights remain with the manufacturers and their respective owners.
The source records do not assert an open-source photograph license.

## Status symbols

Silicone-tip models use separate body and tip shapes with transparent clearance,
following the Pixel Buds template style. Both sides use mirrored vector geometry,
with explicit native 24-point dimensions. Open-fit Buds Live, Buds3, Buds4 and
Sony's ring/clip models retain their actual forms without invented silicone tips.
The existing headset silhouettes retain model-specific bands, yokes and cups.

Provider tests render tipped symbols at 18 pixels and require two disconnected
opaque regions. This checks that the gap survives native SVG rasterization.
The tests also check balanced bud dimensions, transparent component margins,
resource decoding, component topology and every exported file's recorded hash.

## Native visual evidence

The component sheets show popup photo order, enlarged status symbols and actual
18-pixel symbols in both appearances:

- [Sony sheets](../../Providers/Sony/Documentation/Artwork/README.md)
- [Samsung sheets](../../Providers/Samsung/Documentation/Artwork/README.md)
- Google visual records: [1](google-variants-1.png), [2](google-variants-2.png), [3](google-variants-3.png)
- Actual SwiftUI popup windows: [Sony XM5](sony-xm5-popup-dark.png), [Galaxy Buds3 Pro](samsung-buds3pro-popup-light.png)
- Final native refinements: [LinkBuds Clip](sony-clip-popup-dark.png), [WH-H910N](sony-h910n-popup-light.png)
- [Installed Sony 0.1.5 artwork in the running app catalog](installed-sony-catalog.png)

Generate the component sheets using:

```sh
swift Scripts/render-component-artwork.swift Providers/Sony/Resources Providers/Sony/Documentation/Artwork
swift Scripts/render-component-artwork.swift Providers/Samsung/Resources Providers/Samsung/Documentation/Artwork
```

`ProviderPopupArtworkTests` opens real native fixture windows for the catalog
profiles and captures both appearances, without opening Bluetooth sessions.
These captures establish native layout and artwork rendering, not physical-device
functionality. Paseo's browser tools were used to inspect manufacturer galleries;
native AppKit fixtures are necessary for the macOS UI because a browser cannot
render the host's SwiftUI/AppKit views.

The clean host build and test suite, both provider suites and universal app
packaging passed. The native fixture pass captured 106 popup windows across the
Sony and Samsung catalogs. After unlocking the desktop on 2026-11-11, the final
four-model native fixture retry passed with eight captures covering both
appearances. Clip symmetry and the three single-headset photographs were
visually checked in those final captures.

Sony was updated from 0.1.4 to 0.1.5 through the normal Extensions UI. Google
1.0.2 was installed by the bundled seed update. Samsung 0.1.5 remains available
as a packaged extension; its previous uninstalled state was preserved. The
running app's catalog rendered the installed Sony component artwork. A real
status-item click opened the WF-1000XM5 popup with separate inward-facing bud
photos, a centered case and a battery bar under each product image. No headphone
setting commands or independent Bluetooth probes were used for these checks.
