import Foundation

/// Decides whether a filters file may be used at all. The same check runs in the app and in CI.
public enum FilterValidator {
    public enum Failure: Error, Equatable {
        /// Not JSON, a missing or unknown key, or a value of the wrong type. Says where.
        case malformed(String)
        case unsupportedFormat(Int)
    }

    /// Strict decode plus every limit. Throws on a security violation; returns the file otherwise.
    /// Rules this engine cannot run are not a failure: `FilterSet` leaves them out.
    public static func validate(_ data: Data) throws -> FilterFile {
        // Before the rest, so that a later format is named as such.
        let format = try decode(Header.self, from: data).format
        guard format == FilterFile.currentFormat else { throw Failure.unsupportedFormat(format) }
        let file = try decode(FilterFile.self, from: data)

        // LIMITS (docs/PLAN.md section 17, "Trust") go here. Not built yet: until they are, only trusted
        // files, such as the bundled one, may be passed in.

        return file
    }

    private struct Header: Decodable { let format: Int }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch let error as DecodingError {
            throw Failure.malformed(describe(error))
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        let (context, missing): (DecodingError.Context, CodingKey?) = switch error {
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .dataCorrupted(let c): (c, nil)
        case .keyNotFound(let key, let c): (c, key)
        @unknown default: (.init(codingPath: [], debugDescription: "\(error)"), nil)
        }
        let path = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        let reason = missing.map { "Missing key \"\($0.stringValue)\"" } ?? context.debugDescription
        return path.isEmpty ? reason : "\(path): \(reason)"
    }
}
