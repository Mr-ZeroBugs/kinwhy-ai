import PhotosUI
import SwiftUI

struct RootTabView: View {
    @EnvironmentObject private var store: AppStore

    @State private var selectedTab = 0
    @State private var showCaptureSourceDialog = false
    @State private var showCameraPicker = false
    @State private var showPhotoPicker = false
    @State private var pickedPhotoItem: PhotosPickerItem?
    @State private var openDeviceRequested = false

    @Namespace private var dockNamespace

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch selectedTab {
                case 0:
                    TodayView(
                        openSettingsRequested: $openDeviceRequested,
                        onTriggerCapture: { showCaptureSourceDialog = true }
                    )
                case 1:
                    HistoryView()
                case 2:
                    DeviceView()
                default:
                    SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 12) {
                if let toast = store.toastMessage {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(KinWhyTheme.foreground)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(
                            Capsule(style: .continuous)
                                .fill(.ultraThinMaterial)
                                .overlay(Capsule().fill(Color.white.opacity(0.7)))
                        )
                        .overlay(Capsule().stroke(KinWhyTheme.specularStroke, lineWidth: 1))
                        .shadow(color: .black.opacity(0.10), radius: 12, x: 0, y: 4)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                floatingDock
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: store.toastMessage)
        .sensoryFeedback(.selection, trigger: selectedTab)
        .sensoryFeedback(.success, trigger: store.meals.first?.status)
        .onChange(of: openDeviceRequested) { _, requested in
            if requested {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    selectedTab = 2
                }
                openDeviceRequested = false
            }
        }
        .confirmationDialog("วิเคราะห์จานอาหาร", isPresented: $showCaptureSourceDialog, titleVisibility: .visible) {
            Button("ถ่ายด้วยกล้อง iPhone") {
                showCameraPicker = true
            }
            Button("เลือกรูปจากคลังภาพ") {
                showPhotoPicker = true
            }
            if store.ble.state == .connected {
                Button("สั่งถ่ายจากกล้องห้อยคอ (BLE)") {
                    store.ble.triggerRemoteCapture()
                }
            }
            Button("ยกเลิก", role: .cancel) {}
        }
        .sheet(isPresented: $showCameraPicker) {
            CameraPicker { data in
                Task { await store.capturePhoto(data: data, source: .ios) }
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $pickedPhotoItem, matching: .images)
        .onChange(of: pickedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await store.capturePhoto(data: data, source: .ios)
                }
                pickedPhotoItem = nil
            }
        }
        .sheet(item: $store.selectedMealForDetail) { meal in
            MealDetailView(meal: meal)
        }
    }

    // MARK: - Unified Floating Dock (camera in the center)

    private var floatingDock: some View {
        HStack(spacing: 0) {
            dockTabButton(index: 0, title: "วันนี้", icon: "sun.max.fill")
            dockTabButton(index: 1, title: "ประวัติ", icon: "calendar")

            cameraButton

            dockTabButton(index: 2, title: "กล้อง BLE", icon: "dot.radiowaves.left.and.right")
            dockTabButton(index: 3, title: "ตั้งค่า", icon: "gearshape.fill")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .liquidGlassDock()
    }

    private var cameraButton: some View {
        Button {
            showCaptureSourceDialog = true
        } label: {
            Image(systemName: "camera.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: 0x27A96A), KinWhyTheme.primary],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(Circle().stroke(Color.white.opacity(0.55), lineWidth: 1.5))
                .shadow(color: KinWhyTheme.primary.opacity(0.4), radius: 14, x: 0, y: 7)
        }
        .buttonStyle(DockCameraButtonStyle())
        .offset(y: -12)
        .padding(.horizontal, 6)
        .accessibilityLabel("ถ่ายจานอาหาร")
    }

    private func dockTabButton(index: Int, title: String, icon: String) -> some View {
        let active = selectedTab == index
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                selectedTab = index
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: active ? .semibold : .regular))
                    .symbolEffect(.bounce, value: active)
                    .frame(height: 20)
                Text(title)
                    .font(.system(size: 9.5, weight: active ? .bold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                if active {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.06), radius: 6, x: 0, y: 2)
                        .matchedGeometryEffect(id: "activeDockTab", in: dockNamespace)
                }
            }
            .foregroundStyle(active ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
        }
        .buttonStyle(.plain)
    }
}

private struct DockCameraButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
