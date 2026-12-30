import CoreGraphics
import Metal
import simd

/// What to draw: who wears what, on which background, seen from where.
nonisolated struct MascotScene {
    var outfit: Outfit
    /// A dark background: darker light, and a thin lilac edge in place of the
    /// sticker outline a light background gets.
    var dark: Bool
    var face: Face = .open
    /// Closed for the length of a blink.
    var blinking = false
    var prop: Prop?
    /// A desk with an open book in front of Piru.
    var atDesk = false
    /// Where Piru stands and how they are turned and squashed.
    var stance = matrix_identity_float4x4
    /// Height off the ground, which shrinks and fades the shadow; `nil` draws none.
    var lift: Float?

    enum Face: String { case open, happy, sleepy }
    enum Prop: String { case zzz, cup, desk }
}

/// Left, bottom, right and top of what is on screen, in the pill's own units.
nonisolated struct MascotFraming: Equatable {
    var left, bottom, right, top: Float

    static let bare = MascotFraming(left: -0.5, bottom: -0.95, right: 0.5, top: 0.95)

    init(left: Float, bottom: Float, right: Float, top: Float) {
        (self.left, self.bottom, self.right, self.top) = (left, bottom, right, top)
    }

    /// Room for everything worn.
    init(_ outfit: Outfit) {
        self = .bare
        for piece in outfit.pieces {
            guard let bounds = WardrobeCatalog.byID[piece]?.style(outfit.choices[piece]?.style).bounds else { continue }
            left = min(left, bounds[0])
            bottom = min(bottom, bounds[1])
            right = max(right, bounds[2])
            top = max(top, bounds[3])
        }
    }

    mutating func approach(_ goal: MascotFraming, by share: Float) {
        left += (goal.left - left) * share
        bottom += (goal.bottom - bottom) * share
        right += (goal.right - right) * share
        top += (goal.top - top) * share
    }
}

nonisolated struct MascotCamera {
    let viewProjection: simd_float4x4
    let eye: SIMD3<Float>

    init(eye: SIMD3<Float>, target: SIMD3<Float>, fieldOfView: Float, aspect: Float) {
        self.eye = eye
        let z = simd_normalize(eye - target), x = simd_normalize(simd_cross([0, 1, 0], z)), y = simd_cross(z, x)
        let view = simd_float4x4(columns: (
            SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0),
            SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1),
        ))
        let near: Float = 0.1, far: Float = 60, height = 1 / tan(fieldOfView / 2)
        let projection = simd_float4x4(columns: (
            SIMD4(height / aspect, 0, 0, 0), SIMD4(0, height, 0, 0),
            SIMD4(0, 0, far / (near - far), -1), SIMD4(0, 0, near * far / (near - far), 0),
        ))
        viewProjection = projection * view
    }

    /// The whole of Piru with headroom for a hop.
    static func stage(_ framing: MascotFraming, aspect: Float) -> MascotCamera {
        let fieldOfView: Float = 32 * .pi / 180
        let top = max(1.05, framing.top) + 0.3, bottom: Float = -1.3
        let slope = tan(fieldOfView / 2)
        let across = max(0.62, -framing.left, framing.right) + 0.12
        let distance = max((top - bottom) / 2 / slope, across / (slope * aspect), 4.6)
        let middle = (top + bottom) / 2
        return MascotCamera(eye: [0, middle + 0.05, distance], target: [0, middle, 0], fieldOfView: fieldOfView, aspect: aspect)
    }

    /// One piece up close, or all of Piru when `piece` is nil.
    static func portrait(_ framing: MascotFraming, piece: MascotFraming?, yaw: Float) -> MascotCamera {
        let fieldOfView: Float = 30 * .pi / 180
        var middle = SIMD2((framing.left + framing.right) / 2 * cos(yaw), (framing.bottom + framing.top) / 2)
        var half = max(framing.top - framing.bottom, framing.right - framing.left) / 2 + 0.18
        if let piece {
            let across = (piece.right - piece.left) * max(0.5, abs(cos(yaw)))
            middle = SIMD2((piece.left + piece.right) / 2 * cos(yaw), (piece.bottom + piece.top) / 2) * 0.8
            half = max(0.6, max(across, piece.top - piece.bottom) / 2 + 0.22)
        }
        let distance = half / tan(fieldOfView / 2)
        return MascotCamera(eye: [middle.x, middle.y + 0.25, distance], target: [middle.x, middle.y, 0], fieldOfView: fieldOfView, aspect: 1)
    }
}

/// Draws Piru with Metal. One instance serves every view: it holds the meshes and
/// the pipelines and no state of its own, so it can draw from any thread.
final nonisolated class MascotRenderer: Sendable {
    static let shared = MascotRenderer()

    /// Lit in linear Display P3 and stored under its transfer curve, which is
    /// sRGB's: what is drawn is tagged `displayP3`.
    static let colorFormat = MTLPixelFormat.bgra8Unorm_srgb
    static var colorSpace: CGColorSpace? {
        CGColorSpace(name: CGColorSpace.displayP3)
    }
    static let depthFormat = MTLPixelFormat.depth32Float
    static let samples = 4

    let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let geometry: Geometry
    private let solid, clear, shadow: any MTLRenderPipelineState
    private let writesDepth, readsDepth: any MTLDepthStencilState
    private let catalog = WardrobeCatalog.shared

    /// The meshes' vertices and indices, in shared storage. Metal declares no
    /// buffer `Sendable`, as its contents can change; this one's are written once
    /// in `init` and only read after.
    private struct Geometry: @unchecked Sendable {
        let buffer: any MTLBuffer
    }

    private struct Frame {
        var viewProjection: simd_float4x4
        var eye: SIMD3<Float>
        var sky, key: Float
    }

    private struct Shape {
        var middle, half: SIMD3<Float>
        var outline: Float
        var joints: Int32
    }

    private struct Joint {
        var place: simd_float4x4
        var turn: simd_float3x3

        init(_ matrix: simd_float4x4) {
            place = matrix
            let linear = simd_float3x3(
                SIMD3(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z),
                SIMD3(matrix.columns.1.x, matrix.columns.1.y, matrix.columns.1.z),
                SIMD3(matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z),
            )
            turn = linear.inverse.transpose
        }
    }

    private struct Ink {
        var color: SIMD4<Float>
        var glow: SIMD3<Float> = .zero
        var rough: Float = 0.5
        var metal: Float = 0
        var faceted: Int32 = 0
        var unlit: Int32 = 0
    }

    /// `nil` where Metal is missing or the bundle lacks the models: callers show nothing.
    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let url = Bundle.main.url(forResource: "wardrobe", withExtension: "bin"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let geometry = data.withUnsafeBytes({ bytes in
                  bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count, options: .storageModeShared) }
              })
        else { return nil }
        self.device = device
        self.queue = queue
        self.geometry = Geometry(buffer: geometry)

        func pipeline(_ vertex: String, _ fragment: String, blends: Bool) -> any MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.rasterSampleCount = Self.samples
            descriptor.depthAttachmentPixelFormat = Self.depthFormat
            let color = descriptor.colorAttachments[0]
            color?.pixelFormat = Self.colorFormat
            color?.isBlendingEnabled = blends
            color?.sourceRGBBlendFactor = .one
            color?.sourceAlphaBlendFactor = .one
            color?.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color?.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        func depth(writes: Bool) -> any MTLDepthStencilState? {
            let descriptor = MTLDepthStencilDescriptor()
            descriptor.depthCompareFunction = .less
            descriptor.isDepthWriteEnabled = writes
            return device.makeDepthStencilState(descriptor: descriptor)
        }
        guard let solid = pipeline("mascotVertex", "mascotFragment", blends: false),
              let clear = pipeline("mascotVertex", "mascotFragment", blends: true),
              let shadow = pipeline("mascotShadowVertex", "mascotShadowFragment", blends: true),
              let writesDepth = depth(writes: true), let readsDepth = depth(writes: false)
        else { return nil }
        (self.solid, self.clear, self.shadow, self.writesDepth, self.readsDepth) = (solid, clear, shadow, writesDepth, readsDepth)
    }

    // MARK: - Drawing

    /// One draw call, placed.
    private struct Item {
        let draw: WardrobeCatalog.Draw
        let paint: WardrobeCatalog.Paint
        var joints: [Joint]
        /// Mirrored parts turn their triangles inside out.
        let mirrored: Bool
        let size: Float
    }

    private func items(
        nodes: [WardrobeCatalog.Node], draws: [WardrobeCatalog.Draw], motion: [WardrobeCatalog.Motion], paints: [WardrobeCatalog.Paint],
        at moment: MascotMoment, root: simd_float4x4, hidden: Set<String> = [],
    ) -> [Item] {
        let world = MascotMotion.pose(nodes, motion, at: moment, root: root)
        var gone = [Bool](repeating: false, count: nodes.count)
        if !hidden.isEmpty {
            for (index, node) in nodes.enumerated() {
                gone[index] = node.role.map(hidden.contains) ?? false || (node.parent >= 0 && gone[node.parent])
            }
        }
        return draws.compactMap { draw in
            guard !gone[draw.node] else { return nil }
            let matrix = world[draw.node]
            let volume = matrix.determinant
            // A part scaled away: confetti waiting in its hat.
            guard abs(volume) > 1e-9 else { return nil }
            let joints: [Joint] = if let chain = draw.joints, let pivots = draw.pivots {
                zip(chain, pivots).map { node, pivot in Joint(world[node] * Self.moved(-pivot)) }
            } else {
                [Joint(matrix)]
            }
            return Item(draw: draw, paint: paints[draw.material], joints: joints, mirrored: volume < 0, size: cbrt(abs(volume)))
        }
    }

    private static func moved(_ by: SIMD3<Float>) -> simd_float4x4 {
        var matrix = matrix_identity_float4x4
        matrix.columns.3 = SIMD4(by, 1)
        return matrix
    }

    func draw(_ scene: MascotScene, at moment: MascotMoment, camera: MascotCamera, into encoder: any MTLRenderCommandEncoder) {
        let capsule = catalog.capsule(scene.outfit.capsule)
        let worn = scene.outfit.pieces.compactMap { WardrobeCatalog.byID[$0] }

        var hidden = Set([MascotScene.Face.open, .happy, .sleepy].filter { $0 != scene.face }.map(\.rawValue))
        worn.forEach { hidden.formUnion($0.hides) }
        let pill = catalog.part("pill")
        var nodes = pill.nodes
        if scene.blinking {
            nodes = nodes.map { node in
                node.role == MascotScene.Face.open.rawValue
                    ? WardrobeCatalog.Node(parent: node.parent, at: node.at, turn: node.turn, scale: node.scale * [1, 0.1, 1], yxz: node.yxz, role: node.role)
                    : node
            }
        }
        let body = items(nodes: nodes, draws: pill.draws, motion: pill.motion, paints: pill.paints[0], at: moment, root: scene.stance, hidden: hidden)
        var pieces: [Item] = []
        for piece in worn {
            let choice = scene.outfit.choices[piece.id], style = piece.style(choice?.style)
            pieces += items(
                nodes: style.nodes, draws: style.draws, motion: style.motion, paints: style.paints[piece.colorIndex(choice?.color)],
                at: moment, root: scene.stance,
            )
        }
        var props: [Item] = []
        for prop in [scene.prop, scene.atDesk ? .desk : nil].compactMap(\.self) {
            let part = catalog.part(prop.rawValue)
            let wearsHat = worn.contains { $0.slot == "head" }
            let place: SIMD3<Float> = switch prop {
            case .cup: [0.95, -0.85, 0.35]
            case .desk: [0, -0.8, 0.8]
            case .zzz: wearsHat ? [0.86, 0.72, 0.25] : [0.55, 0.9, 0.2]
            }
            props += items(
                nodes: part.nodes, draws: part.draws, motion: part.motion, paints: part.paints[scene.dark ? part.paints.count - 1 : 0],
                at: moment, root: Self.moved(place),
            )
        }

        var frame = Frame(
            viewProjection: camera.viewProjection, eye: camera.eye, sky: scene.dark ? 0.5 : 0.62, key: scene.dark ? 0.6 : 0.95,
        )
        encoder.setVertexBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
        encoder.setVertexBuffer(geometry.buffer, offset: 0, index: 0)

        if let lift = scene.lift {
            let shrink = 1 - lift * 0.8
            var ground = SIMD4<Float>(0.85 * shrink, -1.18, 0.35 * shrink, 0.38 * shrink)
            encoder.setRenderPipelineState(shadow)
            encoder.setDepthStencilState(readsDepth)
            encoder.setCullMode(.none)
            encoder.setVertexBytes(&ground, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.setFragmentBytes(&ground, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        let everything = body + pieces + props
        encoder.setRenderPipelineState(solid)
        encoder.setDepthStencilState(writesDepth)
        for item in everything where item.paint.opacity == nil {
            submit(item, ink: ink(item.paint, capsule), outline: 0, encoder)
        }
        // The outline is each part drawn again a little larger, inside out, so
        // only its rim shows. The pill needs none on a dark ground: it is light.
        let edge = Ink(color: scene.dark ? SIMD4(0.467, 0.418, 0.638, 1) : SIMD4(capsule.outline, 1), unlit: 1)
        for item in scene.dark ? pieces : pieces + body.prefix(2) where item.draw.plain != true && item.paint.opacity == nil {
            submit(item, ink: edge, outline: scene.dark ? 0.011 : 0.016, encoder)
        }
        encoder.setRenderPipelineState(clear)
        encoder.setDepthStencilState(readsDepth)
        for item in everything.filter({ $0.paint.opacity != nil }).sorted(by: { ($0.draw.order ?? 0) < ($1.draw.order ?? 0) }) {
            submit(item, ink: ink(item.paint, capsule), outline: 0, encoder)
        }
    }

    private func ink(_ paint: WardrobeCatalog.Paint, _ capsule: WardrobeCatalog.Capsule) -> Ink {
        let color = paint.skin.flatMap(capsule.color) ?? paint.color
        return Ink(
            color: SIMD4(color, paint.opacity ?? 1), glow: paint.glow ?? .zero, rough: paint.rough ?? 0.5, metal: paint.metal ?? 0,
            faceted: paint.faceted == true ? 1 : 0, unlit: paint.unlit == true ? 1 : 0,
        )
    }

    private func submit(_ item: Item, ink: Ink, outline: Float, _ encoder: any MTLRenderCommandEncoder) {
        let mesh = catalog.meshes[item.draw.mesh]
        var shape = Shape(
            middle: mesh.middle, half: mesh.half, outline: outline / item.size, joints: item.draw.joints == nil ? 0 : Int32(item.joints.count),
        )
        var ink = ink
        encoder.setFrontFacing(item.mirrored ? .clockwise : .counterClockwise)
        encoder.setCullMode(outline > 0 ? .front : item.paint.twoSided == true ? .none : .back)
        encoder.setVertexBufferOffset(mesh.vertices, index: 0)
        encoder.setVertexBytes(&shape, length: MemoryLayout<Shape>.stride, index: 2)
        item.joints.withUnsafeBytes { bytes in
            if let start = bytes.baseAddress { encoder.setVertexBytes(start, length: bytes.count, index: 3) }
        }
        encoder.setFragmentBytes(&ink, length: MemoryLayout<Ink>.stride, index: 2)
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: mesh.count, indexType: .uint16, indexBuffer: geometry.buffer, indexBufferOffset: mesh.indices,
        )
    }

    // MARK: - Pictures

    /// A still picture on a clear background, `pixels` on a side.
    func picture(_ scene: MascotScene, at moment: MascotMoment, camera: MascotCamera, pixels: Int) async -> CGImage? {
        func texture(_ format: MTLPixelFormat, samples: Int, _ mode: MTLStorageMode) -> any MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: pixels, height: pixels, mipmapped: false)
            descriptor.usage = samples > 1 ? .renderTarget : [.renderTarget, .shaderRead]
            descriptor.storageMode = mode
            if samples > 1 {
                descriptor.textureType = .type2DMultisample
                descriptor.sampleCount = samples
            }
            return device.makeTexture(descriptor: descriptor)
        }
        guard let color = texture(Self.colorFormat, samples: Self.samples, .private),
              let depth = texture(Self.depthFormat, samples: Self.samples, .private),
              let result = texture(Self.colorFormat, samples: 1, .shared),
              let commands = queue.makeCommandBuffer()
        else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].resolveTexture = result
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        draw(scene, at: moment, camera: camera, into: encoder)
        encoder.endEncoding()
        await withCheckedContinuation { continuation in
            commands.addCompletedHandler { _ in
                continuation.resume()
            }
            commands.commit()
        }
        guard commands.status == .completed else { return nil }

        let stride = pixels * 4
        var bytes = [UInt8](repeating: 0, count: stride * pixels)
        result.getBytes(&bytes, bytesPerRow: stride, from: MTLRegionMake2D(0, 0, pixels, pixels), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = Self.colorSpace else { return nil }
        return CGImage(
            width: pixels, height: pixels, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent,
        )
    }
}

/// Still pictures of Piru, drawn off the main thread one at a time and kept.
actor MascotPictures {
    static let shared = MascotPictures()

    nonisolated struct Request: Hashable {
        /// `nil` for a portrait of the whole outfit.
        var piece: String?
        var outfit: Data
        var dark: Bool
        var pixels: Int
        var asleep: Bool

        init(outfit: Outfit, piece: String? = nil, dark: Bool, pixels: Int, asleep: Bool = false) {
            self.piece = piece
            self.asleep = asleep
            var shown = outfit
            // What is not in the picture does not make it another picture.
            shown.scenery = Outfit.sceneryDefault
            shown.earned = []
            shown.saved = []
            if let piece { shown.pieces = [piece] }
            // Only what shows: another piece's color must not redraw this one.
            shown.choices = shown.choices.filter { shown.pieces.contains($0.key) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            self.outfit = (try? encoder.encode(shown)) ?? Data()
            self.dark = dark
            self.pixels = pixels
        }
    }

    private var kept: [Request: CGImage] = [:]
    private static let mostKept = 240

    func picture(_ request: Request) async -> CGImage? {
        if let picture = kept[request] { return picture }
        guard let renderer = MascotRenderer.shared, let outfit = try? JSONDecoder().decode(Outfit.self, from: request.outfit) else { return nil }
        let slot = request.piece.flatMap { WardrobeCatalog.byID[$0]?.slot }
        // Turned so the piece shows: wings and tails from behind.
        let yaw: Float = switch slot {
        case "head": 0.3
        case "back": 2.6
        case "tail": -0.25
        case nil, "extra": 0.12
        default: 0
        }
        let framing = MascotFraming(outfit)
        var piece: MascotFraming?
        if let id = request.piece, let bounds = WardrobeCatalog.byID[id]?.style(outfit.choices[id]?.style).bounds {
            piece = MascotFraming(left: bounds[0], bottom: bounds[1], right: bounds[2], top: bounds[3])
        }
        let stance = MascotMotion.matrix(at: .zero, turn: [0, yaw, 0], scale: .one)
        let scene = MascotScene(outfit: outfit, dark: request.dark, face: request.asleep ? .sleepy : .open, stance: stance)
        let picture = await renderer.picture(
            scene, at: .still(request.asleep ? .sleepy : .calm), camera: .portrait(framing, piece: piece, yaw: yaw), pixels: request.pixels,
        )
        if kept.count >= Self.mostKept { kept.removeAll() }
        kept[request] = picture
        return picture
    }
}
