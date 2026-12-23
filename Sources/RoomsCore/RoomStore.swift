import Foundation

/// Reads and writes rooms.json. The file is meant to be readable and hand-editable.
public enum RoomStore {
    /// ~/Library/Application Support/Plano/rooms.json
    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Plano", directoryHint: .isDirectory)
            .appending(path: "rooms.json")
    }

    public static func load(from url: URL) throws -> [Room] {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(RoomsFile.self, from: data).rooms
    }

    public static func save(_ rooms: [Room], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(RoomsFile(rooms: rooms)).write(to: url, options: .atomic)
    }

    /// Moves a file that can't be read aside as rooms.unreadable-<time>.json, so saving
    /// afterwards never overwrites spaces that a small typo made unreadable.
    @discardableResult
    public static func setAside(_ url: URL) throws -> URL {
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = url.deletingLastPathComponent().appending(path: "rooms.unreadable-\(stamp).json")
        try FileManager.default.moveItem(at: url, to: aside)
        return aside
    }

    /// Loads the file, writing `seed()` first if there is no file yet.
    public static func loadOrSeed(at url: URL, seed: () -> [Room]) throws -> [Room] {
        if !FileManager.default.fileExists(atPath: url.path) {
            try save(seed(), to: url)
        }
        return try load(from: url)
    }

    /// A readable explanation of a decoding failure, for showing in the menu.
    public static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.dataCorrupted(let ctx):
            return (ctx.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String ?? ctx.debugDescription
        case DecodingError.keyNotFound(let key, let ctx):
            return "Missing \"\(key.stringValue)\" at \(path(ctx))"
        case DecodingError.typeMismatch(_, let ctx), DecodingError.valueNotFound(_, let ctx):
            return "\(ctx.debugDescription) at \(path(ctx))"
        default:
            return error.localizedDescription
        }
    }

    private static func path(_ ctx: DecodingError.Context) -> String {
        ctx.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
    }
}
