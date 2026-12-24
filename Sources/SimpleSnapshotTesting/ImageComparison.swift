import ImageIO
import UIKit
import UniformTypeIdentifiers

struct SnapshotError: LocalizedError {
    let message: String
    var errorDescription: String? { message }

    init(_ message: String) {
        self.message = message
    }
}

struct Pixels {
    let image: CGImage
    let bytes: Data
    private let sourceIsDisplayP3: Bool
    var size: CGSize { CGSize(width: image.width, height: image.height) }

    init(_ input: UIImage) throws {
        if input.imageOrientation == .up, let source = input.cgImage {
            try self.init(source)
            return
        }
        guard input.size.width > 0, input.size.height > 0 else {
            throw SnapshotError("Empty snapshot.")
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = input.scale
        format.preferredRange = .standard
        let rendered = UIGraphicsImageRenderer(size: input.size, format: format).image { _ in
            input.draw(at: .zero)
        }
        guard let source = rendered.cgImage else { throw SnapshotError("Cannot render snapshot.") }
        try self.init(source)
    }

    init(png data: Data) throws {
        guard data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
              ),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw SnapshotError("Invalid reference PNG. Check the file and Git LFS checkout.")
        }
        try self.init(image)
    }

    private static let rgba = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

    private init(_ source: CGImage) throws {
        sourceIsDisplayP3 = source.colorSpace?.name == CGColorSpace.displayP3
        let width = source.width
        let height = source.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space, bitmapInfo: Self.rgba),
              let buffer = context.data else {
            throw SnapshotError("Cannot allocate RGBA pixel buffer.")
        }
        context.setBlendMode(.copy)
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let normalized = context.makeImage() else { throw SnapshotError("Cannot normalize image.") }
        image = normalized
        bytes = Data(bytes: buffer, count: width * height * 4)
    }

    func matchingUIKitPNG(for input: UIImage) throws -> Pixels? {
        // Reproduce UIKit's intermediate Display P3 rounding before converting both sides to sRGB.
        guard sourceIsDisplayP3, input.imageOrientation == .up,
              input.cgImage?.bitmapInfo.contains(.floatComponents) == true else { return nil }
        guard let data = input.pngData() else { throw SnapshotError("Cannot encode UIKit snapshot PNG.") }
        return try Pixels(png: data)
    }

    func png(environment: SnapshotEnvironment? = nil) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw SnapshotError("Cannot create PNG destination.")
        }
        var properties: [CFString: Any] = [:]
        if let environment {
            properties[kCGImagePropertyPNGDictionary] = [
                kCGImagePropertyPNGDescription: try environment.pngDescription()
            ]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw SnapshotError("PNG encoding failed.") }
        return data as Data
    }

    func difference(from reference: Pixels) throws -> (png: Data, count: Int) {
        guard size == reference.size else { throw SnapshotError("Cannot diff different image sizes.") }
        var output = reference.bytes
        var count = 0
        for offset in stride(from: 0, to: bytes.count, by: 4) {
            if bytes[offset] != output[offset] || bytes[offset + 1] != output[offset + 1]
                || bytes[offset + 2] != output[offset + 2] || bytes[offset + 3] != output[offset + 3] {
                count += 1
                output[offset] = 255
                output[offset + 1] = 0
                output[offset + 2] = 128
            } else {
                output[offset] /= 2
                output[offset + 1] /= 2
                output[offset + 2] /= 2
            }
            output[offset + 3] = 255
        }
        guard let provider = CGDataProvider(data: output as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let diff = CGImage(width: image.width, height: image.height, bitsPerComponent: 8,
                                 bitsPerPixel: 32, bytesPerRow: image.width * 4, space: space,
                                 bitmapInfo: CGBitmapInfo(rawValue: Self.rgba), provider: provider,
                                 decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let data = UIImage(cgImage: diff).pngData() else {
            throw SnapshotError("Cannot create difference image.")
        }
        return (data, count)
    }
}
