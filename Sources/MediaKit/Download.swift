import AppKit
import Observation
import SwiftUI

enum DownloadFormat: String, CaseIterable, Identifiable {
    case editing, best, mp3, wav

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .editing: "Video MP4 (H.264, opens in any editor)"
        case .best: "Video, best quality (may be 4K, VP9 or AV1)"
        case .mp3: "Audio only, MP3"
        case .wav: "Audio only, WAV (for editing)"
        }
    }

    var arguments: [String] {
        switch self {
        case .editing:
            ["-f", "bv*+ba/b", "-S", "vcodec:h264,res,acodec:aac", "--merge-output-format", "mp4"]
        case .best:
            ["-f", "bv*+ba/b", "-S", "res,fps", "--merge-output-format", "mp4/mkv"]
        case .mp3:
            ["-f", "ba/b", "-x", "--audio-format", "mp3", "--audio-quality", "0"]
        case .wav:
            ["-f", "ba/b", "-x", "--audio-format", "wav"]
        }
    }
}

@MainActor
@Observable
final class DownloadJob: Identifiable {
    enum State: Equatable {
        case running, finishing, done, failed(String), cancelled
    }

    let id = UUID()
    let link: String
    let format: DownloadFormat
    var title: String
    var progress = 0.0
    var detail = ""
    var state: State = .running
    var file: URL?
    fileprivate var runner: ProcessRunner?

    init(link: String, format: DownloadFormat) {
        self.link = link
        self.format = format
        self.title = link
    }

    var isActive: Bool { state == .running || state == .finishing }

    func cancel() { runner?.cancel() }
}

@MainActor
@Observable
final class DownloadModel {
    var link = ""
    var format: DownloadFormat = .editing
    var jobs: [DownloadJob] = []

    var folder: URL {
        get {
            access(keyPath: \.folder)
            if let path = UserDefaults.standard.string(forKey: "downloadFolder") {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }
        set {
            withMutation(keyPath: \.folder) {
                UserDefaults.standard.set(newValue.path, forKey: "downloadFolder")
            }
        }
    }

    func start(tools: Tools) {
        let links = link
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
        guard !links.isEmpty else { return }
        link = ""
        for address in links {
            let job = DownloadJob(link: address, format: format)
            jobs.insert(job, at: 0)
            Task { await run(job, tools: tools) }
        }
    }

    func clearFinished() {
        jobs.removeAll { !$0.isActive }
    }

    private func run(_ job: DownloadJob, tools: Tools) async {
        let runner = ProcessRunner()
        job.runner = runner
        var arguments = tools.ytdlpBaseArguments
        arguments += job.format.arguments
        arguments += [
            "--newline", "--no-playlist", "--no-colors", "--progress",
            "--progress-template", "download:MKP %(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s",
            "--print", "before_dl:MKT %(title)s",
            "--print", "after_move:MKF %(filepath)s",
            "-P", folder.path,
            "-o", "%(title).120B [%(id)s].%(ext)s",
            job.link,
        ]

        let status = try? await runner.run(tools.ytdlp, arguments) { line in
            Task { @MainActor in Self.handle(line, job) }
        }
        // Lines reach the job through the main actor; read the file path from
        // the runner too, in case its line has not landed yet.
        if job.file == nil, let line = runner.tail.last(where: { $0.hasPrefix("MKF ") }) {
            job.file = URL(fileURLWithPath: String(line.dropFirst(4)))
        }

        if runner.wasCancelled {
            job.state = .cancelled
        } else if status == 0, job.file != nil {
            job.progress = 1
            job.state = .done
        } else {
            let reason = runner.errorSummary
            job.state = .failed(reason.isEmpty ? String(localized: "The download failed.") : reason)
        }
        job.runner = nil
    }

    private static func handle(_ line: String, _ job: DownloadJob) {
        if line.hasPrefix("MKT ") {
            job.title = String(line.dropFirst(4))
        } else if line.hasPrefix("MKF ") {
            job.file = URL(fileURLWithPath: String(line.dropFirst(4)))
        } else if line.hasPrefix("MKP ") {
            let parts = line.dropFirst(4).split(separator: "|", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            if let percent = Double(parts[0].replacingOccurrences(of: "%", with: "")) {
                job.progress = percent / 100
                if percent >= 100 { job.state = .finishing }
                else if job.state == .finishing { job.state = .running }  // next stream (video, then audio)
            }
            if parts.count >= 3, parts[1] != "N/A", parts[1] != "Unknown B/s" {
                job.detail = "\(parts[1]) · \(parts[2])"
            }
        } else if line.hasPrefix("[Merger]") || line.hasPrefix("[ExtractAudio]") || line.hasPrefix("[VideoConvertor]") {
            job.state = .finishing
        }
    }
}

struct DownloadView: View {
    @Environment(Tools.self) private var tools
    @State private var model = DownloadModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Paste a link from YouTube, Instagram, TikTok and many other sites.")
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("https://…", text: $model.link)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { model.start(tools: tools) }
                    Button("Paste") {
                        if let text = NSPasteboard.general.string(forType: .string) {
                            model.link = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                }
                HStack {
                    Picker("Save as", selection: $model.format) {
                        ForEach(DownloadFormat.allCases) { format in
                            Text(format.title).tag(format)
                        }
                    }
                    .frame(maxWidth: 420)
                    Spacer()
                    Button {
                        model.start(tools: tools)
                    } label: {
                        Label("Download", systemImage: "arrow.down.circle.fill")
                    }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                    .disabled(model.link.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "folder")
                Text("Saving to \(model.folder.lastPathComponent)")
                Button("Change…") { chooseFolder() }
                    .buttonStyle(.link)
                Spacer()
                if model.jobs.contains(where: { !$0.isActive }) {
                    Button("Clear finished") { model.clearFinished() }
                        .buttonStyle(.link)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            if model.jobs.isEmpty {
                EmptyState(symbol: "arrow.down.to.line", text: "Your downloads will show up here.")
            } else {
                List(model.jobs) { job in
                    DownloadRow(job: job)
                }
                .listStyle(.inset)
            }
        }
        .padding(20)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = model.folder
        if panel.runModal() == .OK, let url = panel.url {
            model.folder = url
        }
    }
}

private struct DownloadRow: View {
    let job: DownloadJob

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: job.format == .mp3 || job.format == .wav ? "waveform" : "film")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(job.title).lineLimit(1).truncationMode(.middle)
                switch job.state {
                case .running:
                    ProgressView(value: job.progress)
                    if !job.detail.isEmpty {
                        Text(job.detail).font(.caption).foregroundStyle(.secondary)
                    }
                case .finishing:
                    ProgressView().progressViewStyle(.linear)
                    Text("Finishing…").font(.caption).foregroundStyle(.secondary)
                case .done:
                    Text("Done").font(.caption).foregroundStyle(.green)
                case .cancelled:
                    Text("Cancelled").font(.caption).foregroundStyle(.secondary)
                case .failed(let reason):
                    Text(reason).font(.caption).foregroundStyle(.red).lineLimit(2).textSelection(.enabled)
                }
            }
            Spacer()
            if job.isActive {
                Button { job.cancel() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .help("Cancel")
                    .accessibilityLabel("Cancel")
            } else if let file = job.file, job.state == .done {
                Button { NSWorkspace.shared.activateFileViewerSelecting([file]) } label: {
                    Image(systemName: "magnifyingglass.circle.fill")
                }
                .buttonStyle(.borderless)
                .help("Show in Finder")
                .accessibilityLabel("Show in Finder")
            }
        }
        .padding(.vertical, 4)
    }
}

struct EmptyState: View {
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.tertiary)
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
