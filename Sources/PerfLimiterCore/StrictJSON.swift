// StrictJSON.swift: reads JSON that came from somebody else. JSONSerialization keeps one of two
// equal keys without saying so and turns `true` and `1` into the same kind of number; a file that
// is to be judged must not be read two ways. Numbers keep their exact decimal value.
import Foundation

enum StrictJSON: Equatable {
    case null, bool(Bool), number(Decimal, isInteger: Bool), string(String)
    case array([StrictJSON]), object([String: StrictJSON])

    struct Problem: Error, Equatable { var text: String }

    static func parse(_ data: Data) throws -> StrictJSON {
        guard String(data: data, encoding: .utf8) != nil else { throw Problem(text: "The file is not plain text (UTF-8).") }
        var p = Parser(bytes: [UInt8](data))
        let v = try p.value(depth: 0)
        p.space()
        guard p.at == p.bytes.count else { throw p.fail("There is something after the end of the data") }
        return v
    }

    private struct Parser {
        let bytes: [UInt8]
        var at = 0
        /// The format needs three levels. More would only be there to exhaust the stack.
        static let deepest = 8

        func fail(_ what: String) -> Problem {
            let line = bytes.prefix(at).reduce(1) { $1 == 10 ? $0 + 1 : $0 }
            return Problem(text: "\(what) (line \(line)).")
        }
        var next: UInt8? { at < bytes.count ? bytes[at] : nil }
        mutating func space() { while let c = next, c == 32 || c == 9 || c == 10 || c == 13 { at += 1 } }
        mutating func take(_ c: Character) -> Bool {
            space()
            guard next == c.asciiValue else { return false }
            at += 1; return true
        }
        mutating func word(_ w: String) -> Bool {
            guard bytes[at...].starts(with: w.utf8) else { return false }
            at += w.utf8.count; return true
        }

        mutating func value(depth: Int) throws -> StrictJSON {
            guard depth < Self.deepest else { throw fail("The data is nested too deeply") }
            space()
            switch next {
            case UInt8(ascii: "{"): return try object(depth)
            case UInt8(ascii: "["): return try array(depth)
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "n") where word("null"): return .null
            case UInt8(ascii: "t") where word("true"): return .bool(true)
            case UInt8(ascii: "f") where word("false"): return .bool(false)
            case nil: throw fail("The file ends too early")
            default: return try number()
            }
        }
        mutating func object(_ depth: Int) throws -> StrictJSON {
            at += 1
            var out: [String: StrictJSON] = [:]
            if take("}") { return .object(out) }
            repeat {
                space()
                guard next == UInt8(ascii: "\"") else { throw fail("A field name in quotes is missing") }
                let key = try string()
                guard take(":") else { throw fail("A colon is missing after a field name") }
                guard out[key] == nil else { throw fail("The field “\(key.shown)” is there twice") }
                out[key] = try value(depth: depth + 1)
            } while take(",")
            guard take("}") else { throw fail("A comma or closing brace is missing") }
            return .object(out)
        }
        mutating func array(_ depth: Int) throws -> StrictJSON {
            at += 1
            var out: [StrictJSON] = []
            if take("]") { return .array(out) }
            repeat { out.append(try value(depth: depth + 1)) } while take(",")
            guard take("]") else { throw fail("A comma or closing bracket is missing") }
            return .array(out)
        }
        mutating func string() throws -> String {
            let start = at
            at += 1
            while let c = next {
                if c == UInt8(ascii: "\"") {
                    at += 1
                    // Escapes are left to Foundation; the piece is a complete JSON string here.
                    guard let s = (try? JSONSerialization.jsonObject(with: Data(bytes[start..<at]), options: .fragmentsAllowed)) as? String
                    else { throw fail("A text could not be read") }
                    return s
                }
                at += c == UInt8(ascii: "\\") ? 2 : 1
            }
            at = min(at, bytes.count)
            throw fail("A text has no closing quote")
        }
        mutating func number() throws -> StrictJSON {
            let start = at
            func digit(_ c: UInt8?) -> Bool { c.map { (48...57).contains($0) } ?? false }
            if next == UInt8(ascii: "-") { at += 1 }
            guard digit(next) else { throw fail("Something here is not a value") }
            if next == 48 { at += 1; if digit(next) { throw fail("A number starts with 0") } } else { while digit(next) { at += 1 } }
            var whole = true
            if next == UInt8(ascii: ".") { whole = false; at += 1; guard digit(next) else { throw fail("A number is incomplete") }; while digit(next) { at += 1 } }
            if next == UInt8(ascii: "e") || next == UInt8(ascii: "E") {
                whole = false; at += 1
                if next == UInt8(ascii: "+") || next == UInt8(ascii: "-") { at += 1 }
                guard digit(next) else { throw fail("A number is incomplete") }
                while digit(next) { at += 1 }
            }
            // 24 characters hold every value a measurement can have, exactly, with room for × 100.
            guard at - start <= 24, let d = Decimal(string: String(decoding: bytes[start..<at], as: UTF8.self), locale: Locale(identifier: "en_US_POSIX")), d.isFinite
            else { throw fail("A number is too long or too large") }
            return .number(d, isInteger: whole)
        }
    }
}

extension String {
    /// A piece of somebody else's file inside a message: short, on one line, no control characters.
    public var shown: String {
        let clean = unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format }
        let s = String(String.UnicodeScalarView(clean))
        return s.count > 40 ? s.prefix(40) + "…" : s
    }
}
