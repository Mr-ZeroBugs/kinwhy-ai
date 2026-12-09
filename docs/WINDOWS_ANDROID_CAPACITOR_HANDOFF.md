# Windows & AI Agent Handoff — KinWhy AI Android App (Capacitor + Native ONNX v8)

Last updated: `2026-12-08` (`main` @ `39fdb8c`)

This document guides **you** (on your Windows machine) and the **next AI coding agent** through wrapping the completed 1:1 iOS-parity Next.js app (`web/`) into a full **offline-capable Android app (`.apk` / Play Store `.aab`)** with **Capacitor**, **Native Camera**, **Native ESP32 BLE GATT**, and **Native ONNX Runtime (`segformer_v8_fp16` with NNAPI)**.

---

## 1. Current State Snapshot (Verified on `origin/main`)

1. **Web App (`web/`):** Rebuilt for **1:1 visual & UX parity with `ios/KinWhyAI/`** across all 6 screens:
   - `/` ([`web/src/app/page.tsx`](../web/src/app/page.tsx)) — Today rings, IG-style Story Rail + `MealStoryViewer`, Bento stats always shown
   - `/history` ([`web/src/app/history/page.tsx`](../web/src/app/history/page.tsx)) — Calendar Week Strip + daily score rings + chronological meals
   - `/care` ([`web/src/app/care/page.tsx`](../web/src/app/care/page.tsx)) — Caregiver links, `PatientProfileModal`, ESP32-CAM BLE & SSE live stream
   - `/settings` ([`web/src/app/settings/page.tsx`](../web/src/app/settings/page.tsx)) — IG-style Profile, 4 highlights, nutrition overview, theme switcher, profile picker
   - `/meal/[id]` ([`web/src/app/meal/[id]/page.tsx`](../web/src/app/meal/%5Bid%5D/page.tsx)) — `280px` photo + segmentation overlay toggle, `PlateSvg`, `ShareBars`, advice, detected items (`classAreas` → `detected`)
   - `/login` ([`web/src/app/login/page.tsx`](../web/src/app/login/page.tsx)) — Multi-account switcher, email/password + Google OAuth, first-time name onboarding
2. **Active AI Model (`v8` 10-Class):**
   - `web/public/models/segformer_v8_fp16.onnx` (~53 MB) + [`web/public/models/model.json`](../web/public/models/model.json) (`"version": "v8"`, 10 classes).
   - Backend [`backend/app.py`](../backend/app.py) returns `class_areas` and `model_version` on `/api/analyze-image` alongside parallel Decision Layer (`jev-latest`).
3. **Why Native Capacitor Replaces Plain Web WASM on Android:**
   - Web UI runs smoothly inside Capacitor WebView.
   - Replacing Web WASM with a Kotlin `onnxruntime-android` plugin (NNAPI/GPU) gives Android **5–10× faster on-device inference** (~iPhone speed), reliable background/foreground **BLE GATT** for the ESP32-S3 wearable camera, and zero system photo-picker quirks.

---

## 2. Human Setup Checklist (On Windows Before Starting Agent)

1. **Install Android Studio (includes Android SDK + JDK 21 + Emulator):**
   - Download from <https://developer.android.com/studio>
   - During setup, install **Android SDK (API 34 or 35)**, **Android SDK Platform-Tools**, and **Android SDK Build-Tools**.
   - Make sure `ANDROID_HOME` (usually `C:\Users\<YOU>\AppData\Local\Android\Sdk`) and Android Studio's JBR (`jdk-21`) are available in PATH, or let Android Studio handle Gradle builds.
2. **Pull latest code & install Node dependencies:**
   ```powershell
   git pull origin main
   cd web
   npm install
   ```
3. **Create `web/.env.local` (NOT committed to git) so static export embeds your env vars:**
   ```env
   NEXT_PUBLIC_SUPABASE_URL=<your-supabase-url>
   NEXT_PUBLIC_SUPABASE_ANON_KEY=<your-supabase-anon-key>
   NEXT_PUBLIC_CLOUD_API_URL=https://kinwhy-ai-production.up.railway.app
   ```
4. **Open this workspace in your AI coding IDE on Windows and paste this prompt:**
   > Read `docs/WINDOWS_ANDROID_CAPACITOR_HANDOFF.md` carefully, check my Windows environment (`node`, `java -version`, `ANDROID_HOME`), and execute **Phase 1 through Phase 4** step-by-step. Verify both the normal Vercel `next build` and the `CAPACITOR_BUILD=1` Android `.apk` build before finishing.

---

## 3. Agent Execution Plan (4 Phases)

> **CRITICAL RULE:** Do NOT break the live **Vercel SSR deployment**! All Capacitor-only static export settings (`output: "export"`) MUST be gated behind `process.env.CAPACITOR_BUILD === "1"`.

### Phase 1 — Conditional Static Export + Capacitor Android Scaffold
1. **Update [`web/next.config.ts`](../web/next.config.ts):**
   - When `process.env.CAPACITOR_BUILD === "1"`:
     - Set `output: "export"` and `trailingSlash: true` (or clean route mapping below).
     - Omit `async headers()` when `CAPACITOR_BUILD === "1"` (Next.js warns/errors on `headers()` with `output: "export"`).
   - Keep existing `headers()` intact when `CAPACITOR_BUILD !== "1"` for Vercel!
2. **Make Dynamic/Server Routes Static-Export Safe:**
   - **Route A — `/meal/[id]` ([`web/src/app/meal/[id]/page.tsx`](../web/src/app/meal/%5Bid%5D/page.tsx)):**
     - Create a static-compatible meal detail entry point (e.g., `/meal/view/page.tsx` reading `?id=...&readonly=...&profile=...`, OR keep `/meal/[id]/page.tsx` importing a shared `<MealDetailClient id={id} />` component and route via `/meal/view?id=...` when `process.env.NEXT_PUBLIC_CAPACITOR === "1"`).
     - Update link sites in `page.tsx`, `history/page.tsx`, `meal-capture-context.tsx`, and `patient-profile-modal.tsx` using a small helper `mealHref(id, query?)` in `web/src/lib/plate.ts` or `web/src/lib/routes.ts`.
   - **Route B — `/auth/callback` ([`web/src/app/auth/callback/route.ts`](../web/src/app/auth/callback/route.ts)):**
     - `route.ts` is a server Route Handler (incompatible with `output: "export"`).
     - During Capacitor builds (or refactored cleanly into a client `/auth/callback/page.tsx` using `supabase.auth.exchangeCodeForSession(code)` on the client — check PKCE cookie vs localStorage flow with `@supabase/ssr` first!), OR handle OAuth on native Android via `@capacitor/browser` + `@capacitor/app` deep link `kinwhy://auth-callback` (reusing the exact same `kinwhy://auth-callback` Redirect URL already registered in Supabase for iOS!).
     - **Simplest clean approach for `@capacitor/app` OAuth on Android:**
       1. In `login/page.tsx`, when `Capacitor.isNativePlatform()`: call `supabase.auth.signInWithOAuth({ provider: "google", options: { redirectTo: "kinwhy://auth-callback", skipBrowserRedirect: true } })`, open `data.url` in `@capacitor/browser`, listen for `appUrlOpen` on `"kinwhy://auth-callback"`, close browser, extract `code` (PKCE) or `#access_token`/`refresh_token`, call `exchangeCodeForSession` / `setSession`, then route to `/`.
       2. That way Vercel keeps `web/src/app/auth/callback/route.ts` untouched (temporarily swap or exclude server-only `route.ts` only during `CAPACITOR_BUILD=1` build script if Next.js forbids it in `output: "export"`).
3. **Initialize Capacitor in `web/`:**
   - Add dependencies: `@capacitor/core`, `@capacitor/cli`, `@capacitor/android`, `@capacitor/app`, `@capacitor/browser`, `@capacitor/camera`, `@capacitor-community/bluetooth-le`
   - Create `web/capacitor.config.ts`:
     - `appId: "ai.kinwhy.app"` (matches iOS bundle ID)
     - `appName: "KinWhy AI"`
     - `webDir: "out"`
     - `android: { backgroundColor: "#0a0a0b" }`
   - Add `"build:cap"` script in `web/package.json` using `cross-env CAPACITOR_BUILD=1 NEXT_PUBLIC_CAPACITOR=1 next build && npx cap sync android` (use `cross-env` so scripts work identically on Windows PowerShell/CMD and macOS/Linux).
   - Master app icon is already staged at `web/resources/icon.png` (`1024×1024`, alongside `web/public/icons/icon-512.png` and `maskable-512.png`) — run `npx capacitor-assets generate --android` after `npx cap add android` to populate Android launcher & adaptive mipmap icons.
   - Configure `web/android/app/src/main/AndroidManifest.xml`:
     - Deep link intent filter for scheme `kinwhy` (`host="auth-callback"`).
     - Camera & photo permissions (`CAMERA`).
     - Android 12+ BLE permissions (`BLUETOOTH_SCAN` with `neverForLocation`, `BLUETOOTH_CONNECT`) + legacy BLE (`BLUETOOTH`, `BLUETOOTH_ADMIN`, `ACCESS_FINE_LOCATION` with `maxSdkVersion="30"`).

### Phase 2 — Native Camera & Native ESP32 BLE Bridges
1. **Camera Bridge (`web/src/components/meal-capture-context.tsx`):**
   - When `Capacitor.isNativePlatform()` is true:
     - Keep the Apple Liquid Glass 2-option picker (`ถ่ายภาพ` / `เลือกจากคลังรูปภาพ`) OR call `@capacitor/camera` (`Camera.getPhoto({ source: CameraSource.Camera | CameraSource.Photos, resultType: CameraResultType.Uri | Base64, quality: 90, correctOrientation: true })`) directly -> convert to `Blob` -> pass to `captureBlob(blob, { source: "web" })`.
     - Zero Android WebView `<input type="file">` issues!
2. **BLE GATT Bridge (`web/src/lib/ble.ts`):**
   - Keep the existing browser Web Bluetooth path untouched for web users.
   - Add a `Capacitor.isNativePlatform()` branch using `@capacitor-community/bluetooth-le` (`BleClient`) mirroring the **exact ESP32-S3 GATT spec** already in `web/src/lib/ble.ts` and `docs/WEARABLE_BLE_ARCHITECTURE.md`:
     - Service UUID, Frame Notify Characteristic, Control Write Characteristic, `0x01`/`0x02`/`0x03` framing, JPEG SOI/EOI check, and CRC32 verification.
     - Request Android runtime BLE permissions cleanly before scanning.

### Phase 3 — Native ONNX Runtime Plugin (`KinWhyONNXPlugin.kt`)
1. **Never duplicate the 53 MB `.onnx` file in Git!**
   - Add a Gradle copy task (or script step in `build:cap`) that copies:
     - `web/public/models/segformer_v8_fp16.onnx` → `web/android/app/src/main/assets/models/segformer_v8_fp16.onnx`
     - `web/public/models/model.json` → `web/android/app/src/main/assets/models/model.json`
   - Gitignore `web/android/app/src/main/assets/models/*.onnx` (or copy during `cap sync`/Gradle `preBuild`) so git history never stores a second 53 MB binary.
   - Also keep `web/public/models/segformer_v8_fp16.onnx` out of `web/out/models/` ONLY if you want to avoid shipping the 53 MB model twice inside `.apk` (i.e. once in `assets/public/models/` and once in `assets/models/`!). Either strip `out/models/*.onnx` in the Capacitor build script after `next build` if using Native ONNX, OR serve from one shared assets path so `.apk` stays **~75–85 MB** instead of ~135 MB.
2. **Implement `KinWhyONNXPlugin.kt` (Register in `MainActivity.java`/`kt`):**
   - Add dependency in `web/android/app/build.gradle`:
     `implementation 'com.microsoft.onnxruntime:onnxruntime-android:1.20.1'`
   - Mirror [`ios/KinWhyAI/Services/LocalONNXAnalyzer.swift`](../ios/KinWhyAI/Services/LocalONNXAnalyzer.swift) **1:1**:
     - Read `models/model.json` + `models/segformer_v8_fp16.onnx` from Android `AssetManager`.
     - Create `OrtSession` with NNAPI EP enabled (`sessionOptions.addNnapi()`) and CPU fallback if NNAPI fails on a particular SoC.
     - Decode input image with `ExifInterface` orientation + `BitmapFactory` (scale longest side to `512`, edge-replicate pad bottom/right to `512×512`).
     - Normalize RGB with ImageNet mean `[0.485, 0.456, 0.406]` and std `[0.229, 0.224, 0.225]` in NCHW float32 tensor `[1, 3, 512, 512]`.
     - Parse model outputs (`logits [1, 10, 128, 128]` + optional `food_prob` output head matching `LocalONNXAnalyzer.swift`), argmax per `128×128` pixel inside valid unpadded region, apply `SPECK = 0.003` background filter, render translucent colored overlay PNG matching `GROUP_RGB`, and return `{ classAreas, foodProb, overlayPngBase64, modelVersion: "v8", ms }`.
3. **Wire into [`web/src/lib/segment.ts`](../web/src/lib/segment.ts):**
   - In `analyze()`: if `Capacitor.isNativePlatform()`, call `KinWhyONNX.analyze({ imageBase64 })` when falling back to local mode (or prefer local-first if configured) instead of spinning up `/segmenter.worker.js` WASM!
   - Keep `plateArea()`, `isFood()`, `advice()`, and `detectedFromClassAreas()` identical on TypeScript side.

### Phase 4 — Build, Verify & Test
1. **Verify Vercel Build STILL Passes:**
   ```powershell
   cd web
   npm run typecheck
   npm run build
   ```
   Confirm `next build` (without `CAPACITOR_BUILD=1`) builds all routes cleanly (`/`..`/settings`, `/api/*`, `/auth/callback`).
2. **Verify Capacitor Static Build + Native APK Build:**
   ```powershell
   cd web
   npm run build:cap
   cd android
   .\gradlew.bat assembleDebug
   ```
   Output APK: `web/android/app/build/outputs/apk/debug/app-debug.apk`.
3. **Verify on Android Emulator or Physical Android Device (`adb install`):**
   - App launches fullscreen with dark theme & no console/network 404 errors.
   - Tapping `"ถ่ายภาพ"` opens native Android Camera directly; `"เลือกจากคลังรูปภาพ"` opens Gallery.
   - On-device `v8` analysis completes cleanly and displays `ShareBars`, `PlateSvg`, `คำแนะนำ`, and `องค์ประกอบที่พบ` (including in Airplane Mode).
   - Check APK size (< 100 MB) to make sure `segformer_v8_fp16.onnx` was NOT bundled twice.

---

## 4. Guardrails & Common Pitfalls

- **Do NOT modify `ios/`, `backend/`, or `training/`** unless strictly fixing a verified shared bug.
- **Do NOT commit secrets or keystores:** Keep `web/.env.local`, `*.jks`, `*.keystore`, and `keystore.properties` out of Git (`web/.gitignore`).
- **Do NOT commit a duplicate `.onnx` binary:** Keep `segformer_v8_fp16.onnx` only once in git at `web/public/models/segformer_v8_fp16.onnx` (and ignore copied copies inside `web/android/.../assets/` and `web/out/`).
- **Safe Area & Hardware Back Button:** Handle Android hardware back button cleanly via `@capacitor/app` `backButton` listener (close modals/story viewer first, navigate back in router, or minimize on root tabs instead of accidentally exiting the app).
- **CORS / Supabase Auth:** Native Capacitor origins (`https://localhost` on Android) must work cleanly with your Supabase project and Railway backend (`CORSMiddleware` already allows `*` or check `backend/app.py` before deploying).
