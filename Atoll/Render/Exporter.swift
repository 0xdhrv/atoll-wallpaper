import AppKit
import AtollCore
import AVFoundation
import Metal

/// FR-15: shareable output never contains filenames or real icons. Each icon
/// is a neutral rounded square (8 pt corner, 40% white).
@MainActor
enum Exporter {
    private static var outputDir: URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Atoll Share", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// PNG of the active screen's settled frame at native resolution.
    static func exportImage(model: AppModel, themeID: String) -> URL? {
        guard let scene = model.makeOffscreenScene(themeID: themeID, placeholders: true) else { return nil }
        scene.setVisitorsAllowed(model.visitorsEnabled && model.settings(for: themeID).visitors)
        guard let image = scene.renderImage(time: 12) else { return nil }
        let url = outputDir.appendingPathComponent("Atoll \(model.theme(themeID).name).png")
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
        do {
            try png.write(to: url, options: .atomic)
            return url
        } catch {
            NSLog("Atoll: image export failed: \(error)")
            return nil
        }
    }

    /// A 6 s looping MP4, 1920 wide at 30 fps.
    static func exportVideo(model: AppModel, themeID: String) async -> URL? {
        guard let scene = model.makeOffscreenScene(themeID: themeID, width: 1920, placeholders: true) else { return nil }
        scene.setVisitorsAllowed(model.visitorsEnabled && model.settings(for: themeID).visitors)
        let srcW = Int(scene.pixelSize.width), srcH = Int(scene.pixelSize.height)
        let width = srcW & ~1, height = srcH & ~1
        let url = outputDir.appendingPathComponent("Atoll \(model.theme(themeID).name).mp4")
        try? FileManager.default.removeItem(at: url)

        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)

        let ctx = MetalContext.shared
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: srcW, height: srcH, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        guard let tex = ctx.device.makeTexture(descriptor: d) else { return nil }

        let fps = 30, frames = 6 * fps
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { try? await Task.sleep(for: .milliseconds(5)) }
            let t = 12 + Double(i) / Double(fps)
            scene.stepVisitors(dt: 1 / Double(fps))
            guard renderFrame(scene, into: tex, time: t) else { break }

            guard let pool = adaptor.pixelBufferPool else { break }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { break }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                let bpr = CVPixelBufferGetBytesPerRow(buffer)
                tex.getBytes(base, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
            if i % 15 == 0 { await Task.yield() }
        }
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed ? url : nil
    }

    private static func renderFrame(_ scene: TerrainScene, into tex: MTLTexture, time: Double) -> Bool {
        guard let cb = MetalContext.shared.queue.makeCommandBuffer() else { return false }
        scene.encode(into: tex, commandBuffer: cb, time: time, animateWater: true)
        cb.commit()
        cb.waitUntilCompleted()
        return true
    }
}
