import CoreBluetooth
import Foundation

enum KinWhyBLEContract {
    static let deviceNamePrefix = "KinWhy-Cam-"
    static let serviceUUID = CBUUID(string: "9a520001-7c3d-4e92-b1a0-8f4d2e6c0001")
    static let photoCharUUID = CBUUID(string: "9a520002-7c3d-4e92-b1a0-8f4d2e6c0001")
    static let ctrlCharUUID = CBUUID(string: "9a520003-7c3d-4e92-b1a0-8f4d2e6c0001")
    static let eofSequence: UInt16 = 0xFFFF
    static let maxFrameBytes = 512 * 1024
}

enum BLEConnectionState: Equatable {
    case disconnected
    case scanning
    case connecting
    case connected
    case receiving
    case bluetoothOff
    case unauthorized

    var labelTh: String {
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

    var onPhotoReceived: ((Data) -> Void)?

    private var central: CBCentralManager?
    private var pendingScan = false
    private var activePeripheral: CBPeripheral?
    private var photoChar: CBCharacteristic?
    private var ctrlChar: CBCharacteristic?

    private var frameBuffer = Data()
    private var expectedSeq: UInt16 = 0
    private var isReceivingFrame = false

    private let lastPeripheralKey = "kinwhy.ble.lastPeripheralUUID"
    private var userInitiatedDisconnect = false
    private var reconnectTask: Task<Void, Never>?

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
            lastError = "กรุณาอนุญาตสิทธิ์ Bluetooth ในการตั้งค่า iPhone"
        case .poweredOff:
            pendingScan = false
            state = .bluetoothOff
            lastError = "กรุณาเปิด Bluetooth บน iPhone"
        default:
            pendingScan = false
            lastError = "Bluetooth ยังไม่พร้อมใช้งาน"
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
        userInitiatedDisconnect = false
        lastError = nil
        resetFrameBuffer()
        state = .connecting
        activePeripheral = camera.peripheral
        camera.peripheral.delegate = self
        ensureCentral().connect(camera.peripheral, options: nil)
    }

    func disconnect() {
        stopScan()
        reconnectTask?.cancel()
        userInitiatedDisconnect = true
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
        resetFrameBuffer()
        state = .connecting
        activePeripheral = peripheral
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
    }

    func triggerRemoteCapture() {
        guard let peripheral = activePeripheral, let ctrlChar else {
            lastError = "ยังไม่พบช่องคำสั่งกล้อง (CTRL)"
            return
        }
        guard let cmd = "CAP".data(using: .utf8) else { return }
        let writeType: CBCharacteristicWriteType =
            ctrlChar.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(cmd, for: ctrlChar, type: writeType)
        lastStatusNote = "ส่งคำสั่งถ่ายภาพไปที่กล้องแล้ว"
    }

    private func cleanupConnection() {
        activePeripheral = nil
        photoChar = nil
        ctrlChar = nil
        connectedDeviceName = nil
        resetFrameBuffer()
        if central?.state == .poweredOn {
            state = .disconnected
        }
    }

    private func resetFrameBuffer() {
        frameBuffer.removeAll(keepingCapacity: false)
        expectedSeq = 0
        isReceivingFrame = false
        receivedBytes = 0
        receivedChunks = 0
    }

    private func handlePhotoPacket(_ data: Data) {
        guard data.count >= 2 else {
            resetFrameBuffer()
            lastError = "แพ็กเก็ต BLE สั้นผิดปกติ"
            if state == .receiving { state = .connected }
            return
        }

        let seq = (UInt16(data[0]) << 8) | UInt16(data[1])

        if seq == KinWhyBLEContract.eofSequence {
            guard isReceivingFrame else {
                resetFrameBuffer()
                return
            }
            guard data.count == 10 else {
                resetFrameBuffer()
                lastError = "แพ็กเก็ต EOF ความยาวไม่ถูกต้อง (\(data.count) bytes)"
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
            resetFrameBuffer()
            state = .connected

            guard completed.count == Int(expectedLength) else {
                lastError = "ขนาดภาพไม่ครบ (\(completed.count)/\(expectedLength) bytes)"
                return
            }
            guard completed.count >= 4,
                  completed[0] == 0xFF, completed[1] == 0xD8,
                  completed[completed.count - 2] == 0xFF, completed[completed.count - 1] == 0xD9 else {
                lastError = "ไฟล์ JPEG ไม่สมบูรณ์ (SOI/EOI ไม่ถูกต้อง)"
                return
            }

            let actualCRC = CRC32.compute(completed)
            guard actualCRC == expectedCRC else {
                lastError = String(format: "CRC32 ไม่ตรง (0x%08X != 0x%08X)", actualCRC, expectedCRC)
                return
            }

            lastError = nil
            lastStatusNote = "รับภาพสำเร็จ (\(completed.count) bytes)"
            onPhotoReceived?(completed)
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
            resetFrameBuffer()
            state = .connected
            lastError = "แพ็กเก็ตขาดช่วง (ได้รับ #\(seq) แต่รอ #\(exp))"
            return
        }

        let payload = data.subdata(in: 2..<data.count)
        if frameBuffer.count + payload.count > KinWhyBLEContract.maxFrameBytes {
            resetFrameBuffer()
            state = .connected
            lastError = "ขนาดภาพเกินขีดจำกัด (>\(KinWhyBLEContract.maxFrameBytes / 1024) KB)"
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
            lastStatusNote = msg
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
            guard let self else { return }
            self.userInitiatedDisconnect = false
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: self.lastPeripheralKey)
            self.connectedDeviceName = peripheral.name ?? "KinWhy-Cam"
            self.state = .connected
            peripheral.discoverServices([KinWhyBLEContract.serviceUUID])
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.cleanupConnection()
            self.lastError = error?.localizedDescription ?? "เชื่อมต่อกล้องไม่สำเร็จ"
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.cleanupConnection()
            if let error {
                self.lastError = "การเชื่อมต่อหลุด: \(error.localizedDescription)"
            }
            if !self.userInitiatedDisconnect,
               UserDefaults.standard.string(forKey: self.lastPeripheralKey) != nil {
                self.reconnectTask?.cancel()
                self.reconnectTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    self?.attemptAutoReconnectIfNeeded()
                }
            }
        }
    }
}

extension BLECameraManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let error {
                self.lastError = "ค้นหา Service ไม่สำเร็จ: \(error.localizedDescription)"
                return
            }
            for service in services where service.uuid == KinWhyBLEContract.serviceUUID {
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
            guard let self else { return }
            if let error {
                self.lastError = "ค้นหา Characteristic ไม่สำเร็จ: \(error.localizedDescription)"
                return
            }
            for ch in chars {
                if ch.uuid == KinWhyBLEContract.photoCharUUID {
                    self.photoChar = ch
                    peripheral.setNotifyValue(true, for: ch)
                } else if ch.uuid == KinWhyBLEContract.ctrlCharUUID {
                    self.ctrlChar = ch
                    if ch.properties.contains(.notify) {
                        peripheral.setNotifyValue(true, for: ch)
                    }
                }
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
            guard let self else { return }
            if uuid == KinWhyBLEContract.photoCharUUID {
                self.handlePhotoPacket(value)
            } else if uuid == KinWhyBLEContract.ctrlCharUUID {
                self.handleCtrlPacket(value)
            }
        }
    }
}
