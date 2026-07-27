import Foundation
import ImageIO

struct PetAssetFileStore {
    let rootURL: URL

    init(rootURL: URL? = nil) {
        let baseURL = rootURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.rootURL = baseURL.appendingPathComponent("CyberPaw/Pets", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.rootURL, withIntermediateDirectories: true)
    }

    func directory(profileID: UUID, version: String) throws -> URL {
        let url = rootURL
            .appendingPathComponent(profileID.uuidString, isDirectory: true)
            .appendingPathComponent(version, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func absoluteURL(for source: PetAssetSource) -> URL? {
        switch source {
        case .bundled(let name):
            return Self.bundledGIFURL(named: name)
        case .localFile(let relativePath):
            return rootURL.appendingPathComponent(relativePath)
        }
    }

    func relativePath(for absoluteURL: URL) -> String {
        let rootPath = rootURL.standardizedFileURL.path
        let filePath = absoluteURL.standardizedFileURL.path
        guard filePath.hasPrefix(rootPath + "/") else { return absoluteURL.lastPathComponent }
        return String(filePath.dropFirst(rootPath.count + 1))
    }

    func copyBundledGIF(named name: String, profileID: UUID, version: String, outputName: String) throws -> PetAssetDescriptor {
        guard let sourceURL = Self.bundledGIFURL(named: name) else {
            throw PetAssetError.missingBundledAsset(name)
        }
        let destination = try directory(profileID: profileID, version: version)
            .appendingPathComponent("\(outputName).gif")
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destination)
        let frames = try validateGIF(at: destination)
        return PetAssetDescriptor(
            source: .localFile(relativePath: relativePath(for: destination)),
            checksum: nil,
            frameCount: frames
        )
    }

    func saveGIFData(_ data: Data, profileID: UUID, version: String, outputName: String) throws -> PetAssetDescriptor {
        let destination = try directory(profileID: profileID, version: version)
            .appendingPathComponent("\(outputName).gif")
        try data.write(to: destination, options: .atomic)
        let frames = try validateGIF(at: destination)
        return PetAssetDescriptor(
            source: .localFile(relativePath: relativePath(for: destination)),
            checksum: nil,
            frameCount: frames
        )
    }

    func validate(manifest: PetAssetManifest) throws {
        guard manifest.isComplete else { throw PetAssetError.incompleteManifest }
        for mood in PetMood.allCases {
            guard
                let descriptor = manifest.assets[mood],
                let url = absoluteURL(for: descriptor.source)
            else {
                throw PetAssetError.missingMood(mood)
            }
            _ = try validateGIF(at: url)
        }
    }

    private func validateGIF(at url: URL) throws -> Int {
        guard
            FileManager.default.fileExists(atPath: url.path),
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        else {
            throw PetAssetError.invalidGIF(url.lastPathComponent)
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw PetAssetError.invalidGIF(url.lastPathComponent) }
        return count
    }

    static func bundledGIFURL(named name: String) -> URL? {
        if let direct = Bundle.main.url(forResource: name, withExtension: "gif") {
            return direct
        }
        guard let resourceURL = Bundle.main.resourceURL else { return nil }
        return FileManager.default.enumerator(at: resourceURL, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .first { $0.lastPathComponent == "\(name).gif" }
    }
}

enum PetAssetError: LocalizedError {
    case missingBundledAsset(String)
    case incompleteManifest
    case missingMood(PetMood)
    case invalidGIF(String)

    var errorDescription: String? {
        switch self {
        case .missingBundledAsset(let name): return "Missing bundled animation: \(name)."
        case .incompleteManifest: return "The animation pack is incomplete."
        case .missingMood(let mood): return "Missing animation for \(mood.rawValue)."
        case .invalidGIF(let name): return "\(name) is not a valid GIF."
        }
    }
}
