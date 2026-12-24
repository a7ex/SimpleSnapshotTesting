import Foundation

public enum SnapshotComparison: String, Sendable, Encodable {
    /// Tolerate minor rendering differences and update the reference unless read-only.
    case spatial
    /// Require identical normalized pixels.
    case exact
}

struct SpatialMetrics: Encodable {
    let peak: Int
    let longestRun: Int
    let densestBlock: Int

    var isTolerated: Bool {
        peak <= 80 && longestRun < 32 && densestBlock < 40
    }

    var summary: String {
        "Peak: \(peak) (max 80). Above 20: longest run \(longestRun) (max 31), "
            + "densest 8x8 block \(densestBlock) (max 39)."
    }
}

extension Pixels {
    func spatialMetrics(from reference: Pixels) throws -> SpatialMetrics {
        guard size == reference.size else { throw SnapshotError("Cannot compare different image sizes.") }
        let width = image.width
        var vertical = [Int](repeating: 0, count: width)
        var columns = [UInt8](repeating: 0, count: width)
        var peak = 0, longestRun = 0, densestBlock = 0

        bytes.withUnsafeBytes { (current: UnsafeRawBufferPointer) in
            reference.bytes.withUnsafeBytes { (previous: UnsafeRawBufferPointer) in
                for y in 0..<image.height {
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
