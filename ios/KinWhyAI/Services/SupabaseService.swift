import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

struct SupabaseSession: Codable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: TimeInterval
    var userId: String
    var email: String
}

struct CloudUserProfile {
    let displayName: String?
    let plateProfile: ProfileId?
}

enum SupabaseError: LocalizedError {
    case notConfigured
    case secretKeyRejected
    case authFailed(String)
    case requestFailed(Int, String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return L10n.t("ยังไม่ได้ตั้งค่า Supabase URL และ Publishable/Anon Key", "Supabase URL and Publishable/Anon Key are not configured.")
        case .secretKeyRejected:
            return L10n.t("ห้ามใช้ Secret Key (sb_secret_...) ในแอปมือถือ", "Do not use a Secret Key (sb_secret_...) in the mobile app.")
        case .authFailed(let msg):
            return msg
        case .requestFailed(let code, let msg):
            return "Supabase (\(code)): \(msg)"
        case .cancelled:
            return nil
        }
    }
}

@MainActor
final class SupabaseService: ObservableObject {
    @Published private(set) var session: SupabaseSession?
    @Published private(set) var savedSessions: [SupabaseSession] = []

    private let keychainService = "ai.kinwhy.app"
    private let keychainAccount = "ai.kinwhy.supabase.session"
    private let savedAccountsKeychainAccount = "ai.kinwhy.supabase.saved_sessions"
    private var signedUrlCache: [String: (url: URL, exp: Date)] = [:]
    private var activeAuthSession: ASWebAuthenticationSession?
    private var inFlightRefreshTask: Task<SupabaseSession, Error>?
    private let authAnchor = WebAuthPresentationAnchor()

    private let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private let isoFallbackFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    init() {
        let active = loadSessionFromKeychain()
        var list = loadSavedSessionsFromKeychain()
        if let active, !list.contains(where: { $0.userId == active.userId }) {
            list.insert(active, at: 0)
            saveSavedSessionsToKeychain(list)
        }
        session = active
        savedSessions = list
    }

    func validateConfig(url: String, anonKey: String) throws -> (baseURL: URL, key: String) {
        let cleanUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanKey = anonKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanKey.hasPrefix("sb_secret_") {
            throw SupabaseError.secretKeyRejected
        }
        guard !cleanUrl.isEmpty, !cleanKey.isEmpty, let base = URL(string: cleanUrl) else {
            throw SupabaseError.notConfigured
        }
        return (base, cleanKey)
    }

    func signIn(email: String, password: String, url: String, anonKey: String) async throws {
        let cfg = try validateConfig(url: url, anonKey: anonKey)
        let endpoint = cfg.baseURL.appendingPathComponent("auth/v1/token")
        var comps = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "grant_type", value: "password")]

        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue(cfg.key, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password
        ])

        let (data, resp) = try await URLSession.shared.data(for: req)
        try handleAuthResponse(data: data, resp: resp)
    }

    func signInWithGoogle(url: String, anonKey: String) async throws {
        let cfg = try validateConfig(url: url, anonKey: anonKey)
        let codeVerifier = Self.generateCodeVerifier()
        let codeChallenge = Self.pkceChallenge(from: codeVerifier)
        var comps = URLComponents(url: cfg.baseURL.appendingPathComponent("auth/v1/authorize"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            URLQueryItem(name: "provider", value: "google"),
            URLQueryItem(name: "redirect_to", value: "kinwhy://auth-callback"),
            URLQueryItem(name: "prompt", value: "select_account"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "s256")
        ]
        guard let authURL = comps.url else {
            throw SupabaseError.authFailed(L10n.t("ไม่สามารถสร้างลิงก์ Google Login ได้", "Failed to build Google Login link."))
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let webSession = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: "kinwhy"
            ) { [weak self] returnedURL, error in
                Task { @MainActor in
                    self?.activeAuthSession = nil
                }
                if let err = error as? ASWebAuthenticationSessionError, err.code == .canceledLogin {
                    continuation.resume(throwing: SupabaseError.cancelled)
                    return
                }
                if let error {
                    continuation.resume(throwing: SupabaseError.authFailed(error.localizedDescription))
                    return
                }
                guard let returnedURL else {
                    continuation.resume(throwing: SupabaseError.authFailed(L10n.t("ไม่ได้รับข้อมูลตอบกลับจาก Google", "No response received from Google.")))
                    return
                }
                continuation.resume(returning: returnedURL)
            }
            webSession.presentationContextProvider = authAnchor
            webSession.prefersEphemeralWebBrowserSession = false
            self.activeAuthSession = webSession
            if !webSession.start() {
                self.activeAuthSession = nil
                continuation.resume(throwing: SupabaseError.authFailed(L10n.t("ไม่สามารถเปิดหน้าเข้าสู่ระบบ Google ได้", "Unable to open Google sign-in page.")))
            }
        }

        let params = Self.parseCallbackParams(from: callbackURL)
        if let errDesc = params["error_description"] ?? params["error"] {
            throw SupabaseError.authFailed(errDesc.removingPercentEncoding ?? errDesc)
        }
        if let code = params["code"], !code.isEmpty {
            let tokenEndpoint = cfg.baseURL.appendingPathComponent("auth/v1/token")
            var tokenComps = URLComponents(url: tokenEndpoint, resolvingAgainstBaseURL: false)!
            tokenComps.queryItems = [URLQueryItem(name: "grant_type", value: "pkce")]

            var req = URLRequest(url: tokenComps.url!)
            req.httpMethod = "POST"
            req.setValue(cfg.key, forHTTPHeaderField: "apikey")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: [
                "auth_code": code,
                "code_verifier": codeVerifier
            ])
            let (data, resp) = try await URLSession.shared.data(for: req)
            try handleAuthResponse(data: data, resp: resp)
            return
        }
        guard let accessToken = params["access_token"], !accessToken.isEmpty else {
            throw SupabaseError.authFailed(L10n.t("ไม่พบ access token จาก Google (กรุณาเพิ่ม kinwhy://auth-callback ใน Supabase Redirect URLs)", "Google access token missing (please add kinwhy://auth-callback to Supabase Redirect URLs)."))
        }
        let refreshToken = params["refresh_token"] ?? ""
        let expiresIn = Double(params["expires_in"] ?? "3600") ?? 3600

        var userReq = URLRequest(url: cfg.baseURL.appendingPathComponent("auth/v1/user"))
        userReq.setValue(cfg.key, forHTTPHeaderField: "apikey")
        userReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (userData, userResp) = try await URLSession.shared.data(for: userReq)
        guard let http = userResp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let userJson = try? JSONSerialization.jsonObject(with: userData) as? [String: Any],
              let userId = userJson["id"] as? String else {
            throw SupabaseError.authFailed(L10n.t("อ่านข้อมูลผู้ใช้จาก Supabase ไม่สำเร็จ", "Failed to read user profile from Supabase."))
        }
        let email = (userJson["email"] as? String) ?? ""

        let newSession = SupabaseSession(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: Date().timeIntervalSince1970 + expiresIn,
            userId: userId,
            email: email
        )
        persistActiveSession(newSession)
    }

    private static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            let fallback = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "")
            return base64URLEncode(Data(fallback.utf8))
        }
        return base64URLEncode(Data(bytes))
    }

    private static func pkceChallenge(from verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func parseCallbackParams(from url: URL) -> [String: String] {
        var result: [String: String] = [:]
        if let fragment = url.fragment,
           let comps = URLComponents(string: "https://dummy?\(fragment)") {
            for item in comps.queryItems ?? [] {
                if let v = item.value { result[item.name] = v }
            }
        }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            for item in comps.queryItems ?? [] {
                if let v = item.value, result[item.name] == nil { result[item.name] = v }
            }
        }
        return result
    }

    func signUp(email: String, password: String, url: String, anonKey: String) async throws -> Bool {
        let cfg = try validateConfig(url: url, anonKey: anonKey)
        let endpoint = cfg.baseURL.appendingPathComponent("auth/v1/signup")
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue(cfg.key, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password
        ])

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw SupabaseError.authFailed(L10n.t("ไม่พบการตอบกลับจากเซิร์ฟเวอร์", "No response from server."))
        }
        guard (200...299).contains(http.statusCode) else {
            throw SupabaseError.authFailed(extractErrorMessage(data) ?? L10n.t("สมัครสมาชิกไม่สำเร็จ", "Sign up failed."))
        }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           json["access_token"] != nil {
            try handleAuthResponse(data: data, resp: resp)
            return true
        }
        // Email confirmation required
        return false
    }

    func switchToSavedAccount(userId: String, url: String, anonKey: String) async -> Bool {
        guard let target = savedSessions.first(where: { $0.userId == userId }) else {
            return false
        }
        inFlightRefreshTask?.cancel()
        inFlightRefreshTask = nil
        session = target
        saveSessionToKeychain(target)
        signedUrlCache.removeAll()
        do {
            _ = try await ensureValidAccessToken(url: url, anonKey: anonKey)
            return true
        } catch {
            session = nil
            deleteSessionFromKeychain()
            return false
        }
    }

    func signOut(url: String, anonKey: String) async {
        inFlightRefreshTask?.cancel()
        inFlightRefreshTask = nil
        let signedOutUserId = session?.userId
        if let current = session, let cfg = try? validateConfig(url: url, anonKey: anonKey) {
            var req = URLRequest(url: cfg.baseURL.appendingPathComponent("auth/v1/logout"))
            req.httpMethod = "POST"
            req.setValue(cfg.key, forHTTPHeaderField: "apikey")
            req.setValue("Bearer \(current.accessToken)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: req)
        }
        if let signedOutUserId {
            savedSessions.removeAll { $0.userId == signedOutUserId }
            saveSavedSessionsToKeychain(savedSessions)
        }
        session = nil
        deleteSessionFromKeychain()
        signedUrlCache.removeAll()
    }

    private func persistActiveSession(_ newSession: SupabaseSession) {
        session = newSession
        saveSessionToKeychain(newSession)
        if let idx = savedSessions.firstIndex(where: { $0.userId == newSession.userId }) {
            savedSessions[idx] = newSession
        } else {
            savedSessions.append(newSession)
        }
        saveSavedSessionsToKeychain(savedSessions)
    }

    private func handleAuthResponse(data: Data, resp: URLResponse) throws {
        guard let http = resp as? HTTPURLResponse else {
            throw SupabaseError.authFailed(L10n.t("ไม่พบการตอบกลับจากเซิร์ฟเวอร์", "No response from server."))
        }
        guard (200...299).contains(http.statusCode) else {
            throw SupabaseError.authFailed(extractErrorMessage(data) ?? L10n.t("อีเมลหรือรหัสผ่านไม่ถูกต้อง", "Incorrect email or password."))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String,
              let refreshToken = json["refresh_token"] as? String,
              let userObj = json["user"] as? [String: Any],
              let userId = userObj["id"] as? String else {
            throw SupabaseError.authFailed(L10n.t("อ่านข้อมูลบัญชีไม่สำเร็จ", "Failed to read account data."))
        }
        let email = (userObj["email"] as? String) ?? ""
        let expiresIn = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        let newSession = SupabaseSession(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: Date().timeIntervalSince1970 + expiresIn,
            userId: userId,
            email: email
        )
        persistActiveSession(newSession)
    }

    private func extractErrorMessage(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (json["msg"] as? String)
            ?? (json["error_description"] as? String)
            ?? (json["message"] as? String)
    }

    private func ensureValidAccessToken(url: String, anonKey: String) async throws -> (baseURL: URL, key: String, token: String, userId: String) {
        let cfg = try validateConfig(url: url, anonKey: anonKey)
        guard var current = session else {
            throw SupabaseError.authFailed(L10n.t("ยังไม่ได้เข้าสู่ระบบ", "Not signed in."))
        }
        if Date().timeIntervalSince1970 >= current.expiresAt - 60 {
            let refreshTask: Task<SupabaseSession, Error>
            if let existing = inFlightRefreshTask {
                refreshTask = existing
            } else {
                let refreshToken = current.refreshToken
                let task = Task<SupabaseSession, Error> { [weak self] in
                    guard let self else {
                        throw SupabaseError.authFailed(L10n.t("เซสชันหมดอายุ กรุณาเข้าสู่ระบบใหม่", "Session expired. Please sign in again."))
                    }
                    let endpoint = cfg.baseURL.appendingPathComponent("auth/v1/token")
                    var comps = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
                    comps.queryItems = [URLQueryItem(name: "grant_type", value: "refresh_token")]

                    var req = URLRequest(url: comps.url!)
                    req.httpMethod = "POST"
                    req.setValue(cfg.key, forHTTPHeaderField: "apikey")
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.httpBody = try JSONSerialization.data(withJSONObject: ["refresh_token": refreshToken])
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    try Task.checkCancellation()
                    try self.handleAuthResponse(data: data, resp: resp)
                    guard let refreshed = self.session else {
                        throw SupabaseError.authFailed(L10n.t("เซสชันหมดอายุ กรุณาเข้าสู่ระบบใหม่", "Session expired. Please sign in again."))
                    }
                    return refreshed
                }
                inFlightRefreshTask = task
                refreshTask = task
            }
            defer {
                if inFlightRefreshTask == refreshTask {
                    inFlightRefreshTask = nil
                }
            }
            current = try await refreshTask.value
        }
        return (cfg.baseURL, cfg.key, current.accessToken, current.userId)
    }

    // MARK: - Private Storage (`meal-photos`)

    func uploadMealMedia(
        mealId: String,
        photoData: Data?,
        overlayData: Data?,
        url: String,
        anonKey: String
    ) async -> (photoPath: String?, overlayPath: String?) {
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else {
            return (nil, nil)
        }
        var photoPath: String? = nil
        var overlayPath: String? = nil

        if let photoData {
            let path = "\(auth.userId)/\(mealId).jpg"
            if await uploadObject(auth: auth, objectPath: path, data: photoData, contentType: "image/jpeg") {
                photoPath = path
            }
        }
        if let overlayData {
            let opath = "\(auth.userId)/\(mealId)-mask.png"
            if await uploadObject(auth: auth, objectPath: opath, data: overlayData, contentType: "image/png") {
                overlayPath = opath
            }
        }
        return (photoPath, overlayPath)
    }

    private func uploadObject(
        auth: (baseURL: URL, key: String, token: String, userId: String),
        objectPath: String,
        data: Data,
        contentType: String
    ) async -> Bool {
        let endpoint = auth.baseURL
            .appendingPathComponent("storage/v1/object/meal-photos")
            .appendingPathComponent(objectPath)
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.setValue("true", forHTTPHeaderField: "x-upsert")
        req.httpBody = data
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return false
        }
        return (200...299).contains(http.statusCode)
    }

    func getSignedMediaURL(path: String, url: String, anonKey: String) async -> URL? {
        guard !path.isEmpty else { return nil }
        if let cached = signedUrlCache[path], Date() < cached.exp.addingTimeInterval(-120) {
            return cached.url
        }
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else {
            return nil
        }
        let endpoint = auth.baseURL
            .appendingPathComponent("storage/v1/object/sign/meal-photos")
            .appendingPathComponent(path)
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["expiresIn": 3600])

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let signedRel = json["signedURL"] as? String else {
            return nil
        }

        let resolved: URL?
        if signedRel.hasPrefix("http://") || signedRel.hasPrefix("https://") {
            resolved = URL(string: signedRel)
        } else {
            let cleanRel = signedRel.hasPrefix("/") ? String(signedRel.dropFirst()) : signedRel
            let storageRel = cleanRel.hasPrefix("storage/v1/") ? cleanRel : "storage/v1/\(cleanRel)"
            let baseStr = auth.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            resolved = URL(string: "\(baseStr)/\(storageRel)")
        }

        if let resolved {
            signedUrlCache[path] = (resolved, Date().addingTimeInterval(3600))
        }
        return resolved
    }

    // MARK: - Meals PostgREST

    func listCloudMeals(forUserId targetUserId: String? = nil, url: String, anonKey: String) async -> [StoredMeal] {
        await listCloudMealsResult(forUserId: targetUserId, url: url, anonKey: anonKey).meals
    }

    func listCloudMealsResult(forUserId targetUserId: String? = nil, url: String, anonKey: String) async -> (meals: [StoredMeal], ok: Bool) {
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else {
            return ([], false)
        }
        let uid = targetUserId ?? auth.userId
        var comps = URLComponents(url: auth.baseURL.appendingPathComponent("rest/v1/meals"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            URLQueryItem(
                name: "select",
                value: "id,created_at,meal_type,meal_weight,is_food,ratio,class_areas,advice,photo_path,overlay_path,source,model_version"
            ),
            URLQueryItem(name: "user_id", value: "eq.\(uid)"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: "80")
        ]

        var req = URLRequest(url: comps.url!)
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return ([], false)
        }

        let parsed: [StoredMeal] = rows.compactMap { row in
            guard let id = row["id"] as? String else { return nil }
            let createdStr = (row["created_at"] as? String) ?? ""
            let createdAt = isoFormatter.date(from: createdStr)
                ?? isoFallbackFormatter.date(from: createdStr)
                ?? Date()
            let mtRaw = (row["meal_type"] as? String) ?? "main_meal"
            let mealType = MealType(rawValue: mtRaw) ?? .main_meal
            let mw = (row["meal_weight"] as? NSNumber)?.doubleValue ?? NutritionEngine.mealWeight(for: mealType)
            let ratioObj = row["ratio"] as? [String: Any]
            let ratio = PlateRatio(
                veg: (ratioObj?["veg"] as? NSNumber)?.doubleValue ?? 0,
                carb: (ratioObj?["carb"] as? NSNumber)?.doubleValue ?? 0,
                protein: (ratioObj?["protein"] as? NSNumber)?.doubleValue ?? 0
            )
            var areas: [String: Double]? = nil
            if let rawAreas = row["class_areas"] as? [String: Any] {
                var parsed: [String: Double] = [:]
                for (k, v) in rawAreas {
                    if let n = v as? NSNumber { parsed[k] = n.doubleValue }
                }
                areas = parsed
            }
            let srcRaw = (row["source"] as? String) ?? "ios"
            let source: MealSource = srcRaw == "wearable" ? .wearable : (srcRaw == "web" ? .web : .ios)

            return StoredMeal(
                id: id,
                createdAt: createdAt,
                name: nil,
                photoFileName: nil,
                overlayFileName: nil,
                photoPath: row["photo_path"] as? String,
                overlayPath: row["overlay_path"] as? String,
                width: nil,
                height: nil,
                status: .done,
                error: nil,
                isFood: (row["is_food"] as? Bool) ?? false,
                mealType: mealType,
                mealWeight: mw,
                ratio: ratio,
                classAreas: areas,
                detected: areas.map { NutritionEngine.detectedItems(from: $0) },
                advice: row["advice"] as? [String],
                source: source,
                modelVersion: row["model_version"] as? String,
                ms: nil,
                via: .cloud,
                ownerUserId: uid
            )
        }
        return (parsed, true)
    }

    func syncMealToCloud(
        meal: StoredMeal,
        score: Int?,
        photoData: Data?,
        overlayData: Data?,
        url: String,
        anonKey: String
    ) async -> StoredMeal? {
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else {
            return nil
        }
        let media = await uploadMealMedia(
            mealId: meal.id,
            photoData: photoData,
            overlayData: overlayData,
            url: url,
            anonKey: anonKey
        )

        var payload: [String: Any] = [
            "id": meal.id,
            "user_id": auth.userId,
            "created_at": isoFormatter.string(from: meal.createdAt),
            "meal_type": meal.mealType.rawValue,
            "meal_weight": meal.mealWeight,
            "is_food": meal.isFood,
            "ratio": [
                "veg": meal.ratio.veg,
                "carb": meal.ratio.carb,
                "protein": meal.ratio.protein
            ],
            "class_areas": meal.classAreas ?? [:],
            "advice": meal.advice ?? [],
            "photo_path": media.photoPath as Any,
            "overlay_path": media.overlayPath as Any,
            // web/supabase/schema.sql enforces check (source in ('web', 'wearable'))
            "source": meal.source == .wearable ? "wearable" : "web",
            "model_version": meal.modelVersion ?? "v8"
        ]
        if let score {
            payload["score"] = score
        }

        let endpoint = auth.baseURL.appendingPathComponent("rest/v1/meals")
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("resolution=merge-duplicates,return=representation", forHTTPHeaderField: "Prefer")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return nil
        }
        var updated = meal
        updated.photoPath = media.photoPath ?? meal.photoPath
        updated.overlayPath = media.overlayPath ?? meal.overlayPath
        updated.ownerUserId = auth.userId
        return updated
    }

    func updateCloudMealType(mealId: String, mealType: MealType, url: String, anonKey: String) async {
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else { return }
        var comps = URLComponents(url: auth.baseURL.appendingPathComponent("rest/v1/meals"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "id", value: "eq.\(mealId)")]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "PATCH"
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "meal_type": mealType.rawValue,
            "meal_weight": NutritionEngine.mealWeight(for: mealType)
        ])
        _ = try? await URLSession.shared.data(for: req)
    }

    func deleteCloudMeal(mealId: String, paths: [String?], url: String, anonKey: String) async {
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else { return }
        let cleanPaths = paths.compactMap { $0 }.filter { !$0.isEmpty }
        if !cleanPaths.isEmpty {
            let removeEndpoint = auth.baseURL.appendingPathComponent("storage/v1/object/meal-photos")
            var sreq = URLRequest(url: removeEndpoint)
            sreq.httpMethod = "DELETE"
            sreq.setValue(auth.key, forHTTPHeaderField: "apikey")
            sreq.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
            sreq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            sreq.httpBody = try? JSONSerialization.data(withJSONObject: ["prefixes": cleanPaths])
            _ = try? await URLSession.shared.data(for: sreq)
        }

        var comps = URLComponents(url: auth.baseURL.appendingPathComponent("rest/v1/meals"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "id", value: "eq.\(mealId)")]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "DELETE"
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: req)
    }

    // MARK: - Profiles

    func fetchProfiles(userIds: [String], url: String, anonKey: String) async -> [String: CloudUserProfile] {
        let uniqueIds = Array(Set(userIds.filter { !$0.isEmpty }))
        guard !uniqueIds.isEmpty,
              let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else {
            return [:]
        }
        var comps = URLComponents(url: auth.baseURL.appendingPathComponent("rest/v1/profiles"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            URLQueryItem(name: "select", value: "id,display_name,plate_profile"),
            URLQueryItem(name: "id", value: "in.(\(uniqueIds.joined(separator: ",")))")
        ]
        var req = URLRequest(url: comps.url!)
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return [:]
        }
        var result: [String: CloudUserProfile] = [:]
        for row in rows {
            guard let id = row["id"] as? String else { continue }
            let rawName = (row["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (rawName?.isEmpty == false) ? rawName : nil
            let plateRaw = (row["plate_profile"] as? String) ?? ""
            let plateProfile = ProfileId(rawValue: plateRaw)
            result[id] = CloudUserProfile(displayName: displayName, plateProfile: plateProfile)
        }
        return result
    }

    func upsertMyDisplayName(_ displayName: String, url: String, anonKey: String) async -> Bool {
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else {
            return false
        }
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: [String: Any] = [
            "id": auth.userId,
            "display_name": trimmed.isEmpty ? NSNull() : trimmed,
            "updated_at": isoFormatter.string(from: Date())
        ]
        return await upsertMyProfileFields(payload, auth: auth)
    }

    func upsertMyPlateProfile(_ profile: ProfileId, url: String, anonKey: String) async -> Bool {
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else {
            return false
        }
        let payload: [String: Any] = [
            "id": auth.userId,
            "plate_profile": profile.rawValue,
            "updated_at": isoFormatter.string(from: Date())
        ]
        return await upsertMyProfileFields(payload, auth: auth)
    }

    private func upsertMyProfileFields(
        _ payload: [String: Any],
        auth: (baseURL: URL, key: String, token: String, userId: String)
    ) async -> Bool {
        var req = URLRequest(url: auth.baseURL.appendingPathComponent("rest/v1/profiles"))
        req.httpMethod = "POST"
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("resolution=merge-duplicates", forHTTPHeaderField: "Prefer")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return false
        }
        return (200...299).contains(http.statusCode)
    }

    // MARK: - Caregiver Links

    func listCaregiverLinks(url: String, anonKey: String) async -> [CaregiverLink] {
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else { return [] }
        var comps = URLComponents(url: auth.baseURL.appendingPathComponent("rest/v1/caregiver_links"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            URLQueryItem(name: "select", value: "id,patient_id,caregiver_id,invite_code,status,created_at"),
            URLQueryItem(name: "or", value: "(patient_id.eq.\(auth.userId),caregiver_id.eq.\(auth.userId))"),
            URLQueryItem(name: "order", value: "created_at.desc")
        ]
        var req = URLRequest(url: comps.url!)
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let links = try? JSONDecoder().decode([CaregiverLink].self, from: data) else {
            return []
        }
        return links
    }

    func createCaregiverInvite(url: String, anonKey: String) async -> CaregiverLink? {
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else { return nil }
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let code = String((0..<6).map { _ in chars.randomElement()! })

        var req = URLRequest(url: auth.baseURL.appendingPathComponent("rest/v1/caregiver_links"))
        req.httpMethod = "POST"
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "patient_id": auth.userId,
            "invite_code": code,
            "status": "pending"
        ])

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let rows = try? JSONDecoder().decode([CaregiverLink].self, from: data) else {
            return nil
        }
        return rows.first
    }

    func acceptCaregiverInvite(code: String, url: String, anonKey: String) async -> Bool {
        let clean = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty, let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else {
            return false
        }
        var req = URLRequest(url: auth.baseURL.appendingPathComponent("rest/v1/rpc/accept_caregiver_invite"))
        req.httpMethod = "POST"
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["p_code": clean])

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return false
        }
        if let val = try? JSONDecoder().decode(Bool.self, from: data) {
            return val
        }
        return true
    }

    /// App Store Guideline 5.1.1(v): permanently deletes the signed-in account and its cloud data
    /// (profile, meals, caregiver links, photos) through the `delete_my_account()` RPC.
    func deleteMyAccount(url: String, anonKey: String) async -> Bool {
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else { return false }
        var req = URLRequest(url: auth.baseURL.appendingPathComponent("rest/v1/rpc/delete_my_account"))
        req.httpMethod = "POST"
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data("{}".utf8)
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return false
        }
        return true
    }

    func revokeCaregiverLink(linkId: String, url: String, anonKey: String) async {
        guard let auth = try? await ensureValidAccessToken(url: url, anonKey: anonKey) else { return }
        var comps = URLComponents(url: auth.baseURL.appendingPathComponent("rest/v1/caregiver_links"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "id", value: "eq.\(linkId)")]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "DELETE"
        req.setValue(auth.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: req)
    }

    // MARK: - Keychain

    private func saveSessionToKeychain(_ session: SupabaseSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    private func loadSessionFromKeychain() -> SupabaseSession? {
        let scopedQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        if SecItemCopyMatching(scopedQuery as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data,
           let decoded = try? JSONDecoder().decode(SupabaseSession.self, from: data) {
            return decoded
        }

        let legacyQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var legacyResult: AnyObject?
        guard SecItemCopyMatching(legacyQuery as CFDictionary, &legacyResult) == errSecSuccess,
              let data = legacyResult as? Data,
              let decoded = try? JSONDecoder().decode(SupabaseSession.self, from: data) else {
            return nil
        }
        let legacyDelete: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(legacyDelete as CFDictionary)
        saveSessionToKeychain(decoded)
        return decoded
    }

    private func deleteSessionFromKeychain() {
        let scopedQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(scopedQuery as CFDictionary)
        let legacyQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(legacyQuery as CFDictionary)
    }

    private func saveSavedSessionsToKeychain(_ list: [SupabaseSession]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: savedAccountsKeychainAccount
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    private func loadSavedSessionsFromKeychain() -> [SupabaseSession] {
        let scopedQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: savedAccountsKeychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        if SecItemCopyMatching(scopedQuery as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data,
           let decoded = try? JSONDecoder().decode([SupabaseSession].self, from: data) {
            return decoded
        }

        let legacyQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: savedAccountsKeychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var legacyResult: AnyObject?
        guard SecItemCopyMatching(legacyQuery as CFDictionary, &legacyResult) == errSecSuccess,
              let data = legacyResult as? Data,
              let decoded = try? JSONDecoder().decode([SupabaseSession].self, from: data) else {
            return []
        }
        let legacyDelete: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: savedAccountsKeychainAccount
        ]
        SecItemDelete(legacyDelete as CFDictionary)
        saveSavedSessionsToKeychain(decoded)
        return decoded
    }
}

private final class WebAuthPresentationAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.first?.windows.first
            ?? ASPresentationAnchor()
    }
}
