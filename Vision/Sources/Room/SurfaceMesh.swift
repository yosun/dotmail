import ARKit
import RealityKit
import UIKit

extension CollisionGroup {
    static let placementSurface = CollisionGroup(rawValue: 1 << 5)
}

@MainActor
enum SurfaceMesh {
    // A desk or a shelf can have no classification while the room is being mapped.
    static func supports(_ plane: PlaneAnchor) -> Bool {
        guard plane.alignment == .horizontal || plane.alignment == .vertical,
              plane.geometry.meshFaces.count > 0 else { return false }
        if #available(visionOS 26, *) {
            return ![.floor, .ceiling, .stairs].contains(plane.surfaceClassification)
        }
        return ![.floor, .ceiling].contains(plane.classification)
    }

    static func make(_ plane: PlaneAnchor) async throws -> ModelEntity {
        try Task.checkCancellation()
        // Geometry is already in anchor space. The extent transform applies only
        // to ARKit's bounding rectangle, which can extend past the surface.
        let mesh = try await MeshResource(from: plane)
        try Task.checkCancellation()
        let shape = try await ShapeResource.generateStaticMesh(from: mesh)
        try Task.checkCancellation()

        var tint = UnlitMaterial(color: .systemTeal)
        tint.blending = .transparent(opacity: .init(floatLiteral: 0.17))
        tint.writesDepth = false
        tint.faceCulling = .none

        let surface = ModelEntity(mesh: mesh, materials: [tint])
        surface.transform = Transform(matrix: plane.originFromAnchorTransform)
        surface.components.set(InputTargetComponent())
        // Keep these triangles queryable for the placement ray as well as taps.
        surface.components.set(CollisionComponent(shapes: [shape], isStatic: true,
                                                   filter: CollisionFilter(group: .placementSurface, mask: .all)))
        return surface
    }
}
