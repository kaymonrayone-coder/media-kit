import AppKit
import SwiftUI

@main
struct MediaKitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // One window: files opened from the Dock join its queue instead of
        // opening new windows.
        Window("Media Kit", id: "main") {
            RootView()
                .environment(delegate.tools)
                .environment(delegate.state)
                .frame(minWidth: 640, minHeight: 520)
                .task { await delegate.tools.refresh() }
        }
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environment(delegate.tools)
        }
    }
}

enum Tab: Hashable { case download, convert }

/// What the whole app shares: the open tab and the conversion queue, so files
/// dropped on the Dock icon or opened with "Open With" land in Convert.
@MainActor
@Observable
final class AppState {
    var tab: Tab = .download
    let convert = ConvertModel()
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let tools = Tools()
    let state = AppState()
    private var opened: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started from the command line (swift run), the app is not a
        // regular one until told so.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        state.tab = .convert
        opened += urls
        Task {
            // Files can arrive before the tools are checked at launch.
            while tools.phase == .checking { try? await Task.sleep(for: .milliseconds(100)) }
            let urls = opened
            opened = []
            if !urls.isEmpty { state.convert.add(urls, tools: tools) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct RootView: View {
    @Environment(Tools.self) private var tools
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        switch tools.phase {
        case .ready:
            TabView(selection: $state.tab) {
                DownloadView()
                    .tabItem { Label("Download", systemImage: "arrow.down.circle") }
                    .tag(Tab.download)
                ConvertView(model: state.convert)
                    .tabItem { Label("Convert", systemImage: "arrow.triangle.2.circlepath") }
                    .tag(Tab.convert)
            }
            .padding(.top, 8)
        case .checking:
            ProgressView()
        case .missing, .installing, .failed:
            SetupView()
        }
    }
}

struct SetupView: View {
    @Environment(Tools.self) private var tools

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 52))
                .foregroundStyle(.tint)
            Text("Welcome to Media Kit")
                .font(.largeTitle.bold())
            Text("Media Kit uses free, open-source tools to download and convert: yt-dlp, ffmpeg and deno. They are downloaded once (about 140 MB) from their official sources, and each file is checked before it is installed.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 460)

            switch tools.phase {
            case .installing:
                VStack(spacing: 8) {
                    ProgressView(value: tools.progress).frame(width: 320)
                    Text(tools.status).font(.callout).foregroundStyle(.secondary)
                }
            case .failed:
                Text(tools.status).foregroundStyle(.red).multilineTextAlignment(.center).frame(maxWidth: 460)
                installButton("Try again")
            default:
                installButton("Install tools")
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func installButton(_ title: LocalizedStringKey) -> some View {
        Button(title) { Task { await tools.install() } }
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
    }
}

struct SettingsView: View {
    @Environment(Tools.self) private var tools
    @State private var message = ""

    var body: some View {
        Form {
            Section("Tools") {
                LabeledContent("yt-dlp", value: tools.ytdlpVersion.isEmpty ? "—" : tools.ytdlpVersion)
                HStack {
                    Button("Update yt-dlp") {
                        Task { message = await tools.updateYtdlp() }
                    }
                    .disabled(tools.phase != .ready || tools.updating)
                    if tools.updating { ProgressView().controlSize(.small) }
                }
                if !message.isEmpty {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                Text("If a site stops working, updating yt-dlp usually fixes it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Show tools folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([tools.binDir])
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
    }
}
