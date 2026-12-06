// KinWhy AI — ESP32-S3-CAM BLE Companion Node (NimBLE-Arduino)
// Captures a VGA JPEG on button press (or "CAP" command on CTRL_CHAR_UUID)
// and streams it over Bluetooth LE GATT Notify with 2-byte sequence framing + IEEE 802.3 CRC32.
//
// Arduino IDE settings:
//   Library: NimBLE-Arduino (by h2zero)
//   Board:   XIAO_ESP32S3 (or ESP32S3 Dev Module)
//   PSRAM:   OPI PSRAM (Required for camera framebuffers)
//
// Wi-Fi HTTP backup firmware remains untouched at: hardware/esp32_s3_cam/kinwhy_cam.ino

#include <NimBLEDevice.h>
#include "esp_camera.h"

// ---- 1. Select your camera board ----
// Uncomment ONE of the following:
#define BOARD_XIAO_ESP32S3_SENSE
// #define BOARD_FREENOVE_ESP32S3_WROOM

// ---- 2. Locked KinWhy BLE GATT Contract (Section 3 of MACBOOK_IOS_HANDOFF.md) ----
static const char* KINWHY_SERVICE_UUID = "9a520001-7c3d-4e92-b1a0-8f4d2e6c0001";
static const char* PHOTO_CHAR_UUID     = "9a520002-7c3d-4e92-b1a0-8f4d2e6c0001";
static const char* CTRL_CHAR_UUID      = "9a520003-7c3d-4e92-b1a0-8f4d2e6c0001";

// 240 bytes payload + 2 bytes header = 242 bytes (fits comfortably inside negotiated iOS/Android BLE 5.0 MTU)
static const size_t BLE_CHUNK_PAYLOAD = 240;
static const int BLE_PACKET_PACING_MS = 8;

// ---- 3. Button & LED pins (adjust to match your wiring) ----
const int PIN_BTN = 1;    // Active-LOW button (INPUT_PULLUP)
const int PIN_LED = 21;   // Status LED (21 = built-in yellow LED on XIAO ESP32S3, active LOW)

#if defined(BOARD_XIAO_ESP32S3_SENSE)
  #define PWDN_GPIO_NUM  -1
  #define RESET_GPIO_NUM -1
  #define XCLK_GPIO_NUM  10
  #define SIOD_GPIO_NUM  40
  #define SIOC_GPIO_NUM  39
  #define Y9_GPIO_NUM    48
  #define Y8_GPIO_NUM    11
  #define Y7_GPIO_NUM    12
  #define Y6_GPIO_NUM    14
  #define Y5_GPIO_NUM    16
  #define Y4_GPIO_NUM    18
  #define Y3_GPIO_NUM    17
  #define Y2_GPIO_NUM    15
  #define VSYNC_GPIO_NUM 38
  #define HREF_GPIO_NUM  47
  #define PCLK_GPIO_NUM  13
#elif defined(BOARD_FREENOVE_ESP32S3_WROOM)
  #define PWDN_GPIO_NUM  -1
  #define RESET_GPIO_NUM -1
  #define XCLK_GPIO_NUM  15
  #define SIOD_GPIO_NUM  4
  #define SIOC_GPIO_NUM  5
  #define Y9_GPIO_NUM    16
  #define Y8_GPIO_NUM    17
  #define Y7_GPIO_NUM    18
  #define Y6_GPIO_NUM    12
  #define Y5_GPIO_NUM    10
  #define Y4_GPIO_NUM    8
  #define Y3_GPIO_NUM    9
  #define Y2_GPIO_NUM    11
  #define VSYNC_GPIO_NUM 6
  #define HREF_GPIO_NUM  7
  #define PCLK_GPIO_NUM  13
#endif

static NimBLEServer* pServer = nullptr;
static NimBLECharacteristic* pPhotoChar = nullptr;
static NimBLECharacteristic* pCtrlChar = nullptr;
static bool wasConnected = false;

static bool initCamera() {
  camera_config_t config = {};
  config.ledc_channel = LEDC_CHANNEL_0;
  config.ledc_timer = LEDC_TIMER_0;
  config.pin_d0 = Y2_GPIO_NUM;
  config.pin_d1 = Y3_GPIO_NUM;
  config.pin_d2 = Y4_GPIO_NUM;
  config.pin_d3 = Y5_GPIO_NUM;
  config.pin_d4 = Y6_GPIO_NUM;
  config.pin_d5 = Y7_GPIO_NUM;
  config.pin_d6 = Y8_GPIO_NUM;
  config.pin_d7 = Y9_GPIO_NUM;
  config.pin_xclk = XCLK_GPIO_NUM;
  config.pin_pclk = PCLK_GPIO_NUM;
  config.pin_vsync = VSYNC_GPIO_NUM;
  config.pin_href = HREF_GPIO_NUM;
  config.pin_sccb_sda = SIOD_GPIO_NUM;
  config.pin_sccb_scl = SIOC_GPIO_NUM;
  config.pin_pwdn = PWDN_GPIO_NUM;
  config.pin_reset = RESET_GPIO_NUM;
  config.xclk_freq_hz = 20000000;
  config.pixel_format = PIXFORMAT_JPEG;
  config.frame_size = FRAMESIZE_VGA; // 640x480 (~30-55 KB JPEG)
  config.jpeg_quality = 12;
  config.fb_count = psramFound() ? 2 : 1;
  config.grab_mode = CAMERA_GRAB_LATEST;
  config.fb_location = psramFound() ? CAMERA_FB_IN_PSRAM : CAMERA_FB_IN_DRAM;

  esp_err_t err = esp_camera_init(&config);
  if (err != ESP_OK) {
    Serial.printf("Camera init failed: 0x%x\n", err);
    return false;
  }
  return true;
}

static void blinkLed(int count, int onMs, int offMs) {
  for (int i = 0; i < count; i++) {
    digitalWrite(PIN_LED, LOW);
    delay(onMs);
    digitalWrite(PIN_LED, HIGH);
    delay(offMs);
  }
}

// IEEE 802.3 CRC32 (polynomial 0xEDB88320) matching iOS CRC32.swift & web/src/lib/ble.ts
static uint32_t computeCRC32(const uint8_t* data, size_t len) {
  uint32_t crc = 0xFFFFFFFFUL;
  for (size_t i = 0; i < len; i++) {
    crc ^= data[i];
    for (int bit = 0; bit < 8; bit++) {
      if (crc & 1UL) {
        crc = (crc >> 1) ^ 0xEDB88320UL;
      } else {
        crc >>= 1;
      }
    }
  }
  return crc ^ 0xFFFFFFFFUL;
}

static void notifyCtrlStatus(const char* msg) {
  if (pCtrlChar && pServer && pServer->getConnectedCount() > 0) {
    pCtrlChar->setValue((const uint8_t*)msg, strlen(msg));
    pCtrlChar->notify();
  }
}

static void captureAndSendBLE() {
  if (!pServer || pServer->getConnectedCount() == 0 || !pPhotoChar) {
    Serial.println("No BLE client connected.");
    blinkLed(3, 80, 80);
    return;
  }

  // Flush stale frame and capture fresh VGA JPEG
  camera_fb_t* stale = esp_camera_fb_get();
  if (stale) esp_camera_fb_return(stale);

  camera_fb_t* fb = esp_camera_fb_get();
  if (!fb) {
    Serial.println("Camera capture failed");
    notifyCtrlStatus("ERR:CAPTURE");
    blinkLed(4, 100, 100);
    return;
  }

  const uint32_t totalLen = (uint32_t)fb->len;
  const uint32_t crc = computeCRC32(fb->buf, fb->len);
  Serial.printf("Captured %u bytes, CRC32=0x%08lX -> streaming BLE...\n",
                (unsigned int)totalLen, (unsigned long)crc);

  uint8_t pkt[2 + BLE_CHUNK_PAYLOAD];
  uint16_t seq = 0;
  size_t offset = 0;

  while (offset < fb->len) {
    if (pServer->getConnectedCount() == 0) {
      Serial.println("BLE disconnected mid-transfer");
      esp_camera_fb_return(fb);
      return;
    }

    size_t chunkLen = fb->len - offset;
    if (chunkLen > BLE_CHUNK_PAYLOAD) chunkLen = BLE_CHUNK_PAYLOAD;

    pkt[0] = (uint8_t)((seq >> 8) & 0xFF);
    pkt[1] = (uint8_t)(seq & 0xFF);
    memcpy(pkt + 2, fb->buf + offset, chunkLen);

    pPhotoChar->setValue(pkt, 2 + chunkLen);
    pPhotoChar->notify();

    offset += chunkLen;
    seq++;
    if (seq == 0xFFFF) {
      Serial.println("Frame exceeded max chunk count");
      esp_camera_fb_return(fb);
      notifyCtrlStatus("ERR:TOO_LARGE");
      return;
    }
    delay(BLE_PACKET_PACING_MS);
  }

  // EOF Packet: [0xFF, 0xFF] + uint32 totalLen (BE) + uint32 crc32 (BE) = 10 bytes
  uint8_t eofPkt[10];
  eofPkt[0] = 0xFF;
  eofPkt[1] = 0xFF;
  eofPkt[2] = (uint8_t)((totalLen >> 24) & 0xFF);
  eofPkt[3] = (uint8_t)((totalLen >> 16) & 0xFF);
  eofPkt[4] = (uint8_t)((totalLen >> 8) & 0xFF);
  eofPkt[5] = (uint8_t)(totalLen & 0xFF);
  eofPkt[6] = (uint8_t)((crc >> 24) & 0xFF);
  eofPkt[7] = (uint8_t)((crc >> 16) & 0xFF);
  eofPkt[8] = (uint8_t)((crc >> 8) & 0xFF);
  eofPkt[9] = (uint8_t)(crc & 0xFF);

  pPhotoChar->setValue(eofPkt, sizeof(eofPkt));
  pPhotoChar->notify();

  esp_camera_fb_return(fb);
  Serial.printf("BLE transfer done (%u chunks)\n", (unsigned int)seq);
  notifyCtrlStatus("OK:SENT");
  blinkLed(1, 350, 100);
}

static void initBLE() {
  uint64_t chipMac = ESP.getEfuseMac();
  char devName[24];
  snprintf(devName, sizeof(devName), "KinWhy-Cam-%04X", (uint16_t)((chipMac >> 32) & 0xFFFF));

  NimBLEDevice::init(devName);
  NimBLEDevice::setMTU(517);

  pServer = NimBLEDevice::createServer();
  NimBLEService* pService = pServer->createService(KINWHY_SERVICE_UUID);

  pPhotoChar = pService->createCharacteristic(
    PHOTO_CHAR_UUID,
    NIMBLE_PROPERTY::NOTIFY
  );

  pCtrlChar = pService->createCharacteristic(
    CTRL_CHAR_UUID,
    NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_NR | NIMBLE_PROPERTY::NOTIFY
  );
  pCtrlChar->setValue("");

  pService->start();

  NimBLEAdvertising* pAdv = NimBLEDevice::getAdvertising();
  pAdv->addServiceUUID(KINWHY_SERVICE_UUID);
  pAdv->setName(devName);
  pAdv->start();

  Serial.printf("BLE advertising as %s\n", devName);
}

void setup() {
  Serial.begin(115200);
  pinMode(PIN_BTN, INPUT_PULLUP);
  pinMode(PIN_LED, OUTPUT);
  digitalWrite(PIN_LED, HIGH);

  if (!initCamera()) {
    while (true) {
      blinkLed(5, 100, 100);
      delay(1000);
    }
  }

  initBLE();
  blinkLed(2, 120, 120);
}

void loop() {
  bool connected = pServer && pServer->getConnectedCount() > 0;
  if (wasConnected && !connected) {
    Serial.println("BLE client disconnected -> restarting advertising");
    NimBLEDevice::startAdvertising();
  }
  wasConnected = connected;

  // Check remote command on CTRL_CHAR_UUID (e.g. "CAP")
  if (pCtrlChar && connected) {
    std::string cmd = pCtrlChar->getValue();
    if (!cmd.empty()) {
      pCtrlChar->setValue("");
      if (cmd.rfind("CAP", 0) == 0) {
        Serial.println("Remote CAP command received");
        captureAndSendBLE();
      }
    }
  }

  // Physical shutter button
  if (digitalRead(PIN_BTN) == LOW) {
    delay(40); // Debounce
    if (digitalRead(PIN_BTN) == LOW) {
      Serial.println("Button pressed -> capturing meal...");
      captureAndSendBLE();
      while (digitalRead(PIN_BTN) == LOW) delay(20);
    }
  }

  delay(20);
}
