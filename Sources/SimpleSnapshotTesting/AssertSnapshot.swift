import Testing
import UIKit
import UniformTypeIdentifiers
import XCTest

/// Compares decoded pixels against `__ReferenceSnapshots__/<name>.png` next to the calling file.
/// Tolerated differences update the reference unless CI is detected or `SNAPSHOT_READ_ONLY=true`.
/// Read-only mode takes precedence over recording.
/// Use `comparison: .exact` to fail on any pixel difference in a non-recording run.
/// Traits are diagnostic only. Pass the rendering view's traits if they differ from the current ones.
@MainActor
public func assertSnapshot(
    _ image: UIImage,
    named name: String,
    comparison: SnapshotComparison = .spatial,
    record: Bool = false,
    traits: UITraitCollection = .current,
    fileID: StaticString = #fileID,
    filePath: StaticString = #filePath,
    function: StaticString = #function,
    line: UInt = #line,
    column: UInt = #column
) {
    let storage = ReferenceStorage(filePath: filePath.description)
    let engine = SnapshotEngine(storage: storage, mode: SnapshotMode(record: record), comparison: comparison)
    let site = "\(filePath):\(line):\(column) (\(function))"
    let result = engine.check(image, name: name, site: site, environment: .current(image: image, traits: traits))
    switch result {
    case .identical: break
    case .created: print("[Snapshot] \(name): reference created.")
    case .recorded: print("[Snapshot] \(name): reference updated.")
    case let .tolerated(metrics):
        let action = engine.mode == .readOnly ? "read-only" : "reference updated"
        print("[Snapshot] \(name): difference tolerated (\(action)). \(metrics.summary)")
    case let .failed(report, files):
        if Test.current != nil {
            let location = SourceLocation(fileID: fileID.description, filePath: filePath.description,
                                          line: Int(line), column: Int(column))
            for (filename, data) in files.sorted(by: { $0.key < $1.key }) {
                Attachment.record(Payload(data: data), named: filename, sourceLocation: location)
            }
            Issue.record(Comment(rawValue: report.message), sourceLocation: location)
        } else {
            XCTContext.runActivity(named: "Snapshot: \(name)") { activity in
                for (filename, data) in files.sorted(by: { $0.key < $1.key }) {
                    let type: UTType = filename.hasSuffix(".png") ? .png : .json
                    let attachment = XCTAttachment(data: data, uniformTypeIdentifier: type.identifier)
                    attachment.name = filename
                    attachment.lifetime = .keepAlways
                    activity.add(attachment)
                }
            }
            XCTFail(report.message, file: filePath, line: line)
        }
    }
}

// Preserve the original PNG chunks instead of re-encoding an image for Swift Testing.
private struct Payload: Attachable {
    let data: Data

    func withUnsafeBytes<R>(
        for attachment: Attachment<Self>, _ body: (UnsafeRawBufferPointer) throws -> R
    ) throws -> R {
        try data.withUnsafeBytes(body)
    }
}
