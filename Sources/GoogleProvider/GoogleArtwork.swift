import HeadphoneCore

struct GoogleArtwork {
    let id: UInt32
    let name: String
    let modelID: String?
    let color: String?
    let left: String
    let caseUnit: String
    let right: String
    var variant: ArtworkVariant {
        ArtworkVariant(id: String(id), name: color ?? name, components: [
            .init(id: "left", popupArtwork: .init(path: left + ".png", accessibilityLabel: "Left")),
            .init(id: "case", popupArtwork: .init(path: caseUnit == "Unknown-Case" ? "Placeholder-Case.svg" : caseUnit + ".png", accessibilityLabel: "Case")),
            .init(id: "right", popupArtwork: .init(path: right + ".png", accessibilityLabel: "Right"))])
    }
    static let records: [Self] = [
        .init(id: 195735, name: "Pixel Buds Pro 2", modelID: "com.pixelbuds.google.pro2", color: "Hazel", left: "FastPair-1543bbdc94ecdaa7", caseUnit: "FastPair-76af7b8b0cb83da8", right: "FastPair-1ed0beed5ac4fdf3"),
        .init(id: 361213, name: "Pixel Buds", modelID: nil, color: "Quite Mint", left: "FastPair-b3b2c7de1f7b2cc0", caseUnit: "FastPair-f4c64cceba317af5", right: "FastPair-33e790ebad019234"),
        .init(id: 567679, name: "Pixel Buds Pro", modelID: "com.pixelbuds.google.pro", color: "Bay", left: "FastPair-4d88fbfdd4273c8e", caseUnit: "FastPair-427cdbfdacfedfec", right: "FastPair-1d7579df313427c9"),
        .init(id: 1884484, name: "Pixel Buds", modelID: nil, color: nil, left: "FastPair-e476ee19fd5e8d7a", caseUnit: "FastPair-f4c64cceba317af5", right: "FastPair-fe8a77fc15f1faa6"),
        .init(id: 3073403, name: "Pixel Buds Pro 2", modelID: "com.pixelbuds.google.pro2", color: "Peony", left: "FastPair-e244a751b76745e6", caseUnit: "FastPair-76af7b8b0cb83da8", right: "FastPair-908923af5f304be4"),
        .init(id: 4093248, name: "Pixel Buds A-Series", modelID: nil, color: "Charcoal", left: "FastPair-d0a8f57a23d08ca2", caseUnit: "FastPair-19836c916657b19d", right: "FastPair-eecd5bf0fddc873d"),
        .init(id: 6560812, name: "Pixel Buds", modelID: nil, color: nil, left: "FastPair-e476ee19fd5e8d7a", caseUnit: "FastPair-f4c64cceba317af5", right: "FastPair-fe8a77fc15f1faa6"),
        .init(id: 6865449, name: "Pixel Buds A-Series", modelID: nil, color: "Sea", left: "FastPair-95041e12995e8c8e", caseUnit: "FastPair-5bcd078401eb1b68", right: "FastPair-d1e61fb924eb5108"),
        .init(id: 7019620, name: "Pixel Buds", modelID: nil, color: nil, left: "FastPair-9f2534fdae0a9341", caseUnit: "FastPair-f4c64cceba317af5", right: "FastPair-cb9f3a031288ac35"),
        .init(id: 7265015, name: "Pixel Buds Pro", modelID: "com.pixelbuds.google.pro", color: "Charcoal", left: "FastPair-88edac88f7010f6e", caseUnit: "FastPair-427cdbfdacfedfec", right: "FastPair-eddc84abb32a3aef"),
        .init(id: 7441431, name: "Pixel Buds A-Series", modelID: nil, color: "Clearly White", left: "FastPair-4169badc61898076", caseUnit: "FastPair-76c5a9ac98b09cc3", right: "FastPair-b77ff2c8b890a4b1"),
        .init(id: 8895878, name: "Pixel Buds", modelID: nil, color: nil, left: "FastPair-b3b2c7de1f7b2cc0", caseUnit: "FastPair-f4c64cceba317af5", right: "FastPair-33e790ebad019234"),
        .init(id: 9135787, name: "Pixel Buds A-Series", modelID: nil, color: "Dark Olive", left: "FastPair-167ac89430721494", caseUnit: "FastPair-199bc1da2e831648", right: "FastPair-71b4658b552de78b"),
        .init(id: 9616317, name: "Pixel Buds", modelID: nil, color: "Almost Black", left: "FastPair-e476ee19fd5e8d7a", caseUnit: "FastPair-f4c64cceba317af5", right: "FastPair-fe8a77fc15f1faa6"),
        .init(id: 9895602, name: "Pixel Buds", modelID: nil, color: "Clearly White", left: "FastPair-6cd74538aa2efdf6", caseUnit: "FastPair-f4c64cceba317af5", right: "FastPair-33da70d24789ff24"),
        .init(id: 10148625, name: "Pixel Buds Pro", modelID: "com.pixelbuds.google.pro", color: "Lemongrass", left: "FastPair-55e3ceca11d4be7d", caseUnit: "FastPair-427cdbfdacfedfec", right: "FastPair-24d88d98233b35c4"),
        .init(id: 10999712, name: "Pixel Buds Pro", modelID: "com.pixelbuds.google.pro", color: "Porcelain", left: "FastPair-8c3567befe01005b", caseUnit: "FastPair-427cdbfdacfedfec", right: "FastPair-2a23fa6f1f5db5f0"),
        .init(id: 11341739, name: "Pixel Buds", modelID: nil, color: "Oh So Orange", left: "FastPair-9f2534fdae0a9341", caseUnit: "FastPair-f4c64cceba317af5", right: "FastPair-cb9f3a031288ac35"),
        .init(id: 12934265, name: "Pixel Buds Pro 2", modelID: "com.pixelbuds.google.pro2", color: "Porcelain", left: "FastPair-f4a71e518b76b0b0", caseUnit: "FastPair-76af7b8b0cb83da8", right: "FastPair-fbba0f95c9405cd3"),
        .init(id: 13921315, name: "Pixel Buds", modelID: nil, color: nil, left: "FastPair-6cd74538aa2efdf6", caseUnit: "FastPair-f4c64cceba317af5", right: "FastPair-33da70d24789ff24"),
        .init(id: 14298545, name: "Pixel Buds Pro 2", modelID: "com.pixelbuds.google.pro2", color: "Moonstone", left: "FastPair-6964e98305a1b367", caseUnit: "FastPair-76af7b8b0cb83da8", right: "FastPair-38057a5eeb01d04f"),
        .init(id: 15860238, name: "Pixel Buds Pro", modelID: "com.pixelbuds.google.pro", color: "Fog", left: "FastPair-96a8dad47b8d0779", caseUnit: "FastPair-427cdbfdacfedfec", right: "FastPair-072c059ed9ce0858"),
        .init(id: 16092647, name: "Pixel Buds Pro", modelID: "com.pixelbuds.google.pro", color: "Coral", left: "FastPair-d3c6ae37909aa8ff", caseUnit: "FastPair-427cdbfdacfedfec", right: "FastPair-1570f36f3b00a206"),
        .init(id: 16456173, name: "Pixel Buds Pro 2", modelID: "com.pixelbuds.google.pro2", color: "Wintergreen", left: "FastPair-699c223a2bda8a87", caseUnit: "FastPair-76af7b8b0cb83da8", right: "FastPair-22ba17b647dc788b"),
    ]
}
