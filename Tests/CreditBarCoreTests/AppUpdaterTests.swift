import CryptoKit
import Foundation
import Testing
@testable import CreditBarCore

private final class UpdateMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite("AppUpdater & SemVer Tests", .serialized)
struct AppUpdaterTests {
    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UpdateMockURLProtocol.self]
        return URLSession(configuration: config)
    }

    @Test("Compares SemVer 2.0 versions including multi-digit components and pre-releases")
    func semVerParsingAndComparison() {
        let v010 = AppVersion(string: "0.1.0")!
        let v020Beta1 = AppVersion(string: "v0.2.0-beta.1")!
        let v020Beta2 = AppVersion(string: "0.2.0-beta.2")!
        let v020Beta10 = AppVersion(string: "0.2.0-beta.10")!
        let v020RC1 = AppVersion(string: "0.2.0-rc.1")!
        let v020 = AppVersion(string: "v0.2.0+build.42")!
        let v0100 = AppVersion(string: "0.10.0")!
        let os14 = AppVersion(string: "14.0")!
        let os15 = AppVersion(string: "15.2.1")!

        #expect(v010 < v020Beta1)
        #expect(v020Beta1 < v020Beta2)
        #expect(v020Beta2 < v020Beta10)
        #expect(v020Beta10 < v020RC1)
        #expect(v020RC1 < v020)
        #expect(v020 < v0100)
        #expect(os14 < os15)
        #expect(v020.description == "0.2.0")
        #expect(v020Beta1.isPrerelease == true)
        #expect(v020.isPrerelease == false)

        #expect(AppVersion(string: "") == nil)
        #expect(AppVersion(string: "not-a-version") == nil)
        #expect(AppVersion(string: "1.2.3.4") == nil)
    }

    @Test("Parses latest.json manifest and enforces HTTPS download URLs")
    func parsesManifestAndRejectsInsecureURLs() {
        let validSHA = String(repeating: "a", count: 64)
        let manifestJSON = """
        {
          "version": "0.2.0",
          "build": "14",
          "min_macos": "14.0",
          "download_url": "https://creditbar.app/releases/CreditBar-0.2.0-universal.dmg",
          "release_page_url": "https://creditbar.app/changelog#v0.2.0",
          "sha256": "\(validSHA.uppercased())  CreditBar-0.2.0-universal.dmg",
          "release_notes": "- Added native software update checks\\n- Improved Menu Bar contrast",
          "published_at": "2026-12-28T10:00:00Z",
          "prerelease": false
        }
        """.data(using: .utf8)!

        let parsed = UpdateManifestParser.parseManifest(from: manifestJSON)
        #expect(parsed != nil)
        #expect(parsed?.version == "0.2.0")
        #expect(parsed?.build == "14")
        #expect(parsed?.sha256 == validSHA)
        #expect(parsed?.minimumMacOS == "14.0")
        #expect(parsed?.shortSummaryLine == "Added native software update checks")
        #expect(parsed?.isPrerelease == false)

        // Non-HTTPS remote download URL must be rejected
        let insecureJSON = """
        {
          "version": "0.2.0",
          "download_url": "http://example.com/CreditBar-0.2.0.dmg"
        }
        """.data(using: .utf8)!
        #expect(UpdateManifestParser.parseManifest(from: insecureJSON) == nil)
    }

    @Test("Parses GitHub Releases API fallback preferring universal DMG and ignoring demo DMG")
    func parsesGitHubReleaseFallback() {
        let sha = "451817fda80453c0c698abf26ab5cf41bb1297c2938112409ccba59bd4164d61"
        let githubJSON = """
        {
          "tag_name": "v0.3.0",
          "html_url": "https://github.com/varakornpz/creditbar/releases/tag/v0.3.0",
          "prerelease": false,
          "published_at": "2026-12-28T12:00:00Z",
          "body": "## CreditBar v0.3.0\\n\\n- Faster refresh loop\\n\\n### SHA-256 Checksum\\n```text\\n\(sha)  CreditBar-0.3.0-universal.dmg\\n```",
          "assets": [
            {
              "name": "CreditBar-0.3.0-demo-universal.dmg",
              "browser_download_url": "https://github.com/varakornpz/creditbar/releases/download/v0.3.0/CreditBar-0.3.0-demo-universal.dmg"
            },
            {
              "name": "CreditBar-0.3.0-universal.dmg",
              "browser_download_url": "https://github.com/varakornpz/creditbar/releases/download/v0.3.0/CreditBar-0.3.0-universal.dmg"
            }
          ]
        }
        """.data(using: .utf8)!

        let parsed = UpdateManifestParser.parseGitHubRelease(from: githubJSON)
        #expect(parsed?.version == "0.3.0")
        #expect(parsed?.downloadURL.lastPathComponent == "CreditBar-0.3.0-universal.dmg")
        #expect(parsed?.sha256 == sha)
        #expect(parsed?.shortSummaryLine == "Faster refresh loop")
    }

    @Test("Evaluates OS compatibility, pre-releases, ETag 304, and GitHub API fallback")
    func updateCheckerNetworkAndEvaluation() async {
        let checker = UpdateChecker(
            manifestURL: URL(string: "https://updates.creditbar.test/latest.json")!,
            gitHubFallbackURL: URL(string: "https://api.github.com/repos/varakornpz/creditbar/releases/latest")!,
            session: makeMockSession()
        )

        // 1. Primary latest.json returns 200 with newer release and ETag
        UpdateMockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(
                url: req.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["ETag": "\"v0.2.0-abc\""]
            )!
            let body = """
            {
              "version": "0.2.0",
              "min_macos": "14.0",
              "download_url": "https://updates.creditbar.test/CreditBar-0.2.0-universal.dmg"
            }
            """.data(using: .utf8)!
            return (resp, body)
        }

        let outcome = await checker.checkForUpdates(
            currentVersion: AppVersion(major: 0, minor: 1, patch: 0),
            currentOSVersion: AppVersion(major: 15, minor: 0, patch: 0),
            etag: nil,
            includePrereleases: false
        )
        guard case .updateAvailable(let rel, let etag) = outcome else {
            Issue.record("Expected updateAvailable, got \(outcome)")
            return
        }
        #expect(rel.version == "0.2.0")
        #expect(etag == "\"v0.2.0-abc\"")

        // 2. Same release on macOS 13 -> unsupportedOS
        let osOutcome = await checker.checkForUpdates(
            currentVersion: AppVersion(major: 0, minor: 1, patch: 0),
            currentOSVersion: AppVersion(major: 13, minor: 6, patch: 0),
            etag: nil,
            includePrereleases: false
        )
        if case .unsupportedOS(_, let reqOS, _) = osOutcome {
            #expect(reqOS == AppVersion(major: 14, minor: 0, patch: 0))
        } else {
            Issue.record("Expected unsupportedOS, got \(osOutcome)")
        }

        // 3. HTTP 304 Not Modified when sending If-None-Match ETag
        UpdateMockURLProtocol.handler = { req in
            #expect(req.value(forHTTPHeaderField: "If-None-Match") == "\"v0.2.0-abc\"")
            let resp = HTTPURLResponse(url: req.url!, statusCode: 304, httpVersion: nil, headerFields: ["ETag": "\"v0.2.0-abc\""])!
            return (resp, Data())
        }
        let notMod = await checker.checkForUpdates(
            currentVersion: AppVersion(major: 0, minor: 2, patch: 0),
            currentOSVersion: AppVersion(major: 15, minor: 0, patch: 0),
            etag: "\"v0.2.0-abc\"",
            includePrereleases: false
        )
        #expect(notMod == .notModified(etag: "\"v0.2.0-abc\""))

        // 4. Primary 404 seamlessly falls back to GitHub Releases API
        UpdateMockURLProtocol.handler = { req in
            if req.url?.host == "updates.creditbar.test" {
                let resp = HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            }
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let gh = """
            {
              "tag_name": "v0.4.0",
              "html_url": "https://github.com/varakornpz/creditbar/releases/tag/v0.4.0",
              "assets": [
                {"name": "CreditBar-0.4.0-universal.dmg", "browser_download_url": "https://github.com/varakornpz/creditbar/releases/download/v0.4.0/CreditBar-0.4.0-universal.dmg"}
              ]
            }
            """.data(using: .utf8)!
            return (resp, gh)
        }
        let fallbackOutcome = await checker.checkForUpdates(
            currentVersion: AppVersion(major: 0, minor: 1, patch: 0),
            currentOSVersion: AppVersion(major: 15, minor: 0, patch: 0),
            etag: nil,
            includePrereleases: false
        )
        if case .updateAvailable(let fallbackRelease, _) = fallbackOutcome {
            #expect(fallbackRelease.version == "0.4.0")
        } else {
            Issue.record("Expected fallback updateAvailable, got \(fallbackOutcome)")
        }
    }

    @Test("Downloads DMG and verifies SHA-256 checksum, rejecting tampered binaries")
    func downloadAndChecksumVerification() async throws {
        let payload = Data("fake-universal-dmg-contents-v0.2.0".utf8)
        let expectedSHA = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CreditBarUpdaterTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let checker = UpdateChecker(
            manifestURL: URL(string: "https://updates.creditbar.test/latest.json")!,
            gitHubFallbackURL: nil,
            session: makeMockSession()
        )

        UpdateMockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, payload)
        }

        let validRelease = UpdateReleaseInfo(
            version: "0.2.0",
            downloadURL: URL(string: "https://updates.creditbar.test/CreditBar-0.2.0-universal.dmg")!,
            sha256: expectedSHA
        )
        let savedURL = try await checker.downloadAndVerifyUpdate(validRelease, destinationDirectory: tempDir)
        #expect(savedURL.lastPathComponent == "CreditBar-0.2.0-universal.dmg")
        #expect(try Data(contentsOf: savedURL) == payload)
        #expect(try UpdateChecker.verifyFileChecksum(at: savedURL, expectedSHA256: expectedSHA) == true)

        // Tampered checksum must throw checksumMismatch and not overwrite with unverified bytes
        let tamperedRelease = UpdateReleaseInfo(
            version: "0.2.1",
            downloadURL: URL(string: "https://updates.creditbar.test/CreditBar-0.2.1-universal.dmg")!,
            sha256: String(repeating: "0", count: 64)
        )
        do {
            _ = try await checker.downloadAndVerifyUpdate(tamperedRelease, destinationDirectory: tempDir)
            Issue.record("Expected checksumMismatch error")
        } catch let err as UpdateDownloadError {
            if case .checksumMismatch = err {
                // Expected
            } else {
                Issue.record("Unexpected UpdateDownloadError: \(err)")
            }
        }
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("CreditBar-0.2.1-universal.dmg").path))
    }

    @Test("Enforces 24h auto-check throttle and decodes legacy AppPreferences without update keys")
    func autoCheckThrottleAndLegacyPrefs() throws {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        #expect(UpdateChecker.shouldAutoCheck(lastCheckedAt: nil, intervalHours: 24, now: now) == true)
        #expect(UpdateChecker.shouldAutoCheck(lastCheckedAt: now.addingTimeInterval(-6 * 3600), intervalHours: 24, now: now) == false)
        #expect(UpdateChecker.shouldAutoCheck(lastCheckedAt: now.addingTimeInterval(-25 * 3600), intervalHours: 24, now: now) == true)

        let legacyPrefsJSON = #"{"refreshIntervalMinutes":15,"theme":"dark"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: legacyPrefsJSON)
        #expect(decoded.automaticallyChecksForUpdates == true)
        #expect(decoded.skippedUpdateVersion == nil)
        #expect(decoded.lastUpdateCheckAt == nil)
        #expect(decoded.lastUpdateETag == nil)
    }

    @Test("Enforces strict SemVer parsing/ordering, 300s download timeout, summary line, and fallback ETag isolation")
    func strictSemVerTimeoutSummaryAndFallbackETag() async {
        // Strict SemVer rejects empty segments and orders ASCII consistently with Equatable
        #expect(AppVersion(string: "1..2") == nil)
        #expect(AppVersion(string: "0.2.0-beta..1") == nil)
        let upper = AppVersion(string: "0.2.0-BETA")!
        let lower = AppVersion(string: "0.2.0-beta")!
        #expect(upper != lower)
        #expect(upper < lower)
        #expect(!(lower < upper))

        // Dedicated update session must allow large DMG downloads beyond BalanceFetcher's 20s cap
        let defaultSession = UpdateChecker.makeDefaultSession()
        #expect(defaultSession.configuration.timeoutIntervalForResource >= 300)

        // shortSummaryLine skips bare headers like "## CreditBar v0.2.0" but preserves real summaries
        let releaseWithColonSummary = UpdateReleaseInfo(
            version: "0.2.0",
            downloadURL: URL(string: "https://example.com/CreditBar.dmg")!,
            releaseNotes: "CreditBar v0.2.0: Universal macOS release."
        )
        #expect(releaseWithColonSummary.shortSummaryLine == "CreditBar v0.2.0: Universal macOS release.")
        let releaseWithBareHeading = UpdateReleaseInfo(
            version: "0.2.0",
            downloadURL: URL(string: "https://example.com/CreditBar.dmg")!,
            releaseNotes: "## CreditBar v0.2.0\n\nFaster sync and fixes."
        )
        #expect(releaseWithBareHeading.shortSummaryLine == "Faster sync and fixes.")
        #expect(releaseWithBareHeading.hasChecksum == false)

        // GitHub API fallback must NOT leak its ETag into primary manifest cache
        let checker = UpdateChecker(
            manifestURL: URL(string: "https://updates.creditbar.test/latest.json")!,
            gitHubFallbackURL: URL(string: "https://api.github.test/repos/varakornpz/creditbar/releases/latest")!,
            session: makeMockSession()
        )
        UpdateMockURLProtocol.handler = { req in
            if req.url!.host == "updates.creditbar.test" {
                let resp = HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            }
            let body = """
            {
              "tag_name": "v0.5.0",
              "html_url": "https://github.com/varakornpz/creditbar/releases/tag/v0.5.0",
              "assets": [
                { "name": "CreditBar-0.5.0-universal.dmg", "browser_download_url": "https://github.com/varakornpz/creditbar/releases/download/v0.5.0/CreditBar-0.5.0-universal.dmg" }
              ]
            }
            """.data(using: .utf8)!
            let resp = HTTPURLResponse(
                url: req.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["ETag": "\"gh-api-etag\""]
            )!
            return (resp, body)
        }
        let outcome = await checker.checkForUpdates(
            currentVersion: AppVersion(major: 0, minor: 1, patch: 0),
            currentOSVersion: AppVersion(major: 15, minor: 0, patch: 0),
            etag: nil,
            includePrereleases: false
        )
        if case .updateAvailable(let rel, let returnedETag) = outcome {
            #expect(rel.version == "0.5.0")
            #expect(returnedETag == nil)
        } else {
            Issue.record("Expected updateAvailable from fallback with nil etag, got \(outcome)")
        }
    }

    @Test("Rejects updates without SHA-256, re-verifies before opening, and never overwrites existing files or folders (A07, A08)")
    func requiresChecksumReverifiesAndPreservesExistingFiles() async throws {
        let payload = Data("verified-dmg-bytes-v0.3.0".utf8)
        let expectedSHA = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CreditBarUpdaterSafety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let checker = UpdateChecker(
            manifestURL: URL(string: "https://updates.creditbar.test/latest.json")!,
            gitHubFallbackURL: nil,
            session: makeMockSession()
        )
        UpdateMockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, payload)
        }

        // 1. A07: Missing checksum must throw missingChecksum before downloading
        let unsignedRelease = UpdateReleaseInfo(
            version: "0.3.0",
            downloadURL: URL(string: "https://updates.creditbar.test/CreditBar-0.3.0-universal.dmg")!,
            sha256: nil
        )
        do {
            _ = try await checker.downloadAndVerifyUpdate(unsignedRelease, destinationDirectory: tempDir)
            Issue.record("Expected missingChecksum")
        } catch UpdateDownloadError.missingChecksum {
            // Expected
        }

        // 2. A08: Pre-existing folder AND pre-existing file with the same name must remain untouched
        let existingFolder = tempDir.appendingPathComponent("CreditBar-0.3.0-universal.dmg", isDirectory: true)
        try FileManager.default.createDirectory(at: existingFolder, withIntermediateDirectories: true)
        let markerInFolder = existingFolder.appendingPathComponent("keep-me.txt")
        try Data("user-data".utf8).write(to: markerInFolder)

        let existingFile2 = tempDir.appendingPathComponent("CreditBar-0.3.0-universal-2.dmg")
        try Data("existing-user-file".utf8).write(to: existingFile2)

        let signedRelease = UpdateReleaseInfo(
            version: "0.3.0",
            downloadURL: URL(string: "https://updates.creditbar.test/CreditBar-0.3.0-universal.dmg")!,
            sha256: expectedSHA
        )
        let savedURL = try await checker.downloadAndVerifyUpdate(signedRelease, destinationDirectory: tempDir)
        #expect(savedURL.lastPathComponent == "CreditBar-0.3.0-universal-3.dmg")
        #expect(FileManager.default.fileExists(atPath: markerInFolder.path))
        #expect(try String(contentsOf: existingFile2, encoding: .utf8) == "existing-user-file")

        // 3. A07: verifyBeforeOpening succeeds on genuine file and rejects post-download tampering
        if case .failure(let err) = UpdateChecker.verifyBeforeOpening(fileURL: savedURL, release: signedRelease) {
            Issue.record("Expected verified file, got \(err)")
        }
        try Data("tampered-after-download".utf8).write(to: savedURL)
        if case .failure(.checksumMismatch) = UpdateChecker.verifyBeforeOpening(fileURL: savedURL, release: signedRelease) {
            // Expected
        } else {
            Issue.record("Expected checksumMismatch after post-download tampering")
        }

        // 4. B08: Strict SemVer rejects leading zeroes in core or numeric prerelease identifiers
        #expect(AppVersion(string: "01.2.3") == nil)
        #expect(AppVersion(string: "1.02.3") == nil)
        #expect(AppVersion(string: "1.2.3-01") == nil)
        #expect(AppVersion(string: "0.2.0-beta.1+build.55") != nil)
        #expect(AppVersion(string: "1.2.3-0a") != nil)
    }
}
