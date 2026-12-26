import Foundation
import Testing
@testable import CreditBarCore

final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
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

@Suite("BalanceFetcher Tests", .serialized)
struct BalanceFetcherTests {
    private func makeFetcher() -> BalanceFetcher {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return BalanceFetcher(session: URLSession(configuration: config))
    }

    @Test("Computes remaining = total - used for OpenRouter credits")
    func openRouterComputedRemaining() async {
        MockURLProtocol.handler = { request in
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-test")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let body = #"{"data":{"total_credits":50.0,"total_usage":12.5}}"#.data(using: .utf8)!
            return (response, body)
        }

        let account = TrackedAccount(
            displayName: "OpenRouter",
            presetID: "openrouter-credits",
            endpointURL: "https://openrouter.ai/api/v1/credits",
            remainingPaths: [],
            totalPaths: ["data.total_credits"],
            usedPaths: ["data.total_usage"]
        )

        let snap = await makeFetcher().fetchBalance(for: account, apiKey: "sk-or-test")
        #expect(snap.status == .ok)
        #expect(snap.remaining == 37.5)
        #expect(snap.total == 50.0)
        #expect(snap.used == 12.5)
        #expect(snap.currency == "USD")
    }

    @Test("Handles POST with custom x-api-key header (NanoGPT)")
    func nanoGPTPost() async {
        MockURLProtocol.handler = { request in
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "x-api-key") == "ng-secret")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            let body = #"{"usd_balance":"1.25"}"#.data(using: .utf8)!
            return (response, body)
        }

        let account = TrackedAccount(
            displayName: "NanoGPT",
            presetID: "nanogpt",
            method: .post,
            endpointURL: "https://nano-gpt.com/api/check-balance",
            authHeaderName: "x-api-key",
            authHeaderPrefix: "",
            requestBody: "{}",
            remainingPaths: ["usd_balance"],
            lowBalanceThreshold: 2.0
        )

        let snap = await makeFetcher().fetchBalance(for: account, apiKey: "ng-secret")
        #expect(snap.status == .lowBalance)
        #expect(snap.remaining == 1.25)
    }

    @Test("Classifies HTTP 401 as authError and HTTP 402 as depleted")
    func statusErrors() async {
        let account = TrackedAccount(
            displayName: "OpenUncensored",
            presetID: "openuncensored",
            endpointURL: "https://api.openuncensored.com/v1/credits",
            remainingPaths: ["balance"]
        )

        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (response, #"{"error":"invalid_api_key"}"#.data(using: .utf8)!)
        }
        let authSnap = await makeFetcher().fetchBalance(for: account, apiKey: "ou-bad")
        #expect(authSnap.status == .authError)

        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 402, httpVersion: nil, headerFields: nil)!
            return (response, #"{"error":"insufficient_quota"}"#.data(using: .utf8)!)
        }
        let depletedSnap = await makeFetcher().fetchBalance(for: account, apiKey: "ou-empty")
        #expect(depletedSnap.status == .depleted)
        #expect(depletedSnap.remaining == 0)
    }
}
