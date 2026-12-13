import Foundation
import UIKit

enum LocalONNXError: LocalizedError {
    case modelMissing
    case invalidImage
    case invalidOutput

    var errorDescription: String? {
        switch self {
        case .modelMissing: return L10n.t("ไม่พบไฟล์โมเดลออฟไลน์ในแอป", "Offline model missing in app bundle")
        case .invalidImage: return L10n.t("ไม่สามารถแปลงภาพสำหรับโมเดลออฟไลน์ได้", "Could not preprocess image for offline model")
        case .invalidOutput: return L10n.t("ผลลัพธ์จากโมเดลออฟไลน์ไม่ถูกต้อง", "Invalid output from offline model")
        }
    }
}

final class LocalONNXAnalyzer: @unchecked Sendable {
    static let shared = LocalONNXAnalyzer()

    private struct ModelMeta: Decodable {
        let file: String?
        let version: String
        let classes: [String]
        let input: Int
        let output_stride: Int
        let mean: [Float]
        let std: [Float]
    }

    private static let classRGB: [String: (UInt8, UInt8, UInt8)] = [
        "rice": (240, 165, 0),
        "other_starch": (240, 165, 0),
        "sweets": (240, 165, 0),
        "animal_protein": (229, 72, 77),
        "egg": (229, 72, 77),
        "plant_protein": (229, 72, 77),
        "vegetable": (34, 160, 90),
        "fruit": (142, 78, 198),
        "mixed_dish": (176, 112, 40),
        "liquid": (80, 150, 210),
    ]

    private struct NormTables {
        let r: [Float]
        let g: [Float]
        let b: [Float]

        init(mean: [Float], std: [Float]) {
            let mr = mean.count > 0 ? mean[0] : 0.485
            let mg = mean.count > 1 ? mean[1] : 0.456
            let mb = mean.count > 2 ? mean[2] : 0.406
            let sr = std.count > 0 ? std[0] : 0.229
            let sg = std.count > 1 ? std[1] : 0.224
            let sb = std.count > 2 ? std[2] : 0.225
            self.r = (0..<256).map { (Float($0) / 255.0 - mr) / sr }
            self.g = (0..<256).map { (Float($0) / 255.0 - mg) / sg }
            self.b = (0..<256).map { (Float($0) / 255.0 - mb) / sb }
        }
    }

    private let queue = DispatchQueue(label: "ai.kinwhy.onnx.inference", qos: .userInitiated)
    private var runner: KinWhyONNXRunner?
    private var meta: ModelMeta?
    private var normTables: NormTables?

    private init() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                self.runner = nil
            }
        }
    }

    func analyze(jpegData: Data, profileId: ProfileId) async throws -> AnalyzeResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let result = try self.runSync(jpegData: jpegData, profileId: profileId)
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func loadIfNeeded() throws -> (KinWhyONNXRunner, ModelMeta, NormTables) {
        if let runner, let meta, let normTables {
            return (runner, meta, normTables)
        }
        guard let metaURL = Bundle.main.url(forResource: "model", withExtension: "json"),
              let metaData = try? Data(contentsOf: metaURL),
              let decoded = try? JSONDecoder().decode(ModelMeta.self, from: metaData) else {
            throw LocalONNXError.modelMissing
        }
        let onnxResource: String = {
            guard let raw = decoded.file, !raw.isEmpty else { return "segformer_v8_fp16" }
            return raw.hasSuffix(".onnx") ? String(raw.dropLast(5)) : raw
        }()
        guard let onnxPath = Bundle.main.path(forResource: onnxResource, ofType: "onnx") else {
            throw LocalONNXError.modelMissing
        }
        let created = try KinWhyONNXRunner(modelPath: onnxPath)
        let tables = self.normTables ?? NormTables(mean: decoded.mean, std: decoded.std)
        self.runner = created
        self.meta = decoded
        self.normTables = tables
        return (created, decoded, tables)
    }

    private func runSync(jpegData: Data, profileId: ProfileId) throws -> AnalyzeResult {
        let t0 = DispatchTime.now().uptimeNanoseconds
        let (runner, meta, tables) = try loadIfNeeded()

        guard let image = UIImage(data: jpegData), image.size.width > 0, image.size.height > 0 else {
            throw LocalONNXError.invalidImage
        }

        let S = meta.input
        let stride = meta.output_stride
        let origW = image.size.width
        let origH = image.size.height
        let scale = Double(S) / Double(max(origW, origH))
        let nw = max(16, Int((Double(origW) * scale).rounded()))
        let nh = max(16, Int((Double(origH) * scale).rounded()))

        let cg: CGImage
        if image.imageOrientation == .up, let directCG = image.cgImage {
            cg = directCG
        } else {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: nw, height: nh), format: format)
            let resized = renderer.image { _ in
                image.draw(in: CGRect(x: 0, y: 0, width: nw, height: nh))
            }
            guard let renderedCG = resized.cgImage else {
                throw LocalONNXError.invalidImage
            }
            cg = renderedCG
        }

        var rgba = [UInt8](repeating: 0, count: nw * nh * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: nw,
            height: nh,
            bitsPerComponent: 8,
            bytesPerRow: nw * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw LocalONNXError.invalidImage
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: nw, height: nh))

        // Normalize RGB using precomputed LUT and edge-pad to 512x512 in CHW Float32 layout
        let planeSize = S * S
        var chw = [Float](repeating: 0, count: 3 * planeSize)
        let lutR = tables.r, lutG = tables.g, lutB = tables.b

        for y in 0..<S {
            let sy = min(y, nh - 1)
            let rowOff = y * S
            let srcRowOff = sy * nw
            for x in 0..<S {
                let sx = min(x, nw - 1)
                let px = (srcRowOff + sx) * 4
                let dst = rowOff + x
                chw[dst] = lutR[Int(rgba[px])]
                chw[planeSize + dst] = lutG[Int(rgba[px + 1])]
                chw[2 * planeSize + dst] = lutB[Int(rgba[px + 2])]
            }
        }

        var segDataOpt: NSData?
        var foodLogit: Float = 0
        try chw.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress else {
                throw LocalONNXError.invalidImage
            }
            let inputData = NSData(bytesNoCopy: base, length: ptr.count, freeWhenDone: false) as Data
            try runner.runPixelValues(inputData, outSegLogits: &segDataOpt, outFoodLogit: &foodLogit)
        }
        guard let segData = segDataOpt as Data? else {
            throw LocalONNXError.invalidOutput
        }

        let gridSize = S / stride // 128
        let numClasses = meta.classes.count // 10 (v8)
        guard segData.count == numClasses * gridSize * gridSize * MemoryLayout<Float>.size else {
            throw LocalONNXError.invalidOutput
        }

        let cw = max(1, Int((Double(nw) / Double(stride)).rounded()))
        let ch = max(1, Int((Double(nh) / Double(stride)).rounded()))
        let mapArea = cw * ch
        var labels = [UInt8](repeating: 0, count: mapArea)
        var counts = [Int](repeating: 0, count: numClasses)

        segData.withUnsafeBytes { raw in
            let logits = raw.bindMemory(to: Float.self)
            let channelStride = gridSize * gridSize
            for y in 0..<ch {
                for x in 0..<cw {
                    let gridIdx = y * gridSize + x
                    var bestC = 0
                    var bestVal = logits[gridIdx]
                    for c in 1..<numClasses {
                        let v = logits[c * channelStride + gridIdx]
                        if v > bestVal {
                            bestVal = v
                            bestC = c
                        }
                    }
                    labels[y * cw + x] = UInt8(bestC)
                    counts[bestC] += 1
                }
            }
        }

        // Speck filter (< 0.3% of cropped output map becomes background), matching backend/inference.py
        let speckLimit = 0.003 * Double(mapArea)
        for c in 1..<numClasses {
            if counts[c] > 0 && Double(counts[c]) < speckLimit {
                let target = UInt8(c)
                for i in 0..<mapArea where labels[i] == target {
                    labels[i] = 0
                }
                counts[0] += counts[c]
                counts[c] = 0
            }
        }

        var classAreas: [String: Double] = [:]
        for c in 0..<numClasses where counts[c] > 0 {
            classAreas[meta.classes[c]] = Double(counts[c]) / Double(mapArea)
        }

        let foodProb = 1.0 / (1.0 + exp(-Double(foodLogit)))
        let plate = NutritionEngine.plateArea(classAreas: classAreas, profile: profileId)
        let food = NutritionEngine.isFood(plate: plate, foodProb: foodProb)
        let detected = NutritionEngine.detectedItems(from: classAreas)
        let advice = food ? NutritionEngine.advice(for: plate, profile: profileId) : []
        let overlayData = food ? renderOverlayPNG(labels: labels, width: cw, height: ch, classes: meta.classes) : nil

        let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)

        return AnalyzeResult(
            isFood: food,
            plate: plate,
            advice: advice,
            classAreas: classAreas,
            detected: detected,
            overlayData: overlayData,
            modelVersion: "\(meta.version)-fp16-local",
            ms: elapsedMs,
            mealType: .main_meal,
            mealWeight: 1.0
        )
    }

    private func renderOverlayPNG(labels: [UInt8], width: Int, height: Int, classes: [String]) -> Data? {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            let clsIdx = Int(labels[i])
            guard clsIdx < classes.count, let col = Self.classRGB[classes[clsIdx]] else { continue }
            let off = i * 4
            rgba[off] = col.0
            rgba[off + 1] = col.1
            rgba[off + 2] = col.2
            rgba[off + 3] = 255
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let smallCG = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }

        let bigSize = CGSize(width: width * 4, height: height * 4)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: bigSize, format: format)
        let upscaled = renderer.image { ctx in
            ctx.cgContext.interpolationQuality = .high
            UIImage(cgImage: smallCG).draw(in: CGRect(origin: .zero, size: bigSize))
        }
        return upscaled.pngData()
    }
}
