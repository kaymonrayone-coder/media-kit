import CryptoKit
import Foundation
import Observation

/// The free tools Media Kit drives: yt-dlp (downloads), ffmpeg/ffprobe
/// (audio and video) and deno (lets yt-dlp read YouTube). They are not
/// bundled: the first launch downloads them from their official sources and
/// checks each file's SHA-256 before installing it.
enum ToolSource {
    /// ffmpeg and ffprobe for Apple silicon, built by Martin Riedl
    /// (https://ffmpeg.martin-riedl.de). Pinned: a new build is a code change.
    static let ffmpegBase = "https://ffmpeg.martin-riedl.de/download/macos/arm64/1797088830_N-129895-g2e35c08f41"
    static let ffmpegSHA256 = "15a432b28852067691481a9a91ecac3fba741c19cc00eff99fcf8a8135a85d20"
    static let ffprobeSHA256 = "fc0a454f648baf4b8e2c1aa299307c29bb2713eb97afe73d383824d77121c563"

    /// deno from its official GitHub release. Pinned.
    static let denoURL = "https://github.com/denoland/deno/releases/download/v2.9.10/deno-aarch64-apple-darwin.zip"
    static let denoSHA256 = "ca251cc3a3e5372d6e3e45fe897f618b85b810996d23397d5c07c2581e7d0b85"

    /// yt-dlp changes often (sites change often), so the latest official
    /// release is used and checked against that release's own SHA2-256SUMS.
    static let ytdlpURL = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos"
    static let ytdlpSums = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/SHA2-256SUMS"
}

enum ToolError: LocalizedError {
    case checksum(String)
    case missingChecksum
    case unzip(String)

    var errorDescription: String? {
        switch self {
        case .checksum(let name):
            return String(localized: "The download of \(name) did not match its checksum, so it was not installed.")
        case .missingChecksum:
            return String(localized: "Could not read the official checksum for yt-dlp.")
        case .unzip(let name):
            return String(localized: "Could not unpack \(name).")
        }
    }
}

@MainActor
@Observable
final class Tools {
    enum Phase: Equatable {
        case checking, missing, installing, ready, failed
    }

    var phase: Phase = .checking
    var status = ""
    var progress = 0.0
    var ytdlpVersion = ""
    var updating = false

    let binDir: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        binDir = support.appendingPathComponent("MediaKit/bin", isDirectory: true)
    }

    var ytdlp: URL { binDir.appendingPathComponent("yt-dlp") }
    var ffmpeg: URL { binDir.appendingPathComponent("ffmpeg") }
    var ffprobe: URL { binDir.appendingPathComponent("ffprobe") }
    var deno: URL { binDir.appendingPathComponent("deno") }

    private var all: [URL] { [ytdlp, ffmpeg, ffprobe, deno] }

    /// Arguments every yt-dlp run needs to find the other tools.
    var ytdlpBaseArguments: [String] {
        ["--ffmpeg-location", binDir.path, "--js-runtimes", "deno:\(deno.path)", "--no-update"]
    }

    func refresh() async {
        let fm = FileManager.default
        guard all.allSatisfy({ fm.isExecutableFile(atPath: $0.path) }) else {
            phase = .missing
            return
        }
        phase = .ready
        await readVersion()
    }

    private func readVersion() async {
        let runner = ProcessRunner()
        if (try? await runner.run(ytdlp, ["--version"])) == 0 {
            ytdlpVersion = runner.tail.last ?? ""
        }
    }

    func install() async {
        phase = .installing
        progress = 0
        do {
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)

            status = String(localized: "Downloading yt-dlp (1 of 4)…")
            let sums = try await text(from: ToolSource.ytdlpSums)
            guard let line = sums.split(separator: "\n").first(where: { $0.hasSuffix("  yt-dlp_macos") }),
                  let sha = line.split(separator: " ").first else { throw ToolError.missingChecksum }
            try await installFile(from: ToolSource.ytdlpURL, sha256: String(sha), name: "yt-dlp", zipped: false)
            progress = 0.25

            status = String(localized: "Downloading ffmpeg (2 of 4)…")
            try await installFile(from: ToolSource.ffmpegBase + "/ffmpeg.zip", sha256: ToolSource.ffmpegSHA256, name: "ffmpeg", zipped: true)
            progress = 0.5

            status = String(localized: "Downloading ffprobe (3 of 4)…")
            try await installFile(from: ToolSource.ffmpegBase + "/ffprobe.zip", sha256: ToolSource.ffprobeSHA256, name: "ffprobe", zipped: true)
            progress = 0.75

            status = String(localized: "Downloading deno (4 of 4)…")
            try await installFile(from: ToolSource.denoURL, sha256: ToolSource.denoSHA256, name: "deno", zipped: true)
            progress = 1

            status = ""
            await refresh()
        } catch {
            status = error.localizedDescription
            phase = .failed
        }
    }

    /// yt-dlp updates itself in place (and checks its own signature).
    func updateYtdlp() async -> String {
        updating = true
        defer { updating = false }
        let runner = ProcessRunner()
        let status = (try? await runner.run(ytdlp, ["-U"])) ?? -1
        await readVersion()
        if status == 0 {
            return String(localized: "yt-dlp is up to date (\(ytdlpVersion)).")
        }
        return runner.errorSummary
    }

    // MARK: - Downloads

    private func text(from address: String) async throws -> String {
        let (data, _) = try await URLSession.shared.data(from: URL(string: address)!)
        return String(decoding: data, as: UTF8.self)
    }

    private func installFile(from address: String, sha256: String, name: String, zipped: Bool) async throws {
        let (downloaded, response) = try await URLSession.shared.download(from: URL(string: address)!)
        defer { try? FileManager.default.removeItem(at: downloaded) }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw URLError(.badServerResponse)
        }

        let data = try Data(contentsOf: downloaded, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256.lowercased() else { throw ToolError.checksum(name) }

        let fm = FileManager.default
        let target = binDir.appendingPathComponent(name)
        var source = downloaded
        var scratch: URL?
        if zipped {
            let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            scratch = folder
            let runner = ProcessRunner()
            let status = try await runner.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", downloaded.path, folder.path])
            let candidates = (fm.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
            guard status == 0, let found = candidates.first(where: { $0.lastPathComponent == name }) else {
                throw ToolError.unzip(name)
            }
            source = found
        }
        defer { if let scratch { try? fm.removeItem(at: scratch) } }

        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.copyItem(at: source, to: target)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
    }
}
