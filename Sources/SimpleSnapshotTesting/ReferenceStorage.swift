import CryptoKit
import Darwin
import Foundation

struct ReferenceStorage {
    let directory: URL
    let runID: String
    private static let processID = UUID().uuidString

    init(filePath: String, runID: String? = nil) {
        directory = URL(fileURLWithPath: filePath).deletingLastPathComponent()
            .resolvingSymlinksInPath().appendingPathComponent("__ReferenceSnapshots__", isDirectory: true)
        let env = ProcessInfo.processInfo.environment
        self.runID = runID ?? env["SNAPSHOT_RUN_ID"] ?? env["XCTestSessionIdentifier"] ?? Self.processID
    }

    private func key(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func withReference<T>(named name: String, site: String, _ body: (URL) throws -> T) throws -> T {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ![".", ".."].contains(name),
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil
        else { throw SnapshotError("Invalid snapshot name: '\(name)'.") }

        // Simulator workers have separate container temp directories. Coordinate on the host.
        let registry = URL(fileURLWithPath: "/private/tmp/SimpleSnapshotTesting-\(getuid())", isDirectory: true)
        if mkdir(registry.path, 0o700) != 0 && errno != EEXIST {
            throw SnapshotError("Cannot create snapshot registry: \(String(cString: strerror(errno)))")
        }
        var info = stat()
        guard lstat(registry.path, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o077 == 0 else {
            throw SnapshotError("Invalid snapshot registry: \(registry.path)")
        }
        let folderKey = key(directory.path.lowercased())
        let lock = registry.appendingPathComponent(folderKey + ".lock")
        let descriptor = open(lock.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_EXLOCK, 0o600)
        guard descriptor >= 0 else { throw SnapshotError("Cannot lock snapshot directory: \(directory.path)") }
        defer { close(descriptor) }

        let sites = registry.appendingPathComponent(key(folderKey + runID) + ".json")
        var owners = try read(sites).map { try JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        let id = name.folding(options: .caseInsensitive, locale: nil)
        if let owner = owners[id] {
            guard owner == site else {
                throw SnapshotError("Duplicate snapshot '\(name)'. First: \(owner). Conflicting: \(site).")
            }
        } else {
            owners[id] = site
            try JSONEncoder().encode(owners).write(to: sites, options: .atomic)
        }

        return try body(referenceURL(named: name))
    }

    private func referenceURL(named name: String) throws -> URL {
        let files = FileManager.default
        let names: [String]
        do {
            let attributes = try files.attributesOfItem(atPath: directory.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw SnapshotError("Expected a reference directory: \(directory.path)")
            }
            names = try files.contentsOfDirectory(atPath: directory.path)
        } catch CocoaError.fileReadNoSuchFile {
            names = []
        }
        let filename = name + ".png"
        let matches = names.filter { $0.caseInsensitiveCompare(filename) == .orderedSame }
        guard matches.count <= 1 else { throw SnapshotError("Ambiguous reference files: \(matches)") }
        let url = directory.appendingPathComponent(matches.first ?? filename)
        if !matches.isEmpty {
            let attributes = try files.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw SnapshotError("Expected a regular reference file: \(url.path)")
            }
        }
        return url
    }

    func read(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func write(_ png: Data, to url: URL) throws {
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        try png.write(to: url, options: .atomic)
    }
}
