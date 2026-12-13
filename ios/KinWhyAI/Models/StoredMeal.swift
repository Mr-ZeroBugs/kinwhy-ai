import Foundation

enum MealStatus: String, Codable {
    case analyzing
    case done
    case error
}

enum MealSource: String, Codable {
    case web
    case wearable
    case ios
}

enum AnalysisVia: String, Codable {
    case cloud
    case local
}

struct CaptureWindow: Codable, Hashable {
    let from: Date
    let to: Date
}

struct DetectedItem: Codable, Hashable, Identifiable {
    var id: String { name }
    let name: String
    let pct: Double
}

struct StoredMeal: Codable, Identifiable, Hashable {
    var id: String
    var createdAt: Date
    var name: String?
    var photoFileName: String?
    var overlayFileName: String?
    var photoPath: String?
    var overlayPath: String?
    var width: Int?
    var height: Int?
    var status: MealStatus
    var error: String?
    var isFood: Bool
    var mealType: MealType
    var mealWeight: Double
    var ratio: PlateRatio
    var classAreas: [String: Double]?
    var detected: [DetectedItem]?
    var advice: [String]?
    var source: MealSource
    var modelVersion: String?
    var ms: Int?
    var via: AnalysisVia?
    var needsCloudSync: Bool?
    var ownerUserId: String? = nil
    var capturedRange: CaptureWindow? = nil
    var needsDateConfirm: Bool? = nil
    var blePhotoId: UInt32? = nil
    var bleCrc32: String? = nil

    var hasRatio: Bool {
        ratio.veg + ratio.carb + ratio.protein > 0
    }
}

struct CaregiverLink: Codable, Identifiable, Hashable {
    let id: String
    let patientId: String
    let caregiverId: String?
    let inviteCode: String
    let status: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case patientId = "patient_id"
        case caregiverId = "caregiver_id"
        case inviteCode = "invite_code"
        case status
        case createdAt = "created_at"
    }
}
