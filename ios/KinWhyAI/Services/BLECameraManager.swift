import CoreBluetooth
import Foundation

enum KinWhyBLEContract {
    static let deviceNamePrefix = "KinWhy-Cam-"
    static let serviceUUID = CBUUID(string: "9a520001-7c3d-4e92-b1a0-8f4d2e6c0001")
    static let photoCharUUID = CBUUID(string: "9a520002-7c3d-4e92-b1a0-8f4d2e6c0001")
    static let ctrlCharUUID = CBUUID(string: "9a520003-7c3d-4e92-b1a0-8f4d2e6c0001")
    static let metaSequence: UInt16 = 0xFFFE
    static let eofSequence: UInt16 = 0xFFFF
    static let maxFrameBytes = 512 * 1024
}

struct BLEPhotoMeta {
    let photoId: UInt32
    let timeKind: UInt8
    let fromUtc: UInt32
    let toUtc: UInt32
    let crc32Hex: String
}

private struct PendingBLEMeta {
    let photoId: UInt32
    let timeKind: UInt8
    let fromUtc: UInt32
    let toUtc: UInt32
}

enum BLEConnectionState: Equatable {
    case disconnected
    case scanning
    case connecting
    case connected
    case receiving
    case bluetoothOff
    case unauthorized

    var labelTh: String { label(L10n.current) }

    func label(_ lang: AppLanguage = L10n.current) -> String {
        if lang == .en {
            switch self {
            case .disconnected: return "Not connected"
            case .scanning: return "Searching for camera..."
            case .connecting: return "Connecting..."
            case .connected: return "Connected · Ready"
            case .receiving: return "Receiving photo..."
            case .bluetoothOff: return "Please turn on Bluetooth"
            case .unauthorized: return "Bluetooth permission denied"
            }
        }
        switch self {
        case .disconnected: return "ยังไม่ได้เชื่อมต่อ"
        case .scanning: return "กำลังค้นหากล้อง..."
        case .connecting: return "กำลังเชื่อมต่อ..."
        case .connected: return "เชื่อมต่อแล้ว · พร้อมรับภาพ"
        case .receiving: return "กำลังรับภาพจากกล้อง..."
        case .bluetoothOff: return "กรุณาเปิด Bluetooth"
        case .unauthorized: return "ไม่ได้รับสิทธิ์ Bluetooth"
        }
    }

    var isLive: Bool {
        self == .connected || self == .receiving
    }
}

struct DiscoveredCamera: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
    let peripheral: CBPeripheral

    static func == (lhs: DiscoveredCamera, rhs: DiscoveredCamera) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.rssi == rhs.rssi
    }
}

@MainActor
final class BLECameraManager: NSObject, ObservableObject {
    @Published private(set) var state: BLEConnectionState = .disconnected
    @Published private(set) var discoveredDevices: [DiscoveredCamera] = []
    @Published private(set) var connectedDeviceName: String?
    @Published private(set) var receivedBytes: Int = 0
    @Published private(set) var receivedChunks: Int = 0
    @Published private(set) var lastError: String?
    @Published private(set) var lastStatusNote: String?

    var onPhotoReceived: ((Data, Date, CaptureWindow?, Bool, BLEPhotoMeta?) -> Void)?

    private var central: CBCentralManager?
    private var pendingScan = false
    private var activePeripheral: CBPeripheral?
    private var photoChar: CBCharacteristic?
    private var ctrlChar: CBCharacteristic?

    private var frameBuffer = Data()
    private var expectedSeq: UInt16 = 0
    private var isReceivingFrame = false
    private var pendingMeta: PendingBLEMeta?
    private var pendingPhotoNotifyAfterTimeSync = false
    private var isHandshakeComplete = false
    private var timeSyncFallbackTask: Task<Void, Never>?
    private var photoNotifyFallbackTask: Task<Void, Never>?
    private var stableConnectionTask: Task<Void, Never>?

    private let lastPeripheralKey = "kinwhy.ble.lastPeripheralUUID"
    private let lastBleSeenAtKey = "kinwhy.ble.lastSeenAt"
    private var userInitiatedDisconnect = false
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempts = 0
    private let maxAutoReconnectAttempts = 3
    private let reconnectBackoffSeconds: [UInt64] = [3, 6, 12]

    private var offlineWindowStart: Date?
    private var connectedAt: Date?
    private var lastBurstPhotoAt: Date?
    private var lastManualCapAt: Date?
    private var explicitOfflineBatch = false

    private static let offlineGapSec: TimeInterval = 5 * 60
    private static let burstWindowSec: TimeInterval = 20
    private static let manualCapSuppressSec: TimeInterval = 15

    private func readLastBleSeenAt() -> Date? {
        let ts = UserDefaults.standard.double(forKey: lastBleSeenAtKey)
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    private func saveLastBleSeenAt(_ date: Date) {
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: lastBleSeenAtKey)
    }

    override init() {
        super.init()
        if UserDefaults.standard.string(forKey: lastPeripheralKey) != nil {
            _ = ensureCentral()
        }
    }

    private func ensureCentral() -> CBCentralManager {
        if let central { return central }
        let manager = CBCentralManager(delegate: self, queue: .main)
        self.central = manager
        return manager
    }

    func startScan() {
        lastError = nil
        let manager = ensureCentral()
        switch manager.state {
        case .poweredOn:
            pendingScan = false
            discoveredDevices.removeAll()
            state = .scanning
            manager.scanForPeripherals(
                withServices: [KinWhyBLEContract.serviceUUID],
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
            )
        case .unknown, .resetting:
            pendingScan = true
            state = .scanning
        case .unauthorized:
            pendingScan = false
            state = .unauthorized
            lastError = L10n.t("กรุณาอนุญาตสิทธิ์ Bluetooth ในการตั้งค่า iPhone", "Please allow Bluetooth permission in iPhone Settings.")
        case .poweredOff:
            pendingScan = false
            state = .bluetoothOff
            lastError = L10n.t("กรุณาเปิด Bluetooth บน iPhone", "Please turn on Bluetooth on your iPhone.")
        default:
            pendingScan = false
            lastError = L10n.t("Bluetooth ยังไม่พร้อมใช้งาน", "Bluetooth is not ready yet.")
        }
    }

    func stopScan() {
        pendingScan = false
        if let central, central.isScanning {
            central.stopScan()
        }
        if state == .scanning {
            state = .disconnected
        }
    }

    func connect(to camera: DiscoveredCamera) {
        stopScan()
        reconnectTask?.cancel()
        reconnectTask = nil
        stableConnectionTask?.cancel()
        stableConnectionTask = nil
        photoNotifyFallbackTask?.cancel()
        photoNotifyFallbackTask = nil
        timeSyncFallbackTask?.cancel()
        timeSyncFallbackTask = nil

        if let prev = activePeripheral, prev.identifier != camera.peripheral.identifier {
            central?.cancelPeripheralConnection(prev)
        }

        reconnectAttempts = 0
        isHandshakeComplete = false
        userInitiatedDisconnect = false
        lastError = nil
        resetFrameBuffer(clearMeta: true)
        state = .connecting
        activePeripheral = camera.peripheral
        camera.peripheral.delegate = self
        ensureCentral().connect(camera.peripheral, options: nil)
    }

    func disconnect() {
        stopScan()
        reconnectTask?.cancel()
        reconnectTask = nil
        stableConnectionTask?.cancel()
        stableConnectionTask = nil
        photoNotifyFallbackTask?.cancel()
        photoNotifyFallbackTask = nil
        reconnectAttempts = 0
        userInitiatedDisconnect = true
        if state.isLive {
            saveLastBleSeenAt(Date())
        }
        explicitOfflineBatch = false
        UserDefaults.standard.removeObject(forKey: lastPeripheralKey)
        if let peripheral = activePeripheral {
            if let photoChar {
                peripheral.setNotifyValue(false, for: photoChar)
            }
            if let ctrlChar {
                peripheral.setNotifyValue(false, for: ctrlChar)
            }
            central?.cancelPeripheralConnection(peripheral)
        }
        cleanupConnection()
    }

    private func attemptAutoReconnectIfNeeded() {
        guard !userInitiatedDisconnect,
              state == .disconnected,
              let central, central.state == .poweredOn,
              let uuidStr = UserDefaults.standard.string(forKey: lastPeripheralKey),
              let uuid = UUID(uuidString: uuidStr),
              let peripheral = central.retrievePeripherals(withIdentifiers: [uuid]).first else {
            return
        }
        lastError = nil
        isHandshakeComplete = false
        resetFrameBuffer(clearMeta: true)
        state = .connecting
        activePeripheral = peripheral
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
    }

    func triggerRemoteCapture() {
        guard activePeripheral != nil, ctrlChar != nil else {
            lastError = L10n.t("ยังไม่พบช่องคำสั่งกล้อง (CTRL)", "Camera control channel (CTRL) not found yet.")
            return
        }
        lastManualCapAt = Date()
        explicitOfflineBatch = false
        if writeCtrl("CAP") {
            lastStatusNote = L10n.t("ส่งคำสั่งถ่ายภาพไปที่กล้องแล้ว", "Capture command sent to camera.")
        }
    }

    func sendAck(photoId: UInt32, crc32Hex: String) {
        _ = writeCtrl("AK:\(photoId):\(crc32Hex.uppercased())", preferResponse: true)
    }

    @discardableResult
    private func writeCtrl(_ text: String, preferResponse: Bool = false) -> Bool {
        guard let peripheral = activePeripheral,
              peripheral.state == .connected,
              let ctrlChar,
              let data = text.data(using: .utf8) else {
            return false
        }
        let writeType: CBCharacteristicWriteType
        if preferResponse && ctrlChar.properties.contains(.write) {
            writeType = .withResponse
        } else if ctrlChar.properties.contains(.writeWithoutResponse) {
            writeType = .withoutResponse
        } else {
            writeType = .withResponse
        }
        peripheral.writeValue(data, for: ctrlChar, type: writeType)
        return true
    }

    private func completeHandshakeIfReady(for peripheral: CBPeripheral) {
        guard peripheral.identifier == activePeripheral?.identifier,
              peripheral.state == .connected,
              !isHandshakeComplete else {
            return
        }
        isHandshakeComplete = true
        photoNotifyFallbackTask?.cancel()
        photoNotifyFallbackTask = nil
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: lastPeripheralKey)

        let now = Date()
        offlineWindowStart = readLastBleSeenAt()
        connectedAt = now
        lastBurstPhotoAt = nil
        explicitOfflineBatch = false
        saveLastBleSeenAt(now)
        connectedDeviceName = peripheral.name ?? "KinWhy-Cam"
        state = .connected

        stableConnectionTask?.cancel()
        stableConnectionTask = Task { @MainActor [weak self, weak peripheral] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled,
                  let self,
                  let peripheral,
                  self.activePeripheral?.identifier == peripheral.identifier,
                  self.state.isLive else {
                return
            }
            self.reconnectAttempts = 0
        }
    }

    private func enablePhotoNotificationsIfNeeded(on peripheral: CBPeripheral) {
        pendingPhotoNotifyAfterTimeSync = false
        timeSyncFallbackTask?.cancel()
        timeSyncFallbackTask = nil
        guard peripheral.identifier == activePeripheral?.identifier,
              peripheral.state == .connected else {
            return
        }
        if let ctrlChar, ctrlChar.properties.contains(.notify), !ctrlChar.isNotifying {
            peripheral.setNotifyValue(true, for: ctrlChar)
        }
        if let photoChar, !photoChar.isNotifying {
            peripheral.setNotifyValue(true, for: photoChar)
            photoNotifyFallbackTask?.cancel()
            photoNotifyFallbackTask = Task { @MainActor [weak self, weak peripheral] in
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled,
                      let self,
                      let peripheral,
                      self.activePeripheral?.identifier == peripheral.identifier,
                      peripheral.state == .connected,
                      !self.isHandshakeComplete else {
                    return
                }
                self.completeHandshakeIfReady(for: peripheral)
            }
        } else {
            completeHandshakeIfReady(for: peripheral)
        }
    }

    private func cleanupConnection() {
        timeSyncFallbackTask?.cancel()
        timeSyncFallbackTask = nil
        photoNotifyFallbackTask?.cancel()
        photoNotifyFallbackTask = nil
        stableConnectionTask?.cancel()
        stableConnectionTask = nil
        pendingPhotoNotifyAfterTimeSync = false
        isHandshakeComplete = false
        activePeripheral = nil
        photoChar = nil
        ctrlChar = nil
        connectedDeviceName = nil
        connectedAt = nil
        resetFrameBuffer(clearMeta: true)
        if central?.state == .poweredOn {
            state = .disconnected
        }
    }

    private func resetFrameBuffer(clearMeta: Bool = false) {
        frameBuffer.removeAll(keepingCapacity: false)
        expectedSeq = 0
        isReceivingFrame = false
        receivedBytes = 0
        receivedChunks = 0
        if clearMeta {
            pendingMeta = nil
        }
    }

    private func handlePhotoPacket(_ data: Data) {
        guard data.count >= 2 else {
            resetFrameBuffer(clearMeta: true)
            lastError = L10n.t("แพ็กเก็ต BLE สั้นผิดปกติ", "BLE packet unexpectedly short.")
            if state == .receiving { state = .connected }
            return
        }

        let seq = (UInt16(data[0]) << 8) | UInt16(data[1])

        if seq == KinWhyBLEContract.metaSequence {
            resetFrameBuffer(clearMeta: true)
            if data.count >= 15 {
                let photoId =
                    (UInt32(data[2]) << 24)
                    | (UInt32(data[3]) << 16)
                    | (UInt32(data[4]) << 8)
                    | UInt32(data[5])
                let timeKind = data[6]
                let fromUtc =
                    (UInt32(data[7]) << 24)
                    | (UInt32(data[8]) << 16)
                    | (UInt32(data[9]) << 8)
                    | UInt32(data[10])
                let toUtc =
                    (UInt32(data[11]) << 24)
                    | (UInt32(data[12]) << 16)
                    | (UInt32(data[13]) << 8)
                    | UInt32(data[14])
                pendingMeta = PendingBLEMeta(
                    photoId: photoId,
                    timeKind: timeKind,
                    fromUtc: fromUtc,
                    toUtc: toUtc
                )
            }
            return
        }

        if seq == KinWhyBLEContract.eofSequence {
            guard isReceivingFrame else {
                resetFrameBuffer(clearMeta: true)
                return
            }
            guard data.count == 10 else {
                resetFrameBuffer(clearMeta: true)
                lastError = L10n.t("แพ็กเก็ต EOF ความยาวไม่ถูกต้อง (\(data.count) bytes)", "Invalid EOF packet length (\(data.count) bytes).")
                state = .connected
                return
            }

            let expectedLength =
                (UInt32(data[2]) << 24)
                | (UInt32(data[3]) << 16)
                | (UInt32(data[4]) << 8)
                | UInt32(data[5])
            let expectedCRC =
                (UInt32(data[6]) << 24)
                | (UInt32(data[7]) << 16)
                | (UInt32(data[8]) << 8)
                | UInt32(data[9])

            let completed = frameBuffer
            let metaSnapshot = pendingMeta
            resetFrameBuffer(clearMeta: true)
            state = .connected

            guard completed.count == Int(expectedLength) else {
                lastError = L10n.t("ขนาดภาพไม่ครบ (\(completed.count)/\(expectedLength) bytes)", "Incomplete photo size (\(completed.count)/\(expectedLength) bytes).")
                return
            }
            guard completed.count >= 4,
                  completed[0] == 0xFF, completed[1] == 0xD8,
                  completed[completed.count - 2] == 0xFF, completed[completed.count - 1] == 0xD9 else {
                lastError = L10n.t("ไฟล์ JPEG ไม่สมบูรณ์ (SOI/EOI ไม่ถูกต้อง)", "Incomplete JPEG file (invalid SOI/EOI).")
                return
            }

            let actualCRC = CRC32.compute(completed)
            guard actualCRC == expectedCRC else {
                lastError = L10n.t(
                    String(format: "CRC32 ไม่ตรง (0x%08X != 0x%08X)", actualCRC, expectedCRC),
                    String(format: "CRC32 mismatch (0x%08X != 0x%08X)", actualCRC, expectedCRC)
                )
                return
            }

            let crc32Hex = String(format: "%08X", actualCRC)
            let now = Date()
            saveLastBleSeenAt(now)

            var resolvedCreatedAt = now
            var window: CaptureWindow? = nil
            var needsDateConfirm = false
            var fullMeta: BLEPhotoMeta? = nil

            if let meta = metaSnapshot {
                fullMeta = BLEPhotoMeta(
                    photoId: meta.photoId,
                    timeKind: meta.timeKind,
                    fromUtc: meta.fromUtc,
                    toUtc: meta.toUtc,
                    crc32Hex: crc32Hex
                )
                if meta.timeKind == 0 && meta.fromUtc > 0 {
                    resolvedCreatedAt = Date(timeIntervalSince1970: TimeInterval(meta.fromUtc))
                } else if meta.timeKind == 1 && meta.fromUtc > 0 && meta.toUtc >= meta.fromUtc {
                    let fromDate = Date(timeIntervalSince1970: TimeInterval(meta.fromUtc))
                    let toDate = Date(timeIntervalSince1970: TimeInterval(meta.toUtc))
                    window = CaptureWindow(from: fromDate, to: toDate)
                    resolvedCreatedAt = toDate
                    needsDateConfirm = NutritionEngine.thaiDateKey(fromDate) != NutritionEngine.thaiDateKey(toDate)
                } else {
                    if let winStart = offlineWindowStart, winStart <= now {
                        window = CaptureWindow(from: winStart, to: now)
                    }
                    needsDateConfirm = offlineWindowStart.map {
                        NutritionEngine.thaiDateKey($0) != NutritionEngine.thaiDateKey(now)
                    } ?? true
                }
            } else if let winStart = offlineWindowStart,
                      let winEnd = connectedAt,
                      winEnd.timeIntervalSince(winStart) >= Self.offlineGapSec {
                let manualSuppress =
                    lastManualCapAt.map { now.timeIntervalSince($0) <= Self.manualCapSuppressSec } ?? false
                let withinBurst =
                    now.timeIntervalSince(winEnd) <= Self.burstWindowSec
                    || (lastBurstPhotoAt.map { now.timeIntervalSince($0) <= Self.burstWindowSec } ?? false)
                if explicitOfflineBatch || (!manualSuppress && withinBurst) {
                    window = CaptureWindow(from: winStart, to: winEnd)
                    lastBurstPhotoAt = now
                    needsDateConfirm = NutritionEngine.thaiDateKey(winStart) != NutritionEngine.thaiDateKey(winEnd)
                }
            }

            lastError = nil
            lastStatusNote = L10n.t("รับภาพสำเร็จ (\(completed.count) bytes)", "Photo received (\(completed.count) bytes)")
            onPhotoReceived?(completed, resolvedCreatedAt, window, needsDateConfirm, fullMeta)
            return
        }

        if seq == 0 {
            frameBuffer = Data()
            expectedSeq = 0
            isReceivingFrame = true
            receivedBytes = 0
            receivedChunks = 0
            lastError = nil
            state = .receiving
        }

        guard isReceivingFrame, seq == expectedSeq else {
            let exp = expectedSeq
            resetFrameBuffer(clearMeta: true)
            state = .connected
            lastError = L10n.t("แพ็กเก็ตขาดช่วง (ได้รับ #\(seq) แต่รอ #\(exp))", "Missing BLE packet (got #\(seq), expected #\(exp)).")
            return
        }

        let payload = data.subdata(in: 2..<data.count)
        if frameBuffer.count + payload.count > KinWhyBLEContract.maxFrameBytes {
            resetFrameBuffer(clearMeta: true)
            state = .connected
            lastError = L10n.t("ขนาดภาพเกินขีดจำกัด (>\(KinWhyBLEContract.maxFrameBytes / 1024) KB)", "Photo size exceeded limit (>\(KinWhyBLEContract.maxFrameBytes / 1024) KB).")
            return
        }
        frameBuffer.append(payload)
        expectedSeq &+= 1
        receivedBytes = frameBuffer.count
        receivedChunks += 1
    }

    private func handleCtrlPacket(_ data: Data) {
        if let msg = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !msg.isEmpty {
            let upper = msg.uppercased()
            if upper == "SYNC_START" || upper == "OFFLINE" || upper == "BATCH" {
                explicitOfflineBatch = true
            } else if upper == "SYNC_END" || upper == "LIVE" {
                explicitOfflineBatch = false
            } else {
                lastStatusNote = msg
            }
        }
    }
}

extension BLECameraManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch central.state {
            case .poweredOn:
                if self.pendingScan {
                    self.pendingScan = false
                    self.startScan()
                } else {
                    if self.state == .bluetoothOff || self.state == .unauthorized {
                        self.state = .disconnected
                    }
                    self.attemptAutoReconnectIfNeeded()
                }
            case .poweredOff:
                self.pendingScan = false
                self.cleanupConnection()
                self.state = .bluetoothOff
            case .unauthorized:
                self.pendingScan = false
                self.cleanupConnection()
                self.state = .unauthorized
            default:
                break
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? ""
        let rssiVal = RSSI.intValue
        Task { @MainActor [weak self] in
            guard let self else { return }
            let displayName = advName.isEmpty ? "KinWhy-Cam" : advName
            let item = DiscoveredCamera(
                id: peripheral.identifier,
                name: displayName,
                rssi: rssiVal,
                peripheral: peripheral
            )
            if let idx = self.discoveredDevices.firstIndex(where: { $0.id == item.id }) {
                self.discoveredDevices[idx] = item
            } else {
                self.discoveredDevices.append(item)
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor [weak self] in
            guard let self,
                  peripheral.identifier == self.activePeripheral?.identifier else {
                return
            }
            self.userInitiatedDisconnect = false
            self.isHandshakeComplete = false
            self.connectedDeviceName = peripheral.name ?? "KinWhy-Cam"
            self.state = .connecting
            peripheral.discoverServices([KinWhyBLEContract.serviceUUID])
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            guard let self,
                  peripheral.identifier == self.activePeripheral?.identifier else {
                return
            }
            let wasHandshakeDone = self.isHandshakeComplete
            let livedSeconds = self.connectedAt.map { Date().timeIntervalSince($0) } ?? 0
            if self.state.isLive {
                self.saveLastBleSeenAt(Date())
            }
            self.explicitOfflineBatch = false
            self.cleanupConnection()
            self.lastError = error?.localizedDescription ?? L10n.t("เชื่อมต่อกล้องไม่สำเร็จ", "Failed to connect to camera.")
            self.scheduleAutoReconnectIfNeeded(wasHandshakeDone: wasHandshakeDone, livedSeconds: livedSeconds)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            guard let self,
                  peripheral.identifier == self.activePeripheral?.identifier else {
                return
            }
            let wasHandshakeDone = self.isHandshakeComplete
            let livedSeconds = self.connectedAt.map { Date().timeIntervalSince($0) } ?? 0
            if self.state.isLive {
                self.saveLastBleSeenAt(Date())
            }
            self.explicitOfflineBatch = false
            self.cleanupConnection()
            if let error {
                self.lastError = L10n.t("การเชื่อมต่อหลุด: \(error.localizedDescription)", "Disconnected: \(error.localizedDescription)")
            }
            self.scheduleAutoReconnectIfNeeded(wasHandshakeDone: wasHandshakeDone, livedSeconds: livedSeconds)
        }
    }

    private func scheduleAutoReconnectIfNeeded(wasHandshakeDone: Bool, livedSeconds: TimeInterval) {
        guard !userInitiatedDisconnect,
              UserDefaults.standard.string(forKey: lastPeripheralKey) != nil else {
            return
        }
        reconnectAttempts += 1
        if reconnectAttempts > maxAutoReconnectAttempts {
            lastError = L10n.t(
                "การเชื่อมต่อกล้องหลุดซ้ำ กรุณาตรวจสอบแบตหรือระยะกล้องแล้วกดเชื่อมต่อใหม่",
                "Camera disconnected repeatedly. Check battery/range and reconnect."
            )
            return
        }
        let baseDelay = reconnectBackoffSeconds[min(reconnectAttempts - 1, reconnectBackoffSeconds.count - 1)]
        let delaySec = (!wasHandshakeDone || livedSeconds < 3.0) ? max(4, baseDelay) : baseDelay
        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delaySec))
            guard !Task.isCancelled else { return }
            self?.attemptAutoReconnectIfNeeded()
        }
    }
}

extension BLECameraManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        Task { @MainActor [weak self] in
            guard let self,
                  peripheral.identifier == self.activePeripheral?.identifier else {
                return
            }
            if let error {
                self.lastError = L10n.t("ค้นหา Service ไม่สำเร็จ: \(error.localizedDescription)", "Service discovery failed: \(error.localizedDescription)")
                self.central?.cancelPeripheralConnection(peripheral)
                return
            }
            let matching = services.filter { $0.uuid == KinWhyBLEContract.serviceUUID }
            guard !matching.isEmpty else {
                self.lastError = L10n.t("ไม่พบ Service ของกล้อง KinWhy", "KinWhy camera BLE service not found.")
                self.central?.cancelPeripheralConnection(peripheral)
                return
            }
            for service in matching {
                peripheral.discoverCharacteristics(
                    [KinWhyBLEContract.photoCharUUID, KinWhyBLEContract.ctrlCharUUID],
                    for: service
                )
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        let chars = service.characteristics ?? []
        Task { @MainActor [weak self] in
            guard let self,
                  peripheral.identifier == self.activePeripheral?.identifier,
                  peripheral.state == .connected else {
                return
            }
            if let error {
                self.lastError = L10n.t("ค้นหา Characteristic ไม่สำเร็จ: \(error.localizedDescription)", "Characteristic discovery failed: \(error.localizedDescription)")
                self.central?.cancelPeripheralConnection(peripheral)
                return
            }
            for ch in chars {
                if ch.uuid == KinWhyBLEContract.photoCharUUID {
                    self.photoChar = ch
                } else if ch.uuid == KinWhyBLEContract.ctrlCharUUID {
                    self.ctrlChar = ch
                }
            }

            if let ctrlChar = self.ctrlChar {
                let unixUtc = Int(Date().timeIntervalSince1970)
                if ctrlChar.properties.contains(.write) {
                    self.pendingPhotoNotifyAfterTimeSync = true
                    _ = self.writeCtrl("TM:\(unixUtc)", preferResponse: true)
                    self.timeSyncFallbackTask?.cancel()
                    self.timeSyncFallbackTask = Task { @MainActor [weak self, weak peripheral] in
                        try? await Task.sleep(for: .milliseconds(600))
                        guard !Task.isCancelled, let self, let peripheral else { return }
                        if self.pendingPhotoNotifyAfterTimeSync {
                            self.enablePhotoNotificationsIfNeeded(on: peripheral)
                        }
                    }
                } else if ctrlChar.properties.contains(.writeWithoutResponse) {
                    _ = self.writeCtrl("TM:\(unixUtc)", preferResponse: false)
                    self.enablePhotoNotificationsIfNeeded(on: peripheral)
                } else {
                    self.enablePhotoNotificationsIfNeeded(on: peripheral)
                }
            } else {
                self.enablePhotoNotificationsIfNeeded(on: peripheral)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let uuid = characteristic.uuid
        Task { @MainActor [weak self] in
            guard let self,
                  peripheral.identifier == self.activePeripheral?.identifier else {
                return
            }
            if uuid == KinWhyBLEContract.ctrlCharUUID && self.pendingPhotoNotifyAfterTimeSync {
                self.enablePhotoNotificationsIfNeeded(on: peripheral)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let uuid = characteristic.uuid
        let isNotifying = characteristic.isNotifying
        Task { @MainActor [weak self] in
            guard let self,
                  peripheral.identifier == self.activePeripheral?.identifier else {
                return
            }
            guard uuid == KinWhyBLEContract.photoCharUUID else { return }
            if let error {
                self.lastError = L10n.t("เปิดรับแจ้งเตือนภาพไม่สำเร็จ: \(error.localizedDescription)", "Failed to enable photo notifications: \(error.localizedDescription)")
                self.central?.cancelPeripheralConnection(peripheral)
            } else if isNotifying {
                self.photoNotifyFallbackTask?.cancel()
                self.photoNotifyFallbackTask = nil
                self.completeHandshakeIfReady(for: peripheral)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil, let value = characteristic.value else { return }
        let uuid = characteristic.uuid
        Task { @MainActor [weak self] in
            guard let self,
                  peripheral.identifier == self.activePeripheral?.identifier else {
                return
            }
            if uuid == KinWhyBLEContract.photoCharUUID {
                self.handlePhotoPacket(value)
            } else if uuid == KinWhyBLEContract.ctrlCharUUID {
                self.handleCtrlPacket(value)
            }
        }
    }
}
