import CoreGraphics
import Foundation
import ImageIO

struct Pair: Decodable {
    let left: String
    let right: String
}

struct Pixels {
    let width: Int
    let height: Int
    let bytes: Data

    init(_ path: String) throws {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
              ),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: path])
        }
        width = image.width
        height = image.height
        let rgba = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space, bitmapInfo: rgba),
              let buffer = context.data else {
            throw CocoaError(.fileReadTooLarge, userInfo: [NSFilePathErrorKey: path])
        }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        bytes = Data(bytes: buffer, count: width * height * 4)
    }

    // Match SimpleSnapshotTesting's spatial comparison without depending on UIKit.
    func compare(to reference: Pixels) throws -> SpatialMetrics {
        guard width == reference.width, height == reference.height else {
            throw NSError(domain: "Spatial", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Cannot compare images with different dimensions."
            ])
        }
        if bytes == reference.bytes { return SpatialMetrics(peak: 0, longestRun: 0, densestBlock: 0) }
        var vertical = [Int](repeating: 0, count: width)
        var columns = [UInt8](repeating: 0, count: width)
        var peak = 0, longestRun = 0, densestBlock = 0
        bytes.withUnsafeBytes { (current: UnsafeRawBufferPointer) in
            reference.bytes.withUnsafeBytes { (previous: UnsafeRawBufferPointer) in
                for y in 0..<height {
                    var horizontal = 0, block = 0
                    for x in 0..<width {
                        let offset = (y * width + x) * 4
                        var delta = 0
                        for channel in offset..<(offset + 4) {
                            delta = max(delta, abs(Int(current[channel]) - Int(previous[channel])))
                        }
                        peak = max(peak, delta)
                        let changed = delta > 20
                        horizontal = changed ? horizontal + 1 : 0
                        vertical[x] = changed ? vertical[x] + 1 : 0
                        longestRun = max(longestRun, horizontal, vertical[x])

                        // One byte per column holds the last eight rows, including the current one.
                        columns[x] = (columns[x] << 1) | (changed ? 1 : 0)
                        block += columns[x].nonzeroBitCount
                        if x >= 8 { block -= columns[x - 8].nonzeroBitCount }
                        densestBlock = max(densestBlock, block)
                    }
                }
            }
        }
        return SpatialMetrics(peak: peak, longestRun: longestRun, densestBlock: densestBlock)
    }
}

struct SpatialMetrics: Encodable {
    let peak: Int
    let longestRun: Int
    let densestBlock: Int
    let isTolerated: Bool

    init(peak: Int, longestRun: Int, densestBlock: Int) {
        self.peak = peak
        self.longestRun = longestRun
        self.densestBlock = densestBlock
        isTolerated = peak <= 80 && longestRun < 32 && densestBlock < 40
    }
}

do {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    let pairs = try JSONDecoder().decode([Pair].self, from: input)
    var results = [SpatialMetrics]()
    for pair in pairs {
        do {
            let metrics = try autoreleasepool {
                try Pixels(pair.left).compare(to: Pixels(pair.right))
            }
            results.append(metrics)
        } catch {
            fputs("\(pair.left) / \(pair.right): ", stderr)
            throw error
        }
    }
    FileHandle.standardOutput.write(try JSONEncoder().encode(results))
} catch {
    fputs("Spatial comparison: \(error.localizedDescription)\n", stderr)
    exit(1)
}
