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
        view.scene = context.coordinator.scene
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(FeetScene.drag))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(FeetScene.toggleTurning)))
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

final class FeetScene: NSObject, UIGestureRecognizerDelegate {
    let scene = SCNScene()
    var pace: FeetView.Pace? {
        didSet { if pace != oldValue { link?.isPaused = false } }
    }

    private struct Pose {
        var x: Float
        var y: Float
        var pitch: Float
        var toeBend: Float
    }

    private struct Foot {
        let side: Float
        let node: SCNNode
        let skin: SCNMaterial
        let shadow: SCNNode
        let ring: SCNNode
    }

    private static let ballOfFoot: Float = 0.78
    private static let heelToBall: Float = 1.42
    private static let halfGap: Float = 0.64
    private static let tile: Float = 1.25
    private static let secondsPerTurn: Float = 24
    private static let groundPerBeat: Float = 2.5
    private static let standing = Pose(x: 0.9, y: 0, pitch: 0, toeBend: 0)
    private static let stride: [(time: Float, pose: Pose)] = [
        (0.00, Pose(x: 1.25, y: 0.00, pitch: -20, toeBend: 12)),
        (0.08, Pose(x: 0.85, y: 0.00, pitch: 0, toeBend: 0)),
        (0.20, Pose(x: 0.25, y: 0.00, pitch: 6, toeBend: 6)),
        (0.33, Pose(x: -0.40, y: 0.00, pitch: 44, toeBend: 42)),
        (0.44, Pose(x: -0.80, y: 0.30, pitch: 66, toeBend: 22)),
        (0.58, Pose(x: -0.35, y: 0.55, pitch: 58, toeBend: 4)),
        (0.74, Pose(x: 0.65, y: 0.42, pitch: 16, toeBend: 0)),
        (0.89, Pose(x: 1.35, y: 0.16, pitch: -16, toeBend: 10)),
    ]

    private var link: CADisplayLink?
    private var feet: [Foot] = []
    private let floor = SCNPlane(width: 24, height: 24)
    private let orbit = SCNNode()
    private var isTurning = true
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
        if isTurning && pace?.startDate != nil { turn(by: elapsed / Self.secondsPerTurn * 2 * .pi) }
        show(beats: beats)
        if pace?.startDate == nil && motion == 0 { link.isPaused = true }
    }

    @objc func drag(_ pan: UIPanGestureRecognizer) {
        guard let view = pan.view else { return }
        isTurning = false
        turn(by: -Float(pan.translation(in: view).x / view.bounds.width) * 1.2 * .pi)
        pan.setTranslation(.zero, in: view)
    }

    @objc func toggleTurning() {
        isTurning.toggle()
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let pan = gesture as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: pan.view)
        return abs(velocity.x) > abs(velocity.y)
    }

    private func turn(by angle: Float) {
        orbit.eulerAngles.y = (orbit.eulerAngles.y + angle).truncatingRemainder(dividingBy: 2 * .pi)
    }

    private func show(beats: Double?) {
        for foot in feet {
            let offset = foot.side > 0 ? 0 : 0.5
            let phase = beats.map { Float(($0 / 2 + offset).truncatingRemainder(dividingBy: 1)) }
            let target = phase.map(Self.pose) ?? Self.standing
            func eased(_ value: KeyPath<Pose, Float>) -> Float {
                Self.standing[keyPath: value] + (target[keyPath: value] - Self.standing[keyPath: value]) * motion
            }
            let x = eased(\.x)
            let pitch = eased(\.pitch) * .pi / 180
            let y = max(0, eased(\.y)) + Self.heelToBall * max(0, sin(-pitch))
            foot.node.position = SCNVector3(x, y, foot.side * Self.halfGap)
            foot.node.eulerAngles.z = -pitch
            foot.skin.setValue(max(0, eased(\.toeBend)) * .pi / 180, forKey: "toeBend")
            foot.shadow.position.x = x - 0.5 * cos(pitch)
            foot.shadow.opacity = CGFloat(0.55 / (1 + 2.2 * (y + max(0, sin(pitch)) * 0.5)))

            let sinceLanding = (phase ?? 1) / 0.35
            foot.ring.isHidden = sinceLanding >= 1
            foot.ring.opacity = CGFloat(0.9 - 0.6 * min(1, sinceLanding))
            foot.ring.position.x = x - 0.5
            foot.ring.scale = SCNVector3(0.8 + 0.5 * sinceLanding, 1, 0.8 + 0.5 * sinceLanding)
        }
        if let beats {
            let travel = Float((beats * Double(Self.groundPerBeat)).truncatingRemainder(dividingBy: Double(Self.tile)))
            floor.firstMaterial?.setValue(travel, forKey: "travel")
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
        return Pose(x: blend(\.x), y: blend(\.y), pitch: blend(\.pitch), toeBend: blend(\.toeBend))
    }

    private func buildScene() {
        let coral = UIColor(red: 0.91, green: 0.25, blue: 0.17, alpha: 1)
        for side in [Float(1), -1] {
            let body = SCNNode(geometry: Self.footGeometry())
            let skin = Self.material(.white, lit: true)
            skin.shaderModifiers = [.geometry: Self.toeBendShader, .surface: Self.meshLineShader]
            body.geometry?.firstMaterial = skin
            body.position.x = -Self.ballOfFoot
            body.scale.z = side
            let node = SCNNode()
            node.addChildNode(body)

            let shadow = SCNNode(geometry: SCNPlane(width: 3.4, height: 1.7))
            shadow.geometry?.firstMaterial = Self.material(.black, lit: false)
            shadow.geometry?.firstMaterial?.diffuse.contents = Self.softShadow()
            shadow.eulerAngles.x = -.pi / 2
            shadow.position = SCNVector3(0, 0.01, side * Self.halfGap)
            shadow.renderingOrder = 1

            let ring = SCNNode(geometry: SCNTube(innerRadius: 1.25, outerRadius: 1.38, height: 0.01))
            ring.geometry?.firstMaterial = Self.material(coral, lit: false)
            ring.position = SCNVector3(0, 0.02, side * Self.halfGap)

            [node, shadow, ring].forEach(scene.rootNode.addChildNode)
            feet.append(Foot(side: side, node: node, skin: skin, shadow: shadow, ring: ring))
        }

        floor.firstMaterial = Self.material(.systemGray, lit: false)
        floor.firstMaterial?.shaderModifiers = [.surface: Self.floorShader]
        floor.firstMaterial?.setValue(Float(0), forKey: "travel")
        let ground = SCNNode(geometry: floor)
        ground.eulerAngles.x = -.pi / 2
        scene.rootNode.addChildNode(ground)

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 950
        sun.eulerAngles = SCNVector3(-0.95, 0.5, 0)
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 620
        ambient.light?.color = UIColor(red: 1, green: 0.95, blue: 0.92, alpha: 1)
        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .directional
        rim.light?.intensity = 260
        rim.eulerAngles = SCNVector3(-0.4, -2.2, 0)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 26
        camera.position = SCNVector3(-2.5, 3.7, 7.4)
        camera.look(at: SCNVector3(0, 0.95, 0))
        [sun, ambient, rim, camera].forEach(orbit.addChildNode)
        orbit.position.x = 0.2
        scene.rootNode.addChildNode(orbit)
    }

    private static func material(_ color: UIColor, lit: Bool) -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.lightingModel = lit ? .physicallyBased : .constant
        material.roughness.contents = 0.5
        material.writesToDepthBuffer = lit
        return material
    }

    private static func softShadow() -> UIImage {
        let size = CGSize(width: 256, height: 128)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor.black.cgColor, UIColor(white: 0, alpha: 0.45).cgColor, UIColor.clear.cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 0.4, 1]) else { return }
            context.cgContext.scaleBy(x: 2, y: 1)
            context.cgContext.drawRadialGradient(gradient, startCenter: CGPoint(x: 64, y: 64), startRadius: 0,
                                                 endCenter: CGPoint(x: 64, y: 64), endRadius: 64, options: [])
        }
    }

    private static let toeBendShader = """
    #pragma arguments
    float toeBend;
    #pragma varyings
    float3 modelPoint;
    #pragma body
    out.modelPoint = _geometry.position.xyz;
    float2 joint = float2(0.78, 0.10);
    float angle = toeBend * smoothstep(joint.x - 0.14, joint.x + 0.14, _geometry.position.x);
    float2x2 turn = float2x2(float2(cos(angle), sin(angle)), float2(-sin(angle), cos(angle)));
    _geometry.position.xy = joint + turn * (_geometry.position.xy - joint);
    _geometry.normal.xy = turn * _geometry.normal.xy;
    """

    private static let meshLineShader = """
    #pragma varyings
    float3 modelPoint;
    #pragma body
    float3 p = in.modelPoint;
    float2 bend = float2(0.15, 1.0);
    float2 fromBend = p.xy - bend;
    float along;
    float depth;
    float middle;
    if (p.y > bend.y) {
        along = -fromBend.y;
        depth = -fromBend.x;
        middle = 0.54;
    } else if (p.x > bend.x) {
        along = 1.41 + fromBend.x;
        depth = -fromBend.y;
        middle = 0.78;
    } else {
        float turn = atan2(-fromBend.y, -fromBend.x);
        along = 0.9 * turn;
        depth = length(fromBend);
        middle = mix(0.54, 0.78, turn / 1.5708);
    }
    float around = atan2(p.z, depth - middle);
    float opposite = atan2(-p.z, middle - depth);
    float ring = along / 0.21;
    float spoke = around * 8.0 / 3.14159;
    float ringWidth = fwidth(ring);
    float spokeWidth = min(fwidth(around), fwidth(opposite)) * 8.0 / 3.14159;
    float ringLine = 1.0 - smoothstep(0.4, 1.3, abs(fract(ring + 0.5) - 0.5) / max(ringWidth, 1e-4));
    float spokeLine = 1.0 - smoothstep(0.4, 1.3, abs(fract(spoke + 0.5) - 0.5) / max(spokeWidth, 1e-4));
    float line = max(ringLine, spokeLine) * step(p.y, 1.38);
    _surface.diffuse.rgb = mix(_surface.diffuse.rgb, float3(0.36, 0.13, 0.07), 0.34 * line);
    """

    private static let floorShader = """
    #pragma arguments
    float travel;
    #pragma transparent
    #pragma body
    float2 spot = (_surface.diffuseTexcoord - 0.5) * 24.0;
    float2 cell = float2(spot.x + travel, spot.y) / 1.25;
    float2 gap = abs(fract(cell + 0.5) - 0.5) / fwidth(cell);
    float tiles = 1.0 - smoothstep(0.3, 1.4, min(gap.x, gap.y));
    float centre = 1.0 - smoothstep(1.2, 2.4, abs(spot.y) / fwidth(spot.y));
    float fade = 1.0 - smoothstep(3.0, 9.0, length(spot));
    float strength = max(tiles * 0.45, centre * 0.9) * fade;
    _surface.diffuse = float4(_surface.diffuse.rgb * strength, strength);
    """

    private static func footGeometry() -> SCNGeometry? {
        guard let url = Bundle.main.url(forResource: "foot", withExtension: "mesh"),
              let data = try? Data(contentsOf: url) else { return nil }
        let (points, triangles) = data.withUnsafeBytes {
            (Int($0.load(as: UInt32.self)), Int($0.load(fromByteOffset: 4, as: UInt32.self)))
        }
        let normals = 8 + points * 12
        let colors = normals + points * 12
        let indices = colors + points * 12
        func source(_ semantic: SCNGeometrySource.Semantic, at offset: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: data, semantic: semantic, vectorCount: points, usesFloatComponents: true,
                              componentsPerVector: 3, bytesPerComponent: 4, dataOffset: offset, dataStride: 12)
        }
        let element = SCNGeometryElement(data: data.subdata(in: indices..<data.count), primitiveType: .triangles,
                                         primitiveCount: triangles, bytesPerIndex: 2)
        return SCNGeometry(sources: [source(.vertex, at: 8), source(.normal, at: normals), source(.color, at: colors)], elements: [element])
    }
}
