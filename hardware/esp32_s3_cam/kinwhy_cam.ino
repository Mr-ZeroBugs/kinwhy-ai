// KinWhy AI — ESP32-S3-CAM Thin Capture Node
// Captures a VGA JPEG on button press, streams it over HTTPS to /api/analyze-image?compact=1&source=device,
// and blinks an LED based on the returned food gate & 2:1:1 score.
//
// Arduino IDE settings:
//   Board: XIAO_ESP32S3 (or ESP32S3 Dev Module)
//   PSRAM: OPI PSRAM (Required for camera + TLS buffers)

#include <WiFi.h>
#include <WiFiClientSecure.h>
#include "esp_camera.h"

// ---- 1. Select your camera board ----
// Uncomment ONE of the following:
#define BOARD_XIAO_ESP32S3_SENSE
// #define BOARD_FREENOVE_ESP32S3_WROOM

// ---- 2. Wi-Fi & Cloud Server config ----
const char* WIFI_SSID   = "KinWhyPitch";            // Must be 2.4 GHz (enable Maximize Compatibility on iPhone)
const char* WIFI_PASS   = "12345678";
const char* SERVER_HOST = "your-app.up.railway.app"; // No https:// prefix
const int   SERVER_PORT = 443;
const char* SERVER_PATH = "/api/analyze-image?compact=1&source=device";
const char* ACCESS_CODE = "";                        // Optional X-Access-Code

// ---- 3. Button & LED pins (adjust to match your wiring) ----
const int PIN_BTN = 1;    // Active-LOW button (INPUT_PULLUP)
const int PIN_LED = 21;   // Status LED (21 = built-in yellow LED on XIAO ESP32S3, active LOW on some boards)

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
  config.frame_size = FRAMESIZE_VGA; // 640x480 (~35-55 KB JPEG)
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

static String postPhoto(camera_fb_t* fb) {
  WiFiClientSecure client;
  client.setInsecure(); // Skip root CA check for demo/pitch servers
  client.setTimeout(15000);

  if (!client.connect(SERVER_HOST, SERVER_PORT)) {
    Serial.println("TLS connect failed");
    return "";
  }

  String boundary = "----KinWhyCamBoundary";
  String head = "--" + boundary + "\r\n"
                "Content-Disposition: form-data; name=\"image\"; filename=\"meal.jpg\"\r\n"
                "Content-Type: image/jpeg\r\n\r\n";
  String tail = "\r\n--" + boundary + "--\r\n";
  size_t totalLen = head.length() + fb->len + tail.length();

  client.printf("POST %s HTTP/1.1\r\n", SERVER_PATH);
  client.printf("Host: %s\r\n", SERVER_HOST);
  if (strlen(ACCESS_CODE) > 0) {
    client.printf("X-Access-Code: %s\r\n", ACCESS_CODE);
  }
  client.printf("Content-Type: multipart/form-data; boundary=%s\r\n", boundary.c_str());
  client.printf("Content-Length: %u\r\n", (unsigned int)totalLen);
  client.print("Connection: close\r\n\r\n");

  client.print(head);
  const size_t CHUNK = 4096;
  for (size_t i = 0; i < fb->len; i += CHUNK) {
    size_t n = (fb->len - i < CHUNK) ? (fb->len - i) : CHUNK;
    client.write(fb->buf + i, n);
  }
  client.print(tail);

  String resp = "";
  unsigned long t0 = millis();
  while ((client.connected() || client.available()) && millis() - t0 < 15000) {
    while (client.available()) {
      resp += (char)client.read();
      t0 = millis();
    }
    delay(5);
  }
  client.stop();

  int bodyIdx = resp.indexOf("\r\n\r\n");
  return (bodyIdx >= 0) ? resp.substring(bodyIdx + 4) : resp;
}

static int parseScore(const String& json) {
  int idx = json.indexOf("\"score\":");
  if (idx < 0) return -1;
  int start = idx + 8;
  while (start < (int)json.length() && json[start] == ' ') start++;
  if (json.substring(start, start + 4) == "null") return -1;
  return json.substring(start).toInt();
}

void setup() {
  Serial.begin(115200);
  pinMode(PIN_BTN, INPUT_PULLUP);
  pinMode(PIN_LED, OUTPUT);
  digitalWrite(PIN_LED, HIGH);

  if (!initCamera()) {
    while (true) { blinkLed(5, 100, 100); delay(1000); }
  }

  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  Serial.print("Connecting Wi-Fi");
  while (WiFi.status() != WL_CONNECTED) {
    delay(300);
    Serial.print(".");
  }
  Serial.printf("\nConnected! IP=%s\n", WiFi.localIP().toString().c_str());
  blinkLed(2, 120, 120);
}

void loop() {
  if (digitalRead(PIN_BTN) == LOW) {
    delay(40); // Debounce
    if (digitalRead(PIN_BTN) == LOW) {
      Serial.println("Capturing meal...");
      // Flush stale frame and capture fresh JPEG
      camera_fb_t* stale = esp_camera_fb_get();
      if (stale) esp_camera_fb_return(stale);
      camera_fb_t* fb = esp_camera_fb_get();
      if (fb) {
        Serial.printf("JPEG %u bytes -> uploading...\n", (unsigned int)fb->len);
        String body = postPhoto(fb);
        esp_camera_fb_return(fb);
        Serial.println("Response: " + body);

        bool isFood = body.indexOf("\"is_food\":true") >= 0;
        int score = parseScore(body);
        if (!isFood) {
          blinkLed(3, 120, 120); // Non-food / rejected
        } else if (score >= 70) {
          blinkLed(1, 600, 100); // Balanced plate
        } else {
          blinkLed(2, 250, 150); // Needs more veg/balance
        }
      }
      while (digitalRead(PIN_BTN) == LOW) delay(20);
    }
  }
  delay(20);
}
