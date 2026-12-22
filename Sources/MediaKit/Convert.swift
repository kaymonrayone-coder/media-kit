import AppKit
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum MediaKind: String {
    case image, audio, video

    static func of(_ url: URL) -> MediaKind? {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return nil }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        return nil
    }
}

enum Target: String, CaseIterable, Identifiable {
    case jpeg, png, mp3, wav, m4a, mp4, prores

    var id: String { rawValue }

    static func choices(for kind: MediaKind) -> [Target] {
        switch kind {
        case .image: [.jpeg, .png]
        case .audio: [.mp3, .wav, .m4a]
        case .video: [.mp4, .prores, .mp3, .wav]
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .jpeg: "JPEG"
        case .png: "PNG"
        case .mp3: "MP3 (320 kbps)"
        case .wav: "WAV (24-bit, 48 kHz)"
        case .m4a: "M4A (AAC)"
        case .mp4: "MP4 (H.264)"
        case .prores: "ProRes Proxy (for editing)"
        }
    }

    var fileExtension: String {
        switch self {
        case .prores: "mov"
        case .jpeg: "jpg"
        default: rawValue
        }
    }

    /// ffmpeg options between the input and the output file.
    var ffmpegArguments: [String] {
        switch self {
        case .mp3: ["-vn", "-c:a", "libmp3lame", "-b:a", "320k"]
        case .wav: ["-vn", "-c:a", "pcm_s24le", "-ar", "48000"]
        case .m4a: ["-vn", "-c:a", "aac", "-b:a", "256k"]
        case .mp4:
            ["-c:v", "h264_videotoolbox", "-q:v", "65", "-pix_fmt", "yuv420p",
             "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart"]
        case .prores:
            ["-c:v", "prores_ks", "-profile:v", "0", "-vendor", "apl0", "-pix_fmt", "yuv422p10le",
             "-vf", "scale='min(1920,iw)':-2", "-c:a", "pcm_s16le"]
        case .jpeg, .png: []
        }
    }
}

@MainActor
@Observable
final class ConvertJob: Identifiable {
    enum State: Equatable {
        case waiting, running, done, failed(String), cancelled
    }

    let id = UUID()
    let input: URL
    let kind: MediaKind
    let target: Target
    var output: URL?
    var progress = 0.0
    var state: State = .waiting
    fileprivate var runner: ProcessRunner?

    init(input: URL, kind: MediaKind, target: Target) {
        self.input = input
        self.kind = kind
        self.target = target
    }

    var isActive: Bool { state == .waiting || state == .running }

    func cancel() {
        if state == .waiting { state = .cancelled }
        runner?.cancel()
    }
}

@MainActor
@Observable
final class ConvertModel {
    var imageTarget: Target = .jpeg
    var audioTarget: Target = .mp3
    var videoTarget: Target = .mp4
    var jobs: [ConvertJob] = []
    var skipped: [String] = []
    private var working = false

    func add(_ urls: [URL], tools: Tools) {
        skipped = []
        for url in urls {
            guard let kind = MediaKind.of(url) else {
                skipped.append(url.lastPathComponent)
                continue
            }
            let target = switch kind {
            case .image: imageTarget
            case .audio: audioTarget
            case .video: videoTarget
            }
            jobs.insert(ConvertJob(input: url, kind: kind, target: target), at: 0)
        }
        if !working { Task { await work(tools: tools) } }
    }

    func clearFinished() {
        jobs.removeAll { !$0.isActive }
    }

    /// One file at a time: video encoding already uses the whole machine.
    private func work(tools: Tools) async {
        working = true
        defer { working = false }
        while let job = jobs.last(where: { $0.state == .waiting }) {
            job.state = .running
            do {
                let suffix = job.target == .prores ? " Proxy" : ""
                let output = Self.freeName(for: job.input, ext: job.target.fileExtension, suffix: suffix)
                job.output = output
                if job.kind == .image {
                    try await Self.convertImage(job.input, to: output, as: job.target)
                } else {
                    try await convertMedia(job, to: output, tools: tools)
                }
                if job.state == .running {
                    job.progress = 1
                    job.state = .done
                }
            } catch {
                if job.state == .running { job.state = .failed(error.localizedDescription) }
                if let output = job.output { try? FileManager.default.removeItem(at: output) }
            }
            job.runner = nil
        }
    }

    /// "Clip.mov" → "Clip.mp4", or "Clip 2.mp4" if that name is taken.
    /// Proxies get " Proxy" ("Clip Proxy.mov"), as editors expect.
    static func freeName(for input: URL, ext: String, suffix: String = "") -> URL {
        let folder = input.deletingLastPathComponent()
        let base = input.deletingPathExtension().lastPathComponent + suffix
        var candidate = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(number)").appendingPathExtension(ext)
            number += 1
        }
        return candidate
    }

    /// Photos (HEIC, RAW, PNG, TIFF…) through macOS itself, keeping metadata
    /// and orientation.
    private static func convertImage(_ input: URL, to output: URL, as target: Target) async throws {
        try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(input as CFURL, nil) else {
                throw ConvertError.unreadable
            }
            let type = (target == .png ? UTType.png : UTType.jpeg).identifier as CFString
            guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type, 1, nil) else {
                throw ConvertError.unwritable
            }
            let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.92]
            CGImageDestinationAddImageFromSource(destination, source, 0, options as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw ConvertError.unwritable }
        }.value
    }

    private func convertMedia(_ job: ConvertJob, to output: URL, tools: Tools) async throws {
        let duration = await Self.duration(of: job.input, ffprobe: tools.ffprobe)
        let runner = ProcessRunner()
        job.runner = runner
        let arguments = ["-hide_banner", "-nostdin", "-n", "-i", job.input.path]
            + job.target.ffmpegArguments
            + ["-progress", "pipe:1", "-nostats", output.path]
        let status = try await runner.run(tools.ffmpeg, arguments) { line in
            guard duration > 0, line.hasPrefix("out_time_us="),
                  let micros = Double(line.dropFirst("out_time_us=".count)) else { return }
            let value = min(max(micros / 1_000_000 / duration, 0), 1)
            Task { @MainActor in job.progress = value }
        }
        if runner.wasCancelled {
            job.state = .cancelled
            try? FileManager.default.removeItem(at: output)
        } else if status != 0 {
            throw ConvertError.tool(runner.errorSummary)
        }
    }

    private static func duration(of input: URL, ffprobe: URL) async -> Double {
        let runner = ProcessRunner()
        let arguments = ["-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", input.path]
        guard (try? await runner.run(ffprobe, arguments)) == 0, let line = runner.tail.last else { return 0 }
        return Double(line) ?? 0
    }
}

enum ConvertError: LocalizedError {
    case unreadable, unwritable, tool(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "This file could not be read.")
        case .unwritable: String(localized: "The converted file could not be saved.")
        case .tool(let reason): reason.isEmpty ? String(localized: "The conversion failed.") : reason
        }
    }
}

struct ConvertView: View {
    @Environment(Tools.self) private var tools
    @Bindable var model: ConvertModel
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                targetRow("Photos to", symbol: "photo", kind: .image, selection: $model.imageTarget)
                targetRow("Audio to", symbol: "waveform", kind: .audio, selection: $model.audioTarget)
                targetRow("Video to", symbol: "film", kind: .video, selection: $model.videoTarget)
            }

            dropZone

            if !model.skipped.isEmpty {
                Text("Not a photo, audio or video file: \(model.skipped.joined(separator: ", "))")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            if model.jobs.isEmpty {
                Text("Converted files are saved next to the originals.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("Converted files are saved next to the originals.")
                    Spacer()
                    if model.jobs.contains(where: { !$0.isActive }) {
                        Button("Clear finished") { model.clearFinished() }.buttonStyle(.link)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                List(model.jobs) { job in
                    ConvertRow(job: job)
                }
                .listStyle(.inset)
            }
        }
        .padding(20)
    }

    private func targetRow(_ label: LocalizedStringKey, symbol: String, kind: MediaKind, selection: Binding<Target>) -> some View {
        GridRow {
            Label(label, systemImage: symbol)
            Picker(label, selection: selection) {
                ForEach(Target.choices(for: kind)) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .gridColumnAlignment(.leading)
        }
    }

    private var dropZone: some View {
        RoundedRectangle(cornerRadius: 14)
            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.5))
            .background(RoundedRectangle(cornerRadius: 14).fill(targeted ? Color.accentColor.opacity(0.08) : .clear))
            .frame(minHeight: 130, maxHeight: model.jobs.isEmpty ? .infinity : 130)
            .overlay {
                VStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 30))
                    Text("Drop photos, audio or video here")
                    Button("Choose files…") { choose() }
                }
                .foregroundStyle(.secondary)
            }
            .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                Task { model.add(await Self.urls(from: providers), tools: tools) }
                return true
            }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK {
            model.add(panel.urls, tools: tools)
        }
    }

    private static func urls(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL {
                urls.append(url)
            } else if let data = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) {
                urls.append(url)
            }
        }
        return urls
    }
}

private struct ConvertRow: View {
    let job: ConvertJob

    private var symbol: String {
        switch job.kind {
        case .image: "photo"
        case .audio: "waveform"
        case .video: "film"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.secondary).frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(job.input.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                    Text(job.target.title).foregroundStyle(.secondary).lineLimit(1)
                }
                switch job.state {
                case .waiting:
                    Text("Waiting…").font(.caption).foregroundStyle(.secondary)
                case .running:
                    if job.kind == .image {
                        ProgressView().progressViewStyle(.linear)
                    } else {
                        ProgressView(value: job.progress)
                    }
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
            } else if job.state == .done, let output = job.output {
                Button { NSWorkspace.shared.activateFileViewerSelecting([output]) } label: {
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
