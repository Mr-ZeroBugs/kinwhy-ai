import Combine
import Foundation
import Network
import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    @Published var meals: [StoredMeal] = []
    @Published var profileId: ProfileId = NutritionEngine.defaultProfile
    @Published var cloudURL: String
    @Published var cloudAccessCode: String
    @Published var supabaseURL: String
    @Published var supabaseAnonKey: String

    @Published var toastMessage: String?
    @Published var selectedMealForDetail: StoredMeal?

    @Published var caregiverLinks: [CaregiverLink] = []
    @Published var patientMeals: [StoredMeal] = []

    let ble = BLECameraManager()
    let supabase = SupabaseService()
    private let localStore = LocalMealStore()
    private var cancellables = Set<AnyCancellable>()
    private var toastTask: Task<Void, Never>?

    // In-memory mirror of the on-disk meal index (avoids re-reading JSON on every update)
    private var localMeals: [StoredMeal] = []
    private let persistQueue = DispatchQueue(label: "ai.kinwhy.persist", qos: .utility)
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "ai.kinwhy.netmon", qos: .utility)
    private var isOnline = true
    private var isSyncingQueue = false
    private let imageCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 60
        return c
    }()

    private enum PrefKeys {
        static let profileId = "kinwhy.profileId"
        static let cloudURL = "kinwhy.cloudURL"
        static let cloudAccessCode = "kinwhy.cloudAccessCode"
        static let supabaseURL = "kinwhy.supabaseURL"
        static let supabaseAnonKey = "kinwhy.supabaseAnonKey"
    }

    private static func bundleConfig(_ key: String) -> String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }

    init() {
        let ud = UserDefaults.standard
        profileId = ProfileId(rawValue: ud.string(forKey: PrefKeys.profileId) ?? "") ?? .standard
        cloudURL = Self.bundleConfig("KINWHY_CLOUD_API_URL")
            ?? ud.string(forKey: PrefKeys.cloudURL)
            ?? "https://kinwhy-api.up.railway.app"
        cloudAccessCode = Self.bundleConfig("KINWHY_CLOUD_ACCESS_CODE")
            ?? ud.string(forKey: PrefKeys.cloudAccessCode)
            ?? ""
        supabaseURL = Self.bundleConfig("KINWHY_SUPABASE_URL")
            ?? ud.string(forKey: PrefKeys.supabaseURL)
            ?? ""
        supabaseAnonKey = Self.bundleConfig("KINWHY_SUPABASE_ANON_KEY")
            ?? ud.string(forKey: PrefKeys.supabaseAnonKey)
            ?? ""

        let loaded = localStore.loadMeals()
        localMeals = loaded
        meals = loaded

        // BLE publishes on every packet; throttle so SwiftUI doesn't re-render hundreds of times per photo.
        ble.objectWillChange
            .throttle(for: .milliseconds(120), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        supabase.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        ble.onPhotoReceived = { [weak self] jpegData in
            guard let self else { return }
            Task { @MainActor in
                await self.capturePhoto(data: jpegData, source: .wearable)
            }
        }

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasOffline = !self.isOnline
                self.isOnline = online
                if online && (wasOffline || self.localMeals.contains { $0.needsCloudSync == true }) {
                    await self.syncPendingOfflineMeals()
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)

        Task {
            await refreshMeals()
            await refreshCaregiverLinks()
        }
    }

    func notify(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.2))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    func setProfile(_ next: ProfileId) {
        profileId = next
        UserDefaults.standard.set(next.rawValue, forKey: PrefKeys.profileId)
        notify("เปลี่ยนโปรไฟล์เป็น \(NutritionEngine.getProfile(next).code)")
    }

    func saveCloudSettings(url: String, accessCode: String) {
        cloudURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        cloudAccessCode = accessCode.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(cloudURL, forKey: PrefKeys.cloudURL)
        UserDefaults.standard.set(cloudAccessCode, forKey: PrefKeys.cloudAccessCode)
        notify("บันทึก Cloud API แล้ว")
    }

    func saveSupabaseSettings(url: String, anonKey: String) {
        let cleanKey = anonKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanKey.hasPrefix("sb_secret_") {
            notify("ห้ามใช้ secret key (sb_secret_...) ในแอป")
            return
        }
        supabaseURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        supabaseAnonKey = cleanKey
        UserDefaults.standard.set(supabaseURL, forKey: PrefKeys.supabaseURL)
        UserDefaults.standard.set(supabaseAnonKey, forKey: PrefKeys.supabaseAnonKey)
        notify("บันทึกการตั้งค่า Supabase แล้ว")
    }

    // MARK: - Capture & Analysis

    func capturePhoto(data: Data, source: MealSource) async {
        // Resize/encode off the main thread so the UI never stalls right after a capture.
        let resizedOpt = await Task.detached(priority: .userInitiated) {
            CloudAnalyzerService.resizeJPEG(data: data)
        }.value
        guard let resized = resizedOpt else {
            notify("เปิดรูปนี้ไม่ได้ ลองเลือกรูปอื่นครับ")
            return
        }

        let mealId = UUID().uuidString.lowercased()
        let photoFile = "\(mealId).jpg"
        localStore.saveMediaData(resized.data, fileName: photoFile)

        let meal = StoredMeal(
            id: mealId,
            createdAt: Date(),
            name: nil,
            photoFileName: photoFile,
            overlayFileName: nil,
            photoPath: nil,
            overlayPath: nil,
            width: resized.width,
            height: resized.height,
            status: .analyzing,
            error: nil,
            isFood: false,
            mealType: .main_meal,
            mealWeight: 1.0,
            ratio: PlateRatio(veg: 0, carb: 0, protein: 0),
            classAreas: nil,
            detected: nil,
            advice: nil,
            source: source,
            modelVersion: nil,
            ms: nil,
            via: .cloud
        )

        upsertLocalMeal(meal)
        selectedMealForDetail = meal
        if source == .wearable {
            notify("รับภาพจากกล้องห้อยคอแล้ว กำลังวิเคราะห์...")
        }

        await runAnalysis(for: meal, jpegData: resized.data)
    }

    func reanalyzeMeal(_ meal: StoredMeal) async {
        guard let photoData = localStore.loadMediaData(fileName: meal.photoFileName) else {
            notify("ไม่พบไฟล์ภาพในเครื่องสำหรับวิเคราะห์ใหม่")
            return
        }
        var pending = meal
        pending.status = .analyzing
        pending.error = nil
        upsertLocalMeal(pending)
        await runAnalysis(for: pending, jpegData: photoData)
    }

    private func runAnalysis(for meal: StoredMeal, jpegData: Data) async {
        do {
            let result: AnalyzeResult
            let usedLocal: Bool
            if isOnline && !cloudURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do {
                    result = try await CloudAnalyzerService.analyze(
                        jpegData: jpegData,
                        cloudURL: cloudURL,
                        accessCode: cloudAccessCode,
                        profileId: profileId
                    )
                    usedLocal = false
                } catch {
                    result = try await LocalONNXAnalyzer.shared.analyze(jpegData: jpegData, profileId: profileId)
                    usedLocal = true
                }
            } else {
                result = try await LocalONNXAnalyzer.shared.analyze(jpegData: jpegData, profileId: profileId)
                usedLocal = true
            }

            var overlayFile = meal.overlayFileName
            if let overlayData = result.overlayData {
                let fname = "\(meal.id)-mask.png"
                localStore.saveMediaData(overlayData, fileName: fname)
                imageCache.removeObject(forKey: fname as NSString)
                overlayFile = fname
            }

            var completed = meal
            completed.status = .done
            completed.error = nil
            completed.isFood = result.isFood
            completed.mealType = result.mealType
            completed.mealWeight = result.mealWeight
            completed.ratio = result.plate.ratio
            completed.classAreas = result.classAreas
            completed.detected = result.detected
            completed.advice = result.advice
            completed.overlayFileName = overlayFile
            completed.modelVersion = result.modelVersion
            completed.ms = result.ms
            completed.via = usedLocal ? .local : .cloud
            completed.needsCloudSync = usedLocal && result.isFood

            upsertLocalMeal(completed)
            if selectedMealForDetail?.id == completed.id {
                selectedMealForDetail = completed
            }
            if usedLocal {
                notify("โหมดออฟไลน์ · วิเคราะห์ในเครื่อง (0 บาท)")
            }

            if supabase.session != nil && completed.isFood && isOnline {
                if var synced = await supabase.syncMealToCloud(
                    meal: completed,
                    score: result.plate.score,
                    photoData: jpegData,
                    overlayData: result.overlayData,
                    url: supabaseURL,
                    anonKey: supabaseAnonKey
                ) {
                    synced.needsCloudSync = false
                    upsertLocalMeal(synced)
                    if selectedMealForDetail?.id == synced.id {
                        selectedMealForDetail = synced
                    }
                } else {
                    completed.needsCloudSync = true
                    upsertLocalMeal(completed)
                }
            }
        } catch {
            var failed = meal
            failed.status = .error
            failed.error = "วิเคราะห์ไม่สำเร็จ (\(error.localizedDescription))"
            upsertLocalMeal(failed)
            if selectedMealForDetail?.id == failed.id {
                selectedMealForDetail = failed
            }
        }
    }

    func syncPendingOfflineMeals() async {
        guard isOnline, !isSyncingQueue, supabase.session != nil else { return }
        let pending = localMeals.filter { $0.needsCloudSync == true && $0.status == .done && $0.isFood }
        guard !pending.isEmpty else { return }

        isSyncingQueue = true
        defer { isSyncingQueue = false }

        var syncedCount = 0
        for item in pending {
            let photoData = localStore.loadMediaData(fileName: item.photoFileName)
            let overlayData = localStore.loadMediaData(fileName: item.overlayFileName)
            let score = item.hasRatio ? NutritionEngine.scoreRatio(item.ratio, profile: profileId) : nil
            if var synced = await supabase.syncMealToCloud(
                meal: item,
                score: score,
                photoData: photoData,
                overlayData: overlayData,
                url: supabaseURL,
                anonKey: supabaseAnonKey
            ) {
                synced.needsCloudSync = false
                upsertLocalMeal(synced)
                if selectedMealForDetail?.id == synced.id {
                    selectedMealForDetail = synced
                }
                syncedCount += 1
            }
        }
        if syncedCount > 0 {
            notify("ซิงก์มื้อออฟไลน์ \(syncedCount) มื้อขึ้นคลาวด์แล้ว")
        }
    }

    // MARK: - Meals CRUD & Sync

    func refreshMeals() async {
        await syncPendingOfflineMeals()
        let local = localMeals
        if supabase.session != nil {
            let cloud = await supabase.listCloudMeals(url: supabaseURL, anonKey: supabaseAnonKey)
            let localById = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
            let cloudIds = Set(cloud.map(\.id))

            var merged: [StoredMeal] = cloud.map { cm in
                if let hit = localById[cm.id] {
                    var copy = cm
                    copy.photoFileName = hit.photoFileName
                    copy.overlayFileName = hit.overlayFileName
                    copy.name = hit.name
                    return copy
                }
                return cm
            }
            merged.append(contentsOf: local.filter { !cloudIds.contains($0.id) })
            merged.sort { $0.createdAt > $1.createdAt }
            meals = merged
        } else {
            meals = local
        }
    }

    func toggleMealType(_ meal: StoredMeal, nextType: MealType) async {
        var updated = meal
        updated.mealType = nextType
        updated.mealWeight = NutritionEngine.mealWeight(for: nextType)
        upsertLocalMeal(updated)
        if selectedMealForDetail?.id == updated.id {
            selectedMealForDetail = updated
        }
        if supabase.session != nil {
            await supabase.updateCloudMealType(
                mealId: meal.id,
                mealType: nextType,
                url: supabaseURL,
                anonKey: supabaseAnonKey
            )
        }
        notify(nextType == .snack ? "ตั้งเป็นของว่าง (0.35×)" : "ตั้งเป็นมื้อหลัก (1.0×)")
    }

    func deleteMeal(_ meal: StoredMeal) async {
        meals.removeAll { $0.id == meal.id }
        localMeals.removeAll { $0.id == meal.id }
        persistLocal()
        if let f = meal.photoFileName { imageCache.removeObject(forKey: f as NSString) }
        if let f = meal.overlayFileName { imageCache.removeObject(forKey: f as NSString) }
        localStore.deleteMedia(fileName: meal.photoFileName)
        localStore.deleteMedia(fileName: meal.overlayFileName)

        if selectedMealForDetail?.id == meal.id {
            selectedMealForDetail = nil
        }
        if supabase.session != nil {
            await supabase.deleteCloudMeal(
                mealId: meal.id,
                paths: [meal.photoPath, meal.overlayPath],
                url: supabaseURL,
                anonKey: supabaseAnonKey
            )
        }
        notify("ลบมื้ออาหารแล้ว")
    }

    func clearLocalMeals() {
        localStore.clearAll()
        localMeals = []
        imageCache.removeAllObjects()
        meals = []
        selectedMealForDetail = nil
        notify("ลบข้อมูลในเครื่องทั้งหมดแล้ว")
    }

    func cachedImage(fileName: String?) -> UIImage? {
        guard let fileName, !fileName.isEmpty else { return nil }
        return imageCache.object(forKey: fileName as NSString)
    }

    /// Loads and pre-decodes a local image off the main thread, with an in-memory cache.
    func loadImage(fileName: String?) async -> UIImage? {
        guard let fileName, !fileName.isEmpty else { return nil }
        if let hit = imageCache.object(forKey: fileName as NSString) { return hit }
        guard let url = localStore.mediaURL(fileName: fileName) else { return nil }
        let img = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url), let ui = UIImage(data: data) else { return nil }
            return ui.preparingForDisplay() ?? ui
        }.value
        if let img { imageCache.setObject(img, forKey: fileName as NSString) }
        return img
    }

    private func persistLocal() {
        let snapshot = localMeals
        let store = localStore
        persistQueue.async {
            store.saveMeals(snapshot)
        }
    }

    func signedURL(for path: String?) async -> URL? {
        guard let path, !path.isEmpty else { return nil }
        return await supabase.getSignedMediaURL(path: path, url: supabaseURL, anonKey: supabaseAnonKey)
    }

    private func upsertLocalMeal(_ meal: StoredMeal) {
        if let idx = meals.firstIndex(where: { $0.id == meal.id }) {
            meals[idx] = meal
        } else {
            meals.insert(meal, at: 0)
        }
        meals.sort { $0.createdAt > $1.createdAt }

        if let lidx = localMeals.firstIndex(where: { $0.id == meal.id }) {
            localMeals[lidx] = meal
        } else {
            localMeals.insert(meal, at: 0)
        }
        persistLocal()
    }

    // MARK: - Caregiver

    func refreshCaregiverLinks() async {
        guard let session = supabase.session else {
            caregiverLinks = []
            patientMeals = []
            return
        }
        let links = await supabase.listCaregiverLinks(url: supabaseURL, anonKey: supabaseAnonKey)
        caregiverLinks = links
        let activeAsCaregiver = links.filter { $0.caregiverId == session.userId && $0.status == "active" }
        guard !activeAsCaregiver.isEmpty else {
            patientMeals = []
            return
        }
        var collected: [StoredMeal] = []
        for link in activeAsCaregiver {
            let list = await supabase.listCloudMeals(
                forUserId: link.patientId,
                url: supabaseURL,
                anonKey: supabaseAnonKey
            )
            collected.append(contentsOf: list)
        }
        patientMeals = Array(collected.sorted { $0.createdAt > $1.createdAt }.prefix(10))
    }

    func createInviteCode() async {
        if let created = await supabase.createCaregiverInvite(url: supabaseURL, anonKey: supabaseAnonKey) {
            caregiverLinks.insert(created, at: 0)
            notify("สร้างรหัส \(created.inviteCode) แล้ว")
        } else {
            notify("สร้างรหัสเชิญไม่สำเร็จ")
        }
    }

    func acceptInviteCode(_ code: String) async -> Bool {
        let ok = await supabase.acceptCaregiverInvite(code: code, url: supabaseURL, anonKey: supabaseAnonKey)
        if ok {
            await refreshCaregiverLinks()
            notify("เชื่อมต่อผู้ดูแลสำเร็จ")
        } else {
            notify("รหัสเชิญไม่ถูกต้องหรือถูกใช้แล้ว")
        }
        return ok
    }

    func revokeInviteLink(_ linkId: String) async {
        await supabase.revokeCaregiverLink(linkId: linkId, url: supabaseURL, anonKey: supabaseAnonKey)
        caregiverLinks.removeAll { $0.id == linkId }
        notify("ยกเลิกการเชื่อมต่อแล้ว")
    }
}
