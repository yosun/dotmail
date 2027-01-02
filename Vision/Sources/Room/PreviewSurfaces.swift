#if targetEnvironment(simulator)
import RealityKit
import UIKit

/// A board and standing desk at known poses for simulator interaction tests.
/// Device builds always get their surfaces from ARKit.
@MainActor enum PreviewSurfaces {
    static let wallNormal = normalize(SIMD3<Float>(-0.6, 0, 1))

    private static func position(_ model: Entity, wall: Bool) {
        model.position = wall ? [1.04, 1.62, -1.48] : [-0.92, 1.08, -1.37]
        model.orientation = simd_quatf(angle: wall ? -atan(0.6) : atan(0.67), axis: [0, 1, 0])
        if wall { model.orientation *= simd_quatf(angle: .pi / 2, axis: [1, 0, 0]) }
    }

    static func install(in root: Entity) {
        let frame = SimpleMaterial(color: UIColor(red: 0.58, green: 0.38, blue: 0.24, alpha: 1),
                                   roughness: 0.62, isMetallic: false)
        let felt = SimpleMaterial(color: UIColor(red: 0.13, green: 0.31, blue: 0.31, alpha: 1),
                                  roughness: 0.95, isMetallic: false)
        for wall in [true, false] {
            let base = Entity()
            position(base, wall: wall)
            root.addChild(base)
            let panel = ModelEntity(mesh: .generateBox(size: [0.56, 0.032, wall ? 0.46 : 0.5],
                                                        cornerRadius: 0.009), materials: [frame])
            panel.position.y = -0.019
            base.addChild(panel)
            if wall {
                let pad = ModelEntity(mesh: .generateBox(size: [0.52, 0.006, 0.42], cornerRadius: 0.003),
                                      materials: [felt])
                pad.position.y = -0.003
                base.addChild(pad)
            } else {
                let leg = MeshResource.generateBox(size: [0.035, 1.05, 0.035], cornerRadius: 0.004)
                for x: Float in [-0.23, 0.23] {
                    for z: Float in [-0.19, 0.19] {
                        let support = ModelEntity(mesh: leg, materials: [frame])
                        support.position = [x, -0.55, z]
                        base.addChild(support)
                    }
                }
            }
        }
    }

    static func target(wall: Bool) -> ModelEntity {
        var tint = UnlitMaterial(color: .systemTeal)
        tint.blending = .transparent(opacity: .init(floatLiteral: 0.5))
        let model = ModelEntity(mesh: .generatePlane(width: 0.52, depth: 0.42), materials: [tint])
        position(model, wall: wall)
        model.position += model.orientation.act([0, 0.0005, 0])
        model.components.set(InputTargetComponent())
        model.components.set(CollisionComponent(shapes: [.generateBox(size: [0.52, 0.001, 0.42])],
                                               filter: CollisionFilter(group: .placementSurface, mask: .all)))
        return model
    }
}
#endif
