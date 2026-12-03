// OTA updates over Wi-Fi
//
// Joins Wi-Fi and listens for a new sketch sent over the network, so the
// board can be updated where it is mounted without a USB cable. Upload
// this sketch once over USB. After that the board shows up as a network
// port named OTA_HOSTNAME, and a new upload goes over Wi-Fi. Every sketch
// that should stay updatable this way needs the same few lines.
//
// The password stops anyone else on the network from sending the board a
// sketch, so change it. On the Pico W the new sketch is first stored in
// the flash filesystem, which is why this sample sets a 1 MB filesystem.

// Fill in your network's name and password before you upload.
#define WIFI_SSID "your-network-name"
#define WIFI_PASSWORD "your-password"

#define OTA_HOSTNAME "omniflow-ota"
#define OTA_PASSWORD "change-me-123"

#if defined(ESP8266)
#include <ESP8266WiFi.h>
#elif defined(ARDUINO_ARCH_ESP32) || defined(ARDUINO_ARCH_RP2040)
#include <WiFi.h>
#else
#error "This sample needs a board with Wi-Fi: an ESP32, ESP8266 or Pico W"
#endif
#include <ArduinoOTA.h>

unsigned long lastReportMs = 0;

void joinWiFi() {
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  Serial.println("Joining " WIFI_SSID);
  while (WiFi.status() != WL_CONNECTED) {
    delay(500);
  }
}

void setup() {
  Serial.begin(115200);
  joinWiFi();

  ArduinoOTA.setHostname(OTA_HOSTNAME);
  ArduinoOTA.setPassword(OTA_PASSWORD);
  ArduinoOTA.onStart([]() {
    Serial.println("Update starting");
  });
  ArduinoOTA.onProgress([](unsigned int done, unsigned int total) {
    Serial.print("progress: ");
    Serial.println(done * 100UL / total);
  });
  ArduinoOTA.onEnd([]() {
    Serial.println("Update done, restarting");
  });
  ArduinoOTA.onError([](ota_error_t error) {
    Serial.print("Update failed, error ");
    Serial.println((int)error);
  });
  ArduinoOTA.begin();

  Serial.print("Ready for updates as " OTA_HOSTNAME " at ");
  Serial.println(WiFi.localIP());
}

void loop() {
  // Must run often: it answers the upload when one arrives.
  ArduinoOTA.handle();

  if (millis() - lastReportMs >= 10000) {
    lastReportMs = millis();
    Serial.print("uptime: ");
    Serial.println(millis() / 1000);
  }
}
