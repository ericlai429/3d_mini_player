import AVFoundation
import CoreGraphics

enum CropMode: String, CaseIterable, Identifiable {
    case fill = "滿版置中裁切 (320×240)"
    case fit = "完整保留畫面 (黑邊補齊)"
    var id: String { rawValue }
}

enum VideoProcessor {
    /// 將任意相簿影片自動裁切縮放為 320x240 MP4 輸出到暫存檔
    static func export320x240(sourceURL: URL, cropMode: CropMode, onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw NSError(domain: "VideoProcessor", code: 1, userInfo: [NSLocalizedDescriptionKey: "找不到視訊軌道"])
        }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let transformed = naturalSize.applying(preferredTransform)
        let srcW = abs(transformed.width)
        let srcH = abs(transformed.height)

        let targetW: CGFloat = 320
        let targetH: CGFloat = 240

        let scaleX = targetW / srcW
        let scaleY = targetH / srcH
        let scale = (cropMode == .fill) ? max(scaleX, scaleY) : min(scaleX, scaleY)

        let scaledW = srcW * scale
        let scaledH = srcH * scale
        let tx = (targetW - scaledW) / 2.0
        let ty = (targetH - scaledH) / 2.0

        // 組合旋轉 + 縮放 + 置中平移
        let normTransform = normalizeTransform(preferredTransform, naturalSize: naturalSize)
        let finalTransform = normTransform
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: tx, y: ty))

        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        layerInstruction.setTransform(finalTransform, at: .zero)

        let duration = try await asset.load(.duration)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layerInstruction]

        let videoComp = AVMutableVideoComposition()
        videoComp.renderSize = CGSize(width: targetW, height: targetH)
        videoComp.frameDuration = CMTime(value: 1, timescale: 24) // 24 FPS 兼顧流暢與檔案大小
        videoComp.instructions = [instruction]

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cubic_\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: outputURL)

        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality) else {
            throw NSError(domain: "VideoProcessor", code: 2, userInfo: [NSLocalizedDescriptionKey: "無法建立轉檔器"])
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        exporter.videoComposition = videoComp
        exporter.shouldOptimizeForNetworkUse = true

        let progressTask = Task {
            while !Task.isCancelled {
                onProgress(Double(exporter.progress))
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }

        await exporter.export()
        progressTask.cancel()

        if exporter.status == .completed {
            onProgress(1.0)
            return outputURL
        } else {
            throw exporter.error ?? NSError(domain: "VideoProcessor", code: 3, userInfo: [NSLocalizedDescriptionKey: "轉檔失敗"])
        }
    }

    private static func normalizeTransform(_ t: CGAffineTransform, naturalSize: CGSize) -> CGAffineTransform {
        // 將原始影片方向歸一化到左上角 (0, 0) 起點
        let rect = CGRect(origin: .zero, size: naturalSize).applying(t)
        return t.concatenating(CGAffineTransform(translationX: -rect.origin.x, y: -rect.origin.y))
    }
}
