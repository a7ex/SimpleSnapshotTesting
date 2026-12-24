import UIKit

enum SnapshotMode: String, Encodable {
    case normal, record, readOnly

    init(record: Bool, environment: [String: String] = ProcessInfo.processInfo.environment) {
        let isCI = ["CI", "GITLAB_CI", "GITHUB_ACTIONS"].contains { key in
            let value = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return value == "true" || value == "1"
        } || environment["JENKINS_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false

        if isCI || environment["SNAPSHOT_READ_ONLY"]?.lowercased() == "true" {
            self = .readOnly
        } else if record || environment["SNAPSHOT_RECORD"]?.lowercased() == "true" {
            self = .record
        } else {
            self = .normal
        }
    }
}

struct SnapshotReport: Encodable {
    let name: String
    let site: String
    let mode: SnapshotMode
    let comparison: SnapshotComparison
    let currentEnvironment: SnapshotEnvironment
    var referencePath: String?
    var referenceEnvironment: SnapshotEnvironment?
    var environmentChanges: [String] = []
    var actualSize: CGSize?
    var referenceSize: CGSize?
    var differentPixels: Int?
    var differentPercent: Double?
    var spatialMetrics: SpatialMetrics?
    var reason = ""

    var message: String {
        var lines = ["Snapshot '\(name)' failed: \(reason)"]
        if let referencePath { lines.append("Reference: \(referencePath)") }
        if let differentPixels, let differentPercent {
            lines.append("Changed pixels: \(differentPixels) (\(String(format: "%.5f", differentPercent))%)")
        }
        if let spatialMetrics { lines.append(spatialMetrics.summary) }
        if referenceEnvironment == nil && referenceSize != nil {
            lines.append("Reference has no readable environment metadata.")
        } else if !environmentChanges.isEmpty {
            lines.append("Environment differences (reference -> current):")
            lines.append(contentsOf: environmentChanges)
        }
        return lines.joined(separator: "\n")
    }
}

enum SnapshotResult {
    case identical, created, recorded
    case tolerated(SpatialMetrics)
    case failed(SnapshotReport, [String: Data])
}

struct SnapshotEngine {
    let storage: ReferenceStorage
    let mode: SnapshotMode
    var comparison: SnapshotComparison = .spatial

    func check(_ image: UIImage, name: String, site: String, environment: SnapshotEnvironment) -> SnapshotResult {
        var report = SnapshotReport(name: name, site: site, mode: mode, comparison: comparison,
                                    currentEnvironment: environment)
        var actual: Pixels?
        var reference: Pixels?
        var original: Data?
        do {
            let pixels = try Pixels(image)
            actual = pixels
            report.actualSize = pixels.size
            return try storage.withReference(named: name, site: site) { url in
                report.referencePath = url.path
                guard let data = try storage.read(url) else {
                    guard mode != .readOnly else { throw SnapshotError("Missing reference in read-only mode.") }
                    try storage.write(pixels.png(environment: environment), to: url)
                    return .created
                }
                let previous = try Pixels(png: data)
                reference = previous
                report.referenceSize = previous.size
                guard previous.size != pixels.size || previous.bytes != pixels.bytes else { return .identical }
                original = data
                var candidate = pixels
                if previous.size == pixels.size, let comparable = try previous.matchingUIKitPNG(for: image),
                   comparable.size == previous.size {
                    if previous.bytes == comparable.bytes { return .identical }
                    candidate = comparable
                    actual = candidate
                }
                if mode == .record {
                    try storage.write(pixels.png(environment: environment), to: url)
                    return .recorded
                }
                guard previous.size == pixels.size else {
                    throw SnapshotError("Pixel dimensions differ: \(previous.image.width) x \(previous.image.height) "
                                        + "-> \(pixels.image.width) x \(pixels.image.height).")
                }
                guard comparison == .spatial else { throw SnapshotError("Pixels differ.") }
                let metrics = try candidate.spatialMetrics(from: previous)
                report.spatialMetrics = metrics
                guard metrics.isTolerated else { throw SnapshotError("Spatial tolerance exceeded.") }
                if mode == .normal {
                    try storage.write(pixels.png(environment: environment), to: url)
                }
                return .tolerated(metrics)
            }
        } catch {
            report.reason = error.localizedDescription
            return failure(report, original: original, reference: reference, actual: actual)
        }
    }

    private func failure(_ initial: SnapshotReport, original: Data?, reference: Pixels?,
                         actual: Pixels?) -> SnapshotResult {
        var report = initial
        var attachments: [String: Data] = [:]
        attachments["reference.png"] = original
        if let original, let previous = SnapshotEnvironment.read(from: original) {
            report.referenceEnvironment = previous
            report.environmentChanges = report.currentEnvironment.changes(from: previous)
        }
        if let actual {
            do {
                attachments["failed.png"] = try actual.png(environment: report.currentEnvironment)
                if let reference, reference.size == actual.size {
                    let diff = try actual.difference(from: reference)
                    attachments["difference.png"] = diff.png
                    report.differentPixels = diff.count
                    let total = actual.image.width * actual.image.height
                    report.differentPercent = 100 * Double(diff.count) / Double(total)
                }
            } catch {
                report.reason += " \(error.localizedDescription)"
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        attachments["comparison.json"] = try? encoder.encode(report)
        return .failed(report, attachments)
    }
}
