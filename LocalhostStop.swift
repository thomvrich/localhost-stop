import SwiftUI
import CoreText
import ServiceManagement

// MARK: - Engine

struct Server: Identifiable {
    let pid: Int32
    let port: Int
    let name: String
    let folder: String
    var id: String { "\(pid):\(port)" }
}

enum Scanner {
    static func lsof(_ args: [String]) -> [String] {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    static func scan() -> [Server] {
        var pid: Int32 = 0
        var name = ""
        var found: [String: (pid: Int32, port: Int, name: String)] = [:]

        for line in lsof(["+c", "0", "-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"]) {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = Int32(value) ?? 0
            case "c": name = value
            case "n":
                if pid > 0, let port = value.split(separator: ":").last.flatMap({ Int($0) }) {
                    found["\(pid):\(port)"] = (pid, port, name)
                }
            default: break
            }
        }
        if found.isEmpty { return [] }

        // The folder each process was started from
        let pids = Set(found.values.map { String($0.pid) }).joined(separator: ",")
        var folders: [Int32: String] = [:]
        var current: Int32 = 0
        for line in lsof(["-a", "-p", pids, "-d", "cwd", "-Fpn"]) {
            let value = String(line.dropFirst())
            if line.first == "p" { current = Int32(value) ?? 0 }
            if line.first == "n" { folders[current] = value }
        }

        return found.values
            .map { Server(pid: $0.pid, port: $0.port, name: $0.name, folder: folders[$0.pid] ?? "/") }
            .sorted { $0.port < $1.port }
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var servers: [Server] = []
    @Published var showAll = false
    @Published var byPort = false               // Show all in plain number order
    @Published var stubborn: Set<String> = []   // ignored a polite stop
    @Published var stopping: Set<String> = []   // clicked, waiting to see if it quits
    @Published var confirming: String?          // system server waiting for a yes
    @Published var confirmingAll = false
    @Published var opensAtLogin = SMAppService.mainApp.status == .enabled

    // Apps and system services usually run from "/", dev servers from a project folder
    func isYours(_ server: Server) -> Bool {
        server.folder != "/" && !server.folder.hasPrefix(NSHomeDirectory() + "/Library/")
    }

    // servers is already in port order, so each group stays in port order too
    var visible: [Server] {
        let yours = servers.filter { isYours($0) }
        if !showAll { return yours }
        return byPort ? servers : yours + servers.filter { !isYours($0) }
    }

    // First system server when grouped: gets a line above it
    var firstOther: String? {
        guard showAll, !byPort, servers.contains(where: { isYours($0) }) else { return nil }
        return servers.first(where: { !isYours($0) })?.id
    }

    private var watching = false

    init() {
        // Opening the menu bar window makes it key
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.watch() }
        }
        watch()
    }

    // Scan now, then every 3 seconds until the window closes. Nothing runs while it is closed.
    func watch() {
        if watching {
            Task { await refresh() }
            return
        }
        watching = true
        Task {
            repeat {
                await refresh()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            } while windowIsOpen
            watching = false
        }
    }

    // The menu bar item is a small window too, so go by height
    private var windowIsOpen: Bool {
        NSApplication.shared.windows.contains { $0.isVisible && $0.frame.height > 80 }
    }

    func refresh() async {
        servers = await Task.detached { Scanner.scan() }.value
    }

    // Yours stop on one click. Anything else asks first.
    func requestStop(_ server: Server) {
        if isYours(server) {
            stop(server)
        } else {
            confirming = server.id
        }
    }

    func stop(_ server: Server) {
        confirming = nil
        guard !stopping.contains(server.id) else { return }
        stopping.insert(server.id)
        Task {
            defer { stopping.remove(server.id) }
            await refresh()
            // Only signal if that process still holds that port
            guard servers.contains(where: { $0.id == server.id }) else { return }
            kill(server.pid, stubborn.contains(server.id) ? SIGKILL : SIGTERM)
            // Give it up to two seconds to quit
            for _ in 0..<5 {
                try? await Task.sleep(nanoseconds: 400_000_000)
                await refresh()
                if !servers.contains(where: { $0.id == server.id }) {
                    stubborn.remove(server.id)
                    return
                }
            }
            stubborn.insert(server.id)
        }
    }

    // Your servers only. Ones showing the yellow sign are left alone, since forcing should be deliberate.
    var stoppable: [Server] {
        servers.filter { isYours($0) && !stubborn.contains($0.id) && !stopping.contains($0.id) }
    }

    func stopAll() {
        confirmingAll = false
        for server in stoppable { stop(server) }
    }

    func open(_ server: Server) {
        if let url = URL(string: "http://localhost:\(server.port)") {
            NSWorkspace.shared.open(url)
        }
    }

    func toggleLogin() {
        let app = SMAppService.mainApp
        do {
            if app.status == .enabled { try app.unregister() } else { try app.register() }
        } catch {
            NSSound.beep()
        }
        if app.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        refreshLogin()
    }

    func refreshLogin() {
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - UI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

// JetBrains Mono if it is bundled or installed, otherwise the system monospaced font
func mono(_ size: CGFloat, bold: Bool = false) -> Font {
    let name = bold ? "JetBrainsMono-Bold" : "JetBrainsMono-Regular"
    return NSFont(name: name, size: size) != nil
        ? .custom(name, fixedSize: size)
        : .system(size: size, weight: bold ? .bold : .regular, design: .monospaced)
}

// Signs are the SVG files in art/: edit those to change them
func art(_ name: String, size: CGFloat, template: Bool = false) -> NSImage {
    let image = Bundle.main.url(forResource: name, withExtension: "svg").flatMap { NSImage(contentsOf: $0) }
        ?? NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: nil)
        ?? NSImage()
    image.size = NSSize(width: size, height: size)
    image.isTemplate = template   // template: macOS picks black or white to suit the menu bar
    return image
}

// The green highway sign: starts at 104 wide and stretches with the name
struct PortSign: View {
    let port: Int
    let name: String

    private var width: CGFloat {
        let portWidth = CGFloat(String(port).count + 1) * 7.8
        let nameWidth = CGFloat(name.count) * 6.6
        return min(220, max(104, 16 + portWidth + 12 + nameWidth + 2))
    }

    var body: some View {
        HStack(spacing: 0) {
            Text(":\(String(port))").font(mono(13, bold: true)).fixedSize()
            Spacer(minLength: 12)
            Text(name).font(mono(11)).lineLimit(1).truncationMode(.tail)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 8)
        .frame(width: width, height: 24)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color(hex: 0x008447)))
        .overlay(RoundedRectangle(cornerRadius: 3.5).strokeBorder(Color.white, lineWidth: 1).padding(1.5))
    }
}

struct ScrollFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

// Plain ObservableObject instead of @State, which needs a macro plugin the command line tools lack
final class ScrollTracker: ObservableObject {
    @Published var offset: CGFloat = 0
}

struct ContentView: View {
    @ObservedObject var model: Model
    @Environment(\.colorScheme) private var scheme
    @StateObject private var scroll = ScrollTracker()

    private let rowHeight: CGFloat = 48
    private var dark: Bool { scheme == .dark }
    private var background: Color { Color(hex: dark ? 0x303030 : 0xECECEC) }
    private var foreground: Color { dark ? .white : .black }
    private var dim: Color { Color(hex: dark ? 0xA8A8A8 : 0x5C5C5C) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("//localhost:stop").font(mono(16, bold: true))
                .frame(height: 24)

            HStack(spacing: 8) {
                stopAllControls
                Spacer(minLength: 0)
                checkbox("Open at Login", on: model.opensAtLogin,
                         help: "Start //localhost:stop when you log in.") { model.toggleLogin() }
            }
            .frame(height: 22)
            .padding(.bottom, 2)
            .onAppear {
                model.watch()
                model.refreshLogin()
                model.confirmingAll = false
            }

            list

            HStack {
                showAllButton
                if model.showAll {
                    checkbox("By Port", on: model.byPort,
                             help: "List every server in number order.") { model.byPort.toggle() }
                        .padding(.leading, 4)
                }
                Spacer()
                Button { NSApplication.shared.terminate(nil) } label: {
                    Text("Exit").font(mono(11)).foregroundColor(dim)
                        .padding(.horizontal, 10).frame(height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 4)
        }
        .foregroundColor(foreground)
        .padding(12)
        .frame(width: 300)
        .background(background)
    }

    // Asks first. Cancel appears where Stop all was, so a double-click can't stop anything.
    @ViewBuilder
    private var stopAllControls: some View {
        let count = model.stoppable.count
        if model.confirmingAll && count > 0 {
            Button { model.confirmingAll = false } label: {
                Text("Cancel").font(mono(11)).fixedSize()
                    .frame(width: 60, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { model.stopAll() } label: {
                Text("Stop \(count)").font(mono(11)).foregroundColor(.white).fixedSize()
                    .padding(.horizontal, 10).frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(hex: 0xC8102E)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Button { model.confirmingAll = true } label: {
                Text("Stop All").font(mono(11)).fixedSize()
                    .foregroundColor(Color(hex: dark ? 0xE0E0E0 : 0x222222))
                    .padding(.horizontal, 10).frame(height: 22)
                    .overlay(RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color(hex: 0x969696, opacity: 0.55), lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(count == 0)
            .opacity(count == 0 ? 0.4 : 1)
            .help("Stop all of your servers. macOS and other apps are left alone.")
        }
    }

    // Grows to six rows, then scrolls
    private var list: some View {
        let count = model.visible.count
        let height = CGFloat(min(max(count, 1), 6)) * rowHeight
        let content = CGFloat(count) * rowHeight
        let scrolls = count > 6

        return HStack(spacing: 6) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    if count == 0 {
                        Text("Road Clear").font(mono(12))
                            .frame(maxWidth: .infinity).frame(height: rowHeight)
                    }
                    ForEach(model.visible) { server in
                        row(server)
                    }
                }
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: ScrollFrameKey.self, value: geometry.frame(in: .named("list")))
                })
            }
            .coordinateSpace(name: "list")
            .onPreferenceChange(ScrollFrameKey.self) { scroll.offset = -$0.minY }

            if scrolls {
                let thumb = height * height / content
                let top = min(max(scroll.offset * height / content, 0), height - thumb)
                Capsule()
                    .fill(Color(hex: 0xA0A0A0, opacity: 0.55))
                    .frame(width: 6, height: thumb)
                    .offset(y: top)
                    .frame(height: height, alignment: .top)
            }
        }
        .frame(height: height)
    }

    private func row(_ server: Server) -> some View {
        let stopping = model.stopping.contains(server.id)
        return Group {
            if model.confirming == server.id {
                confirmRow(server)
            } else {
                serverRow(server)
            }
        }
        .frame(height: rowHeight)
        .opacity(stopping ? 0.4 : 1)
        .disabled(stopping)
        .overlay(alignment: .top) {
            if model.firstOther == server.id {
                Rectangle().fill(dim.opacity(0.45)).frame(height: 1)
            }
        }
    }

    private func serverRow(_ server: Server) -> some View {
        let stubborn = model.stubborn.contains(server.id)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Button { model.open(server) } label: {
                    PortSign(port: server.port, name: server.name)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open localhost:\(String(server.port)) in your browser (\(server.name))")
                Text(stubborn ? "Didn’t stop. Force it?" : (server.folder as NSString).abbreviatingWithTildeInPath)
                    .font(mono(10))
                    .foregroundColor(dim)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(server.folder)
            }
            Spacer(minLength: 0)
            Button { model.requestStop(server) } label: {
                Image(nsImage: art(stubborn ? "force" : "stop", size: stubborn ? 30 : 24))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(stubborn ? "Didn't stop when asked. This ends it immediately, and unsaved work may be lost." : "Stop")
            .accessibilityLabel("\(stubborn ? "Force stop" : "Stop") server on port \(String(server.port))")
        }
    }

    // Cancel sits where the stop sign was, so a double-click can't stop anything
    private func confirmRow(_ server: Server) -> some View {
        let word = model.stubborn.contains(server.id) ? "Force" : "Stop"
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(word) \(server.name)?").font(mono(11, bold: true))
                    .lineLimit(1).truncationMode(.middle)
                Text("Part of macOS or an app").font(mono(10)).foregroundColor(dim).lineLimit(1)
            }
            .help("\(server.name) on port \(String(server.port)), running from \(server.folder)")
            Spacer(minLength: 0)
            Button { model.stop(server) } label: {
                Text(word).font(mono(11)).foregroundColor(.white)
                    .fixedSize()
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(hex: 0xC8102E)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { model.confirming = nil } label: {
                Text("Cancel").font(mono(11))
                    .fixedSize()
                    .frame(height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func checkbox(_ title: String, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(on ? Color(hex: 0x0057DB) : Color.clear)
                    .overlay(RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(on ? Color(hex: 0x0057DB) : Color(hex: 0x969696, opacity: 0.8), lineWidth: 1))
                    .overlay(Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold)).foregroundColor(.white).opacity(on ? 1 : 0))
                    .frame(width: 13, height: 13)
                Text(title).font(mono(11)).foregroundColor(dim).fixedSize()
            }
            .frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
    }

    private var showAllButton: some View {
        let on = model.showAll
        let blue = Color(hex: 0x0057DB)
        return Button { model.showAll.toggle() } label: {
            Text("Show All").font(mono(11))
                .foregroundColor(on ? .white : Color(hex: dark ? 0xE0E0E0 : 0x222222))
                .padding(.horizontal, 10).frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? blue : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(on ? blue : Color(hex: 0x969696, opacity: 0.55), lineWidth: 1))
                .overlay(RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(Color.white, lineWidth: 1).padding(1).opacity(on ? 1 : 0))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Also show servers run by macOS and your other apps.")
    }
}

@main
struct LocalhostStopApp: App {
    @StateObject private var model = Model()

    init() {
        for url in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            ContentView(model: model)
        } label: {
            Image(nsImage: art("menubar", size: 18, template: true))
                .accessibilityLabel("Localhost Stop")
        }
        .menuBarExtraStyle(.window)
    }
}
