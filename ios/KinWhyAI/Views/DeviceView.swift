import SwiftUI

struct DeviceView: View {
    @EnvironmentObject private var store: AppStore
    @State private var pulse = false

    private var isActive: Bool {
        store.ble.state == .scanning || store.ble.state.isLive || store.ble.state == .connecting
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("กล้องห้อยคอ")
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(KinWhyTheme.foreground)
                        Text("เชื่อมต่อผ่าน Bluetooth LE")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    radarHero

                    controlsCard

                    if !store.ble.discoveredDevices.isEmpty && !store.ble.state.isLive {
                        discoveredCard
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 120)
            }
            .background(KinWhyBackdrop())
            .navigationBarHidden(true)
        }
    }

    // MARK: - Radar Hero

    private var radarHero: some View {
        ZStack {
            if isActive {
                pulseRing(delay: 0)
                pulseRing(delay: 0.7)
                pulseRing(delay: 1.4)
            }

            Circle()
                .fill(.ultraThinMaterial)
                .overlay(Circle().fill(Color.white.opacity(0.6)))
                .overlay(Circle().stroke(KinWhyTheme.specularStroke, lineWidth: 1.2))
                .frame(width: 104, height: 104)
                .shadow(color: KinWhyTheme.primary.opacity(isActive ? 0.25 : 0.08), radius: 18, x: 0, y: 8)

            Image(systemName: store.ble.state.isLive ? "camera.aperture" : "dot.radiowaves.left.and.right")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(store.ble.state.isLive ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: store.ble.state == .scanning)
        }
        .frame(height: 220)
        .frame(maxWidth: .infinity)
        .onAppear {
            pulse = false
            withAnimation(.easeOut(duration: 2.1).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
    }

    private func pulseRing(delay: Double) -> some View {
        Circle()
            .stroke(KinWhyTheme.primary.opacity(pulse ? 0 : 0.35), lineWidth: 2)
            .frame(width: pulse ? 220 : 104, height: pulse ? 220 : 104)
            .animation(
                .easeOut(duration: 2.1).repeatForever(autoreverses: false).delay(delay),
                value: pulse
            )
    }

    // MARK: - Controls

    private var controlsCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Circle()
                    .fill(store.ble.state.isLive ? KinWhyTheme.good : Color.black.opacity(0.15))
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.ble.connectedDeviceName ?? "ยังไม่ได้เชื่อมกล้อง")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(KinWhyTheme.foreground)
                    Text(store.ble.state.labelTh)
                        .font(.caption)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
                Spacer()
            }

            if store.ble.state == .receiving {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView()
                        .tint(KinWhyTheme.primary)
                    Text("กำลังรับภาพ \(store.ble.receivedBytes / 1024) KB")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(KinWhyTheme.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let err = store.ble.lastError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.destructive)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if store.ble.state.isLive {
                HStack(spacing: 10) {
                    Button {
                        store.ble.triggerRemoteCapture()
                    } label: {
                        Label("ถ่ายภาพ", systemImage: "camera.shutter.button")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Capsule().fill(KinWhyTheme.primary))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.ble.disconnect()
                    } label: {
                        Text("ตัดการเชื่อมต่อ")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 13)
                            .background(Capsule().fill(Color.white.opacity(0.75)))
                            .foregroundStyle(KinWhyTheme.foreground)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Button {
                    if store.ble.state == .scanning {
                        store.ble.stopScan()
                    } else {
                        store.ble.startScan()
                    }
                } label: {
                    Label(
                        store.ble.state == .scanning ? "หยุดค้นหา" : "ค้นหากล้อง",
                        systemImage: store.ble.state == .scanning ? "stop.fill" : "magnifyingglass"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Capsule().fill(KinWhyTheme.primary))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .glassPanel(cornerRadius: 26, padding: 18)
    }

    private var discoveredCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.ble.discoveredDevices.enumerated()), id: \.element.id) { idx, cam in
                Button {
                    store.ble.connect(to: cam)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "camera.fill")
                            .font(.subheadline)
                            .foregroundStyle(KinWhyTheme.primary)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(KinWhyTheme.accent))
                        Text(cam.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(KinWhyTheme.foreground)
                        Spacer()
                        Text("เชื่อมต่อ")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(KinWhyTheme.primary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if idx < store.ble.discoveredDevices.count - 1 {
                    Divider().padding(.leading, 56)
                }
            }
        }
        .ceramicCard(cornerRadius: 24, padding: 2)
    }
}
