"use client";

import { Capacitor } from "@capacitor/core";
import { BleClient, ConnectionPriority } from "@capacitor-community/bluetooth-le";

// SSR-safe Web Bluetooth + Capacitor Native BLE receiver matching the locked ESP32-S3 GATT contract (docs/MACBOOK_IOS_HANDOFF.md).

export const KINWHY_SERVICE_UUID = "9a520001-7c3d-4e92-b1a0-8f4d2e6c0001";
export const PHOTO_CHAR_UUID = "9a520002-7c3d-4e92-b1a0-8f4d2e6c0001";
export const CTRL_CHAR_UUID = "9a520003-7c3d-4e92-b1a0-8f4d2e6c0001";

const MAX_FRAME_BYTES = 512 * 1024;

export type BleConnectionState = "disconnected" | "scanning" | "connecting" | "connected" | "receiving";

interface BleCharLike {
  value?: DataView | null;
  addEventListener: (type: string, cb: (ev: Event) => void) => void;
  removeEventListener: (type: string, cb: (ev: Event) => void) => void;
  startNotifications: () => Promise<BleCharLike>;
  stopNotifications: () => Promise<BleCharLike>;
  writeValueWithoutResponse: (data: BufferSource) => Promise<void>;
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
  onPhoto: (jpegBlob: Blob) => void;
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
  private callbacks: BleCallbacks;

  private chunks: Uint8Array[] = [];
  private receivedLen = 0;
  private expectedSeq = 0;
  private receiving = false;

  constructor(callbacks: BleCallbacks) {
    this.callbacks = callbacks;
  }

  private resetFrame() {
    this.chunks = [];
    this.receivedLen = 0;
    this.expectedSeq = 0;
    this.receiving = false;
  }

  private handleNotificationDataView(dv: DataView | null | undefined, deviceName: string | null) {
    if (!dv || dv.byteLength < 2) return;

    const bytes = new Uint8Array(dv.buffer, dv.byteOffset, dv.byteLength);
    const seq = (bytes[0] << 8) | bytes[1];

    // EOF marker: 0xFFFF + uint32 totalLen + uint32 crc32 (10 bytes total)
    if (seq === 0xffff) {
      if (!this.receiving || bytes.byteLength < 10) {
        this.resetFrame();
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

      this.resetFrame();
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
      if (crc32(joined) !== expectedCrc) {
        this.callbacks.onError("ตรวจสอบ CRC32 ไม่ผ่าน (สัญญาณ BLE ขาดช่วง)");
        return;
      }

      this.callbacks.onPhoto(new Blob([joined], { type: "image/jpeg" }));
      return;
    }

    if (seq === 0) {
      this.resetFrame();
      this.receiving = true;
      this.callbacks.onState("receiving", deviceName);
    }
    if (!this.receiving) return;

    if (seq !== this.expectedSeq) {
      this.resetFrame();
      this.callbacks.onState("connected", deviceName);
      this.callbacks.onError("แพ็กเก็ตภาพขาดช่วงระหว่างส่งผ่าน BLE");
      return;
    }

    const payload = bytes.slice(2);
    if (this.receivedLen + payload.length > MAX_FRAME_BYTES) {
      this.resetFrame();
      this.callbacks.onState("connected", deviceName);
      this.callbacks.onError("ขนาดภาพเกินขีดจำกัด BLE กรุณาลองใหม่");
      return;
    }

    this.chunks.push(payload);
    this.receivedLen += payload.length;
    this.expectedSeq += 1;
    this.callbacks.onProgress(this.receivedLen);
  }

  private onPhotoNotification = (event: Event) => {
    const target = event.target as unknown as BleCharLike | null;
    this.handleNotificationDataView(target?.value, this.device?.name ?? null);
  };

  async connect(): Promise<void> {
    if (this.isConnecting || this.device?.gatt?.connected || this.nativeDeviceId) {
      return;
    }
    this.isConnecting = true;
    try {
      if (isNativePlatform()) {
        await this.connectNative();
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
          this.resetFrame();
          this.photoChar = null;
          this.ctrlChar = null;
          this.callbacks.onState("disconnected", null);
        });

        const server = await dev.gatt?.connect();
        if (!server) throw new Error("เชื่อมต่อ GATT ไม่สำเร็จ");
        const service = await server.getPrimaryService(KINWHY_SERVICE_UUID);
        const photoChar = await service.getCharacteristic(PHOTO_CHAR_UUID);
        photoChar.addEventListener("characteristicvaluechanged", this.onPhotoNotification);
        await photoChar.startNotifications();
        this.photoChar = photoChar;

        try {
          this.ctrlChar = await service.getCharacteristic(CTRL_CHAR_UUID);
        } catch {
          this.ctrlChar = null;
        }

        this.callbacks.onState("connected", dev.name ?? "KinWhy-Cam");
      } catch (err) {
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

  private async connectNative(): Promise<void> {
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

      await BleClient.connect(dev.deviceId, () => {
        this.resetFrame();
        this.nativeDeviceId = null;
        this.nativeDeviceName = null;
        this.callbacks.onState("disconnected", null);
      });

      await BleClient.requestConnectionPriority(
        dev.deviceId,
        ConnectionPriority.CONNECTION_PRIORITY_HIGH,
      ).catch(() => {});

      await BleClient.startNotifications(
        dev.deviceId,
        KINWHY_SERVICE_UUID,
        PHOTO_CHAR_UUID,
        (dv) => this.handleNotificationDataView(dv, this.nativeDeviceName),
      );

      this.callbacks.onState("connected", devName);
    } catch (err) {
      const partialId = this.nativeDeviceId;
      this.nativeDeviceId = null;
      this.nativeDeviceName = null;
      this.resetFrame();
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

  async triggerCapture(): Promise<void> {
    if (isNativePlatform()) {
      if (!this.nativeDeviceId) {
        this.callbacks.onError("กล้องยังไม่พร้อมรับคำสั่งถ่ายภาพ");
        return;
      }
      const bytes = new TextEncoder().encode("CAP");
      const dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
      try {
        await BleClient.writeWithoutResponse(
          this.nativeDeviceId,
          KINWHY_SERVICE_UUID,
          CTRL_CHAR_UUID,
          dv,
        );
      } catch {
        try {
          await BleClient.write(
            this.nativeDeviceId,
            KINWHY_SERVICE_UUID,
            CTRL_CHAR_UUID,
            dv,
          );
        } catch {
          this.callbacks.onError("ส่งคำสั่งถ่ายภาพไม่สำเร็จ");
        }
      }
      return;
    }

    if (!this.ctrlChar) {
      this.callbacks.onError("กล้องยังไม่พร้อมรับคำสั่งถ่ายภาพ");
      return;
    }
    try {
      const payload = new TextEncoder().encode("CAP");
      await this.ctrlChar.writeValueWithoutResponse(payload);
    } catch {
      try {
        await this.ctrlChar.writeValue(new TextEncoder().encode("CAP"));
      } catch {
        this.callbacks.onError("ส่งคำสั่งถ่ายภาพไม่สำเร็จ");
      }
    }
  }

  async disconnect(): Promise<void> {
    this.resetFrame();

    if (isNativePlatform()) {
      const devId = this.nativeDeviceId;
      this.nativeDeviceId = null;
      this.nativeDeviceName = null;
      if (devId) {
        await BleClient.stopNotifications(devId, KINWHY_SERVICE_UUID, PHOTO_CHAR_UUID).catch(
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
