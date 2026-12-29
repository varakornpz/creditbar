import Foundation
import Testing
@testable import CreditBarCore

@Suite("JSONPathExtractor Tests")
struct JSONPathExtractorTests {
    @Test("Extracts OpenRouter credits fields and computes remaining")
    func openRouterCredits() throws {
        let json = """
        {
          "data": {
            "total_credits": 100.5,
            "total_usage": 25.75
          }
        }
        """.data(using: .utf8)!
        let obj = try JSONSerialization.jsonObject(with: json)

        let total = JSONPathExtractor.extractDouble(from: obj, path: "data.total_credits")
        let used = JSONPathExtractor.extractDouble(from: obj, path: "$.data.total_usage")

        #expect(total == 100.5)
        #expect(used == 25.75)
    }

    @Test("Extracts DeepSeek nested array string number and currency")
    func deepSeekBalance() throws {
        let json = """
        {
          "is_available": true,
          "balance_infos": [
            {
              "currency": "CNY",
              "total_balance": "110.25",
              "granted_balance": "10.00",
              "topped_up_balance": "100.25"
            }
          ]
        }
        """.data(using: .utf8)!
        let obj = try JSONSerialization.jsonObject(with: json)

        let balance = JSONPathExtractor.extractDouble(from: obj, path: "balance_infos[0].total_balance")
        let currency = JSONPathExtractor.extractString(from: obj, path: "balance_infos[0].currency")

        #expect(balance == 110.25)
        #expect(currency == "CNY")
        // Booleans must NOT be coerced to 1.0
        #expect(JSONPathExtractor.extractDouble(from: obj, path: "is_available") == nil)
    }

    @Test("Supports fallback path ordering for OpenUncensored or custom endpoints")
    func fallbackPaths() throws {
        let json = """
        {
          "status": "ok",
          "data": {
            "credits": "$14.82"
          }
        }
        """.data(using: .utf8)!
        let obj = try JSONSerialization.jsonObject(with: json)

        let match = JSONPathExtractor.extractFirstDouble(
            from: obj,
            paths: ["balance", "credits", "data.balance", "data.credits"]
        )

        #expect(match?.path == "data.credits")
        #expect(match?.value == 14.82)
    }

    @Test("Discovers numeric leaf fields for live JSON inspector")
    func discoverNumericFields() throws {
        let json = """
        {
          "ok": true,
          "usd_balance": "129.46",
          "meta": {
            "count": 3,
            "note": "hello"
          }
        }
        """.data(using: .utf8)!
        let obj = try JSONSerialization.jsonObject(with: json)

        let fields = JSONPathExtractor.discoverNumericFields(in: obj)
        let paths = Set(fields.map(\.path))

        #expect(paths.contains("usd_balance"))
        #expect(paths.contains("meta.count"))
        #expect(!paths.contains("ok"))
        #expect(!paths.contains("meta.note"))
    }

    @Test("Rejects non-finite numeric strings like NaN and Infinity")
    func rejectsNonFiniteStrings() throws {
        let json = """
        {
          "a": "NaN",
          "b": "Infinity",
          "c": "-Infinity",
          "valid": "12.50"
        }
        """.data(using: .utf8)!
        let obj = try JSONSerialization.jsonObject(with: json)

        #expect(JSONPathExtractor.extractDouble(from: obj, path: "a") == nil)
        #expect(JSONPathExtractor.extractDouble(from: obj, path: "b") == nil)
        #expect(JSONPathExtractor.extractDouble(from: obj, path: "c") == nil)
        #expect(JSONPathExtractor.extractDouble(from: obj, path: "valid") == 12.50)

        let discovered = JSONPathExtractor.discoverNumericFields(in: obj)
        #expect(discovered.map(\.path) == ["valid"])
    }

    @Test("Round-trips flat dotted JSON keys and parses European decimal commas without inflating values (B10)")
    func flatDottedKeysAndLocaleDecimals() throws {
        let json = """
        {
          "wallet.balance": "€12,34",
          "nested": {
            "euro.amount": "1.250,50",
            "us_amount": "$1,250.50",
            "ambiguous": "1,2,3"
          }
        }
        """.data(using: .utf8)!
        let obj = try JSONSerialization.jsonObject(with: json)

        let discovered = JSONPathExtractor.discoverNumericFields(in: obj)
        let byPath = Dictionary(uniqueKeysWithValues: discovered.map { ($0.path, $0.value) })

        // Every discovered path must round-trip cleanly via extractDouble
        for field in discovered {
            let extracted = JSONPathExtractor.extractDouble(from: obj, path: field.path)
            #expect(extracted == field.value)
        }
        #expect(byPath["$['wallet.balance']"] == 12.34)
        #expect(byPath["nested['euro.amount']"] == 1250.50)
        #expect(byPath["nested.us_amount"] == 1250.50)
        #expect(JSONPathExtractor.extractDouble(from: obj, path: "nested.ambiguous") == nil)

        // Threshold input matches the same locale-safe rules and rejects internal spaces/symbols
        #expect(BalanceFormatter.parseThresholdInput("€12,34") == (true, 12.34))
        #expect(BalanceFormatter.parseThresholdInput("1.250,50") == (true, 1250.50))
        #expect(BalanceFormatter.parseThresholdInput("1,2,3").valid == false)
        #expect(BalanceFormatter.parseThresholdInput("12,3456").valid == false)
        #expect(BalanceFormatter.parseLocalizedNumber("1 2") == nil)
        #expect(BalanceFormatter.parseLocalizedNumber("1$2") == nil)
    }
}
