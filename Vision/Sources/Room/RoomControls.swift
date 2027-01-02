import SwiftUI

struct RoomButton: View {
    @Environment(Room.self) private var room
    @Environment(Mailbox.self) private var box
    @Environment(\.openImmersiveSpace) private var enter
    @Environment(\.dismissImmersiveSpace) private var leave

    var body: some View {
        let inside = room.phase == .open
        Button(inside ? "Exit Room" : "Room", systemImage: inside ? "visionpro.slash" : "visionpro") {
            if inside {
                room.phase = .closing
                Task { await leave() }
            } else {
                room.enter(enter, box: box)
            }
        }
        .disabled(room.switching)
        #if DEBUG && targetEnvironment(simulator)
        .task {
            if box.mode == .demo, CommandLine.arguments.contains("-RoomPreview") {
                room.enter(enter, box: box)
            }
        }
        #endif
        .help(inside ? "Hide room notes and keep their positions" : "Find or place notes in your surroundings")
    }
}

struct RoomBar: View {
    @Environment(Room.self) private var room
    @Environment(Mailbox.self) private var box
    @State private var choosing = false

    var body: some View {
        HStack(spacing: 14) {
            #if targetEnvironment(simulator)
            Label("Preview", systemImage: "visionpro").foregroundStyle(.cyan)
            #endif
            if let problem = room.problem {
                Text(problem)
                Spacer()
                Button("Try again") { room.start(box) }
            } else if !room.ready {
                ProgressView()
                Text("Starting room tracking…")
                Spacer()
            } else if let link = room.pending {
                Image(systemName: link.stack ? "square.stack.3d.up.fill" : "note.text").foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title(link)).font(.headline).lineLimit(1)
                    Text(room.saving ? "Saving position…" : room.foundSurfaces
                         ? "Pinch a teal surface to place, or pinch and drag to preview."
                         : "Look around for a wall or tabletop.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                #if !targetEnvironment(simulator)
                Button("Image target", systemImage: "photo") { choosing = true }
                    .sheet(isPresented: $choosing) {
                        ImageTargetPicker { target in
                            guard room.pending == link, room.phase == .open else { return }
                            do {
                                try box.place(link, at: .image(target))
                                room.pending = nil
                            } catch { box.warning = error.localizedDescription }
                        }
                    }
                    .disabled(room.saving)
                #endif
                Button("Cancel") { room.pending = nil }.disabled(room.saving)
            } else if let selection = room.reading, let card = box.timeline.sources[selection.messageID] {
                Circle().fill(Color(uiColor: .thread(selection.threadID))).frame(width: 14, height: 14)
                Text(card.thread.name).font(.headline).lineLimit(1)
                let count = box.threadMap.links(for: selection.threadID).filter { room.visible.contains($0) }.count
                Text(count == 1 ? "1 placement" : "\(count) placements").foregroundStyle(.secondary)
                Spacer()
                Button("All threads", systemImage: "point.3.connected.trianglepath.dotted") { room.reading = nil }
            } else {
                let count = box.placements.count
                let waiting = box.placements.first { $0.pin.image != nil && !room.visible.contains($0.link) }
                if count > 0 {
                    Text("\(room.visible.count) of \(count) found").font(.headline)
                    if let target = waiting?.pin.image {
                        Text("Looking for “\(target.name)” · \(Int((target.width * 100).rounded())) cm")
                            .lineLimit(1)
                    } else if room.visible.count < count {
                        Text("Look around the original location or move a note from Desktop.")
                    } else {
                        Text("Select Thread on a note to follow the conversation.")
                    }
                } else {
                    Text("Peel a card or day onto a wall or table, or place a saved note from Desktop.")
                }
                Spacer()
                if room.visible.count > 1 {
                    Button(room.showThreads ? "Hide threads" : "Show threads",
                           systemImage: room.showThreads ? "eye.slash" : "eye") {
                        room.showThreads.toggle()
                    }
                }
                if box.tab != .desktop {
                    Button("Desktop", systemImage: "square.grid.2x2") { box.tab = .desktop }
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 28).padding(.vertical, 10)
        .background(Color.teal.opacity(0.13))
    }

    private func title(_ link: WindowLink) -> String {
        if link.stack, let day = box.mail.stacks.first(where: { $0.id == link.id }) {
            return day.time.formatted(date: .long, time: .omitted)
        }
        return box.timeline.sources[link.id]?.thread.name ?? "Desktop note"
    }
}

struct PeelButton: View {
    @Environment(Mailbox.self) private var box
    @Environment(Room.self) private var room
    @Environment(\.openImmersiveSpace) private var enter
    @Environment(\.openWindow) private var openWindow
    let saved: Bool
    var stack = false
    let save: () -> WindowLink

    var body: some View {
        let inRoom = room.phase == .open
        let peel = stack ? "Peel day" : "Peel"
        let title = saved ? (stack ? "Open stack" : "Open note") : peel
        let symbol = stack ? "square.stack.3d.up" : saved ? "arrow.up.right.square" : "note"
        Menu {
            Button("Place in Room", systemImage: "visionpro", action: place)
            Button("Open in window", systemImage: "macwindow", action: window)
        } label: {
            Label(inRoom ? (saved ? "Place" : peel) : title, systemImage: inRoom ? "pin" : symbol)
        } primaryAction: {
            if inRoom { place() } else { window() }
        }
        .font(.callout)
        .disabled(room.switching)
        .help(inRoom ? "Choose a surface or image target" : "Open a window or choose Place in Room")
    }

    private func place() {
        openWindow(id: "home", value: HomeKey.mail)
        room.enter(enter, box: box, carrying: save())
    }
    private func window() { openWindow(id: stack ? "stack" : "note", value: save()) }
}

struct PlaceButton: View {
    @Environment(Mailbox.self) private var box
    @Environment(Room.self) private var room
    @Environment(\.openImmersiveSpace) private var enter
    @Environment(\.openWindow) private var openWindow
    let link: WindowLink

    var body: some View {
        let pin = box.placement(for: link)?.pin
        Button(pin == nil ? "Place" : "Move", systemImage: "visionpro") {
            openWindow(id: "home", value: HomeKey.mail)
            room.enter(enter, box: box, carrying: link)
        }
        .disabled(room.switching)
        .help("Place on a surface or image in Room")
    }
}
