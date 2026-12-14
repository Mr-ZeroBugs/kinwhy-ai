"use client";

import { Capacitor } from "@capacitor/core";
import { BleClient, ConnectionPriority } from "@capacitor-community/bluetooth-le";
import { encodeOverviewPackets, type BleOverviewSummary } from "./ble-overview";

// SSR-safe Web Bluetooth + Capacitor Native BLE receiver matching the locked ESP32-S3 GATT contract (docs/WEARABLE_BLE_ARCHITECTURE.md).

export const KINWHY_SERVICE_UUID = "9a520001-7c3d-4e92-b1a0-8f4d2e6c0001";
export const PHOTO_CHAR_UUID = "9a520002-7c3d-4e92-b1a0-8f4d2e6c0001";
export const CTRL_CHAR_UUID = "9a520003-7c3d-4e92-b1a0-8f4d2e6c0001";

const MAX_FRAME_BYTES = 512 * 1024;

export type BleConnectionState = "disconnected" | "scanning" | "connecting" | "connected" | "receiving";

export type BleTimeKind = 0 | 1 | 2;

export interface BlePhotoMeta {
  photoId: number;
  timeKind: BleTimeKind;
  fromUtc: number;
  toUtc: number;
  crc32Hex: string;
}

interface PendingBleMeta {
  photoId: number;
  timeKind: BleTimeKind;
  fromUtc: number;
  toUtc: number;
}

interface BleCharLike {
  value?: DataView | null;
  addEventListener: (type: string, cb: (ev: Event) => void) => void;
  removeEventListener: (type: string, cb: (ev: Event) => void) => void;
  startNotifications: () => Promise<BleCharLike>;
  stopNotifications: () => Promise<BleCharLike>;
  writeValueWithoutResponse: (data: BufferSource) => Promise<void>;
  writeValueWithResponse?: (data: BufferSource) => Promise<void>;
  writeValue: (data: BufferSource) => Promise<void>;
}

interface BleDeviceLike {
  name?: string;
  gatt?: {
    connected: boolean;
    connect: () => Promise<{
      getPrimaryService: (uuid: string) => Promise<{
        getCharacteristic: (uuid: string) => Promise<BleCharLike>;
      }>;
    }>;
    disconnect: () => void;
  };
  addEventListener: (type: string, cb: () => void) => void;
}

export interface BleCallbacks {
  onState: (state: BleConnectionState, deviceName?: string | null) => void;
  onProgress: (receivedBytes: number) => void;
  onPhoto: (jpegBlob: Blob, meta?: BlePhotoMeta) => void;
  onCtrlMessage?: (msg: string) => void;
  onError: (message: string) => void;
}

const CRC_TABLE = (() => {
  const tbl = new Uint32Array(256);
  for (let i = 0; i < 256; i++) {
    let c = i;
    for (let k = 0; k < 8; k++) {
      c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    tbl[i] = c >>> 0;
  }
  return tbl;
})();

export function crc32(bytes: Uint8Array): number {
  let c = 0xffffffff;
  for (let i = 0; i < bytes.length; i++) {
    c = CRC_TABLE[(c ^ bytes[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function isNativePlatform(): boolean {
  return typeof window !== "undefined" && Capacitor.isNativePlatform();
}

export function isWebBluetoothSupported(): boolean {
  if (typeof window === "undefined") return false;
  if (isNativePlatform()) return true;
  return typeof navigator !== "undefined" && "bluetooth" in navigator;
}

export const isBleSupported = isWebBluetoothSupported;

export class WebBleCameraClient {
  private device: BleDeviceLike | null = null;
  private photoChar: BleCharLike | null = null;
  private ctrlChar: BleCharLike | null = null;
  private nativeDeviceId: string | null = null;
  private nativeDeviceName: string | null = null;
  private isConnecting = false;
  private connectionEpoch = 0;
  private tmAccepted = false;
  private overviewBatch = 0;
  private ctrlQueue: Promise<unknown> = Promise.resolve();
  private callbacks: BleCallbacks;

  private chunks: Uint8Array[] = [];
  private receivedLen = 0;
  private expectedSeq = 0;
  private receiving = false;
  private pendingMeta: PendingBleMeta | null = null;
  private lastProgressAt = 0;

  constructor(callbacks: BleCallbacks) {
    this.callbacks = callbacks;
  }

  getConnectionEpoch(): number {
    return this.connectionEpoch;
  }

  private enqueueCtrl<T>(epoch: number, fn: () => Promise<T>): Promise<T> {
    const run = this.ctrlQueue.then(async () => {
      if (epoch !== this.connectionEpoch) {
        throw new Error("BLE connection closed");
      }
      return fn();
    });
    this.ctrlQueue = run.catch(() => {});
    return run;
  }

  private resetFrame(clearMeta = false) {
    this.chunks = [];
    this.receivedLen = 0;
    this.expectedSeq = 0;
    this.receiving = false;
    this.lastProgressAt = 0;
    if (clearMeta) {
      this.pendingMeta = null;
    }
  }

  private handleNotificationDataView(dv: DataView | null | undefined, deviceName: string | null) {
    if (!dv || dv.byteLength < 2) return;

    const bytes = new Uint8Array(dv.buffer, dv.byteOffset, dv.byteLength);
    const seq = (bytes[0] << 8) | bytes[1];

    // Optional BLE v2 header packet: 0xFFFE + uint32BE photoId + uint8 timeKind + uint32BE fromUtc + uint32BE toUtc (15 bytes)
    if (seq === 0xfffe) {
      this.resetFrame(true);
      if (bytes.byteLength >= 15) {
        const photoId =
          ((bytes[2] << 24) | (bytes[3] << 16) | (bytes[4] << 8) | bytes[5]) >>> 0;
        const rawKind = bytes[6];
        const timeKind: BleTimeKind = rawKind === 0 || rawKind === 1 || rawKind === 2 ? rawKind : 2;
        const fromUtc =
          ((bytes[7] << 24) | (bytes[8] << 16) | (bytes[9] << 8) | bytes[10]) >>> 0;
        const toUtc =
          ((bytes[11] << 24) | (bytes[12] << 16) | (bytes[13] << 8) | bytes[14]) >>> 0;
        this.pendingMeta = { photoId, timeKind, fromUtc, toUtc };
      }
      return;
    }

    // EOF marker: 0xFFFF + uint32 totalLen + uint32 crc32 (10 bytes total)
    if (seq === 0xffff) {
      if (!this.receiving || bytes.byteLength < 10) {
        this.resetFrame(true);
        this.callbacks.onState("connected", deviceName);
        this.callbacks.onError("ข้อมูลจบเฟรมภาพไม่สมบูรณ์");
        return;
      }

      const expectedLen =
        ((bytes[2] << 24) | (bytes[3] << 16) | (bytes[4] << 8) | bytes[5]) >>> 0;
      const expectedCrc =
        ((bytes[6] << 24) | (bytes[7] << 16) | (bytes[8] << 8) | bytes[9]) >>> 0;

      const joined = new Uint8Array(this.receivedLen);
      let off = 0;
      for (const ch of this.chunks) {
        joined.set(ch, off);
        off += ch.length;
      }

      const metaSnapshot = this.pendingMeta;
      this.resetFrame(true);
      this.callbacks.onState("connected", deviceName);

      if (joined.length !== expectedLen) {
        this.callbacks.onError("จำนวนไบต์ภาพไม่ครบ กรุณาลองถ่ายใหม่");
        return;
      }
      if (
        joined.length < 4 ||
        joined[0] !== 0xff ||
        joined[1] !== 0xd8 ||
        joined[joined.length - 2] !== 0xff ||
        joined[joined.length - 1] !== 0xd9
      ) {
        this.callbacks.onError("ไฟล์ภาพ JPEG เสียหาย");
        return;
      }
      const actualCrc = crc32(joined);
      if (actualCrc !== expectedCrc) {
        this.callbacks.onError("ตรวจสอบ CRC32 ไม่ผ่าน (สัญญาณ BLE ขาดช่วง)");
        return;
      }

      const crc32Hex = actualCrc.toString(16).toUpperCase().padStart(8, "0");
      const fullMeta: BlePhotoMeta | undefined = metaSnapshot
        ? { ...metaSnapshot, crc32Hex }
        : undefined;
      this.callbacks.onPhoto(new Blob([joined], { type: "image/jpeg" }), fullMeta);
      return;
    }

    if (seq === 0) {
      this.resetFrame(false);
      this.receiving = true;
      this.callbacks.onState("receiving", deviceName);
    }
    if (!this.receiving) return;

    if (seq !== this.expectedSeq) {
      this.resetFrame(true);
      this.callbacks.onState("connected", deviceName);
      this.callbacks.onError("แพ็กเก็ตภาพขาดช่วงระหว่างส่งผ่าน BLE");
      return;
    }

    const payload = bytes.slice(2);
    if (this.receivedLen + payload.length > MAX_FRAME_BYTES) {
      this.resetFrame(true);
      this.callbacks.onState("connected", deviceName);
      this.callbacks.onError("ขนาดภาพเกินขีดจำกัด BLE กรุณาลองใหม่");
      return;
    }

    this.chunks.push(payload);
    this.receivedLen += payload.length;
    this.expectedSeq += 1;
    const now = Date.now();
    if (now - this.lastProgressAt >= 150) {
      this.lastProgressAt = now;
      this.callbacks.onProgress(this.receivedLen);
    }
  }

  private onPhotoNotification = (event: Event) => {
    const target = event.target as unknown as BleCharLike | null;
    this.handleNotificationDataView(target?.value, this.device?.name ?? null);
  };

  private handleCtrlDataView(dv: DataView | null | undefined) {
    if (!dv || dv.byteLength === 0) return;
    const bytes = new Uint8Array(dv.buffer, dv.byteOffset, dv.byteLength);
    const msg = new TextDecoder().decode(bytes).trim();
    if (msg) {
      this.callbacks.onCtrlMessage?.(msg);
    }
  }

  private onCtrlNotification = (event: Event) => {
    const target = event.target as unknown as BleCharLike | null;
    this.handleCtrlDataView(target?.value);
  };

  async connect(): Promise<void> {
    if (this.isConnecting || this.device?.gatt?.connected || this.nativeDeviceId) {
      return;
    }
    this.isConnecting = true;
    const epoch = ++this.connectionEpoch;
    this.tmAccepted = false;
    try {
      if (isNativePlatform()) {
        await this.connectNative(epoch);
        return;
      }

      if (!isWebBluetoothSupported()) {
        this.callbacks.onError("เบราว์เซอร์นี้ไม่รองรับ Web Bluetooth — ใช้ Chrome บน Android/Desktop หรือแอป KinWhy AI");
        return;
      }

      try {
        this.callbacks.onState("scanning", null);
        const nav = navigator as unknown as {
          bluetooth: {
            requestDevice: (opts: {
              filters: { namePrefix?: string; services?: string[] }[];
              optionalServices?: string[];
            }) => Promise<BleDeviceLike>;
          };
        };
        const dev = await nav.bluetooth.requestDevice({
          filters: [{ namePrefix: "KinWhy-Cam-" }, { services: [KINWHY_SERVICE_UUID] }],
          optionalServices: [KINWHY_SERVICE_UUID],
        });

        this.device = dev;
        this.callbacks.onState("connecting", dev.name ?? null);

        dev.addEventListener("gattserverdisconnected", () => {
          if (this.device !== dev) return;
          this.connectionEpoch += 1;
          this.tmAccepted = false;
          this.resetFrame(true);
          this.photoChar = null;
          this.ctrlChar = null;
          this.callbacks.onState("disconnected", null);
        });

        const server = await dev.gatt?.connect();
        if (!server) throw new Error("เชื่อมต่อ GATT ไม่สำเร็จ");
        const service = await server.getPrimaryService(KINWHY_SERVICE_UUID);

        // Step 1: Acquire CTRL first, send Unix UTC time (TM:<sec>) BEFORE subscribing to PHOTO notify.
        const ctrlChar = await service.getCharacteristic(CTRL_CHAR_UUID);
        this.ctrlChar = ctrlChar;
        await this.sendTimeSync(epoch);
        ctrlChar.addEventListener("characteristicvaluechanged", this.onCtrlNotification);
        await ctrlChar.startNotifications().catch(() => {});

        if (epoch !== this.connectionEpoch) {
          throw new Error("อุปกรณ์ตัดการเชื่อมต่อระหว่างตั้งค่า");
        }

        // Step 2: Subscribe to PHOTO notifications after TM time sync completes.
        const photoChar = await service.getCharacteristic(PHOTO_CHAR_UUID);
        photoChar.addEventListener("characteristicvaluechanged", this.onPhotoNotification);
        await photoChar.startNotifications();
        this.photoChar = photoChar;

        if (epoch !== this.connectionEpoch) {
          throw new Error("อุปกรณ์ตัดการเชื่อมต่อระหว่างตั้งค่า");
        }

        this.callbacks.onState("connected", dev.name ?? "KinWhy-Cam");
      } catch (err) {
        this.connectionEpoch += 1;
        this.tmAccepted = false;
        this.photoChar = null;
        this.ctrlChar = null;
        if (this.device?.gatt?.connected) {
          this.device.gatt.disconnect();
        }
        this.device = null;
        const msg = err instanceof Error ? err.message : String(err);
        this.callbacks.onState("disconnected", null);
        if (!/cancel/i.test(msg)) {
          this.callbacks.onError(`เชื่อมกล้อง BLE ไม่สำเร็จ: ${msg}`);
        }
      }
    } finally {
      this.isConnecting = false;
    }
  }

  private async connectNative(epoch: number): Promise<void> {
    try {
      this.callbacks.onState("scanning", null);
      await BleClient.initialize({ androidNeverForLocation: true });

      const dev = await BleClient.requestDevice({
        services: [KINWHY_SERVICE_UUID],
      });

      const devName = dev.name ?? "KinWhy-Cam";
      this.nativeDeviceId = dev.deviceId;
      this.nativeDeviceName = devName;
      this.callbacks.onState("connecting", devName);

      let disconnectedDuringConnect = false;
      await BleClient.connect(dev.deviceId, () => {
        disconnectedDuringConnect = true;
        if (this.nativeDeviceId !== dev.deviceId) return;
        this.connectionEpoch += 1;
        this.tmAccepted = false;
        this.resetFrame(true);
        this.nativeDeviceId = null;
        this.nativeDeviceName = null;
        this.callbacks.onState("disconnected", null);
      });

      const ensureStillConnected = () => {
        if (
          disconnectedDuringConnect ||
          this.nativeDeviceId !== dev.deviceId ||
          epoch !== this.connectionEpoch
        ) {
          throw new Error("อุปกรณ์ตัดการเชื่อมต่อระหว่างตั้งค่า");
        }
      };

      ensureStillConnected();
      await BleClient.requestConnectionPriority(
        dev.deviceId,
        ConnectionPriority.CONNECTION_PRIORITY_HIGH,
      ).catch(() => {});

      await new Promise((r) => setTimeout(r, 150));
      ensureStillConnected();

      // Step 1: Send Unix UTC time (TM:<sec>) on CTRL BEFORE enabling PHOTO notifications.
      await this.sendTimeSync(epoch);
      ensureStillConnected();

      await BleClient.startNotifications(
        dev.deviceId,
        KINWHY_SERVICE_UUID,
        CTRL_CHAR_UUID,
        (dv) => this.handleCtrlDataView(dv),
      ).catch(() => {});
      ensureStillConnected();

      // Step 2: Enable PHOTO notifications after TM has been written.
      await BleClient.startNotifications(
        dev.deviceId,
        KINWHY_SERVICE_UUID,
        PHOTO_CHAR_UUID,
        (dv) => this.handleNotificationDataView(dv, this.nativeDeviceName),
      );
      ensureStillConnected();

      this.callbacks.onState("connected", devName);
    } catch (err) {
      this.connectionEpoch += 1;
      this.tmAccepted = false;
      const partialId = this.nativeDeviceId;
      this.nativeDeviceId = null;
      this.nativeDeviceName = null;
      this.resetFrame(true);
      if (partialId) {
        await BleClient.disconnect(partialId).catch(() => {});
      }
      this.callbacks.onState("disconnected", null);
      const msg = err instanceof Error ? err.message : String(err);
      if (!/cancel|dismiss/i.test(msg)) {
        this.callbacks.onError(`เชื่อมกล้อง BLE ไม่สำเร็จ: ${msg}`);
      }
    }
  }

  private async writeRawCtrlBytesNow(bytes: Uint8Array, preferResponse = true): Promise<boolean> {
    if (isNativePlatform()) {
      if (!this.nativeDeviceId) return false;
      const dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
      if (preferResponse) {
        try {
          await BleClient.write(this.nativeDeviceId, KINWHY_SERVICE_UUID, CTRL_CHAR_UUID, dv);
          return true;
        } catch {
          try {
            await BleClient.writeWithoutResponse(
              this.nativeDeviceId,
              KINWHY_SERVICE_UUID,
              CTRL_CHAR_UUID,
              dv,
            );
            return true;
          } catch {
            return false;
          }
        }
      }
      try {
        await BleClient.writeWithoutResponse(
          this.nativeDeviceId,
          KINWHY_SERVICE_UUID,
          CTRL_CHAR_UUID,
          dv,
        );
        return true;
      } catch {
        return false;
      }
    }

    if (!this.ctrlChar) return false;
    const payload = new Uint8Array(bytes);
    if (preferResponse) {
      try {
        if (this.ctrlChar.writeValueWithResponse) {
          await this.ctrlChar.writeValueWithResponse(payload);
        } else {
          await this.ctrlChar.writeValue(payload);
        }
        return true;
      } catch {
        try {
          await this.ctrlChar.writeValueWithoutResponse(payload);
          return true;
        } catch {
          return false;
        }
      }
    }
    try {
      await this.ctrlChar.writeValueWithoutResponse(payload);
      return true;
    } catch {
      return false;
    }
  }

  private async writeCtrlText(text: string, preferResponse = true): Promise<boolean> {
    const epoch = this.connectionEpoch;
    const bytes = new TextEncoder().encode(text);
    return this.enqueueCtrl(epoch, () => this.writeRawCtrlBytesNow(bytes, preferResponse)).catch(
      () => false,
    );
  }

  private async sendTimeSync(epoch: number): Promise<void> {
    const writeOnce = async () => {
      const unixUtc = Math.floor(Date.now() / 1000);
      const bytes = new TextEncoder().encode(`TM:${unixUtc}`);
      return this.enqueueCtrl(epoch, () => this.writeRawCtrlBytesNow(bytes, true)).catch(
        () => false,
      );
    };

    let ok = await writeOnce();
    if (!ok && epoch === this.connectionEpoch) {
      await new Promise((r) => setTimeout(r, 150));
      if (epoch === this.connectionEpoch) {
        ok = await writeOnce();
      }
    }
    if (!ok || epoch !== this.connectionEpoch) {
      throw new Error("ซิงก์เวลา TM ไม่สำเร็จ");
    }
    this.tmAccepted = true;
  }

  async sendOverview(
    summary: BleOverviewSummary | null,
    endDate: number,
    days: boolean[],
  ): Promise<boolean> {
    const epoch = this.connectionEpoch;
    const connected = isNativePlatform()
      ? Boolean(this.nativeDeviceId)
      : Boolean(this.ctrlChar && this.device?.gatt?.connected);
    if (!connected || !this.tmAccepted) return false;

    const batch = (this.overviewBatch % 65535) + 1;
    this.overviewBatch = batch;
    const [ov, wk] = encodeOverviewPackets(batch, summary, endDate, days);

    return this.enqueueCtrl(epoch, async () => {
      if (!this.tmAccepted || epoch !== this.connectionEpoch) return false;
      const okOv = await this.writeRawCtrlBytesNow(ov, true);
      if (!okOv || epoch !== this.connectionEpoch) return false;
      const okWk = await this.writeRawCtrlBytesNow(wk, true);
      return okWk && epoch === this.connectionEpoch;
    }).catch(() => false);
  }

  async sendAck(photoId: number, crc32Hex: string): Promise<void> {
    const ok = await this.writeCtrlText(`AK:${photoId}:${crc32Hex.toUpperCase()}`, true);
    if (!ok) {
      // Best-effort ack if CTRL disconnect races with capture cleanup.
    }
  }

  async triggerCapture(): Promise<void> {
    if ((isNativePlatform() && !this.nativeDeviceId) || (!isNativePlatform() && !this.ctrlChar)) {
      this.callbacks.onError("กล้องยังไม่พร้อมรับคำสั่งถ่ายภาพ");
      return;
    }
    const ok = await this.writeCtrlText("CAP", true);
    if (!ok) {
      this.callbacks.onError("ส่งคำสั่งถ่ายภาพไม่สำเร็จ");
    }
  }

  async disconnect(): Promise<void> {
    this.connectionEpoch += 1;
    this.tmAccepted = false;
    this.resetFrame(true);

    if (isNativePlatform()) {
      const devId = this.nativeDeviceId;
      this.nativeDeviceId = null;
      this.nativeDeviceName = null;
      if (devId) {
        await BleClient.stopNotifications(devId, KINWHY_SERVICE_UUID, PHOTO_CHAR_UUID).catch(
          () => {},
        );
        await BleClient.stopNotifications(devId, KINWHY_SERVICE_UUID, CTRL_CHAR_UUID).catch(
          () => {},
        );
        await BleClient.disconnect(devId).catch(() => {});
      }
      this.callbacks.onState("disconnected", null);
      return;
    }

    try {
      if (this.photoChar) {
        this.photoChar.removeEventListener("characteristicvaluechanged", this.onPhotoNotification);
        await this.photoChar.stopNotifications().catch(() => {});
      }
      if (this.ctrlChar) {
        this.ctrlChar.removeEventListener("characteristicvaluechanged", this.onCtrlNotification);
        await this.ctrlChar.stopNotifications().catch(() => {});
      }
    } finally {
      this.photoChar = null;
      this.ctrlChar = null;
      if (this.device?.gatt?.connected) {
        this.device.gatt.disconnect();
      }
      this.device = null;
      this.callbacks.onState("disconnected", null);
    }
  }
}
