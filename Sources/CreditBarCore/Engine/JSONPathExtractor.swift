import Foundation

/// Lightweight, dependency-free JSONPath extractor supporting dot-notation and array indices.
/// Examples:
/// - `balance`
/// - `$.data.total_credits`
/// - `balance_infos[0].total_balance`
/// - `items[1].meta.amount`
public enum JSONPathExtractor {
    public struct DiscoveredNumericField: Identifiable, Hashable, Sendable {
        public var id: String { path }
        public var path: String
        public var value: Double
        public var rawDisplay: String

        public init(path: String, value: Double, rawDisplay: String) {
            self.path = path
            self.value = value
            self.rawDisplay = rawDisplay
        }
    }

    public static func extractValue(from jsonObject: Any, path rawPath: String) -> Any? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalized: String
        if trimmed.hasPrefix("$.") {
            normalized = String(trimmed.dropFirst(2))
        } else if trimmed.hasPrefix("$[") {
            normalized = String(trimmed.dropFirst(1))
        } else if trimmed == "$" {
            return jsonObject
        } else {
            normalized = trimmed
        }

        guard let tokens = tokenize(normalized), !tokens.isEmpty else { return nil }
        var current: Any = jsonObject

        for token in tokens {
            switch token {
            case .key(let key):
                guard let dict = current as? [String: Any], let next = dict[key] else {
                    return nil
                }
                if next is NSNull { return nil }
                current = next
            case .index(let idx):
                guard let array = current as? [Any], idx >= 0, idx < array.count else {
                    return nil
                }
                let next = array[idx]
                if next is NSNull { return nil }
                current = next
            }
        }
        return current
    }

    public static func extractDouble(from jsonObject: Any, path: String) -> Double? {
        guard let value = extractValue(from: jsonObject, path: path) else { return nil }
        return coerceToDouble(value)
    }

    public static func extractFirstDouble(from jsonObject: Any, paths: [String]) -> (value: Double, path: String)? {
        for path in paths {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let value = extractDouble(from: jsonObject, path: trimmed) {
                return (value, trimmed)
            }
        }
        return nil
    }

    public static func extractString(from jsonObject: Any, path: String) -> String? {
        guard let value = extractValue(from: jsonObject, path: path) else { return nil }
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let num = value as? NSNumber {
            return num.stringValue
        }
        return nil
    }

    public static func extractFirstString(from jsonObject: Any, paths: [String]) -> (value: String, path: String)? {
        for path in paths {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let value = extractString(from: jsonObject, path: trimmed) {
                return (value, trimmed)
            }
        }
        return nil
    }

    /// Walks a JSON object and returns all leaf paths that parse as numbers (including numeric strings),
    /// useful for one-click field mapping in the Live JSON Inspector.
    public static func discoverNumericFields(in jsonObject: Any, maxDepth: Int = 5) -> [DiscoveredNumericField] {
        var results: [DiscoveredNumericField] = []
        walk(node: jsonObject, prefix: "", depth: 0, maxDepth: maxDepth, results: &results)
        return results
    }

    public static func prettyPrint(data: Data, maxCharacters: Int = 2000) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data),
           let prettyData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
           let pretty = String(data: prettyData, encoding: .utf8) {
            return truncate(pretty, limit: maxCharacters)
        }
        let raw = String(data: data, encoding: .utf8) ?? "<binary response: \(data.count) bytes>"
        return truncate(raw, limit: maxCharacters)
    }

    // MARK: - Private helpers

    private enum PathToken {
        case key(String)
        case index(Int)
    }

    private static func tokenize(_ path: String) -> [PathToken]? {
        var tokens: [PathToken] = []
        var cursor = path.startIndex

        while cursor < path.endIndex {
            let ch = path[cursor]
            if ch == "." {
                cursor = path.index(after: cursor)
                continue
            }

            if ch == "[" {
                cursor = path.index(after: cursor)
                guard cursor < path.endIndex else { return nil }
                if path[cursor] == "'" || path[cursor] == "\"" {
                    let quote = path[cursor]
                    cursor = path.index(after: cursor)
                    var key = ""
                    var closed = false
                    while cursor < path.endIndex {
                        let c = path[cursor]
                        if c == "\\", path.index(after: cursor) < path.endIndex {
                            cursor = path.index(after: cursor)
                            key.append(path[cursor])
                            cursor = path.index(after: cursor)
                            continue
                        }
                        if c == quote {
                            cursor = path.index(after: cursor)
                            closed = true
                            break
                        }
                        key.append(c)
                        cursor = path.index(after: cursor)
                    }
                    guard closed, cursor < path.endIndex, path[cursor] == "]" else {
                        return nil
                    }
                    cursor = path.index(after: cursor)
                    tokens.append(.key(key))
                } else {
                    guard let closeBracket = path[cursor...].firstIndex(of: "]") else {
                        return nil
                    }
                    let indexStr = String(path[cursor..<closeBracket]).trimmingCharacters(in: .whitespaces)
                    guard let idx = Int(indexStr) else {
                        return nil
                    }
                    tokens.append(.index(idx))
                    cursor = path.index(after: closeBracket)
                }
            } else {
                var end = cursor
                while end < path.endIndex && path[end] != "." && path[end] != "[" {
                    end = path.index(after: end)
                }
                let keyPart = String(path[cursor..<end])
                if !keyPart.isEmpty {
                    tokens.append(.key(keyPart))
                }
                cursor = end
            }
        }
        return tokens
    }

    private static func formatKeySegment(_ key: String, prefix: String) -> String {
        let needsQuoting = key.isEmpty || key.contains(where: { ch in
            ch == "." || ch == "[" || ch == "]" || ch == "'" || ch == "\"" || ch == "\\" || ch.isWhitespace
        })
        if needsQuoting {
            let escaped = key
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            return prefix.isEmpty ? "$['\(escaped)']" : "\(prefix)['\(escaped)']"
        }
        return prefix.isEmpty ? key : "\(prefix).\(key)"
    }

    private static func coerceToDouble(_ value: Any) -> Double? {
        // Avoid interpreting JSON booleans as 0.0 / 1.0 (NSNumber wraps Bool in Objective-C bridging)
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return nil
            }
            let d = number.doubleValue
            return d.isFinite ? d : nil
        }
        if let str = value as? String {
            return BalanceFormatter.parseLocalizedNumber(str)
        }
        return nil
    }

    private static func walk(
        node: Any,
        prefix: String,
        depth: Int,
        maxDepth: Int,
        results: inout [DiscoveredNumericField]
    ) {
        guard depth <= maxDepth else { return }

        if let dict = node as? [String: Any] {
            for key in dict.keys.sorted() {
                guard let child = dict[key], !(child is NSNull) else { continue }
                let nextPath = formatKeySegment(key, prefix: prefix)
                walk(node: child, prefix: nextPath, depth: depth + 1, maxDepth: maxDepth, results: &results)
            }
        } else if let array = node as? [Any] {
            for (idx, child) in array.prefix(5).enumerated() {
                guard !(child is NSNull) else { continue }
                let nextPath = "\(prefix)[\(idx)]"
                walk(node: child, prefix: nextPath, depth: depth + 1, maxDepth: maxDepth, results: &results)
            }
        } else if !prefix.isEmpty, let numeric = coerceToDouble(node) {
            let display: String
            if let str = node as? String {
                display = "\"\(str)\""
            } else {
                display = String(numeric)
            }
            results.append(DiscoveredNumericField(path: prefix, value: numeric, rawDisplay: display))
        }
    }

    private static func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let idx = text.index(text.startIndex, offsetBy: limit)
        return String(text[..<idx]) + "\n… (truncated)"
    }
}
