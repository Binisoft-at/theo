import Foundation

/// Reading and writing loose JSON for the Claude API. JSONSerialization hands numbers and
/// booleans back as different types on Apple platforms and on Linux, so every read goes
/// through these helpers instead of a plain `as? Int`.
enum ClaudeJSON {
    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any]
    }

    static func object(_ text: String) -> [String: Any]? {
        object(Data(text.utf8))
    }

    /// Sorted keys and unescaped slashes: the same value always gives the same bytes, which
    /// prompt caching needs.
    static func data(_ value: Any) -> Data {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return Data("{}".utf8)
        }
        return data
    }

    static func text(_ value: Any) -> String {
        String(decoding: data(value), as: UTF8.self)
    }

    /// A schema as text with each object's "properties" in the order of its "required" list
    /// (JSON outputs write required properties in the schema's order) and every other key
    /// sorted: the same value always gives the same bytes.
    static func schemaText(_ value: Any) -> String {
        if let dict = value as? [String: Any] {
            let order = dict["required"] as? [String] ?? []
            let parts = dict.keys.sorted().map { key -> String in
                guard key == "properties", let props = dict[key] as? [String: Any] else {
                    return scalar(key) + ":" + schemaText(dict[key] ?? NSNull())
                }
                let names = order.filter { props[$0] != nil } + props.keys.filter { !order.contains($0) }.sorted()
                return scalar(key) + ":{" + names.map { scalar($0) + ":" + schemaText(props[$0] ?? NSNull()) }.joined(separator: ",") + "}"
            }
            return "{" + parts.joined(separator: ",") + "}"
        }
        if let list = value as? [Any] { return "[" + list.map(schemaText).joined(separator: ",") + "]" }
        return scalar(value)
    }

    /// One string, number, boolean or null as JSON text.
    static func scalar(_ value: Any) -> String {
        String(text([value]).dropFirst().dropLast())
    }

    static func string(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        return nil
    }

    /// A trimmed string; numbers are taken as text, anything else is nil.
    static func trimmed(_ value: Any?) -> String? {
        if let text = value as? String { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let number = number(value) { return MailText.number(number) }
        return nil
    }

    /// A number; a JSON true or false is not one (on Linux even `1 is Bool` holds, so the
    /// test is on the boxed type).
    static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            if CFNumberLike.isBool(number) { return nil }
            let double = number.doubleValue
            return double.isFinite ? double : nil
        }
        if let double = value as? Double { return double.isFinite ? double : nil }
        if let int = value as? Int { return Double(int) }
        if let text = value as? String {
            return Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).flatMap { $0.isFinite ? $0 : nil }
        }
        return nil
    }

    static func int(_ value: Any?) -> Int? {
        guard let number = number(value), abs(number) < 1e15 else { return nil }
        return Int(number.rounded())
    }

    static func bool(_ value: Any?) -> Bool? {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String {
            switch text.lowercased() {
            case "true", "yes": return true
            case "false", "no": return false
            default: return nil
            }
        }
        return nil
    }

    static func dictionary(_ value: Any?) -> [String: Any]? { value as? [String: Any] }

    static func array(_ value: Any?) -> [Any]? { value as? [Any] }

    /// The JSON object in a model's text: the whole text when it is one, else the first
    /// balanced {...} that reads as an object (braces inside strings don't count), else the
    /// first balanced one. Models without structured outputs may wrap it in prose or a fence.
    static func outermostObject(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), object(trimmed) != nil { return trimmed }
        let scalars = Array(trimmed.unicodeScalars)
        var firstBalanced: String?
        var start = 0
        while start < scalars.count {
            guard let open = scalars[start...].firstIndex(of: "{") else { break }
            if let end = balancedEnd(scalars, from: open) {
                var piece = String.UnicodeScalarView()
                piece.append(contentsOf: scalars[open...end])
                let candidate = String(piece)
                if object(candidate) != nil { return candidate }
                if firstBalanced == nil { firstBalanced = candidate }
            }
            start = open + 1
        }
        return firstBalanced
    }

    /// The index of the brace that closes the one at `open`, or nil.
    static func balancedEnd(_ scalars: [Unicode.Scalar], from open: Int) -> Int? {
        var depth = 0
        var inString = false
        var escaped = false
        var index = open
        while index < scalars.count {
            let c = scalars[index]
            if inString {
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inString = false
                }
            } else if c == "\"" {
                inString = true
            } else if c == "{" {
                depth += 1
            } else if c == "}" {
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return nil
    }
}

/// Telling a JSON boolean from a number: both arrive as NSNumber, a boolean as its own
/// subclass (CFBoolean on Apple platforms, __NSCFBoolean on Linux).
enum CFNumberLike {
    static func isBool(_ number: NSNumber) -> Bool {
        #if canImport(Darwin)
        return CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        return String(describing: type(of: number)).contains("Boolean")
        #endif
    }
}

/// A small builder for the JSON schemas of structured outputs. Every object gets
/// `additionalProperties: false` and lists all its properties as required, which structured
/// outputs ask for; a value that may be missing is nullable instead of optional.
enum ClaudeSchema {
    typealias Node = [String: Any]

    static func object(_ properties: [(String, Node)], description: String? = nil) -> Node {
        var node: Node = [
            "type": "object",
            "properties": Dictionary(properties, uniquingKeysWith: { a, _ in a }),
            "required": properties.map(\.0),
            "additionalProperties": false
        ]
        if let description { node["description"] = description }
        return node
    }

    static func string(_ description: String? = nil) -> Node {
        described(["type": "string"], description)
    }

    static func nullableString(_ description: String? = nil) -> Node {
        described(["type": ["string", "null"]], description)
    }

    static func number(_ description: String? = nil) -> Node {
        described(["type": "number"], description)
    }

    static func integer(_ description: String? = nil) -> Node {
        described(["type": "integer"], description)
    }

    static func choice(_ values: [String], _ description: String? = nil) -> Node {
        described(["type": "string", "enum": values], description)
    }

    static func array(_ items: Node, _ description: String? = nil) -> Node {
        described(["type": "array", "items": items], description)
    }

    /// A value or null. Written with anyOf, which structured outputs document for nullable
    /// objects and enums (a type list works only for plain values).
    static func nullable(_ node: Node, _ description: String? = nil) -> Node {
        described(["anyOf": [node, ["type": "null"]]], description)
    }

    static func described(_ node: Node, _ description: String?) -> Node {
        guard let description else { return node }
        var copy = node
        copy["description"] = description
        return copy
    }
}
