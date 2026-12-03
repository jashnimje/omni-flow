// Wi-Fi join with a captive portal
//
// On the ESP32 and ESP8266 the board joins the network it was given last
// time. When it has none, or that network is gone, it opens its own setup
// network, PORTAL_NAME. Join that from a phone and a page opens to pick
// your network and type its password. The board saves it and restarts.
// Send r from the serial monitor to forget the saved network.
//
// The Pico W has no portal library, so it joins the network named below.

// Pico W only: fill in your network's name and password before you upload.
#define WIFI_SSID "your-network-name"
#define WIFI_PASSWORD "your-password"

// ESP32 and ESP8266: the setup network and its password (at least 8
// characters). Change the password so only you can set the board up.
#define PORTAL_NAME "OmniFlow-Setup"
#define PORTAL_PASSWORD "change-me-123"

// How long the setup network stays open before the board restarts and
// tries the saved network again.
const int PORTAL_TIMEOUT_SECONDS = 180;

#if defined(ARDUINO_ARCH_ESP32) || defined(ESP8266)
#include <WiFiManager.h>
WiFiManager wifiManager;

void joinWiFi() {
  wifiManager.setConfigPortalTimeout(PORTAL_TIMEOUT_SECONDS);
  Serial.println("Joining the saved network, or opening " PORTAL_NAME);
  if (!wifiManager.autoConnect(PORTAL_NAME, PORTAL_PASSWORD)) {
    Serial.println("No network chosen, restarting");
    delay(1000);
    ESP.restart();
  }
}

void forgetWiFi() {
  wifiManager.resetSettings();
  Serial.println("Saved network forgotten, restarting");
  delay(1000);
  ESP.restart();
}
#elif defined(ARDUINO_ARCH_RP2040)
#include <WiFi.h>

void joinWiFi() {
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  Serial.println("Joining " WIFI_SSID);
  while (WiFi.status() != WL_CONNECTED) {
    delay(500);
  }
}

void forgetWiFi() {
  Serial.println("The Pico W keeps its network in the sketch, change WIFI_SSID");
}
#else
#error "This sample needs a board with Wi-Fi: an ESP32, ESP8266 or Pico W"
#endif

unsigned long lastReportMs = 0;

void setup() {
  Serial.begin(115200);
  joinWiFi();
  Serial.print("Joined ");
  Serial.print(WiFi.SSID());
  Serial.print(", address ");
  Serial.println(WiFi.localIP());
}

void loop() {
  if (Serial.available() && Serial.read() == 'r') {
    forgetWiFi();
  }
  if (millis() - lastReportMs >= 5000) {
    lastReportMs = millis();
    // Signal strength in dBm: -50 is strong, -80 is weak.
    Serial.print("rssi: ");
    Serial.println(WiFi.RSSI());
  }
}
