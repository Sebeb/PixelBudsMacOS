#!/usr/bin/env swift
import AppKit
import CryptoKit

// Crop genuine manufacturer views without synthesizing geometry or removing
// backgrounds. A recorded mirror is reserved for an unlettered outside view.
struct Source: Codable {
    let page: String
    let url: String
    let file: String
    let sha256: String
}
struct Record: Codable {
    let model: String
    let pair: Source
    let caseUnit: Source?
    var split: Double?
    var singleProduct: Bool?
    var mirroredOutsideView: Bool?
}
enum ArtworkError: Error { case invalidSource(String) }

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    fatalError("Usage: swift Scripts/prepare-component-artwork.swift ComponentSources.json source-cache-directory")
}
let ledger = URL(fileURLWithPath: arguments[1])
let cache = URL(fileURLWithPath: arguments[2])
let records = try JSONDecoder().decode([Record].self, from: Data(contentsOf: ledger))
let output = ledger.deletingLastPathComponent()

func sourceImage(_ source: Source) throws -> CGImage {
    let data = try Data(contentsOf: cache.appendingPathComponent(source.file))
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    guard digest == source.sha256,
          let bitmap = NSBitmapImageRep(data: data), bitmap.hasAlpha,
          let image = bitmap.cgImage else { throw ArtworkError.invalidSource(source.file) }
    return image
}

func bounds(_ image: CGImage, region: CGRect) throws -> CGRect {
    let bitmap = NSBitmapImageRep(cgImage: image)
    var x0 = Int(region.maxX), y0 = Int(region.maxY), x1 = -1, y1 = -1
    for y in Int(region.minY)..<Int(region.maxY) {
        for x in Int(region.minX)..<Int(region.maxX) {
            if (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.02 {
                x0 = min(x0, x); y0 = min(y0, y); x1 = max(x1, x); y1 = max(y1, y)
            }
        }
    }
    guard x1 >= x0, y1 >= y0 else { throw ArtworkError.invalidSource("Empty component") }
    return CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
}

func save(_ image: CGImage, crop: CGRect, scale: CGFloat, name: String, mirrored: Bool = false) throws {
    guard let component = image.cropping(to: crop),
          let context = CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8,
              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw ArtworkError.invalidSource(name)
    }
    let size = CGSize(width: crop.width * scale, height: crop.height * scale)
    context.interpolationQuality = .high
    if mirrored {
        context.translateBy(x: 512, y: 0)
        context.scaleBy(x: -1, y: 1)
    }
    context.draw(component, in: CGRect(x: (512 - size.width) / 2, y: (512 - size.height) / 2,
                                      width: size.width, height: size.height))
    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
}

for record in records {
    let pair = try sourceImage(record.pair)
    if record.singleProduct == true {
        let crop = try bounds(pair, region: CGRect(x: 0, y: 0, width: pair.width, height: pair.height))
        try save(pair, crop: crop, scale: 440 / max(crop.width, crop.height), name: record.model + "-Product.png")
        print(record.model)
        continue
    }
    let split = CGFloat(record.split ?? 0.5) * CGFloat(pair.width)
    let left = try bounds(pair, region: CGRect(x: 0, y: 0, width: Int(split), height: pair.height))
    let right = try bounds(pair, region: CGRect(x: Int(split), y: 0, width: pair.width - Int(split), height: pair.height))
    // A shared scale preserves the manufacturer's equal-sized pair projection.
    let leftCrop = record.mirroredOutsideView == true ? right : left
    let scale = 440 / max(leftCrop.width, leftCrop.height, right.width, right.height)
    try save(pair, crop: leftCrop, scale: scale, name: record.model + "-Left-Product.png",
             mirrored: record.mirroredOutsideView == true)
    try save(pair, crop: right, scale: scale, name: record.model + "-Right-Product.png")
    guard let caseSource = record.caseUnit else { throw ArtworkError.invalidSource("Missing case: " + record.model) }
    let caseImage = try sourceImage(caseSource)
    let caseBounds = try bounds(caseImage, region: CGRect(x: 0, y: 0, width: caseImage.width, height: caseImage.height))
    try save(caseImage, crop: caseBounds, scale: 440 / max(caseBounds.width, caseBounds.height),
             name: record.model + "-Case-Product.png")
    print(record.model)
}
