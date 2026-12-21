import Foundation

public struct RawReleaseAsset: Equatable, Sendable {
    public let name: String
    public let downloadURL: String
    public let sizeBytes: UInt64

    public init(name: String, downloadURL: String, sizeBytes: UInt64) {
        self.name = name
        self.downloadURL = downloadURL
        self.sizeBytes = sizeBytes
    }
}

public enum HostArchitecture: Equatable, Sendable {
    case arm64
    case x86_64

    public static var current: HostArchitecture {
        #if arch(arm64)
        return .arm64
        #else
        return .x86_64
        #endif
    }
}

/// Pure macOS asset selector and SHA-256 checksum parser for GitHub Releases.
public enum ReleaseAssetSelector {
    private static let nonMacTokens = [
        "windows", "win32", "win64", "win-", "win.", "_win", "linux", "ubuntu",
        "debian", "fedora", "appimage", "android", "ios", "tvos", "watchos",
        "freebsd", "openbsd", ".exe", ".msi", ".deb", ".rpm", ".apk", ".ipa"
    ]

    private static let armTokens = ["arm64", "aarch64", "apple-silicon", "applesilicon", "m1", "silicon"]
    private static let intelTokens = ["x86_64", "x64", "amd64", "intel"]
    private static let universalTokens = ["universal", "universal2", "fat"]
    private static let macTokens = ["macos", "darwin", "osx", "mac-", "-mac.", "_mac", ".mac.", ".app.zip", ".dmg"]

    public static func selectBestMacAsset(
        from assets: [RawReleaseAsset],
        hostArch: HostArchitecture = .current,
        requireMacHint: Bool = false,
        repository: String? = nil
    ) -> ReleaseAssetInfo? {
        var best: (asset: ReleaseAssetInfo, score: Int)?

        for raw in assets {
            let lower = raw.name.lowercased()
            let kind: ReleaseAssetKind
            if lower.hasSuffix(".dmg") {
                kind = .dmg
            } else if lower.hasSuffix(".zip") {
                kind = .zip
            } else {
                continue
            }

            // Exclude debug symbol archives and other OS builds
            if lower.contains("dsym") || lower.contains("source") || lower.contains("symbols") {
                continue
            }
            let platform = lower.replacingOccurrences(of: "darwin", with: "macos")
            if nonMacTokens.contains(where: { platform.contains($0) }) {
                continue
            }

            let isArm = armTokens.contains(where: { lower.contains($0) })
            let isIntel = intelTokens.contains(where: { lower.contains($0) })
            let isUniversal = universalTokens.contains(where: { lower.contains($0) })
            let isMacNamed = macTokens.contains(where: { lower.contains($0) })

            // A generic ZIP may be a website, plugin, or source archive.
            if requireMacHint && !isMacNamed { continue }
            var score = 0
            if isMacNamed { score += 40 }
            if let repository, lower.hasPrefix(repository.lowercased()) { score += 15 }
            if kind == .zip { score += 5 } // Fast ditto extraction without hdiutil attach overhead

            switch hostArch {
            case .arm64:
                if isArm { score += 100 }
                else if isUniversal { score += 90 }
                else if isIntel { score -= 40 } // Works under Rosetta only if no native build exists
                else if kind == .dmg { score += 50 }
                else if isMacNamed { score += 30 }
                else { score += 10 }
            case .x86_64:
                if isIntel { score += 100 }
                else if isUniversal { score += 90 }
                else if isArm { continue } // arm64 binary cannot run on Intel
                else if kind == .dmg { score += 50 }
                else if isMacNamed { score += 30 }
                else { score += 10 }
            }

            let candidate = ReleaseAssetInfo(
                name: raw.name,
                downloadURL: raw.downloadURL,
                sizeBytes: raw.sizeBytes,
                kind: kind
            )
            if let existing = best {
                if score > existing.score {
                    best = (candidate, score)
                }
            } else {
                best = (candidate, score)
            }
        }

        return best?.asset
    }

    public static func selectChecksumAsset(from assets: [RawReleaseAsset]) -> ReleaseAssetInfo? {
        for raw in assets {
            let lower = raw.name.lowercased()
            if lower.contains("sha256") || lower == "checksums.txt" || lower == "shasums.txt" {
                return ReleaseAssetInfo(
                    name: raw.name,
                    downloadURL: raw.downloadURL,
                    sizeBytes: raw.sizeBytes,
                    kind: .checksums
                )
            }
        }
        return nil
    }

    /// Parses standard `shasum -a 256` output (`<64-hex>  <path/to/filename>`).
    public static func parseSHA256(from text: String, matchingFilename targetFilename: String) -> String? {
        let normalizedTarget = URL(fileURLWithPath: targetFilename).lastPathComponent.lowercased()
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2 else { continue }
            let hash = String(parts[0]).lowercased()
            guard hash.count == 64, hash.allSatisfy({ $0.isHexDigit }) else { continue }
            var filePart = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            if filePart.hasPrefix("*") {
                filePart = String(filePart.dropFirst())
            }
            let base = URL(fileURLWithPath: filePart).lastPathComponent.lowercased()
            if base == normalizedTarget {
                return hash
            }
        }
        return nil
    }
}
