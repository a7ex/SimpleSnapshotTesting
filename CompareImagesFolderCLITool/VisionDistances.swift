import Foundation
import Vision

struct Pair: Decodable {
    let left: String
    let right: String
}

func featurePrint(_ path: String, scale: VNImageCropAndScaleOption) throws -> VNFeaturePrintObservation {
    let request = VNGenerateImageFeaturePrintRequest()
    request.revision = VNGenerateImageFeaturePrintRequestRevision2
    request.imageCropAndScaleOption = scale
    let handler = VNImageRequestHandler(url: URL(fileURLWithPath: path), options: [:])
    try handler.perform([request])
    guard let observation = request.results?.first as? VNFeaturePrintObservation else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: path])
    }
    return observation
}

func distance(_ pair: Pair, scale: VNImageCropAndScaleOption) throws -> Float {
    let left = try featurePrint(pair.left, scale: scale)
    let right = try featurePrint(pair.right, scale: scale)
    var value: Float = 0
    try left.computeDistance(&value, to: right)
    return value
}

do {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    let pairs = try JSONDecoder().decode([Pair].self, from: input)
    let includeScaleFill = !CommandLine.arguments.contains("--scale-fit-only")
    var results = [[String: Float]]()
    for pair in pairs {
        do {
            let values = try autoreleasepool {
                var distances = try ["scaleFit": distance(pair, scale: .scaleFit)]
                if includeScaleFill {
                    distances["scaleFill"] = try distance(pair, scale: .scaleFill)
                }
                return distances
            }
            results.append(values)
        } catch {
            fputs("\(pair.left) / \(pair.right): ", stderr)
            throw error
        }
    }
    FileHandle.standardOutput.write(try JSONEncoder().encode(results))
} catch {
    fputs("Vision: \(error)\n", stderr)
    exit(1)
}
