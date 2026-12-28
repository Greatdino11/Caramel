// Draws the scene of the first photo (shown before the camera has been allowed) and writes it as a negative, the way Latent keeps one.
//   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swiftc -O render.swift -o /tmp/first && /tmp/first scene.metal.txt out 1600 2400 96
import CoreImage
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

struct Uniforms { var size: SIMD2<UInt32>; var sample: UInt32; var row: UInt32 }
let a = CommandLine.arguments
guard a.count >= 6, let W = Int(a[3]), let H = Int(a[4]), let samples = Int(a[5]) else { fatalError("shader, out, width, height, samples") }
let device = MTLCreateSystemDefaultDevice()!
let library = try device.makeLibrary(source: String(contentsOfFile: a[1], encoding: .utf8), options: nil)
let pipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "render")!)
let queue = device.makeCommandQueue()!
let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: W, height: H, mipmapped: false)
d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .shared
let picture = device.makeTexture(descriptor: d)!
let rows = 48
for s in 0..<samples {
    for row in stride(from: 0, to: H, by: rows) {
        var u = Uniforms(size: [UInt32(W), UInt32(H)], sample: UInt32(s), row: UInt32(row))
        let buffer = queue.makeCommandBuffer()!, e = buffer.makeComputeCommandEncoder()!
        e.setComputePipelineState(pipeline); e.setTexture(picture, index: 0); e.setBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        e.dispatchThreads(MTLSize(width: W, height: rows, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        e.endEncoding(); buffer.commit(); buffer.waitUntilCompleted()
        if let error = buffer.error { fatalError("\(error)") }
    }
}
var px = [Float](repeating: 0, count: W * H * 4)
picture.getBytes(&px, bytesPerRow: W * 16, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
for i in 0..<W * H { for c in 0..<3 { px[i * 4 + c] /= Float(samples) }; px[i * 4 + 3] = 1 }

let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, p3 = CGColorSpace(name: CGColorSpace.displayP3)!, sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let scene = CIImage(bitmapData: px.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: W * 16, size: CGSize(width: W, height: H), format: .RGBAf, colorSpace: linear)
let context = CIContext()
func quality(_ q: Double) -> [CIImageRepresentationOption: Any] { [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): q] }
// As NegativeCodec.encode (format 2) in Darkroom.swift.
let stored = scene.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -4.0])
    .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0), "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
    .applyingFilter("CIGammaAdjust", parameters: ["inputPower": 0.25])
try context.heif10Representation(of: stored, colorSpace: p3, options: quality(0.9)).write(to: URL(fileURLWithPath: a[2] + ".neg.heic"))
// What the viewfinder shows: the plain scene, as a phone would.
var plain = px
for i in 0..<W * H { for c in 0..<3 { let v = px[i * 4 + c] * 1.55; plain[i * 4 + c] = min(1, v * (1 + v / 6.0) / (1 + v) * 1.12) } }
let shown = CIImage(bitmapData: plain.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: W * 16, size: CGSize(width: W, height: H), format: .RGBAf, colorSpace: linear)
    .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: min(1, 1100.0 / Double(W))])
try context.heifRepresentation(of: shown, format: .RGBA8, colorSpace: sRGB, options: quality(0.8))!.write(to: URL(fileURLWithPath: a[2] + ".view.heic"))
