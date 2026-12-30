import AVFoundation
import SceneKit
import SwiftUI

struct FeetView: UIViewRepresentable {
    struct Pace: Equatable {
        var startDate: Date?
        var cadence: Int
        var onSeconds: Double
        var cycleSeconds: Double

        func beats(at date: Date) -> Double? {
            guard let startDate, cycleSeconds > 0 else { return nil }
            let elapsed = date.timeIntervalSince(startDate) - AVAudioSession.sharedInstance().outputLatency
            let position = max(0, elapsed).truncatingRemainder(dividingBy: cycleSeconds)
            return position < onSeconds ? position * Double(cadence) / 60 : nil
        }
    }

    let pace: Pace

    func makeCoordinator() -> FeetScene { FeetScene() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.isUserInteractionEnabled = false
        view.scene = context.coordinator.scene
        context.coordinator.begin()
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.pace = pace
    }

    static func dismantleUIView(_ view: SCNView, coordinator: FeetScene) {
        coordinator.end()
    }
}

final class FeetScene: NSObject {
    let scene = SCNScene()
    var pace: FeetView.Pace? {
        didSet { if pace != oldValue { link?.isPaused = false } }
    }

    private struct Pose {
        var x: Float
        var y: Float
        var pitch: Float
    }

    private struct Foot {
        let side: Float
        let node: SCNNode
        let shadow: SCNNode
        let ring: SCNNode
    }

    private static let ballOfFoot: Float = 0.75
    private static let toeLength: Float = 0.55
    private static let halfGap: Float = 0.62
    private static let dashSpacing: Float = 1.5
    private static let groundPerBeat: Float = 2.5
    private static let standing = Pose(x: 0.9, y: 0, pitch: 0)
    private static let stride: [(time: Float, pose: Pose)] = [
        (0.00, Pose(x: 1.20, y: 0.00, pitch: 0)),
        (0.18, Pose(x: 0.30, y: 0.00, pitch: 5)),
        (0.33, Pose(x: -0.45, y: 0.00, pitch: 42)),
        (0.46, Pose(x: -0.95, y: 0.40, pitch: 74)),
        (0.60, Pose(x: -0.35, y: 0.62, pitch: 66)),
        (0.75, Pose(x: 0.70, y: 0.55, pitch: 28)),
        (0.89, Pose(x: 1.40, y: 0.24, pitch: 2)),
    ]

    private var link: CADisplayLink?
    private var feet: [Foot] = []
    private let dashes = SCNNode()
    private var motion: Float = 0
    private var lastFrame: CFTimeInterval = 0

    override init() {
        super.init()
        buildScene()
        show(beats: 0)
    }

    func begin() {
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func end() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let date = Date().addingTimeInterval(link.targetTimestamp - CACurrentMediaTime())
        let beats = pace?.beats(at: date)
        let elapsed = Float(min(0.1, link.timestamp - lastFrame))
        lastFrame = link.timestamp
        let change = elapsed / 0.25
        motion = beats == nil ? max(0, motion - change) : min(1, motion + change)
        show(beats: beats)
        if pace?.startDate == nil && motion == 0 { link.isPaused = true }
    }

    private func show(beats: Double?) {
        for foot in feet {
            let offset = foot.side > 0 ? 0 : 0.5
            let phase = beats.map { Float(($0 / 2 + offset).truncatingRemainder(dividingBy: 1)) }
            let target = phase.map(Self.pose) ?? Self.standing
            let x = Self.standing.x + (target.x - Self.standing.x) * motion
            let pitch = target.pitch * motion * .pi / 180
            let y = max(0, target.y) * motion + Self.toeLength * max(0, sin(pitch))
            foot.node.position = SCNVector3(x, y, foot.side * Self.halfGap)
            foot.node.eulerAngles.z = -pitch
            foot.shadow.position.x = x - 0.5 * cos(pitch)
            foot.shadow.opacity = CGFloat(0.28 / (1 + 2.5 * y))

            let sinceLanding = (phase ?? 1) / 0.35
            foot.ring.isHidden = sinceLanding >= 1
            foot.ring.opacity = CGFloat(0.9 - 0.6 * min(1, sinceLanding))
            foot.ring.position.x = x - 0.5
            foot.ring.scale = SCNVector3(0.8 + 0.5 * sinceLanding, 1, 0.8 + 0.5 * sinceLanding)
        }
        if let beats {
            let travel = Float((beats * Double(Self.groundPerBeat)).truncatingRemainder(dividingBy: Double(Self.dashSpacing)))
            dashes.position.x = -travel
        }
    }

    private static func pose(at phase: Float) -> Pose {
        let count = stride.count
        let index = stride.lastIndex { $0.time <= phase } ?? 0
        func key(_ i: Int) -> (time: Float, pose: Pose) {
            let wrapped = stride[(i + count) % count]
            return (wrapped.time + (i < 0 ? -1 : i >= count ? 1 : 0), wrapped.pose)
        }
        let (a, b, c, d) = (key(index - 1), key(index), key(index + 1), key(index + 2))
        let span = c.time - b.time
        let t = (phase - b.time) / span
        func blend(_ value: KeyPath<Pose, Float>) -> Float {
            let (p0, p1, p2, p3) = (a.pose[keyPath: value], b.pose[keyPath: value], c.pose[keyPath: value], d.pose[keyPath: value])
            let m1 = (p2 - p0) / (c.time - a.time) * span
            let m2 = (p3 - p1) / (d.time - b.time) * span
            let t2 = t * t, t3 = t2 * t
            return (2 * t3 - 3 * t2 + 1) * p1 + (t3 - 2 * t2 + t) * m1 + (3 * t2 - 2 * t3) * p2 + (t3 - t2) * m2
        }
        return Pose(x: blend(\.x), y: blend(\.y), pitch: max(0, blend(\.pitch)))
    }

    private func buildScene() {
        let coral = UIColor(red: 0.96, green: 0.42, blue: 0.31, alpha: 1)
        for side in [Float(1), -1] {
            let body = SCNNode(geometry: Self.footGeometry(mirrored: side < 0))
            body.geometry?.firstMaterial = Self.material(coral, lit: true)
            body.position.x = -Self.ballOfFoot
            let node = SCNNode()
            node.addChildNode(body)

            let shadow = Self.disc(radius: 1, color: .black)
            shadow.scale = SCNVector3(1.15, 1, 0.5)
            shadow.position = SCNVector3(0, 0.01, side * Self.halfGap)

            let ring = SCNNode(geometry: SCNTube(innerRadius: 1.25, outerRadius: 1.38, height: 0.01))
            ring.geometry?.firstMaterial = Self.material(coral, lit: false)
            ring.position = SCNVector3(0, 0.02, side * Self.halfGap)

            [node, shadow, ring].forEach(scene.rootNode.addChildNode)
            feet.append(Foot(side: side, node: node, shadow: shadow, ring: ring))
        }

        for index in -5...9 {
            let dash = SCNNode(geometry: SCNBox(width: 0.7, height: 0.01, length: 0.07, chamferRadius: 0))
            dash.geometry?.firstMaterial = Self.material(.systemGray2, lit: false)
            dash.position.x = Float(index) * Self.dashSpacing
            dashes.addChildNode(dash)
        }
        scene.rootNode.addChildNode(dashes)

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 850
        sun.eulerAngles = SCNVector3(-0.9, 0.2, 0)
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 520
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 30
        camera.position = SCNVector3(-2.3, 3.7, 7.4)
        camera.look(at: SCNVector3(0.2, 0.85, 0))
        [sun, ambient, camera].forEach(scene.rootNode.addChildNode)
    }

    private static func material(_ color: UIColor, lit: Bool) -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.lightingModel = lit ? .physicallyBased : .constant
        material.roughness.contents = 0.55
        return material
    }

    private static func disc(radius: CGFloat, color: UIColor) -> SCNNode {
        let node = SCNNode(geometry: SCNCylinder(radius: radius, height: 0.002))
        node.geometry?.firstMaterial = material(color, lit: false)
        return node
    }

    private static func footGeometry(mirrored: Bool) -> SCNGeometry? {
        guard let url = Bundle.main.url(forResource: "foot", withExtension: "mesh"),
              let data = try? Data(contentsOf: url) else { return nil }
        return data.withUnsafeBytes { bytes in
            let points = Int(bytes.loadUnaligned(fromByteOffset: 0, as: UInt32.self))
            let triangles = Int(bytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
            func vectors(from start: Int) -> [SCNVector3] {
                (0..<points).map { point in
                    let value = { bytes.loadUnaligned(fromByteOffset: start + (point * 3 + $0) * 4, as: Float.self) }
                    return SCNVector3(value(0), value(1), mirrored ? -value(2) : value(2))
                }
            }
            var indices = (0..<triangles * 3).map {
                bytes.loadUnaligned(fromByteOffset: 8 + points * 24 + $0 * 2, as: UInt16.self)
            }
            if mirrored { indices.reverse() }
            return SCNGeometry(
                sources: [SCNGeometrySource(vertices: vectors(from: 8)),
                          SCNGeometrySource(normals: vectors(from: 8 + points * 12))],
                elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        }
    }
}
