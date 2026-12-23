import Foundation

struct UpdateRelease: Decodable {
    let version: String
    let build: Int
    let download: URL
}

enum UpdateChannel {
    static var localFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Plano/Updates", isDirectory: true)
    }

    static func available(at feed: URL, installedBuild: Int) async throws -> UpdateRelease? {
        let data: Data
        if feed.isFileURL {
            data = try Data(contentsOf: feed)
        } else {
            guard feed.scheme == "https" else { throw URLError(.unsupportedURL) }
            let request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            let (bytes, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.scheme == "https" else { throw URLError(.badServerResponse) }
            data = bytes
        }
        let release = try JSONDecoder().decode(UpdateRelease.self, from: data)
        guard release.build > 0, !release.version.isEmpty,
              (release.download.scheme == "https" && release.download.host != nil) ||
              (release.download.scheme == nil && release.download.absoluteString == "Plano-macOS.zip")
        else { throw URLError(.cannotParseResponse) }
        return release.build > installedBuild ? release : nil
    }
}
