import ImageIO
import UIKit

private final class BundleToken {}

struct SnapshotEnvironment: Codable, Equatable {
    var iOS: String
    var iOSBuild: String?
    var xcode: String?
    var xcodeBuild: String?
    var simulatorModel: String?
    var screenPixels: String?
    var screenScale: String?
    var imageScale: String
    var language: String?
    var region: String?
    var appearance: String?
    var dynamicType: String?

    @MainActor
    static func current(image: UIImage, traits: UITraitCollection) -> Self {
        let process = ProcessInfo.processInfo
        let env = process.environment
        let bundle = Bundle.allBundles.first { $0.bundleURL.pathExtension == "xctest" }
            ?? Bundle(for: BundleToken.self)
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        let resolution: String?
        if let width = env["SIMULATOR_MAINSCREEN_WIDTH"], let height = env["SIMULATOR_MAINSCREEN_HEIGHT"] {
            resolution = "\(width) x \(height)"
        } else if let bounds = screen?.nativeBounds {
            resolution = "\(Int(bounds.width)) x \(Int(bounds.height))"
        } else {
            resolution = nil
        }
        let scale = env["SIMULATOR_MAINSCREEN_SCALE"].flatMap(Double.init) ?? screen.map { Double($0.scale) }
        let appearance: String?
        let style = traits.userInterfaceStyle == .unspecified ? UITraitCollection.current.userInterfaceStyle
            : traits.userInterfaceStyle
        switch style {
        case .dark: appearance = "Dark"
        case .light: appearance = "Light"
        default: appearance = nil
        }
        let category = traits.preferredContentSizeCategory == .unspecified
            ? UITraitCollection.current.preferredContentSizeCategory : traits.preferredContentSizeCategory
        return Self(
            iOS: env["SIMULATOR_RUNTIME_VERSION"] ?? UIDevice.current.systemVersion,
            iOSBuild: env["SIMULATOR_RUNTIME_BUILD_VERSION"],
            xcode: xcodeVersion(bundle.infoDictionary?["DTXcode"] as? String),
            xcodeBuild: bundle.infoDictionary?["DTXcodeBuild"] as? String,
            simulatorModel: env["SIMULATOR_MODEL_IDENTIFIER"],
            screenPixels: resolution,
            screenScale: scale.map { String($0) },
            imageScale: String(Double(image.scale)),
            language: Locale.preferredLanguages.first,
            region: Locale.current.region?.identifier,
            appearance: appearance,
            dynamicType: category == .unspecified ? nil : category.rawValue
        )
    }

    private static func xcodeVersion(_ value: String?) -> String? {
        guard let value, let number = Int(value), number >= 100 else { return value }
        let version = "\(number / 100).\(number / 10 % 10)"
        return number % 10 == 0 ? version : "\(version).\(number % 10)"
    }

    private static let prefix = "SimpleSnapshotTesting/1:"

    func pngDescription() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let json = String(data: try encoder.encode(self), encoding: .utf8) else {
            throw SnapshotError("Cannot encode snapshot metadata.")
        }
        return Self.prefix + json
    }

    static func read(from png: Data) -> Self? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let fields = properties[kCGImagePropertyPNGDictionary as String] as? [String: Any],
              let text = fields[kCGImagePropertyPNGDescription as String] as? String,
              text.hasPrefix(prefix) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: Data(text.dropFirst(prefix.count).utf8))
    }

    func changes(from previous: Self) -> [String] {
        let fields: [(String, (Self) -> String?)] = [
            ("iOS", { $0.iOS }), ("iOS build", { $0.iOSBuild }), ("Xcode", { $0.xcode }),
            ("Xcode build", { $0.xcodeBuild }), ("Simulator", { $0.simulatorModel }),
            ("Screen pixels", { $0.screenPixels }), ("Screen scale", { $0.screenScale }),
            ("Image scale", { $0.imageScale }), ("Language", { $0.language }), ("Region", { $0.region }),
            ("Appearance", { $0.appearance }), ("Dynamic Type", { $0.dynamicType })
        ]
        return fields.compactMap { label, key in
            let old = key(previous)
            let new = key(self)
            return old == new ? nil : "\(label): \(old ?? "unknown") -> \(new ?? "unknown")"
        }
    }
}
