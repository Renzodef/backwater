import Foundation

enum SubsonicDates {
    static func parse(_ text: String) -> Date? {
        var value = text
        if let dot = value.firstIndex(of: ".") {
            let tail = value[dot...]
            let zone = tail.firstIndex { $0 == "Z" || $0 == "+" || $0 == "-" }
            value = String(value[..<dot]) + (zone.map { String(tail[$0...]) } ?? "Z")
        }
        if !value.hasSuffix("Z"), value.range(of: #"[+-]\d{2}:?\d{2}$"#, options: .regularExpression) == nil {
            value += "Z"
        }
        return try? Date(value, strategy: .iso8601)
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: seconds > 100_000_000_000 ? seconds / 1000 : seconds)
            }
            let text = try container.decode(String.self)
            guard let date = parse(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unreadable date \(text)")
            }
            return date
        }
        return decoder
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

public enum BackwaterCoding {
    public static func decoder() -> JSONDecoder { SubsonicDates.decoder() }
    public static func encoder() -> JSONEncoder { SubsonicDates.encoder() }
}
