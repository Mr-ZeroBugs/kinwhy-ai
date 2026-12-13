import Foundation
import UIKit

struct AnalyzeResult {
    let isFood: Bool
    let plate: PlateReading
    let advice: [String]
    let classAreas: [String: Double]
    let detected: [DetectedItem]
    let overlayData: Data?
    let modelVersion: String
    let ms: Int
    let mealType: MealType
    let mealWeight: Double
}

enum CloudAnalyzerError: LocalizedError {
    case missingURL
    case invalidURL
    case serverError(Int, String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .missingURL:
            return L10n.t("ยังไม่ได้ตั้งค่า Cloud API URL ในหน้าตั้งค่า", "Cloud API URL is not configured in Settings")
        case .invalidURL:
            return L10n.t("Cloud API URL ไม่ถูกต้อง", "Invalid Cloud API URL")
        case .serverError(let code, let detail):
            return detail.isEmpty
                ? L10n.t("Cloud ตอบกลับรหัส \(code)", "Cloud returned status \(code)")
                : "Cloud (\(code)): \(detail)"
        case .invalidResponse:
            return L10n.t("รูปแบบคำตอบจาก Cloud ไม่ถูกต้อง", "Invalid response from Cloud")
        }
    }
}

enum CloudAnalyzerService {
    static func resizeJPEG(data: Data, maxDimension: CGFloat = 1280, quality: CGFloat = 0.85) -> (data: Data, width: Int, height: Int)? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }

        let scale = min(1.0, maxDimension / max(size.width, size.height))
        let targetSize = CGSize(
            width: max(1, (size.width * scale).rounded()),
            height: max(1, (size.height * scale).rounded())
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let normalized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let outData = normalized.jpegData(compressionQuality: quality) else { return nil }
        return (outData, Int(targetSize.width), Int(targetSize.height))
    }

    static func analyze(
        jpegData: Data,
        cloudURL: String,
        accessCode: String,
        profileId: ProfileId
    ) async throws -> AnalyzeResult {
        let base = cloudURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !base.isEmpty else { throw CloudAnalyzerError.missingURL }
        guard let url = URL(string: "\(base)/api/analyze-image?source=ios") else {
            throw CloudAnalyzerError.invalidURL
        }

        let boundary = "----KinWhyBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"image\"; filename=\"meal.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(jpegData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let cleanCode = accessCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanCode.isEmpty {
            request.setValue(cleanCode, forHTTPHeaderField: "X-Access-Code")
        }
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudAnalyzerError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw CloudAnalyzerError.serverError(http.statusCode, msg)
        }

        return try parseServerResponse(data: data, profileId: profileId)
    }

    static func parseServerResponse(data: Data, profileId: ProfileId) throws -> AnalyzeResult {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CloudAnalyzerError.invalidResponse
        }

        let isFood = (json["is_food"] as? Bool) ?? false
        let plateObj = json["plate"] as? [String: Any]
        let p211 = plateObj?["plate_211"] as? [String: Any]

        let ratioObj = p211?["ratio"] as? [String: Any]
        let ratio = PlateRatio(
            veg: (ratioObj?["veg"] as? NSNumber)?.doubleValue ?? 0,
            carb: (ratioObj?["carb"] as? NSNumber)?.doubleValue ?? 0,
            protein: (ratioObj?["protein"] as? NSNumber)?.doubleValue ?? 0
        )

        let hasScore = p211?["score"] != nil && !(p211?["score"] is NSNull)
        let foodCoverage = (p211?["food_coverage"] as? NSNumber)?.doubleValue
            ?? (plateObj?["food_coverage"] as? NSNumber)?.doubleValue
            ?? 0
        let liquidCoverage = (p211?["liquid_coverage"] as? NSNumber)?.doubleValue
            ?? (plateObj?["liquid_coverage"] as? NSNumber)?.doubleValue
            ?? 0
        let fruitPct = (p211?["fruit_pct"] as? NSNumber)?.doubleValue ?? 0

        let prof = NutritionEngine.getProfile(profileId)
        let plate = PlateReading(
            foodCoverage: foodCoverage,
            liquidCoverage: liquidCoverage,
            fruitPct: fruitPct,
            ratio: ratio,
            score: hasScore ? NutritionEngine.scoreRatio(ratio, profile: profileId) : nil,
            profile: profileId,
            target: prof.target
        )

        var classAreas: [String: Double] = [:]
        if let rawAreas = json["class_areas"] as? [String: Any] {
            for (k, v) in rawAreas {
                if let num = v as? NSNumber {
                    classAreas[k] = num.doubleValue
                }
            }
        }
        if classAreas.isEmpty, let detectedList = json["detected_classes"] as? [[String: Any]] {
            for entry in detectedList {
                if let cls = entry["class"] as? String,
                   let pct = entry["pct_of_image"] as? NSNumber {
                    classAreas[cls] = pct.doubleValue / 100.0
                }
            }
        }

        let detected = NutritionEngine.detectedItems(from: classAreas)
        let advice = isFood ? NutritionEngine.advice(for: plate, profile: profileId) : []

        var overlayData: Data? = nil
        if let b64 = json["overlay_png_b64"] as? String, !b64.isEmpty {
            overlayData = Data(base64Encoded: b64)
        }

        let segObj = json["seg"] as? [String: Any]
        let modelVersion = (json["model_version"] as? String)
            ?? (segObj?["model"] as? String)
            ?? "cloud-fp32"
        let ms = (json["ms"] as? NSNumber)?.intValue ?? 0

        let mtRaw = (json["meal_type"] as? String) ?? "main_meal"
        let mealType = MealType(rawValue: mtRaw) ?? .main_meal
        let mealWeight = (json["meal_weight"] as? NSNumber)?.doubleValue
            ?? NutritionEngine.mealWeight(for: mealType)

        return AnalyzeResult(
            isFood: isFood,
            plate: plate,
            advice: advice,
            classAreas: classAreas,
            detected: detected,
            overlayData: overlayData,
            modelVersion: modelVersion,
            ms: ms,
            mealType: mealType,
            mealWeight: mealWeight
        )
    }
}
