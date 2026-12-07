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
    @State private var openCameraSheetRequested = false

    @Namespace private var dockNamespace

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                TodayView(
                    openSettingsRequested: $openDeviceRequested,
                    onTriggerCapture: { showCaptureSourceDialog = true }
                )
                .opacity(selectedTab == 0 ? 1 : 0)
                .allowsHitTesting(selectedTab == 0)
                .accessibilityHidden(selectedTab != 0)

                HistoryView()
                    .opacity(selectedTab == 1 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 1)
                    .accessibilityHidden(selectedTab != 1)

                DeviceView(openCameraSheetRequested: $openCameraSheetRequested)
                    .opacity(selectedTab == 2 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 2)
                    .accessibilityHidden(selectedTab != 2)

                SettingsView(onTriggerCapture: { showCaptureSourceDialog = true })
                    .opacity(selectedTab == 3 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 3)
                    .accessibilityHidden(selectedTab != 3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 12) {
                if let toast = store.toastMessage {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(KinWhyTheme.foreground)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule(style: .continuous).fill(KinWhyTheme.pillSurface))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                floatingDock
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: store.toastMessage)
        .sensoryFeedback(.selection, trigger: selectedTab)
        .sensoryFeedback(.success, trigger: store.meals.first?.status)
        .onChange(of: openDeviceRequested) { _, requested in
            if requested {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    selectedTab = 2
                }
                openCameraSheetRequested = true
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
            dockTabButton(index: 0, title: "วันนี้", icon: "sun")
            dockTabButton(index: 1, title: "ประวัติ", icon: "calendar")

            cameraButton

            dockTabButton(index: 2, title: "การดูแล", icon: "user-plus")
            profileDockTabButton
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .liquidGlassDock()
    }

    private var cameraButton: some View {
        Button {
            showCaptureSourceDialog = true
        } label: {
            LucideIcon("camera", size: 20)
                .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                .frame(width: 48, height: 48)
                .background(Circle().fill(KinWhyTheme.primary))
        }
        .buttonStyle(DockCameraButtonStyle())
        .padding(.horizontal, 6)
        .accessibilityLabel("ถ่ายจานอาหาร")
    }

    private var profileDockTabButton: some View {
        let active = selectedTab == 3
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                selectedTab = 3
            }
        } label: {
            VStack(spacing: 2) {
                ZStack {
                    if store.supabase.session != nil {
                        Text(store.currentUserAvatarInitial)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(KinWhyTheme.primary))
                    } else {
                        Image(systemName: "person.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(active ? KinWhyTheme.foreground : KinWhyTheme.mutedForeground)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(KinWhyTheme.pillSurface))
                    }
                }
                .padding(1)
                .overlay(
                    Circle()
                        .stroke(active ? KinWhyTheme.foreground : Color.clear, lineWidth: 1.4)
                )

                Text("โปรไฟล์")
                    .font(.system(size: 10, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? KinWhyTheme.foreground : KinWhyTheme.mutedForeground)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background {
                if active {
                    Capsule(style: .continuous)
                        .fill(KinWhyTheme.selectedPillSurface)
                        .matchedGeometryEffect(id: "activeDockTab", in: dockNamespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("โปรไฟล์")
    }

    private func dockTabButton(index: Int, title: String, icon: String) -> some View {
        let active = selectedTab == index
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                selectedTab = index
            }
        } label: {
            VStack(spacing: 2) {
                LucideIcon(icon, size: 19)
                Text(title)
                    .font(.system(size: 10, weight: active ? .bold : .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background {
                if active {
                    Capsule(style: .continuous)
                        .fill(KinWhyTheme.selectedPillSurface)
                        .matchedGeometryEffect(id: "activeDockTab", in: dockNamespace)
                }
            }
            .foregroundStyle(active ? KinWhyTheme.foreground : KinWhyTheme.mutedForeground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private struct DockCameraButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
