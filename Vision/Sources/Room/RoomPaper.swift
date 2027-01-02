import RealityKit
import SwiftUI

struct RoomPaper: View {
    @Environment(Room.self) private var room
    @Environment(Mailbox.self) private var box
    @Environment(\.openWindow) private var openWindow
    let link: WindowLink
    let move: () -> Void
    let unplace: () -> Void

    var body: some View {
        Group {
            if box.id == link.workspace {
                if link.stack, let stack = box.mail.stacks.first(where: { $0.id == link.id }) {
                    sheet {
                        heading("Day stack", symbol: "square.stack.3d.up",
                                detail: "\(stack.messages.count) \(stack.messages.count == 1 ? "card" : "cards")")
                        VStack(alignment: .leading, spacing: 5) {
                            Text(stack.time, format: .dateTime.month(.wide).day().year())
                                .font(.system(size: 23, weight: .bold)).lineLimit(1)
                            ForEach(stack.messages.prefix(3), id: \.self) { id in
                                if let card = box.timeline.sources[id] {
                                    HStack(spacing: 8) {
                                        Circle().fill(Color(uiColor: .thread(card.thread.id))).frame(width: 10, height: 10)
                                        Text(card.thread.name).lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                } else if !link.stack, box.mail.notes.contains(link.id), let card = box.timeline.sources[link.id] {
                    sheet {
                        heading(card.thread.name, symbol: "note.text",
                                detail: card.message.time.formatted(.dateTime.month().day()))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(card.headline).font(.system(size: 23, weight: .bold))
                                .lineLimit(2).layoutPriority(1)
                            Text(card.answer).lineLimit(3)
                        }
                    }
                }
            }
        }
        .frame(width: 360, height: 260, alignment: .top)
    }

    private func heading(_ title: String, symbol: String, detail: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
            Text(title).lineLimit(1)
            Spacer(minLength: 0)
            Text(detail).fixedSize()
            Image(systemName: "arrow.up.right").accessibilityHidden(true)
        }
        .font(.system(size: 17, weight: .semibold))
        .frame(height: 46)
    }

    private func sheet<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let edge = RoundedRectangle(cornerRadius: 14, style: .circular)
        return VStack(spacing: 0) {
            Button {
                guard box.id == link.workspace else { return }
                if link.stack {
                    openWindow(id: "stack", value: link)
                } else {
                    box.show(link.id)
                    openWindow(id: "home", value: HomeKey.mail)
                }
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    content()
                }
                .font(.system(size: 19))
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 19)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .contentShape(edge)
            }
            .hoverEffect(.highlight)
            .accessibilityHint(link.stack ? "Open day stack" : "View in thread")
            HStack(spacing: 2) {
                let topics = box.threadMap.threads(at: link)
                let selected = room.reading?.link == link ? room.reading?.threadID : nil
                if let id = selected ?? topics.first {
                    Button {
                        if room.reading?.link == link { room.reading = nil }
                        else { room.follow(id, on: link, in: box) }
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Color(uiColor: .thread(id))).frame(width: 12, height: 12)
                            Text(room.reading?.link == link ? "Close" : topics.count > 1 ? "Threads" : "Thread")
                            if !link.stack && box.timeline.sources[link.id]?.hasLater == true {
                                Image(systemName: "arrow.turn.down.right").font(.caption.bold())
                                    .accessibilityLabel("Later replies")
                            }
                        }
                        .frame(width: 132, height: 56).contentShape(.capsule)
                    }
                    .hoverEffect(.highlight)
                    .accessibilityHint("Read earlier and later exchanges in the room")
                }
                Button(action: move) {
                    Label("Move", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                        .frame(width: 108, height: 56).contentShape(.capsule)
                }
                .hoverEffect(.highlight)
                Button(action: unplace) {
                    Label("Take down", systemImage: "pin.slash")
                        .labelStyle(.iconOnly).frame(width: 64, height: 56).contentShape(.capsule)
                }
                .hoverEffect(.highlight).help("Take down")
                .accessibilityHint("Keeps this on your Desktop")
            }
            .font(.system(size: 17, weight: .semibold))
            .labelStyle(.titleAndIcon)
            .overlay(alignment: .top) { Rectangle().fill(.black.opacity(0.14)).frame(height: 1) }
            .padding(.bottom, 5)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(red: 0.19, green: 0.14, blue: 0.07))
        // Two stepped sheets of the physical stack remain visible below the writing.
        .frame(width: 360, height: link.stack ? 252 : 260)
        .background {
            LinearGradient(colors: [Color(red: 1, green: 0.96, blue: 0.77),
                                    Color(red: 1, green: 0.91, blue: 0.63)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.97, green: 0.82, blue: 0.47),
                                            Color(red: 1, green: 0.90, blue: 0.61)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 46)
                }
                .clipShape(edge)
        }
    }
}

/// The origin is the point of contact. The writing faces local +Z.
/// Share the two meshes across placements, including after tracking resumes.
@MainActor enum PaperBody {
    private static let card = MeshResource.generateBox(size: [0.36, 0.26, 0.004],
                                                       majorCornerRadius: 0.014, minorCornerRadius: 0.0007)
    private static let page = MeshResource.generateBox(size: [0.36, 0.252, 0.004 / 3],
                                                       majorCornerRadius: 0.014, minorCornerRadius: 0.0003)

    static func make(stack: Bool) -> Entity {
        let root = Entity()
        let layers = stack ? 3 : 1
        let thickness = Float(0.004) / Float(layers)
        for index in 0..<layers {
            let inset = Float(layers - index - 1)
            let material = SimpleMaterial(color: .init(red: 1 - CGFloat(inset) * 0.08,
                green: 0.89 - CGFloat(inset) * 0.09, blue: 0.57 - CGFloat(inset) * 0.06, alpha: 1),
                roughness: 0.92, isMetallic: false)
            let layer = ModelEntity(mesh: stack ? page : card, materials: [material])
            layer.scale.x = 1 - inset * 0.02
            layer.position = [0, stack ? (Float(index) - 1) * 0.004 : 0, (Float(index) + 0.5) * thickness]
            if index == 0 { layer.components.set(GroundingShadowComponent(castsShadow: true)) }
            root.addChild(layer)
        }
        return root
    }
}
