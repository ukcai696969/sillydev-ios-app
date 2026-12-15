import Foundation

// MARK: - Tolerant decoding helpers
//
// Lesson from the v1 sign-in bug: the live panel may return nulls, omit
// fields, or send numbers/bools as strings where the spec example shows
// plain values. Every v2 DTO should decode through these helpers so a
// shape surprise degrades to a default instead of failing the screen.

/// Decodes an Int from an int, double, or numeric string; nil otherwise.
struct FlexInt: Decodable {
    let value: Int?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = nil; return }
        if let v = try? c.decode(Int.self) { value = v; return }
        if let v = try? c.decode(Double.self) { value = Int(v); return }
        if let s = try? c.decode(String.self) { value = Int(s) ?? Double(s).map(Int.init); return }
        value = nil
    }
}

/// Decodes a Double from a double, int, or numeric string; nil otherwise.
struct FlexDouble: Decodable {
    let value: Double?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = nil; return }
        if let v = try? c.decode(Double.self) { value = v; return }
        if let s = try? c.decode(String.self) { value = Double(s); return }
        value = nil
    }
}

/// Decodes a Bool from a bool, 0/1 int, or "true"/"false"/"1"/"0" string.
struct FlexBool: Decodable {
    let value: Bool?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = nil; return }
        if let v = try? c.decode(Bool.self) { value = v; return }
        if let v = try? c.decode(Int.self) { value = v != 0; return }
        if let s = try? c.decode(String.self) {
            switch s.lowercased() {
            case "true", "1", "yes": value = true
            case "false", "0", "no": value = false
            default: value = nil
            }
            return
        }
        value = nil
    }
}

/// Decodes a String from a string, or stringifies a number/bool.
struct FlexString: Decodable {
    let value: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = nil; return }
        if let v = try? c.decode(String.self) { value = v; return }
        if let v = try? c.decode(Int.self) { value = String(v); return }
        if let v = try? c.decode(Double.self) { value = String(v); return }
        if let v = try? c.decode(Bool.self) { value = v ? "true" : "false"; return }
        value = nil
    }
}

extension KeyedDecodingContainer {
    func flexInt(_ key: Key, default fallback: Int = 0) -> Int {
        ((try? decodeIfPresent(FlexInt.self, forKey: key)) ?? nil)?.value ?? fallback
    }
    func flexIntOpt(_ key: Key) -> Int? {
        ((try? decodeIfPresent(FlexInt.self, forKey: key)) ?? nil)?.value
    }
    func flexDouble(_ key: Key, default fallback: Double = 0) -> Double {
        ((try? decodeIfPresent(FlexDouble.self, forKey: key)) ?? nil)?.value ?? fallback
    }
    func flexDoubleOpt(_ key: Key) -> Double? {
        ((try? decodeIfPresent(FlexDouble.self, forKey: key)) ?? nil)?.value
    }
    func flexBool(_ key: Key, default fallback: Bool = false) -> Bool {
        ((try? decodeIfPresent(FlexBool.self, forKey: key)) ?? nil)?.value ?? fallback
    }
    func flexString(_ key: Key, default fallback: String = "") -> String {
        ((try? decodeIfPresent(FlexString.self, forKey: key)) ?? nil)?.value ?? fallback
    }
    func flexStringOpt(_ key: Key) -> String? {
        ((try? decodeIfPresent(FlexString.self, forKey: key)) ?? nil)?.value
    }
}

/// Money in minor units (pence) -> "£6.16". Negative keeps its sign.
func formatPence(_ pence: Int) -> String {
    let sign = pence < 0 ? "-" : ""
    let absPence = abs(pence)
    return "\(sign)£\(absPence / 100).\(String(format: "%02d", absPence % 100))"
}

/// Money already in pounds -> "£6.16".
func formatPounds(_ pounds: Double) -> String {
    String(format: "£%.2f", pounds)
}
