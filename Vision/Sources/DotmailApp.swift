import SwiftUI

enum HomeKey: String, Codable, Hashable { case mail }

@main
struct DotmailApp: App {
    @State private var box = Mailbox()
    @State private var room = Room()

    var body: some Scene {
        WindowGroup("Dotmail", id: "home", for: HomeKey.self) { _ in
            Home()
                .environment(box)
                .environment(room)
                .frame(minWidth: 900, minHeight: 600)
        } defaultValue: { .mail }
        .defaultSize(width: 1180, height: 805)
        .windowResizability(.contentMinSize)

        notes(stack: false)
        notes(stack: true)

        ImmersiveSpace(id: "room") {
            RoomSpace().environment(box).environment(room)
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }

    private func notes(stack: Bool) -> some Scene {
        WindowGroup("Desktop", id: stack ? "stack" : "note", for: WindowLink.self) { $link in
            NoteWindow(link: link)
                .environment(box)
                .environment(room)
                .frame(minWidth: 370, minHeight: 320)
        }
        .defaultSize(width: 450, height: stack ? 630 : 340)
        .windowResizability(.contentMinSize)
        .defaultWindowPlacement { _, context in
            if let home = context.windows.first(where: { $0.id == "home" }) {
                WindowPlacement(stack ? .leading(home) : .trailing(home))
            } else {
                WindowPlacement()
            }
        }
    }
}

struct Home: View {
    @Environment(Room.self) private var room
    @Environment(Mailbox.self) private var box
    @State private var settings = false
    @State private var writing = false

    var body: some View {
        @Bindable var box = box
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                DotMark()
                Text("Dotmail").font(.title.weight(.bold))
                Spacer()
                Picker("View", selection: $box.tab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                .onChange(of: box.tab) { box.focus = nil }
                Spacer()
                if box.busy { ProgressView() }
                if box.connected {
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        Task { await box.sync() }
                    }
                    .labelStyle(.iconOnly)
                    .disabled(box.busy)
                    Button("New message", systemImage: "square.and.pencil") { writing = true }
                        .labelStyle(.iconOnly)
                        .disabled(box.busy)
                }
                RoomButton()
                Button(box.mode.rawValue, systemImage: "gearshape") { settings = true }
                    .disabled(box.busy)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 18)
            Divider()
            if room.phase == .open { RoomBar() }
            if let warning = box.warning {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text(warning).font(.callout)
                    Spacer()
                    Button("Dismiss", systemImage: "xmark") { box.warning = nil }.labelStyle(.iconOnly)
                }
                .padding(.horizontal, 30).padding(.vertical, 6)
            }
            ZStack {
                Group {
                    switch box.tab {
                    case .days: Days()
                    case .inbox: Inbox()
                    case .desktop: Desktop()
                    }
                }
                .id(box.id)
                .opacity(box.focus == nil ? 1 : 0)
                .allowsHitTesting(box.focus == nil)
                .accessibilityHidden(box.focus != nil)

                if let id = box.focus, let source = box.timeline.sources[id] {
                    Conversation(source: source, anchor: id)
                        .id(id)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if box.connected && box.hasOlder && box.focus == nil && box.tab != .desktop {
                HStack {
                    if let oldest = box.timeline.cards.last {
                        Text("Loaded back to \(oldest.message.time.formatted(date: .abbreviated, time: .omitted))")
                            .foregroundStyle(.secondary)
                    }
                    Button("Load older messages", systemImage: "clock.arrow.circlepath") {
                        Task { await box.sync(older: true) }
                    }.disabled(box.busy)
                }
                .font(.callout)
                .padding(.bottom, 12)
            }
        }
        .sheet(isPresented: $settings) { Account() }
        .sheet(isPresented: $writing) { Compose(thread: nil) }
    }
}

struct Topic: View {
    let thread: MailThread

    var style: (String, Color) {
        let term = (thread.title + " " + thread.label).lowercased()
        if term.contains("film") { return ("film", .purple) }
        if term.contains("budget") || term.contains("finance") { return ("banknote", .mint) }
        if term.contains("travel") || term.contains("train") { return ("tram.fill", .cyan) }
        if term.contains("photo") { return ("camera.fill", .orange) }
        if term.contains("sound") { return ("headphones", .pink) }
        if term.contains("research") { return ("text.book.closed.fill", .teal) }
        return ("bubble.left.and.bubble.right.fill", .blue)
    }

    var body: some View {
        Image(systemName: style.0)
            .foregroundStyle(style.1)
            .frame(width: 37, height: 37)
            .background(style.1.opacity(0.16), in: .rect(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

private struct DotMark: View {
    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(red: 0.32, green: 0.48, blue: 0.82),
                                                    Color(red: 0.17, green: 0.17, blue: 0.44)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            ForEach(0..<5, id: \.self) { i in
                Circle().fill(.white).frame(width: 17, height: 17)
                    .offset(y: -8).rotationEffect(.degrees(Double(i) * 72))
            }
            HStack(spacing: 5) {
                Ellipse().frame(width: 3.6, height: 7)
                Ellipse().frame(width: 3.6, height: 7)
            }.foregroundStyle(Color(red: 0.13, green: 0.14, blue: 0.29))
        }
        .frame(width: 44, height: 44)
        .accessibilityHidden(true)
    }
}
