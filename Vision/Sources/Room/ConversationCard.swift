import SwiftUI

/// Browse beside the original pin. Only an explicit placement changes Desktop
/// or the anchors, so a newly arrived reply never displaces the saved answer.
struct ConversationCard: View {
    @Environment(Room.self) private var room
    @Environment(Mailbox.self) private var box
    @Environment(\.openWindow) private var openWindow
    @State private var picking = false
    let selection: ThreadSelection

    var body: some View {
        let topics = box.threadMap.threads(at: selection.link)
        let accent = Color(uiColor: .thread(selection.threadID))
        VStack(spacing: 6) {
            if let reader = ThreadReader(timeline: box.timeline, threadID: selection.threadID,
                                         messageID: selection.messageID) {
                HStack {
                    if topics.count > 1 {
                        Button {
                            picking.toggle()
                        } label: {
                            Label(picking ? "Conversations" : reader.current.thread.name,
                                  systemImage: picking ? "chevron.left" : "chevron.down")
                                .lineLimit(1)
                        }
                        .accessibilityHint("Choose another conversation from this stack")
                    } else {
                        Circle().fill(accent).frame(width: 13, height: 13)
                        Text(reader.current.thread.name).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button("Close conversation", systemImage: "xmark") { room.reading = nil }
                        .labelStyle(.iconOnly)
                }.font(.headline)
                if picking {
                    ScrollView {
                        LazyVStack(alignment: .leading) {
                            ForEach(topics, id: \.self) { id in
                                if let card = box.source(on: selection.link, threadID: id) {
                                    Button {
                                        room.follow(id, on: selection.link, in: box)
                                        picking = false
                                    } label: {
                                        HStack {
                                            Circle().fill(Color(uiColor: .thread(id))).frame(width: 12, height: 12)
                                            Text(card.thread.name).lineLimit(1)
                                            Spacer()
                                            if id == selection.threadID { Image(systemName: "checkmark") }
                                        }.frame(minHeight: 46).contentShape(.rect)
                                    }
                                    .buttonStyle(.plain).hoverEffect(.highlight)
                                }
                            }
                        }
                    }
                } else {
                    exchange(reader)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .frame(width: 380, height: 268)
        .background(Color(red: 0.08, green: 0.11, blue: 0.16).opacity(0.96), in: .rect(cornerRadius: 25))
        .overlay { RoundedRectangle(cornerRadius: 25).strokeBorder(accent, lineWidth: 2) }
        .onChange(of: selection.link) { picking = false }
    }

    private func exchange(_ reader: ThreadReader) -> some View {
        let card = reader.current
        let placed = box.placement(for: box.link(card.id)) != nil
        return VStack(spacing: 6) {
            Button {
                box.show(card.id)
                openWindow(id: "home", value: HomeKey.mail)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(card.message.time, format: .dateTime.month().day().year())
                        Spacer()
                        Text("\(reader.index + 1) of \(reader.cards.count)")
                        Image(systemName: "arrow.up.right")
                    }
                    .foregroundStyle(.secondary).font(.callout)
                    Text(card.headline).font(.system(size: 21, weight: .semibold)).lineLimit(2)
                    Text(card.answer).font(.system(size: 18)).lineLimit(2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .multilineTextAlignment(.leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain).hoverEffect(.highlight)
            .accessibilityHint("View in the original conversation")
            HStack {
                Button("Earlier", systemImage: "chevron.left") {
                    room.reading?.messageID = reader.cards[reader.index - 1].id
                }.labelStyle(.iconOnly).disabled(reader.index == 0)
                Spacer()
                Button(placed ? "Move note" : "Peel", systemImage: placed ? "pin" : "note") {
                    room.pending = box.peel(card.id)
                    openWindow(id: "home", value: HomeKey.mail)
                }
                Spacer()
                Button("Later", systemImage: "chevron.right") {
                    room.reading?.messageID = reader.cards[reader.index + 1].id
                }.labelStyle(.iconOnly).disabled(reader.index + 1 == reader.cards.count)
            }
        }
    }
}
