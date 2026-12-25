import Foundation
import RoomsCore

/// Looks for a newer version among Plano's releases on GitHub. Only when you ask: Plano
/// never goes online by itself.
enum UpdateChannel {
    struct Release: Decodable {
        let tag_name: String
        var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
    }

    /// GitHub answered, but not with a release: often its hourly limit for one address.
    struct Unavailable: LocalizedError {
        let status: Int
        var errorDescription: String? {
            L("O GitHub não respondeu agora (código \(status)). Tente mais tarde ou abra a página de versões.",
              "GitHub can’t answer right now (code \(status)). Try later or open the releases page.")
        }
    }

    static func explain(_ error: Error) -> String {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet: L("Este Mac está sem internet.", "This Mac is offline.")
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .dnsLookupFailed:
            L("Não deu para falar com o GitHub. Veja a conexão e tente de novo.", "Couldn’t reach GitHub. Check the connection and try again.")
        default: error.localizedDescription
        }
    }

    static let latest = URL(string: "https://api.github.com/repos/Douglock/plano/releases/latest")!
    static let download = URL(string: "https://github.com/Douglock/plano/releases/latest/download/Plano.dmg")!
    static let changes = URL(string: "https://github.com/Douglock/plano/releases/latest")!

    /// The newest version, or nil when `installed` is at least as new.
    static func newer(than installed: String) async throws -> String? {
        let request = URLRequest(url: latest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Unavailable(status: status) }
        let version = try JSONDecoder().decode(Release.self, from: data).version
        return Version.isNewer(version, than: installed) ? version : nil
    }
}
