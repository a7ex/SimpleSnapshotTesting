import Testing
import UIKit
@testable import SimpleSnapshotTesting

@MainActor
struct SnapshotEngineTests {
    private let root: URL
    private let storage: ReferenceStorage
    private let light: SnapshotEnvironment
    private var reference: URL { storage.directory.appendingPathComponent("Login.png") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        storage = ReferenceStorage(filePath: root.appendingPathComponent("LoginTests.swift").path)
        light = .current(image: sample(.white), traits: UITraitCollection(userInterfaceStyle: .light))
    }

    private func check(_ image: UIImage, mode: SnapshotMode = .normal,
                       comparison: SnapshotComparison = .spatial,
                       environment: SnapshotEnvironment? = nil, name: String = "Login",
                       site: String = "LoginTests.swift:20") -> SnapshotResult {
        SnapshotEngine(storage: storage, mode: mode, comparison: comparison).check(
            image, name: name, site: site, environment: environment ?? light
        )
    }

    @Test func metadataIsDiagnosticOnly() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let image = sample(.white)
        guard case .created = check(image) else {
            Issue.record("Expected new reference")
            return
        }
        let data = try Data(contentsOf: reference)
        #expect(SnapshotEnvironment.read(from: data) == light)
        var current = light
        current.iOS = "different"
        current.xcode = "other"
        current.appearance = "Dark"
        current.dynamicType = UIContentSizeCategory.accessibilityLarge.rawValue
        guard case .identical = check(image, environment: current) else {
            Issue.record("Environment changes alone must not fail the test")
            return
        }
        guard case let .failed(report, files) = check(sample(.white, marker: true), environment: current) else {
            Issue.record("Changed pixels must fail even when the OS changed")
            return
        }
        #expect(try Data(contentsOf: reference) == data)
        #expect(report.message.contains("Appearance: Light -> Dark"))
        #expect(report.environmentChanges.count == 4)
        #expect(report.differentPixels == 12)
        #expect(files["reference.png"] == data)
        let failed = try #require(files["failed.png"])
        #expect(SnapshotEnvironment.read(from: failed) == current)
        #expect(files["difference.png"] != nil)
        let json = try #require(files["comparison.json"])
        let properties = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(properties["environmentChanges"] as? [String] == report.environmentChanges)
        #expect(properties["comparison"] as? String == "spatial")
        #expect((properties["spatialMetrics"] as? [String: Int])?["peak"] == 255)
    }

    @Test func toleratedChangesUpdateOnlyInNormalMode() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try Pixels(sample(.white)).png(environment: light)
        try storage.write(original, to: reference)
        let changed = sample(UIColor(white: 0.98, alpha: 1))
        guard case .tolerated = check(changed, mode: .readOnly) else {
            Issue.record("Read-only must accept minor rendering differences")
            return
        }
        #expect(try Data(contentsOf: reference) == original)
        guard case let .failed(report, _) = check(changed, comparison: .exact) else {
            Issue.record("Exact comparison must reject the same rendering difference")
            return
        }
        #expect(report.differentPixels == 64 * 64)
        #expect(try Data(contentsOf: reference) == original)
        var current = light
        current.iOS = "new"
        guard case .tolerated = check(changed, environment: current),
              case .identical = check(changed, comparison: .exact) else {
            Issue.record("The updated reference must match exactly on the next run")
            return
        }
        #expect(try SnapshotEnvironment.read(from: Data(contentsOf: reference)) == current)
    }

    @Test(arguments: [
        ["SNAPSHOT_READ_ONLY": "true"],
        ["CI": "true"],
        ["CI": "1"],
        ["GITHUB_ACTIONS": "TRUE"],
        ["GITLAB_CI": "true"],
        ["JENKINS_URL": "https://jenkins.example.org/", "CI": "false"]
    ])
    func readOnlyOverridesBothRecordModes(environment: [String: String]) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(SnapshotMode(record: false, environment: environment) == .readOnly)
        var recording = environment
        recording["SNAPSHOT_RECORD"] = "true"
        let mode = SnapshotMode(record: true, environment: recording)
        guard case let .failed(_, files) = check(sample(.white), mode: mode) else {
            Issue.record("Read-only must reject a missing reference")
            return
        }
        #expect(files["failed.png"] != nil)
        #expect(!FileManager.default.fileExists(atPath: storage.directory.path))
        try storage.write(Pixels(sample(.white)).png(), to: reference)
        let original = try Data(contentsOf: reference)
        guard case let .failed(report, files) = check(sample(.black, width: 32), mode: mode) else {
            Issue.record("Read-only must not accept a size mismatch")
            return
        }
        #expect(report.referenceEnvironment == nil)
        #expect(files["difference.png"] == nil)
        #expect(try Data(contentsOf: reference) == original)
    }

    @Test func inactiveCIFlagsAllowLocalUpdates() {
        defer { try? FileManager.default.removeItem(at: root) }
        let local = ["CI": "false", "GITLAB_CI": "0", "GITHUB_ACTIONS": "", "JENKINS_URL": " "]
        #expect(SnapshotMode(record: false, environment: local) == .normal)
        #expect(SnapshotMode(record: true, environment: local) == .record)
    }

    @Test(arguments: [true, false])
    func explicitRecordingSupportsLegacyPNG(record: Bool) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let mode = SnapshotMode(record: record, environment: record ? [:] : ["SNAPSHOT_RECORD": "true"])
        let original = sample(.white)
        try storage.write(#require(original.pngData()), to: reference)
        guard case .identical = check(original) else {
            Issue.record("An existing untagged PNG should compare normally")
            return
        }
        let new = sample(.black, width: 32)
        guard case .recorded = check(new, mode: mode) else {
            Issue.record("Expected record mode to replace reference")
            return
        }
        let data = try Data(contentsOf: reference)
        #expect(SnapshotEnvironment.read(from: data) == light)
        #expect(try Pixels(png: data).bytes == Pixels(new).bytes)
    }

    @Test(arguments: [true, false])
    func extendedRangeImageMatchesItsUIKitPNG(opaque: Bool) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        format.preferredRange = .extended
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 64), format: format)
        func render(marker: Bool) -> UIImage {
            renderer.image { ctx in
                for x in 0..<256 {
                    UIColor(red: CGFloat(x) / 255, green: 0.7, blue: 0.2, alpha: 1).setFill()
                    ctx.fill(CGRect(x: x, y: 0, width: 1, height: 64))
                }
                if marker {
                    UIColor.black.setFill()
                    ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
                }
            }
        }
        let image = render(marker: false)
        let png = try #require(image.pngData())
        try storage.write(png, to: reference)
        guard case .identical = check(image, mode: .readOnly) else {
            Issue.record("A UIKit PNG must match its original extended-range UIImage")
            return
        }
        let changed = render(marker: true)
        guard case let .failed(report, _) = check(changed) else {
            Issue.record("A single changed pixel must still fail")
            return
        }
        #expect(report.differentPixels == 1)
        #expect(try Data(contentsOf: reference) == png)
        guard case .recorded = check(changed, mode: .record),
              case .identical = check(changed) else {
            Issue.record("Re-recording must produce a stable package reference")
            return
        }
    }

    @Test func corruptReferenceSurvivesRecordMode() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data("version https://git-lfs.github.com/spec/v1\n".utf8)
        try storage.write(data, to: reference)
        guard case let .failed(report, _) = check(sample(.white), mode: .record) else {
            Issue.record("Invalid PNG should fail")
            return
        }
        #expect(report.reason.contains("Git LFS"))
        #expect(try Data(contentsOf: reference) == data)
    }

    @Test func registryIsCaseInsensitiveAndScopedToTestRun() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        _ = check(sample(.white))
        let original = try Data(contentsOf: reference)
        guard case let .failed(report, _) = check(sample(.black), mode: .record,
                                                  name: "LOGIN", site: "Other.swift:42") else {
            Issue.record("Two test sites must not share one name")
            return
        }
        #expect(report.message.contains("LoginTests.swift:20"))
        #expect(report.message.contains("Other.swift:42"))
        #expect(try Data(contentsOf: reference) == original)
        let nextRun = ReferenceStorage(filePath: root.appendingPathComponent("Other.swift").path,
                                       runID: UUID().uuidString)
        let url = try nextRun.withReference(named: "LOGIN", site: "Other.swift:42") { $0 }
        #expect(url == reference)
    }
}
