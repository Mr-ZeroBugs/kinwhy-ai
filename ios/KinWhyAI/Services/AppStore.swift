import Combine
import Foundation
import ImageIO
import Network
import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    @Published var meals: [StoredMeal] = []
    @Published var profileId: ProfileId = NutritionEngine.defaultProfile
    @Published var themeMode: AppThemeMode = .system
    @Published var language: AppLanguage = .th
    @Published var preferOnDeviceOnly: Bool = false
    @Published var cloudURL: String
    @Published var cloudAccessCode: String
    @Published var supabaseURL: String
    @Published var supabaseAnonKey: String

    @Published var toastMessage: String?
    @Published var selectedMealForDetail: StoredMeal?

    @Published var caregiverLinks: [CaregiverLink] = []
    @Published var patientMealsById: [String: [StoredMeal]] = [:]
    @Published var patientLabels: [String: String] = [:]
    @Published var myDisplayName: String = ""
    @Published var myUsername: String = ""
    @Published var patientProfileNames: [String: String] = [:]
    @Published var patientPlateProfiles: [String: ProfileId] = [:]
    @Published var caregiverProfileNames: [String: String] = [:]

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
    private var inFlightBleAckKeys = Set<String>()
    private var activeSessionUserId: String?
    private var mealsLoadedForCurrentAccount = false
    private var lastMealsLoadFailed = false
    private var refreshMealsSeq = 0
    private var overviewSyncTask: Task<Void, Never>?
    private var overviewRetryTask: Task<Void, Never>?
    private var overviewDayTimerTask: Task<Void, Never>?
    private var lastOverviewSentEpoch: Int = -1
    private var lastOverviewSentSnapshot: NutritionEngine.BLEOverviewSnapshot?
    private var lastOverviewSentDayYmd: UInt32 = 0
    private let imageCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 60
        c.totalCostLimit = 60 * 1024 * 1024
        return c
    }()

    private enum PrefKeys {
        static let profileIdPrefix = "kinwhy.profileId."
        static let themeMode = "kinwhy.themeMode"
        static let language = "kinwhy.language"
        static let preferOnDeviceOnly = "kinwhy.preferOnDeviceOnly"
        static let patientLabelsPrefix = "kinwhy.patientLabels."
        static let myDisplayNamePrefix = "kinwhy.myDisplayName."
        static let myUsernamePrefix = "kinwhy.myUsername."
        static let nameSetupDonePrefix = "kinwhy.nameSetupDone."
        static let bleAckedPhotos = "kinwhy.ble.ackedPhotos"
        static let cloudURL = "kinwhy.cloudURL"
        static let cloudAccessCode = "kinwhy.cloudAccessCode"
        static let supabaseURL = "kinwhy.supabaseURL"
        static let supabaseAnonKey = "kinwhy.supabaseAnonKey"
    }

    private static func profileIdKey(for userId: String?) -> String {
        "\(PrefKeys.profileIdPrefix)\(userId ?? "guest")"
    }

    private static func myDisplayNameKey(for userId: String?) -> String {
        "\(PrefKeys.myDisplayNamePrefix)\(userId ?? "guest")"
    }

    private static func myUsernameKey(for userId: String?) -> String {
        "\(PrefKeys.myUsernamePrefix)\(userId ?? "guest")"
    }

    private static func nameSetupDoneKey(for userId: String?) -> String {
        "\(PrefKeys.nameSetupDonePrefix)\(userId ?? "guest")"
    }

    private static func patientLabelsKey(for userId: String?) -> String {
        "\(PrefKeys.patientLabelsPrefix)\(userId ?? "guest")"
    }

    private static func bundleConfig(_ key: String) -> String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }

    init() {
        let ud = UserDefaults.standard
        let initialUid = supabase.session?.userId
        profileId = ProfileId(rawValue: ud.string(forKey: Self.profileIdKey(for: initialUid)) ?? "")
            ?? NutritionEngine.defaultProfile
        themeMode = AppThemeMode(rawValue: ud.string(forKey: PrefKeys.themeMode) ?? "") ?? .system
        let savedLang = AppLanguage(rawValue: ud.string(forKey: PrefKeys.language) ?? "") ?? .th
        language = savedLang
        L10n.current = savedLang
        preferOnDeviceOnly = ud.bool(forKey: PrefKeys.preferOnDeviceOnly)
        myDisplayName = ud.string(forKey: Self.myDisplayNameKey(for: initialUid)) ?? ""
        myUsername = ud.string(forKey: Self.myUsernameKey(for: initialUid)) ?? ""
        patientLabels = (ud.dictionary(forKey: Self.patientLabelsKey(for: initialUid)) as? [String: String]) ?? [:]
        cloudURL = Self.bundleConfig("KINWHY_CLOUD_API_URL")
            ?? ud.string(forKey: PrefKeys.cloudURL)
            ?? "https://kinwhy-ai-production.up.railway.app"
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
        activeSessionUserId = initialUid
        meals = loaded.filter { initialUid == nil ? $0.ownerUserId == nil : $0.ownerUserId == initialUid }
        mealsLoadedForCurrentAccount = (initialUid == nil)

        // BLE publishes on every packet; throttle so SwiftUI doesn't re-render hundreds of times per photo.
        ble.objectWillChange
            .throttle(for: .milliseconds(120), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        var previousBleState: BLEConnectionState = ble.state
        ble.$state
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] nextState in
                guard let self else { return }
                let wasLive = previousBleState.isLive
                previousBleState = nextState
                if !wasLive && nextState == .connected {
                    KinWhyHaptics.success()
                    let fallbackName = self.t("กล้องห้อยคอ", "wearable camera")
                    self.notify(self.t("เชื่อมต่อ \(self.ble.connectedDeviceName ?? fallbackName) แล้ว", "Connected to \(self.ble.connectedDeviceName ?? fallbackName)"))
                    self.scheduleBLEOverviewSync(force: true)
                    self.startOverviewDayRolloverMonitor()
                } else if wasLive && nextState == .disconnected {
                    self.stopOverviewSyncJobs()
                    self.notify(self.t("ตัดการเชื่อมต่อกล้องห้อยคอแล้ว", "Wearable camera disconnected"))
                }
            }
            .store(in: &cancellables)

        supabase.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        supabase.$session
            .map(\.?.userId)
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] nextUid in
                self?.handleAccountTransition(to: nextUid)
            }
            .store(in: &cancellables)

        ble.onPhotoReceived = { [weak self] jpegData, capturedAt, capturedRange, needsDateConfirm, meta in
            guard let self else { return }
            Task { @MainActor in
                var inflightKey: String? = nil
                if let meta, meta.photoId > 0 {
                    let ackKey = "\(meta.photoId):\(meta.crc32Hex)"
                    if self.inFlightBleAckKeys.contains(ackKey) {
                        return
                    }
                    let existing = UserDefaults.standard.stringArray(forKey: PrefKeys.bleAckedPhotos) ?? []
                    let savedInMeals = self.localMeals.contains {
                        $0.blePhotoId == meta.photoId && $0.bleCrc32 == meta.crc32Hex
                    }
                    if existing.contains(ackKey) || savedInMeals {
                        self.ble.sendAck(photoId: meta.photoId, crc32Hex: meta.crc32Hex)
                        return
                    }
                    self.inFlightBleAckKeys.insert(ackKey)
                    inflightKey = ackKey
                }
                defer {
                    if let inflightKey {
                        self.inFlightBleAckKeys.remove(inflightKey)
                    }
                }
                await self.capturePhoto(
                    data: jpegData,
                    source: .wearable,
                    createdAt: capturedAt,
                    capturedRange: capturedRange,
                    needsDateConfirm: needsDateConfirm,
                    meta: meta
                )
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
            await refreshMyProfile()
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

    var currentUserDisplayName: String {
        let trimmed = myDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if !myUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return myUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let email = supabase.session?.email {
            let prefix = String(email.split(separator: "@").first ?? "")
            if !prefix.isEmpty { return prefix }
        }
        return t("โหมดผู้มาเยือน", "Guest mode")
    }

    var currentUserHandle: String {
        let uname = myUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        if !uname.isEmpty { return uname }
        if let email = supabase.session?.email {
            let prefix = String(email.split(separator: "@").first ?? "")
            if !prefix.isEmpty { return prefix }
        }
        return "kinwhy_member"
    }

    var needsInitialNameSetup: Bool {
        guard let uid = supabase.session?.userId else { return false }
        let done = UserDefaults.standard.bool(forKey: Self.nameSetupDoneKey(for: uid))
        let hasUsername = !myUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return !done && !hasUsername
    }

    func completeInitialNameSetup(_ rawName: String) async {
        guard let uid = supabase.session?.userId else { return }
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(true, forKey: Self.nameSetupDoneKey(for: uid))
        if !trimmed.isEmpty {
            myUsername = trimmed
            UserDefaults.standard.set(trimmed, forKey: Self.myUsernameKey(for: uid))
            await updateMyDisplayName(trimmed)
        }
    }

    var currentUserAvatarInitial: String {
        let name = currentUserDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = name.first else { return "K" }
        return String(first).uppercased()
    }

    func savedAccountDisplayName(for saved: SupabaseSession) -> String {
        if let stored = UserDefaults.standard.string(forKey: Self.myDisplayNameKey(for: saved.userId))?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty {
            return stored
        }
        let prefix = String(saved.email.split(separator: "@").first ?? "")
        return prefix.isEmpty ? t("สมาชิก KinWhy", "KinWhy Member") : prefix
    }

    func refreshMyProfile() async {
        let ud = UserDefaults.standard
        let uid = supabase.session?.userId
        profileId = ProfileId(rawValue: ud.string(forKey: Self.profileIdKey(for: uid)) ?? "")
            ?? NutritionEngine.defaultProfile
        myDisplayName = ud.string(forKey: Self.myDisplayNameKey(for: uid)) ?? ""
        myUsername = ud.string(forKey: Self.myUsernameKey(for: uid)) ?? ""
        patientLabels = (ud.dictionary(forKey: Self.patientLabelsKey(for: uid)) as? [String: String]) ?? [:]
        if let uid {
            let map = await supabase.fetchProfiles(userIds: [uid], url: supabaseURL, anonKey: supabaseAnonKey)
            if let cloudProfile = map[uid] {
                if let cloudName = cloudProfile.displayName {
                    myDisplayName = cloudName
                    ud.set(cloudName, forKey: Self.myDisplayNameKey(for: uid))
                    if myUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        myUsername = cloudName
                        ud.set(cloudName, forKey: Self.myUsernameKey(for: uid))
                    }
                    ud.set(true, forKey: Self.nameSetupDoneKey(for: uid))
                }
                if let cloudPlate = cloudProfile.plateProfile {
                    profileId = cloudPlate
                    ud.set(cloudPlate.rawValue, forKey: Self.profileIdKey(for: uid))
                }
            }
        }
    }

    func updateMyDisplayName(_ rawName: String) async {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let uid = supabase.session?.userId
        myDisplayName = trimmed
        UserDefaults.standard.set(trimmed, forKey: Self.myDisplayNameKey(for: uid))
        if uid != nil {
            let ok = await supabase.upsertMyDisplayName(trimmed, url: supabaseURL, anonKey: supabaseAnonKey)
            notify(ok ? t("บันทึกชื่อแล้ว", "Name saved") : t("บันทึกชื่อในเครื่องแล้ว (ซิงก์ไม่สำเร็จ)", "Saved locally (sync failed)"))
        } else {
            notify(t("บันทึกชื่อแล้ว", "Name saved"))
        }
    }

    func setProfile(_ next: ProfileId) {
        let uid = supabase.session?.userId
        profileId = next
        UserDefaults.standard.set(next.rawValue, forKey: Self.profileIdKey(for: uid))
        notify(t("เปลี่ยนโปรไฟล์เป็น \(NutritionEngine.getProfile(next).code)", "Plate target set to \(NutritionEngine.getProfile(next).code)"))
        scheduleBLEOverviewSync()
        if uid != nil {
            Task {
                _ = await supabase.upsertMyPlateProfile(next, url: supabaseURL, anonKey: supabaseAnonKey)
            }
        }
    }

    func setLanguage(_ next: AppLanguage) {
        language = next
        L10n.current = next
        UserDefaults.standard.set(next.rawValue, forKey: PrefKeys.language)
    }

    func t(_ th: String, _ en: String) -> String {
        language == .en ? en : th
    }

    func setThemeMode(_ next: AppThemeMode) {
        themeMode = next
        UserDefaults.standard.set(next.rawValue, forKey: PrefKeys.themeMode)
        applyThemeToWindows()
    }

    func setPreferOnDeviceOnly(_ enabled: Bool) {
        preferOnDeviceOnly = enabled
        UserDefaults.standard.set(enabled, forKey: PrefKeys.preferOnDeviceOnly)
        notify(enabled ? t("เปิดโหมดวิเคราะห์ในเครื่อง 100% แล้ว", "Switched to on-device AI only") : t("เปิดใช้ Cloud AI เมื่อออนไลน์แล้ว", "Enabled Cloud AI when online"))
    }

    func applyThemeToWindows() {
        let style: UIUserInterfaceStyle
        switch themeMode {
        case .dark: style = .dark
        case .light: style = .light
        case .system: style = .unspecified
        }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }

    func saveCloudSettings(url: String, accessCode: String) {
        cloudURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        cloudAccessCode = accessCode.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(cloudURL, forKey: PrefKeys.cloudURL)
        UserDefaults.standard.set(cloudAccessCode, forKey: PrefKeys.cloudAccessCode)
        notify(t("บันทึก Cloud API แล้ว", "Cloud API saved"))
    }

    func saveSupabaseSettings(url: String, anonKey: String) {
        let cleanKey = anonKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanKey.hasPrefix("sb_secret_") {
            notify(t("ห้ามใช้ secret key (sb_secret_...) ในแอป", "Never embed a secret key (sb_secret_...) in the app"))
            return
        }
        supabaseURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        supabaseAnonKey = cleanKey
        UserDefaults.standard.set(supabaseURL, forKey: PrefKeys.supabaseURL)
        UserDefaults.standard.set(supabaseAnonKey, forKey: PrefKeys.supabaseAnonKey)
        notify(t("บันทึกการตั้งค่า Supabase แล้ว", "Supabase settings saved"))
    }

    // MARK: - Capture & Analysis

    func capturePhoto(
        data: Data,
        source: MealSource,
        createdAt: Date = Date(),
        capturedRange: CaptureWindow? = nil,
        needsDateConfirm: Bool = false,
        meta: BLEPhotoMeta? = nil
    ) async {
        // Resize/encode off the main thread so the UI never stalls right after a capture.
        let resizedOpt = await Task.detached(priority: .userInitiated) {
            CloudAnalyzerService.resizeJPEG(data: data)
        }.value
        guard let resized = resizedOpt else {
            notify(t("เปิดรูปนี้ไม่ได้ ลองเลือกรูปอื่นครับ", "Could not open this photo. Please choose another."))
            return
        }

        let mealId = UUID().uuidString.lowercased()
        let photoFile = "\(mealId).jpg"
        localStore.saveMediaData(resized.data, fileName: photoFile)

        let meal = StoredMeal(
            id: mealId,
            createdAt: createdAt,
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
            via: .cloud,
            ownerUserId: supabase.session?.userId,
            capturedRange: capturedRange,
            needsDateConfirm: needsDateConfirm ? true : nil,
            blePhotoId: meta?.photoId,
            bleCrc32: meta?.crc32Hex
        )

        upsertLocalMeal(meal)
        if let meta, meta.photoId > 0 {
            let ackKey = "\(meta.photoId):\(meta.crc32Hex)"
            var acked = UserDefaults.standard.stringArray(forKey: PrefKeys.bleAckedPhotos) ?? []
            if !acked.contains(ackKey) {
                acked.append(ackKey)
                if acked.count > 500 {
                    acked = Array(acked.suffix(500))
                }
                UserDefaults.standard.set(acked, forKey: PrefKeys.bleAckedPhotos)
            }
            ble.sendAck(photoId: meta.photoId, crc32Hex: meta.crc32Hex)
        }
        selectedMealForDetail = meal
        if source == .wearable {
            notify(
                needsDateConfirm
                    ? t("รับภาพซิงก์แล้ว (รอช่วยยืนยันวันในหน้าประวัติ)", "Synced photo received (confirm date in History)")
                    : t("รับภาพจากกล้องห้อยคอแล้ว กำลังวิเคราะห์...", "Photo received — analyzing...")
            )
        }

        await runAnalysis(for: meal, jpegData: resized.data)
    }

    func confirmMealDate(mealId: String, date: Date) {
        guard var target = localMeals.first(where: { $0.id == mealId }) else { return }
        var bkkCal = Calendar(identifier: .gregorian)
        bkkCal.timeZone = TimeZone(identifier: "Asia/Bangkok") ?? TimeZone(secondsFromGMT: 7 * 3600)!
        let dayComps = bkkCal.dateComponents([.year, .month, .day], from: date)
        let timeComps = bkkCal.dateComponents([.hour, .minute, .second], from: target.createdAt)
        var merged = DateComponents()
        merged.year = dayComps.year
        merged.month = dayComps.month
        merged.day = dayComps.day
        merged.hour = timeComps.hour ?? 12
        merged.minute = timeComps.minute ?? 0
        merged.second = timeComps.second ?? 0
        if let updatedDate = bkkCal.date(from: merged) {
            target.createdAt = updatedDate
        }
        target.needsDateConfirm = false
        target.needsCloudSync = true
        upsertLocalMeal(target)
        scheduleBLEOverviewSync()
        notify(t("ยืนยันวันที่บันทึกอาหารแล้ว", "Meal date confirmed"))
        if isOnline && supabase.session != nil && target.isFood {
            Task { await syncPendingOfflineMeals() }
        }
    }

    func reanalyzeMeal(_ meal: StoredMeal) async {
        guard let photoData = localStore.loadMediaData(fileName: meal.photoFileName) else {
            notify(t("ไม่พบไฟล์ภาพในเครื่องสำหรับวิเคราะห์ใหม่", "Local photo missing for re-analysis"))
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
            let canUseCloud = supabase.session != nil
                && !preferOnDeviceOnly
                && isOnline
                && !cloudURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if canUseCloud {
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
            scheduleBLEOverviewSync()
            if usedLocal {
                let privacyMode = supabase.session == nil || preferOnDeviceOnly
                notify(privacyMode
                    ? t("วิเคราะห์ในเครื่อง 100% (รูปไม่ออกจากเครื่อง)", "Processed 100% on device")
                    : t("โหมดออฟไลน์ · วิเคราะห์ในเครื่อง (0 บาท)", "Offline · Analyzed on device"))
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
            failed.error = t("วิเคราะห์ไม่สำเร็จ (\(error.localizedDescription))", "Analysis failed (\(error.localizedDescription))")
            upsertLocalMeal(failed)
            if selectedMealForDetail?.id == failed.id {
                selectedMealForDetail = failed
            }
        }
    }

    func syncPendingOfflineMeals() async {
        guard isOnline, !isSyncingQueue, let uid = supabase.session?.userId else { return }
        let pending = localMeals.filter {
            $0.needsCloudSync == true && $0.status == .done && $0.isFood
                && $0.ownerUserId == uid
        }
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
            notify(t("ซิงก์มื้อออฟไลน์ \(syncedCount) มื้อขึ้นคลาวด์แล้ว", "Synced \(syncedCount) offline meal(s) to cloud"))
        }
    }

    // MARK: - Meals CRUD & Sync

    private func stopOverviewSyncJobs() {
        overviewSyncTask?.cancel()
        overviewSyncTask = nil
        overviewRetryTask?.cancel()
        overviewRetryTask = nil
        overviewDayTimerTask?.cancel()
        overviewDayTimerTask = nil
        lastOverviewSentEpoch = -1
        lastOverviewSentSnapshot = nil
        lastOverviewSentDayYmd = 0
    }

    private func startOverviewDayRolloverMonitor() {
        overviewDayTimerTask?.cancel()
        overviewDayTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self, self.ble.state.isLive else { break }
                let todayYmd = NutritionEngine.thaiDateYmd(Date())
                if self.lastOverviewSentDayYmd > 0 && todayYmd != self.lastOverviewSentDayYmd {
                    self.scheduleBLEOverviewSync(force: true)
                }
            }
        }
    }

    private func handleAccountTransition(to nextUid: String?) {
        guard nextUid != activeSessionUserId else { return }
        activeSessionUserId = nextUid
        mealsLoadedForCurrentAccount = (nextUid == nil)
        lastMealsLoadFailed = false
        refreshMealsSeq += 1
        meals = localMeals.filter { nextUid == nil ? $0.ownerUserId == nil : $0.ownerUserId == nextUid }
        stopOverviewSyncJobs()
        if ble.state.isLive || ble.state == .connecting {
            ble.disconnect()
            notify(t("เปลี่ยนบัญชีแล้ว ตัดการเชื่อมต่อกล้องชั่วคราว กรุณาเชื่อมใหม่", "Account switched — camera disconnected. Please reconnect."))
        }
    }

    func scheduleBLEOverviewSync(force: Bool = false) {
        guard ble.state.isLive else { return }

        let currentUid = supabase.session?.userId
        if lastMealsLoadFailed || (currentUid != nil && !mealsLoadedForCurrentAccount) {
            overviewRetryTask?.cancel()
            let epoch = ble.currentConnectionEpoch
            overviewRetryTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled,
                      let self,
                      self.ble.state.isLive,
                      self.ble.currentConnectionEpoch == epoch,
                      self.supabase.session?.userId == currentUid else {
                    return
                }
                await self.refreshMeals()
            }
            return
        }

        let snapshot = NutritionEngine.bleOverviewSnapshot(meals: meals, profile: profileId, now: Date())
        let epoch = ble.currentConnectionEpoch
        if !force && lastOverviewSentEpoch == epoch && lastOverviewSentSnapshot == snapshot {
            return
        }

        overviewSyncTask?.cancel()
        overviewSyncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await self.ble.sendOverview(snapshot)
            guard !Task.isCancelled,
                  ok,
                  self.ble.state.isLive,
                  self.ble.currentConnectionEpoch == epoch,
                  self.supabase.session?.userId == currentUid else {
                return
            }
            self.lastOverviewSentEpoch = epoch
            self.lastOverviewSentSnapshot = snapshot
            self.lastOverviewSentDayYmd = snapshot.endDate
        }
    }

    func refreshMeals() async {
        refreshMealsSeq += 1
        let seq = refreshMealsSeq
        await syncPendingOfflineMeals()
        guard seq == refreshMealsSeq else { return }

        if let uid = supabase.session?.userId {
            let ownedLocal = localMeals.filter { $0.ownerUserId == uid }
            let result = await supabase.listCloudMealsResult(url: supabaseURL, anonKey: supabaseAnonKey)
            guard seq == refreshMealsSeq, supabase.session?.userId == uid else { return }
            guard result.ok else {
                lastMealsLoadFailed = true
                scheduleBLEOverviewSync(force: false)
                return
            }
            let cloud = result.meals
            let localById = Dictionary(uniqueKeysWithValues: localMeals.map { ($0.id, $0) })
            let cloudIds = Set(cloud.map(\.id))

            var merged: [StoredMeal] = cloud.map { cm in
                if let hit = localById[cm.id] {
                    var copy = cm
                    copy.photoFileName = hit.photoFileName
                    copy.overlayFileName = hit.overlayFileName
                    copy.name = hit.name
                    copy.ownerUserId = uid
                    return copy
                }
                return cm
            }
            merged.append(contentsOf: ownedLocal.filter { !cloudIds.contains($0.id) })
            merged.sort { $0.createdAt > $1.createdAt }
            meals = merged
            lastMealsLoadFailed = false
            mealsLoadedForCurrentAccount = true
            scheduleBLEOverviewSync(force: false)
        } else {
            meals = localMeals.filter { $0.ownerUserId == nil }
            lastMealsLoadFailed = false
            mealsLoadedForCurrentAccount = true
            scheduleBLEOverviewSync(force: false)
        }
    }

    func switchToAccount(_ target: SupabaseSession) async -> Bool {
        if target.userId == supabase.session?.userId { return true }
        handleAccountTransition(to: target.userId)
        caregiverLinks = []
        patientMealsById = [:]
        patientProfileNames = [:]
        patientPlateProfiles = [:]
        caregiverProfileNames = [:]
        selectedMealForDetail = nil
        imageCache.removeAllObjects()

        let ok = await supabase.switchToSavedAccount(
            userId: target.userId,
            url: supabaseURL,
            anonKey: supabaseAnonKey
        )
        await refreshMyProfile()
        await refreshMeals()
        await refreshCaregiverLinks()
        if ok {
            notify(t("สลับเป็น \(currentUserDisplayName) แล้ว", "Switched to \(currentUserDisplayName)"))
        }
        return ok
    }

    /// Permanently deletes the active cloud account, then clears every trace of it on this device.
    /// Returns false (and keeps the session) if the server could not delete the account.
    func deleteMyAccount() async -> Bool {
        let deletedUserId = supabase.session?.userId
        guard await supabase.deleteMyAccount(url: supabaseURL, anonKey: supabaseAnonKey) else {
            notify(t("ลบบัญชีไม่สำเร็จ ลองใหม่อีกครั้ง", "Could not delete account. Please try again."))
            return false
        }
        await handleSignOut()
        if let deletedUserId {
            let ud = UserDefaults.standard
            ud.removeObject(forKey: Self.profileIdKey(for: deletedUserId))
            ud.removeObject(forKey: Self.myDisplayNameKey(for: deletedUserId))
            ud.removeObject(forKey: Self.myUsernameKey(for: deletedUserId))
            ud.removeObject(forKey: Self.patientLabelsKey(for: deletedUserId))
            for item in localMeals where item.ownerUserId == deletedUserId {
                localStore.deleteMedia(fileName: item.photoFileName)
                localStore.deleteMedia(fileName: item.overlayFileName)
            }
            localMeals.removeAll { $0.ownerUserId == deletedUserId }
            persistLocal()
            imageCache.removeAllObjects()
        }
        notify(t("ลบบัญชีและข้อมูลทั้งหมดแล้ว", "Account and all data deleted"))
        return true
    }

    func handleSignOut() async {
        handleAccountTransition(to: nil)
        await supabase.signOut(url: supabaseURL, anonKey: supabaseAnonKey)
        caregiverLinks = []
        patientMealsById = [:]
        patientProfileNames = [:]
        patientPlateProfiles = [:]
        caregiverProfileNames = [:]
        let ud = UserDefaults.standard
        profileId = ProfileId(rawValue: ud.string(forKey: Self.profileIdKey(for: nil)) ?? "")
            ?? NutritionEngine.defaultProfile
        myDisplayName = ud.string(forKey: Self.myDisplayNameKey(for: nil)) ?? ""
        myUsername = ud.string(forKey: Self.myUsernameKey(for: nil)) ?? ""
        patientLabels = (ud.dictionary(forKey: Self.patientLabelsKey(for: nil)) as? [String: String]) ?? [:]
        selectedMealForDetail = nil
        imageCache.removeAllObjects()
        await refreshMeals()
    }

    func toggleMealType(_ meal: StoredMeal, nextType: MealType) async {
        var updated = meal
        updated.mealType = nextType
        updated.mealWeight = NutritionEngine.mealWeight(for: nextType)
        upsertLocalMeal(updated)
        if selectedMealForDetail?.id == updated.id {
            selectedMealForDetail = updated
        }
        scheduleBLEOverviewSync()
        if supabase.session != nil {
            await supabase.updateCloudMealType(
                mealId: meal.id,
                mealType: nextType,
                url: supabaseURL,
                anonKey: supabaseAnonKey
            )
        }
        notify(nextType == .snack
            ? t("ตั้งเป็นของว่าง (0.35×)", "Set as Snack (0.35×)")
            : t("ตั้งเป็นมื้อหลัก (1.0×)", "Set as Main meal (1.0×)"))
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
        scheduleBLEOverviewSync()
        if supabase.session != nil {
            await supabase.deleteCloudMeal(
                mealId: meal.id,
                paths: [meal.photoPath, meal.overlayPath],
                url: supabaseURL,
                anonKey: supabaseAnonKey
            )
        }
        notify(t("ลบมื้ออาหารแล้ว", "Meal deleted"))
    }

    func clearLocalMeals() {
        let currentUid = supabase.session?.userId
        let toRemove = localMeals.filter { $0.ownerUserId == currentUid }
        for item in toRemove {
            localStore.deleteMedia(fileName: item.photoFileName)
            localStore.deleteMedia(fileName: item.overlayFileName)
        }
        localMeals.removeAll { $0.ownerUserId == currentUid }
        imageCache.removeAllObjects()
        meals = []
        selectedMealForDetail = nil
        persistLocal()
        scheduleBLEOverviewSync()
        notify(t("ลบข้อมูลในเครื่องของบัญชีนี้แล้ว", "Local data cleared for this account"))
    }

    private static func cacheKey(fileName: String, maxPixelSize: CGFloat?) -> NSString {
        if let maxPixelSize, maxPixelSize > 0 {
            return "\(fileName)@\(Int(maxPixelSize.rounded()))" as NSString
        }
        return fileName as NSString
    }

    private static func imageCost(_ image: UIImage) -> Int {
        if let cg = image.cgImage {
            return cg.bytesPerRow * cg.height
        }
        return Int(image.size.width * image.size.height * image.scale * image.scale * 4)
    }

    func cachedImage(fileName: String?, maxPixelSize: CGFloat? = nil) -> UIImage? {
        guard let fileName, !fileName.isEmpty else { return nil }
        return imageCache.object(forKey: Self.cacheKey(fileName: fileName, maxPixelSize: maxPixelSize))
    }

    /// Loads and pre-decodes a local image off the main thread, with a byte-bounded in-memory cache.
    func loadImage(fileName: String?, maxPixelSize: CGFloat? = nil) async -> UIImage? {
        guard let fileName, !fileName.isEmpty else { return nil }
        let key = Self.cacheKey(fileName: fileName, maxPixelSize: maxPixelSize)
        if let hit = imageCache.object(forKey: key) { return hit }
        guard let url = localStore.mediaURL(fileName: fileName) else { return nil }
        let img = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            if let maxPixelSize, maxPixelSize > 0 {
                let sourceOpts = [kCGImageSourceShouldCache: false] as CFDictionary
                guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts) else { return nil }
                let thumbOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize.rounded())
                ]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else { return nil }
                return UIImage(cgImage: cg)
            }
            guard let data = try? Data(contentsOf: url), let ui = UIImage(data: data) else { return nil }
            return ui.preparingForDisplay() ?? ui
        }.value
        if let img {
            imageCache.setObject(img, forKey: key, cost: Self.imageCost(img))
        }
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

    var followedPatients: [CaregiverLink] {
        guard let uid = supabase.session?.userId else { return [] }
        return caregiverLinks.filter { $0.caregiverId == uid && $0.status == "active" }
    }

    var pendingOutgoingInvite: CaregiverLink? {
        guard let uid = supabase.session?.userId else { return nil }
        return caregiverLinks.first { $0.patientId == uid && $0.status == "pending" }
    }

    var activeOutgoingCaregivers: [CaregiverLink] {
        guard let uid = supabase.session?.userId else { return [] }
        return caregiverLinks.filter { $0.patientId == uid && $0.status == "active" }
    }

    func patientRealName(for link: CaregiverLink, index: Int) -> String {
        if let realName = patientProfileNames[link.patientId]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !realName.isEmpty {
            return realName
        }
        return t("ผู้ที่ดูแล \(index + 1)", "Member \(index + 1)")
    }

    func patientNicknameTag(for patientId: String) -> String? {
        guard let raw = patientLabels[patientId]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        let clean = raw.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        return "#\(clean)"
    }

    func displayName(for link: CaregiverLink, index: Int) -> String {
        patientRealName(for: link, index: index)
    }

    func setPatientLabel(_ name: String, for patientId: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = String(trimmed.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            patientLabels.removeValue(forKey: patientId)
        } else {
            patientLabels[patientId] = clean
        }
        UserDefaults.standard.set(patientLabels, forKey: Self.patientLabelsKey(for: supabase.session?.userId))
    }

    func patientProfileId(for patientId: String) -> ProfileId {
        patientPlateProfiles[patientId] ?? NutritionEngine.defaultProfile
    }

    func caregiverDisplayName(for link: CaregiverLink, index: Int) -> String {
        if let cid = link.caregiverId,
           let name = caregiverProfileNames[cid]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            return name
        }
        return t("ผู้ดูแล \(index + 1)", "Caregiver \(index + 1)")
    }

    func refreshCaregiverLinks() async {
        guard let session = supabase.session else {
            caregiverLinks = []
            patientMealsById = [:]
            patientProfileNames = [:]
            patientPlateProfiles = [:]
            caregiverProfileNames = [:]
            return
        }
        let links = await supabase.listCaregiverLinks(url: supabaseURL, anonKey: supabaseAnonKey)
        caregiverLinks = links

        let activeAsCaregiver = links.filter { $0.caregiverId == session.userId && $0.status == "active" }
        let outgoingCaregiverIds = links
            .filter { $0.patientId == session.userId && $0.status == "active" }
            .compactMap(\.caregiverId)

        let patientIds = activeAsCaregiver.map(\.patientId)
        async let patientProfilesTask = supabase.fetchProfiles(userIds: patientIds, url: supabaseURL, anonKey: supabaseAnonKey)
        async let caregiverProfilesTask = supabase.fetchProfiles(userIds: outgoingCaregiverIds, url: supabaseURL, anonKey: supabaseAnonKey)

        let byPatient = await withTaskGroup(of: (String, [StoredMeal]).self) { group in
            for link in activeAsCaregiver {
                let pid = link.patientId
                group.addTask { [supabase, supabaseURL, supabaseAnonKey] in
                    let list = await supabase.listCloudMeals(
                        forUserId: pid,
                        url: supabaseURL,
                        anonKey: supabaseAnonKey
                    )
                    return (pid, list)
                }
            }
            var dict: [String: [StoredMeal]] = [:]
            for await (pid, list) in group {
                dict[pid] = list
            }
            return dict
        }

        let pProfiles = await patientProfilesTask
        var pNames: [String: String] = [:]
        var pPlates: [String: ProfileId] = [:]
        for (pid, prof) in pProfiles {
            if let name = prof.displayName { pNames[pid] = name }
            if let plate = prof.plateProfile { pPlates[pid] = plate }
        }
        patientProfileNames = pNames
        patientPlateProfiles = pPlates
        patientMealsById = byPatient

        let cProfiles = await caregiverProfilesTask
        var cNames: [String: String] = [:]
        for (cid, prof) in cProfiles {
            if let name = prof.displayName { cNames[cid] = name }
        }
        caregiverProfileNames = cNames
    }

    func createInviteCode() async {
        if let existing = pendingOutgoingInvite {
            notify(t("มีรหัสเชิญที่รอใช้อยู่แล้ว: \(existing.inviteCode)", "Pending invite code already exists: \(existing.inviteCode)"))
            return
        }
        if let created = await supabase.createCaregiverInvite(url: supabaseURL, anonKey: supabaseAnonKey) {
            caregiverLinks.insert(created, at: 0)
            notify(t("สร้างรหัส \(created.inviteCode) แล้ว", "Invite code \(created.inviteCode) created"))
        } else {
            notify(t("สร้างรหัสเชิญไม่สำเร็จ", "Could not create invite code"))
        }
    }

    func acceptInviteCode(_ code: String) async -> Bool {
        let ok = await supabase.acceptCaregiverInvite(code: code, url: supabaseURL, anonKey: supabaseAnonKey)
        if ok {
            await refreshCaregiverLinks()
            notify(t("เชื่อมต่อผู้ดูแลสำเร็จ", "Following member"))
        } else {
            notify(t("รหัสเชิญไม่ถูกต้องหรือถูกใช้แล้ว", "Invalid or already used invite code"))
        }
        return ok
    }

    func revokeInviteLink(_ linkId: String) async {
        await supabase.revokeCaregiverLink(linkId: linkId, url: supabaseURL, anonKey: supabaseAnonKey)
        caregiverLinks.removeAll { $0.id == linkId }
        notify(t("ยกเลิกการเชื่อมต่อแล้ว", "Connection removed"))
    }
}
