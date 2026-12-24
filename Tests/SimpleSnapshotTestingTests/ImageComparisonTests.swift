import Testing
import UIKit
@testable import SimpleSnapshotTesting

func sample(_ color: UIColor, width: Int = 64, marker: Bool = false) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: width, height: 64), format: format).image { ctx in
        color.setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: 64))
        if marker {
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 11, y: 20, width: 3, height: 4))
        }
    }
}

@Test func pixelsIgnorePointScaleAndPreserveOrientation() throws {
    let original = sample(.white, width: 80, marker: true)
    let source = try #require(original.cgImage)
    let pixels = try Pixels(original)
    let scaled = try Pixels(UIImage(cgImage: source, scale: 2, orientation: .up))
    #expect(pixels.bytes == scaled.bytes)
    let rotated = try Pixels(UIImage(cgImage: source, scale: 2, orientation: .right))
    #expect(rotated.size == CGSize(width: 64, height: 80))
    let decoded = try Pixels(png: rotated.png())
    #expect(decoded.bytes == rotated.bytes)
}

@Test func differenceOnlyHighlightsChangedPixels() throws {
    let original = try Pixels(sample(.white))
    let actual = try Pixels(sample(.white, marker: true))
    let difference = try actual.difference(from: original)
    #expect(difference.count == 12)
    let rendered = try Pixels(png: difference.png)
    let start = (64 * 20 + 11) * 4
    #expect(Array(rendered.bytes[start..<(start + 4)]) == [255, 0, 128, 255])
    #expect(rendered.bytes[0] < 255)
}

@Test func pngRoundTripPreservesTransparency() throws {
    let original = try Pixels(sample(.red.withAlphaComponent(0.4), marker: true))
    let decoded = try Pixels(png: original.png())
    #expect(original.bytes == decoded.bytes)
}

private func spatialChange(_ level: Int, _ rects: CGRect...) throws -> SpatialMetrics {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.preferredRange = .standard
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64), format: format)
    let image = renderer.image { ctx in
        UIColor.black.setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        UIColor(red: CGFloat(level) / 255, green: 0, blue: 0, alpha: 1).setFill()
        for rect in rects { ctx.fill(rect) }
    }
    return try Pixels(image).spatialMetrics(from: Pixels(sample(.black)))
}

@Test func spatialPeakAndLowContrastBoundaries() throws {
    let dot = CGRect(x: 63, y: 63, width: 1, height: 1)
    #expect(try spatialChange(80, dot).isTolerated)
    #expect(try !spatialChange(81, dot).isTolerated)
    #expect(try spatialChange(20, CGRect(x: 0, y: 0, width: 64, height: 64)).isTolerated)
}

@Test(arguments: [true, false])
func spatialRunsMustBeConsecutive(horizontal: Bool) throws {
    func line(_ start: Int, _ length: Int) -> CGRect {
        horizontal ? CGRect(x: start, y: 63, width: length, height: 1)
                   : CGRect(x: 63, y: start, width: 1, height: length)
    }
    let interrupted = try spatialChange(21, line(0, 16), line(33, 31))
    #expect(interrupted.longestRun == 31)
    #expect(interrupted.isTolerated)
    let continuous = try spatialChange(21, line(32, 32))
    #expect(continuous.longestRun == 32)
    #expect(!continuous.isTolerated)
}

@Test func spatialBlocksSlideAcrossTileBoundaries() throws {
    let rows = CGRect(x: 5, y: 6, width: 8, height: 4)
    let partial = CGRect(x: 5, y: 10, width: 7, height: 1)
    let outside = CGRect(x: 5, y: 18, width: 8, height: 1)
    let sparse = try spatialChange(21, rows, partial, outside)
    #expect(sparse.densestBlock == 39)
    #expect(sparse.isTolerated)
    let dense = try spatialChange(21, rows, partial, CGRect(x: 12, y: 10, width: 1, height: 1))
    #expect(dense.densestBlock == 40)
    #expect(!dense.isTolerated)
}
