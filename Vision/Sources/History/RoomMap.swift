import Foundation

enum Mode: String, Codable {
    case demo = "Sample"
    case snapshot = "Snapshot"
    case live = "Gmail"
}

struct Workspace: Codable {
    var id = UUID()
    var mode: Mode
    var mail: History
    var owner: String?
    var dot: String?
    var next: String?

    // Part of the protected local workspace only. Older installs have no placements.
    // History (including imported snapshots) never contains room or target data.
    private(set) var placements: [Placement]?

    func contains(_ link: WindowLink) -> Bool {
        guard link.workspace == id else { return false }
        return link.stack ? mail.stacks.contains { $0.id == link.id } : mail.notes.contains(link.id)
    }

    func placement(for link: WindowLink) -> Placement? {
        guard contains(link) else { return nil }
        return placements?.first { $0.link == link }
    }

    mutating func place(_ link: WindowLink, at pin: Pin) throws {
        guard contains(link) else { throw PlacementError.missing }
        var updated = (placements ?? []).filter { $0.link != link }
        if case let .image(target) = pin {
            let images = updated.compactMap { $0.pin.image }
            guard !images.contains(where: { $0.data == target.data }) else { throw PlacementError.duplicate }
            // Bound memory when constructing ARKit references from user-supplied images.
            guard images.count < 8 else { throw PlacementError.limit }
        }
        updated.append(Placement(link: link, pin: pin))
        placements = updated
    }

    mutating func unplace(_ link: WindowLink) {
        placements?.removeAll { $0.link == link }
    }

    mutating func remove(_ link: WindowLink) {
        guard contains(link) else { return }
        unplace(link)
        if link.stack { mail.stacks.removeAll { $0.id == link.id } }
        else { mail.notes.removeAll { $0 == link.id } }
    }
}

struct WindowLink: Hashable, Codable {
    let workspace: UUID
    let id: String
    var stack = false
}

struct ImageTarget: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let width: Double
    let data: Data
}

struct Placement: Codable, Equatable, Identifiable {
    let link: WindowLink
    let pin: Pin
    var id: WindowLink { link }
}

enum Pin: Codable, Equatable {
    case wall(UUID), table(UUID), image(ImageTarget)
    #if targetEnvironment(simulator)
    case preview(point: SIMD3<Float>, wall: Bool)
    #endif

    var anchorID: UUID? {
        switch self {
        case .wall(let id), .table(let id): id
        default: nil
        }
    }

    var image: ImageTarget? {
        if case .image(let target) = self { return target }
        return nil
    }

    var label: String {
        switch self {
        case .wall: "Wall"
        case .table: "Horizontal surface"
        case .image(let target): target.name
        #if targetEnvironment(simulator)
        case .preview(_, let wall): wall ? "Preview wall" : "Preview table"
        #endif
        }
    }
}

enum PlacementError: LocalizedError {
    case missing, duplicate, limit, save
    var errorDescription: String? {
        switch self {
        case .missing: "That note is no longer on this Desktop."
        case .duplicate: "That image already holds a note. Take it down first or use a different print."
        case .limit: "Eight images are in use. Take a note down from an image to add another."
        case .save: "Couldn’t save the change on this device. Your previous placement is unchanged."
        }
    }
}
