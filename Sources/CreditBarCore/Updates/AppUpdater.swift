import CryptoKit
import Foundation

/// Semantic Version (SemVer 2.0) value type supporting 2-part/3-part numbers and pre-release tags
/// (e.g. `"v0.2.0"`, `"0.10.1"`, `"0.2.0-beta.1"`, `"14.0"`).
public struct AppVersion: Comparable, Codable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [String]

    public var isPrerelease: Bool {
        !prerelease.isEmpty
    }

    public var description: String {
        let core = "\(major).\(minor).\(patch)"
        if prerelease.isEmpty {
            return core
        }
        return "\(core)-\(prerelease.joined(separator: "."))"
    }

    public init(major: Int, minor: Int, patch: Int = 0, prerelease: [String] = []) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
        self.prerelease = prerelease
    }

    public init?(string raw: String) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }

        // Validate and strip optional SemVer +build metadata (ignored in precedence).
        if let plusIdx = cleaned.firstIndex(of: "+") {
            let buildStr = String(cleaned[cleaned.index(after: plusIdx)...])
            let buildParts = buildStr.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !buildParts.isEmpty,
                  buildParts.allSatisfy({ part in
                      !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
                  }) else {
                return nil
            }
            cleaned = String(cleaned[..<plusIdx])
        }

        let corePart: String
        let prereleaseParts: [String]
        if let dashIdx = cleaned.firstIndex(of: "-") {
            corePart = String(cleaned[..<dashIdx])
            let preStr = String(cleaned[cleaned.index(after: dashIdx)...])
            let parts = preStr.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !parts.isEmpty,
                  parts.allSatisfy({ part in
                      guard !part.isEmpty,
                            part.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
                          return false
                      }
                      // SemVer 2.0.0 §9: numeric prerelease identifiers MUST NOT include leading zeroes.
                      if part.allSatisfy(\.isNumber), part.count > 1, part.hasPrefix("0") {
                          return false
                      }
                      return true
                  }) else {
                return nil
            }
            prereleaseParts = parts
        } else {
            corePart = cleaned
            prereleaseParts = []
        }

        let numericParts = corePart.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard !numericParts.isEmpty,
              numericParts.count <= 3,
              numericParts.allSatisfy({ part in
                  guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
                  // SemVer 2.0.0 §2: normal version numbers MUST NOT contain leading zeroes.
                  if part.count > 1, part.hasPrefix("0") { return false }
                  return true
              }) else {
            return nil
        }
        guard let maj = Int(numericParts[0]), maj >= 0 else { return nil }
        let minVal: Int
        if numericParts.count >= 2 {
            guard let parsed = Int(numericParts[1]), parsed >= 0 else { return nil }
            minVal = parsed
        } else {
            minVal = 0
        }
        let patVal: Int
        if numericParts.count == 3 {
            guard let parsed = Int(numericParts[2]), parsed >= 0 else { return nil }
            patVal = parsed
        } else {
            patVal = 0
        }

        self.major = maj
        self.minor = minVal
        self.patch = patVal
        self.prerelease = prereleaseParts
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        // Per SemVer 2.0: a normal release has higher precedence than a pre-release.
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return false }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }

        let count = min(lhs.prerelease.count, rhs.prerelease.count)
        for index in 0..<count {
            let l = lhs.prerelease[index]
            let r = rhs.prerelease[index]
            if l == r { continue }
            if let lNum = Int(l), let rNum = Int(r) {
                return lNum < rNum
            }
            if Int(l) != nil { return true }
            if Int(r) != nil { return false }
            return l < r
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }

    /// Reads full SemVer (`CreditBarSemVer`, for prerelease builds) or `CFBundleShortVersionString`
    /// from the provided bundle (defaulting to `0.1.0` in test hosts).
    public static func currentAppVersion(bundle: Bundle = .main) -> AppVersion {
        if let semverRaw = bundle.object(forInfoDictionaryKey: "CreditBarSemVer") as? String,
           let parsed = AppVersion(string: semverRaw) {
            return parsed
        }
        if let raw = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           let parsed = AppVersion(string: raw) {
            return parsed
        }
        return AppVersion(major: 0, minor: 1, patch: 0)
    }

    /// Reads `CFBundleVersion` from the provided bundle.
    public static func currentBuildNumber(bundle: Bundle = .main) -> String {
        if let raw = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "1"
    }

    /// Reads the host macOS version (`major.minor.patch`) for `minimumMacOS` compatibility checks.
    public static var currentOSVersion: AppVersion {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return AppVersion(major: os.majorVersion, minor: os.minorVersion, patch: os.patchVersion)
    }
}

/// Normalized release metadata decoded from either CreditBar's `latest.json` manifest
/// or the GitHub Releases API fallback.
public struct UpdateReleaseInfo: Codable, Equatable, Hashable, Sendable {
    public var version: String
    public var build: String?
    public var downloadURL: URL
    public var releasePageURL: URL?
    public var sha256: String?
    public var releaseNotes: String?
    public var minimumMacOS: String?
    public var publishedAt: Date?
    public var isPrerelease: Bool

    public init(
        version: String,
        build: String? = nil,
        downloadURL: URL,
        releasePageURL: URL? = nil,
        sha256: String? = nil,
        releaseNotes: String? = nil,
        minimumMacOS: String? = nil,
        publishedAt: Date? = nil,
        isPrerelease: Bool = false
    ) {
        self.version = version
        self.build = build
        self.downloadURL = downloadURL
        self.releasePageURL = releasePageURL
        self.sha256 = sha256
        self.releaseNotes = releaseNotes
        self.minimumMacOS = minimumMacOS
        self.publishedAt = publishedAt
        self.isPrerelease = isPrerelease
    }

    public var semanticVersion: AppVersion? {
        AppVersion(string: version)
    }

    public var displayTag: String {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("v") ? trimmed : "v\(trimmed)"
    }

    public var hasChecksum: Bool {
        UpdateManifestParser.normalizeSHA256(sha256) != nil
    }

    /// Concise first-line summary of release notes suitable for compact banners.
    public var shortSummaryLine: String? {
        guard let releaseNotes else { return nil }
        for rawLine in releaseNotes.components(separatedBy: .newlines) {
            let stripped = rawLine
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#-*• "))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if stripped.isEmpty { continue }
            // Skip bare release title headers generated by GitHub Release templates (e.g. "## CreditBar v0.2.0")
            let lower = stripped.lowercased()
            let isBareTitleHeader = lower.hasPrefix("creditbar v")
                && !lower.contains(":")
                && !lower.contains(" - ")
                && stripped.split(whereSeparator: \.isWhitespace).count <= 3
            if isBareTitleHeader || lower == "installation" || lower == "sha-256 checksum" {
                continue
            }
            return stripped
        }
        return nil
    }
}

/// Outcome returned by `UpdateChecking.checkForUpdates(...)`.
public enum UpdateCheckOutcome: Equatable, Sendable {
    case upToDate(current: AppVersion, latest: UpdateReleaseInfo?, etag: String?)
    case updateAvailable(release: UpdateReleaseInfo, etag: String?)
    case unsupportedOS(release: UpdateReleaseInfo, requiredOS: AppVersion, etag: String?)
    case notModified(etag: String?)
    case failed(String)
}

public enum UpdateDownloadError: LocalizedError, Equatable, Sendable {
    case invalidResponse(Int)
    case insecureDownloadURL
    case missingChecksum
    case checksumMismatch(expected: String, actual: String)
    case fileMissing
    case fileWriteFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse(let code):
            return "Download failed with HTTP \(code)."
        case .insecureDownloadURL:
            return "Refused to download update from a non-HTTPS URL."
        case .missingChecksum:
            return "This release did not provide a valid SHA-256 checksum. Open the GitHub Release page to verify and download manually."
        case .checksumMismatch:
            return "Downloaded DMG failed SHA-256 integrity verification and was discarded."
        case .fileMissing:
            return "The downloaded DMG is no longer available. Download it again to install."
        case .fileWriteFailed(let reason):
            return "Could not save downloaded update: \(reason)"
        }
    }
}

/// Decoupled update checking interface so the app can run our lightweight native manifest/GitHub checker
/// today and swap in Sparkle 2 seamlessly once Developer ID signing & notarization are enabled.
public protocol UpdateChecking: Sendable {
    func checkForUpdates(
        currentVersion: AppVersion,
        currentOSVersion: AppVersion,
        etag: String?,
        includePrereleases: Bool
    ) async -> UpdateCheckOutcome

    func downloadAndVerifyUpdate(
        _ release: UpdateReleaseInfo,
        destinationDirectory: URL?
    ) async throws -> URL
}

/// Parses both CreditBar's lightweight `latest.json` manifest and GitHub Releases API payloads.
public enum UpdateManifestParser {
    /// Parses a `latest.json` manifest payload.
    public static func parseManifest(from data: Data) -> UpdateReleaseInfo? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }

        let rawVersion = ((root["version"] as? String) ?? (root["tag"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rawVersion, let parsedVersion = AppVersion(string: rawVersion) else {
            return nil
        }

        guard let rawDownload = (root["download_url"] as? String) ?? (root["downloadURL"] as? String),
              let downloadURL = validatedUpdateURL(rawDownload) else {
            return nil
        }

        let releasePageURL = ((root["release_page_url"] as? String) ?? (root["releasePageURL"] as? String) ?? (root["html_url"] as? String))
            .flatMap { validatedUpdateURL($0) }

        let build: String? = {
            if let s = root["build"] as? String, !s.isEmpty { return s }
            if let n = root["build"] as? NSNumber { return n.stringValue }
            return nil
        }()

        let sha256 = normalizeSHA256(root["sha256"] as? String)
        let notes = ((root["release_notes"] as? String) ?? (root["releaseNotes"] as? String) ?? (root["notes"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let minOS = ((root["min_macos"] as? String) ?? (root["minimumMacOS"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let publishedAt = parseISO8601(
            (root["published_at"] as? String) ?? (root["publishedAt"] as? String)
        )
        let prerelease = (root["prerelease"] as? Bool)
            ?? (root["isPrerelease"] as? Bool)
            ?? parsedVersion.isPrerelease

        return UpdateReleaseInfo(
            version: parsedVersion.description,
            build: build,
            downloadURL: downloadURL,
            releasePageURL: releasePageURL,
            sha256: sha256,
            releaseNotes: (notes?.isEmpty == false) ? notes : nil,
            minimumMacOS: (minOS?.isEmpty == false) ? minOS : nil,
            publishedAt: publishedAt,
            isPrerelease: prerelease
        )
    }

    /// Parses a standard GitHub Releases API `/releases/latest` response as a resilient fallback.
    public static func parseGitHubRelease(from data: Data) -> UpdateReleaseInfo? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = (root["tag_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let parsedVersion = AppVersion(string: tag) else {
            return nil
        }

        let assets = (root["assets"] as? [[String: Any]]) ?? []
        let dmgAssets = assets.filter { asset in
            guard let name = (asset["name"] as? String)?.lowercased() else { return false }
            return name.hasSuffix(".dmg") && !name.contains("-demo")
        }

        let chosenAsset = dmgAssets.first(where: { (($0["name"] as? String)?.lowercased() ?? "").contains("universal") })
            ?? dmgAssets.first

        let htmlURL = (root["html_url"] as? String).flatMap { validatedUpdateURL($0) }
        let assetURL = (chosenAsset?["browser_download_url"] as? String).flatMap { validatedUpdateURL($0) }
        guard let downloadURL = assetURL ?? htmlURL else {
            return nil
        }

        let body = (root["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosenAssetName = chosenAsset?["name"] as? String
        let embeddedSHA = body.flatMap { extractSHA256FromText($0, matchingAssetName: chosenAssetName) }
        let publishedAt = parseISO8601(root["published_at"] as? String)
        let prerelease = (root["prerelease"] as? Bool) ?? parsedVersion.isPrerelease

        return UpdateReleaseInfo(
            version: parsedVersion.description,
            build: nil,
            downloadURL: downloadURL,
            releasePageURL: htmlURL,
            sha256: embeddedSHA,
            releaseNotes: (body?.isEmpty == false) ? body : nil,
            minimumMacOS: "14.0",
            publishedAt: publishedAt,
            isPrerelease: prerelease
        )
    }

    /// Validates that an update URL uses HTTPS (allowing `http://localhost` / `127.0.0.1` strictly for local tests).
    public static func validatedUpdateURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        if scheme == "https" {
            return url
        }
        if scheme == "http" && (host == "localhost" || host == "127.0.0.1") {
            return url
        }
        return nil
    }

    /// Normalizes a 64-character hex SHA-256 string (also handles `shasum -a 256` output `"<hash>  filename.dmg"`).
    public static func normalizeSHA256(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let token = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .first
            .map(String.init)?
            .lowercased() ?? ""
        guard token.count == 64,
              token.unicodeScalars.allSatisfy({
                  ("0"..."9").contains($0) || ("a"..."f").contains($0)
              }) else {
            return nil
        }
        return token
    }

    /// Extracts a 64-char hex SHA-256 digest from release notes markdown, preferring a checksum line
    /// bound to `matchingAssetName` (e.g. `<hash>  CreditBar-0.2.0-universal.dmg`). Falls back to a
    /// bare digest only when exactly one unique 64-hex digest appears in the text.
    public static func extractSHA256FromText(_ text: String, matchingAssetName: String? = nil) -> String? {
        let pattern = #"\b[a-fA-F0-9]{64}\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        if let assetName = matchingAssetName?.trimmingCharacters(in: .whitespacesAndNewlines), !assetName.isEmpty {
            let lowerAsset = assetName.lowercased()
            for line in text.components(separatedBy: .newlines) {
                guard line.lowercased().contains(lowerAsset) else { continue }
                if let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                   let range = Range(match.range, in: line) {
                    return String(line[range]).lowercased()
                }
            }
        }

        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let unique = Set(matches.compactMap { Range($0.range, in: text).map { String(text[$0]).lowercased() } })
        guard unique.count == 1 else { return nil }
        return unique.first
    }

    private static func parseISO8601(_ raw: String?) -> Date? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = frac.date(from: trimmed) { return date }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: trimmed)
    }
}

/// Native macOS update checker supporting:
/// 1. Static `latest.json` manifest (zero API rate limits, custom domain / CDN ready, `ETag` 304 support)
/// 2. Automatic fallback to GitHub Releases API
/// 3. SemVer + minimum macOS validation
/// 4. Streaming SHA-256 integrity verification on downloaded `.dmg` files
public final class UpdateChecker: UpdateChecking, Sendable {
    public static let defaultManifestURL = URL(
        string: "https://github.com/varakornpz/creditbar/releases/latest/download/latest.json"
    )!
    public static let defaultGitHubFallbackURL = URL(
        string: "https://api.github.com/repos/varakornpz/creditbar/releases/latest"
    )!

    public let manifestURL: URL
    public let gitHubFallbackURL: URL?
    private let session: URLSession

    public static func makeDefaultSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }

    public init(
        manifestURL: URL? = nil,
        gitHubFallbackURL: URL? = UpdateChecker.defaultGitHubFallbackURL,
        session: URLSession = UpdateChecker.makeDefaultSession()
    ) {
        self.manifestURL = manifestURL ?? Self.resolveConfiguredFeedURL()
        self.gitHubFallbackURL = gitHubFallbackURL
        self.session = session
    }

    /// Reads optional `CreditBarUpdateFeedURL` from `Info.plist` so builds can point to a custom website/CDN
    /// without code changes; falls back to GitHub Releases `latest.json`.
    public static func resolveConfiguredFeedURL(bundle: Bundle = .main) -> URL {
        if let raw = bundle.object(forInfoDictionaryKey: "CreditBarUpdateFeedURL") as? String,
           let validated = UpdateManifestParser.validatedUpdateURL(raw) {
            return validated
        }
        return defaultManifestURL
    }

    /// Determines whether enough time has elapsed since `lastCheckedAt` to run a silent background check.
    public static func shouldAutoCheck(
        lastCheckedAt: Date?,
        intervalHours: Double = 24.0,
        now: Date = Date()
    ) -> Bool {
        guard let lastCheckedAt else { return true }
        let elapsed = now.timeIntervalSince(lastCheckedAt)
        if elapsed < 0 { return true }
        return elapsed >= max(intervalHours, 1.0) * 3600.0
    }

    /// Evaluates a parsed release against the running app version and macOS version.
    public static func evaluate(
        release: UpdateReleaseInfo,
        currentVersion: AppVersion,
        currentOSVersion: AppVersion = AppVersion.currentOSVersion,
        includePrereleases: Bool = false,
        etag: String? = nil
    ) -> UpdateCheckOutcome {
        guard let latestVersion = release.semanticVersion else {
            return .failed("Release manifest did not include a valid version number.")
        }

        if release.isPrerelease && !includePrereleases && !currentVersion.isPrerelease {
            return .upToDate(current: currentVersion, latest: release, etag: etag)
        }

        guard latestVersion > currentVersion else {
            return .upToDate(current: currentVersion, latest: release, etag: etag)
        }

        if let minOSRaw = release.minimumMacOS,
           let requiredOS = AppVersion(string: minOSRaw),
           currentOSVersion < requiredOS {
            return .unsupportedOS(release: release, requiredOS: requiredOS, etag: etag)
        }

        return .updateAvailable(release: release, etag: etag)
    }

    public func checkForUpdates(
        currentVersion: AppVersion = AppVersion.currentAppVersion(),
        currentOSVersion: AppVersion = AppVersion.currentOSVersion,
        etag: String? = nil,
        includePrereleases: Bool = false
    ) async -> UpdateCheckOutcome {
        let primary = await fetchRelease(
            from: manifestURL,
            isGitHubAPI: false,
            etag: etag
        )

        switch primary {
        case .notModified(let newETag):
            return .notModified(etag: newETag ?? etag)
        case .release(let info, let newETag):
            return Self.evaluate(
                release: info,
                currentVersion: currentVersion,
                currentOSVersion: currentOSVersion,
                includePrereleases: includePrereleases,
                etag: newETag
            )
        case .fallbackEligible(let primaryError):
            guard let fallbackURL = gitHubFallbackURL else {
                return .failed(primaryError)
            }
            let fallback = await fetchRelease(
                from: fallbackURL,
                isGitHubAPI: true,
                etag: nil
            )
            switch fallback {
            case .notModified:
                return .notModified(etag: nil)
            case .release(let info, _):
                // Do not leak the GitHub API's ETag into the primary manifest feed cache.
                return Self.evaluate(
                    release: info,
                    currentVersion: currentVersion,
                    currentOSVersion: currentOSVersion,
                    includePrereleases: includePrereleases,
                    etag: nil
                )
            case .fallbackEligible(let fallbackError), .hardError(let fallbackError):
                return .failed(fallbackError)
            }
        case .hardError(let message):
            return .failed(message)
        }
    }

    /// App-managed directory for verified update downloads so CreditBar never deletes or collides
    /// with user-owned files or folders inside `~/Downloads`.
    public static func defaultUpdatesDirectory(fileManager: FileManager = .default) -> URL {
        if let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first {
            return caches
                .appendingPathComponent("com.creditbar.app", isDirectory: true)
                .appendingPathComponent("Updates", isDirectory: true)
        }
        return fileManager.temporaryDirectory.appendingPathComponent("CreditBarUpdates", isDirectory: true)
    }

    public func downloadAndVerifyUpdate(
        _ release: UpdateReleaseInfo,
        destinationDirectory: URL? = nil
    ) async throws -> URL {
        guard UpdateManifestParser.validatedUpdateURL(release.downloadURL.absoluteString) != nil else {
            throw UpdateDownloadError.insecureDownloadURL
        }
        guard let expectedSHA = UpdateManifestParser.normalizeSHA256(release.sha256) else {
            throw UpdateDownloadError.missingChecksum
        }

        var request = URLRequest(url: release.downloadURL)
        request.timeoutInterval = 120
        request.setValue("CreditBar/\(AppVersion.currentAppVersion().description)", forHTTPHeaderField: "User-Agent")

        let (tempURL, response) = try await session.download(for: request)
        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(statusCode) else {
            throw UpdateDownloadError.invalidResponse(statusCode)
        }

        let actualSHA = try Self.sha256Hex(of: tempURL)
        guard actualSHA == expectedSHA else {
            throw UpdateDownloadError.checksumMismatch(expected: expectedSHA, actual: actualSHA)
        }

        let fileManager = FileManager.default
        let targetDir = destinationDirectory ?? Self.defaultUpdatesDirectory(fileManager: fileManager)
        try fileManager.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let rawFileName = release.downloadURL.lastPathComponent
        let sanitizedFileName = URL(fileURLWithPath: rawFileName).lastPathComponent
        let baseFileName = sanitizedFileName.lowercased().hasSuffix(".dmg")
            ? sanitizedFileName
            : "CreditBar-\(release.version)-universal.dmg"

        let destinationURL = Self.allocateUniqueDestination(
            in: targetDir,
            preferredFileName: baseFileName,
            fileManager: fileManager
        )

        do {
            try fileManager.moveItem(at: tempURL, to: destinationURL)
            return destinationURL
        } catch {
            throw UpdateDownloadError.fileWriteFailed(error.localizedDescription)
        }
    }

    /// Re-verifies a previously downloaded DMG's existence and SHA-256 digest right before opening it.
    public static func verifyBeforeOpening(
        fileURL: URL,
        release: UpdateReleaseInfo,
        fileManager: FileManager = .default
    ) -> Result<URL, UpdateDownloadError> {
        guard let expectedSHA = UpdateManifestParser.normalizeSHA256(release.sha256) else {
            return .failure(.missingChecksum)
        }
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return .failure(.fileMissing)
        }
        do {
            let actual = try sha256Hex(of: fileURL)
            guard actual == expectedSHA else {
                return .failure(.checksumMismatch(expected: expectedSHA, actual: actual))
            }
            return .success(fileURL)
        } catch {
            return .failure(.fileWriteFailed(error.localizedDescription))
        }
    }

    /// Picks a non-colliding filename inside `directory` without ever removing existing user files or directories.
    private static func allocateUniqueDestination(
        in directory: URL,
        preferredFileName: String,
        fileManager: FileManager
    ) -> URL {
        let candidate = directory.appendingPathComponent(preferredFileName)
        if !fileManager.fileExists(atPath: candidate.path) {
            return candidate
        }
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        for index in 2...99 {
            let altName = ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)"
            let altURL = directory.appendingPathComponent(altName)
            if !fileManager.fileExists(atPath: altURL.path) {
                return altURL
            }
        }
        let uniqueSuffix = UUID().uuidString.prefix(8)
        let fallbackName = ext.isEmpty ? "\(stem)-\(uniqueSuffix)" : "\(stem)-\(uniqueSuffix).\(ext)"
        return directory.appendingPathComponent(fallbackName)
    }

    /// Computes a streaming lowercase hex SHA-256 digest for a file without loading it all into RAM.
    public static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while try autoreleasepool(invoking: {
            guard let chunk = try handle.read(upToCount: 262_144), !chunk.isEmpty else {
                return false
            }
            hasher.update(data: chunk)
            return true
        }) {}

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Verifies that a local file matches an expected SHA-256 hex string.
    public static func verifyFileChecksum(at fileURL: URL, expectedSHA256: String) throws -> Bool {
        guard let normalized = UpdateManifestParser.normalizeSHA256(expectedSHA256) else {
            return false
        }
        let actual = try sha256Hex(of: fileURL)
        return actual == normalized
    }

    // MARK: - Internal Network Helper

    private enum FetchAttempt {
        case release(UpdateReleaseInfo, etag: String?)
        case notModified(etag: String?)
        case fallbackEligible(String)
        case hardError(String)
    }

    private func fetchRelease(
        from url: URL,
        isGitHubAPI: Bool,
        etag: String?
    ) async -> FetchAttempt {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(
            isGitHubAPI ? "application/vnd.github+json" : "application/json",
            forHTTPHeaderField: "Accept"
        )
        request.setValue("CreditBar/\(AppVersion.currentAppVersion().description)", forHTTPHeaderField: "User-Agent")
        if let etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .hardError("Unexpected response from update server.")
            }

            let responseETag = http.value(forHTTPHeaderField: "ETag")
            if http.statusCode == 304 {
                return .notModified(etag: responseETag)
            }

            if http.statusCode == 404 {
                return .fallbackEligible("No public release feed found yet (HTTP 404).")
            }

            if http.statusCode == 403 || http.statusCode == 429 {
                return .hardError("Update server rate-limited this request (HTTP \(http.statusCode)). Try again later.")
            }

            guard (200...299).contains(http.statusCode) else {
                return .fallbackEligible("Update server returned HTTP \(http.statusCode).")
            }

            let parsed = isGitHubAPI
                ? UpdateManifestParser.parseGitHubRelease(from: data)
                : (UpdateManifestParser.parseManifest(from: data) ?? UpdateManifestParser.parseGitHubRelease(from: data))

            guard let release = parsed else {
                return .fallbackEligible("Update manifest could not be parsed.")
            }

            return .release(release, etag: responseETag)
        } catch {
            return .hardError("Could not reach update server: \(error.localizedDescription)")
        }
    }
}
