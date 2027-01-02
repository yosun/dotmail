import SwiftUI

struct Desktop: View {
    @Environment(Room.self) private var room
    @Environment(Mailbox.self) private var box
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let notes = box.mail.notes
        if notes.isEmpty && box.mail.stacks.isEmpty {
            ContentUnavailableView {
                Label("No notes on your Desktop", systemImage: "note")
            } description: {
                Text("Peel a card or an entire day to keep it here and open it in your space.")
            } actions: {
                Button("Browse days") { box.tab = .days }
            }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 310), spacing: 24)], spacing: 24) {
                    ForEach(notes, id: \.self) { id in
                        if let card = box.timeline.sources[id] {
                            tile(box.link(id)) {
                                Text(card.thread.name).font(.caption.bold()).lineLimit(1)
                                Text(card.headline).font(.title3.bold()).lineLimit(2)
                                Text(card.answer).font(.body).lineLimit(3)
                            }
                        }
                    }
                    ForEach(box.mail.stacks) { stack in
                        tile(box.link(stack.id, stack: true)) {
                            Label("Day stack  ·  \(stack.messages.count)", systemImage: "square.stack.3d.up")
                                .font(.caption.bold())
                            Text(stack.time, format: .dateTime.month(.wide).day().year())
                                .font(.title3.bold())
                            ForEach(stack.messages.prefix(3), id: \.self) { id in
                                if let card = box.timeline.sources[id] {
                                    Text(card.thread.name).lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .padding(32)
            }
        }
    }

    func tile(_ link: WindowLink, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { openWindow(id: link.stack ? "stack" : "note", value: link) } label: {
                VStack(alignment: .leading, spacing: 9) {
                    content()
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.black.opacity(0.84))
                .frame(maxWidth: .infinity, minHeight: 178, alignment: .topLeading)
                .padding(20)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .background(.paper, in: .rect(cornerRadius: 18))
            .offset(z: link.stack ? 5 : 0)
            .background(alignment: .bottom) {
                if link.stack {
                    RoundedRectangle(cornerRadius: 18).fill(.paper.opacity(0.75))
                        .padding(.horizontal, 6).offset(y: 6)
                }
            }
            if let pin = box.placement(for: link)?.pin {
                Label(pin.label, systemImage: pin.image == nil ? "pin.fill" : "photo")
                    .font(.callout).lineLimit(1).padding(.top, 14).padding(.horizontal, 16)
            }
            HStack {
                PlaceButton(link: link)
                Spacer()
                if box.placement(for: link) != nil {
                    Button("Take down", systemImage: "pin.slash") {
                        room.takeDown(link, from: box)
                    }.labelStyle(.iconOnly).help("Take down and keep on Desktop")
                }
                Button("Remove", systemImage: "xmark") {
                    dismissWindow(id: link.stack ? "stack" : "note", value: link)
                    box.remove(link)
                }.labelStyle(.iconOnly).help("Remove from Room and Desktop")
            }
            .padding(.horizontal, 10).padding(.vertical, 12)
            .font(.callout)
        }
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
    }
}

private extension ShapeStyle where Self == LinearGradient {
    static var paper: LinearGradient {
        LinearGradient(stops: [
            .init(color: Color(red: 0.97, green: 0.82, blue: 0.47), location: 0),
            .init(color: Color(red: 1, green: 0.90, blue: 0.61), location: 0.19),
            .init(color: Color(red: 1, green: 0.95, blue: 0.75), location: 0.20),
            .init(color: Color(red: 1, green: 0.91, blue: 0.63), location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }
}

struct NoteWindow: View {
    @Environment(Mailbox.self) private var box
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    let link: WindowLink?

    var body: some View {
        if let link, box.id == link.workspace, let ids = messages(for: link) {
            VStack(spacing: 12) {
                HStack {
                    if let stack = box.mail.stacks.first(where: { link.stack && $0.id == link.id }) {
                        Label(stack.time.formatted(date: .abbreviated, time: .omitted),
                              systemImage: "square.stack.3d.up").font(.headline)
                    } else {
                        Label("Desktop", systemImage: "note").font(.headline)
                    }
                    Spacer()
                    PlaceButton(link: link).labelStyle(.iconOnly)
                    Button("Remove") {
                        box.remove(link)
                        dismiss()
                    }.font(.callout)
                }
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(ids, id: \.self) { id in
                            if let card = box.timeline.sources[id] {
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        Text(card.thread.name).lineLimit(1)
                                        Spacer()
                                        Text(card.message.time, format: .dateTime.month().day().hour().minute())
                                    }
                                    .font(.caption.bold())
                                    Text(card.headline).font(.title2.bold())
                                    if !card.message.mine { Text(card.message.text) }
                                }
                                .textSelection(.enabled)
                                .foregroundStyle(.black.opacity(0.85))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(20)
                                .background(.paper, in: .rect(cornerRadius: 18))
                                HStack {
                                    Button("View in thread", systemImage: "arrow.up.right") {
                                        box.show(id)
                                        openWindow(id: "home", value: HomeKey.mail)
                                    }
                                    if link.stack { Peel(id: id) }
                                }.padding(.bottom, 8)
                            }
                        }
                    }
                }
            }
            .padding(20)
        } else {
            ContentUnavailableView("Note removed", systemImage: "note")
        }
    }

    func messages(for key: WindowLink) -> [String]? {
        if key.stack { return box.mail.stacks.first(where: { $0.id == key.id })?.messages }
        return box.mail.notes.contains(key.id) ? [key.id] : nil
    }
}
