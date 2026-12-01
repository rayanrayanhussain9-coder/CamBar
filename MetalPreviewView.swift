import Cocoa
import Metal
import MetalKit

final class MetalPreviewView: MTKView {
    private var pipelineState: MTLRenderPipelineState?
    private var samplerState: MTLSamplerState?
    private var commandQueue: MTLCommandQueue?
    private let texLock = NSLock()
    private var currentTexture: MTLTexture?

    private struct FragmentParams {
        var texelStep: SIMD2<Float>
        var casStrength: Float
        var pad: Float = 0
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float2 texCoord;
    };

    struct UVBounds {
        float2 uvMin;
        float2 uvMax;
    };

    struct FragmentParams {
        float2 texelStep;
        float casStrength;
        float pad;
    };

    vertex VertexOut camBarVertex(uint vid [[vertex_id]], constant UVBounds &bounds [[buffer(0)]]) {
        const float2 pos[4] = {
            float2(-1.0, -1.0),
            float2( 1.0, -1.0),
            float2(-1.0,  1.0),
            float2( 1.0,  1.0)
        };
        const float2 uv[4] = {
            float2(bounds.uvMin.x, bounds.uvMax.y),
            float2(bounds.uvMax.x, bounds.uvMax.y),
            float2(bounds.uvMin.x, bounds.uvMin.y),
            float2(bounds.uvMax.x, bounds.uvMin.y)
        };
        VertexOut out;
        out.position = float4(pos[vid], 0.0, 1.0);
        out.texCoord = uv[vid];
        return out;
    }

    fragment float4 camBarFragment(VertexOut in [[stage_in]],
                                   texture2d<float> tex [[texture(0)]],
                                   sampler smp [[sampler(0)]],
                                   constant FragmentParams &params [[buffer(0)]]) {
        float3 e = tex.sample(smp, in.texCoord).rgb;
        if (params.casStrength <= 0.001) {
            return float4(e, 1.0);
        }

        float2 dx = float2(params.texelStep.x, 0.0);
        float2 dy = float2(0.0, params.texelStep.y);
        float3 b = tex.sample(smp, in.texCoord - dy).rgb;
        float3 d = tex.sample(smp, in.texCoord - dx).rgb;
        float3 f = tex.sample(smp, in.texCoord + dx).rgb;
        float3 h = tex.sample(smp, in.texCoord + dy).rgb;

        const float3 lumaW = float3(0.2126, 0.7152, 0.0722);
        float le = dot(e, lumaW);
        float lb = dot(b, lumaW);
        float ld = dot(d, lumaW);
        float lf = dot(f, lumaW);
        float lh = dot(h, lumaW);

        float mn = min(le, min(min(lb, ld), min(lf, lh)));
        float mx = max(le, max(max(lb, ld), max(lf, lh)));
        float amp = sqrt(clamp(min(mn, 1.0 - mx) / max(mx, 1e-4), 0.0, 1.0));
        float w = -amp * clamp(params.casStrength, 0.0, 0.15);
        float3 sharpened = (e + (b + d + f + h) * w) / max(1.0 + 4.0 * w, 0.35);
        return float4(clamp(sharpened, 0.0, 1.0), 1.0);
    }
    """

    init(frame: NSRect, device: MTLDevice) {
        super.init(frame: frame, device: device)
        configureMetal(device: device)
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
        if let dev = MTLCreateSystemDefaultDevice() {
            self.device = dev
            configureMetal(device: dev)
        }
    }

    private func configureMetal(device: MTLDevice) {
        self.colorPixelFormat = .bgra8Unorm
        self.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        self.framebufferOnly = true
        self.isPaused = true
        self.enableSetNeedsDisplay = false
        self.clearColor = MTLClearColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1.0)
        self.layer?.isOpaque = true

        self.commandQueue = device.makeCommandQueue()

        guard let library = try? device.makeLibrary(source: Self.shaderSource, options: nil),
              let vfn = library.makeFunction(name: "camBarVertex"),
              let ffn = library.makeFunction(name: "camBarFragment") else {
            return
        }

        let pdesc = MTLRenderPipelineDescriptor()
        pdesc.vertexFunction = vfn
        pdesc.fragmentFunction = ffn
        pdesc.colorAttachments[0].pixelFormat = .bgra8Unorm
        self.pipelineState = try? device.makeRenderPipelineState(descriptor: pdesc)

        let sdesc = MTLSamplerDescriptor()
        sdesc.minFilter = .linear
        sdesc.magFilter = .linear
        sdesc.sAddressMode = .clampToEdge
        sdesc.tAddressMode = .clampToEdge
        self.samplerState = device.makeSamplerState(descriptor: sdesc)
    }

    func displayTexture(_ texture: MTLTexture) {
        texLock.withLock {
            currentTexture = texture
        }
        draw()
    }

    func clearFrame() {
        texLock.withLock {
            currentTexture = nil
        }
        draw()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let drawable = currentDrawable,
              let rpd = currentRenderPassDescriptor,
              let queue = commandQueue,
              let cb = queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: rpd) else {
            return
        }

        let tex = texLock.withLock { currentTexture }
        if let tex, let pipelineState, let samplerState, drawableSize.width > 0, drawableSize.height > 0 {
            let texAspect = Float(tex.width) / Float(max(tex.height, 1))
            let viewAspect = Float(drawableSize.width) / Float(max(drawableSize.height, 1))
            var uScale: Float = 1.0
            var vScale: Float = 1.0
            if viewAspect > texAspect {
                vScale = texAspect / viewAspect
            } else {
                uScale = viewAspect / texAspect
            }
            var uvBounds = (
                SIMD2<Float>(0.5 - 0.5 * uScale, 0.5 - 0.5 * vScale),
                SIMD2<Float>(0.5 + 0.5 * uScale, 0.5 + 0.5 * vScale)
            )

            let stepX = 1.0 / min(Float(tex.width), Float(max(drawableSize.width, 1.0)))
            let stepY = 1.0 / min(Float(tex.height), Float(max(drawableSize.height, 1.0)))
            let cas: Float
            switch AppSettings.shared.qualityMode {
            case .raw: cas = 0.0
            case .normal: cas = 0.07
            case .uhd4k: cas = 0.13
            }
            var fragParams = FragmentParams(
                texelStep: SIMD2<Float>(stepX, stepY),
                casStrength: cas
            )

            enc.setRenderPipelineState(pipelineState)
            enc.setVertexBytes(&uvBounds, length: MemoryLayout.size(ofValue: uvBounds), index: 0)
            enc.setFragmentTexture(tex, index: 0)
            enc.setFragmentSamplerState(samplerState, index: 0)
            enc.setFragmentBytes(&fragParams, length: MemoryLayout<FragmentParams>.stride, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }
}
