// MQTT publish and subscribe
//
// Joins Wi-Fi and an MQTT broker, publishes the Wi-Fi signal strength
// every ten seconds, and turns an LED on or off when "on" or "off" arrives
// on the LED topic. The broker passes messages between everything that
// talks to it, so other devices and dashboards can read the board and
// send it commands.

// Fill in your network's name and password before you upload.
#define WIFI_SSID "your-network-name"
#define WIFI_PASSWORD "your-password"

// Your broker's address. Leave the user and password empty if it has none.
#define MQTT_HOST "192.168.1.10"
#define MQTT_PORT 1883
#define MQTT_USER ""
#define MQTT_PASSWORD ""

#define TOPIC_RSSI "omniflow/sample/rssi"
#define TOPIC_LED_SET "omniflow/sample/led/set"
#define TOPIC_LED_STATE "omniflow/sample/led"

#include <PubSubClient.h>

#if defined(ARDUINO_ARCH_ESP32)
#include <WiFi.h>
const int LED_PIN = 27;  // IO27
#elif defined(ESP8266)
#include <ESP8266WiFi.h>
const int LED_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
#include <WiFi.h>
const int LED_PIN = 15;  // GP15, header pin 20
#else
#error "This sample needs a board with Wi-Fi: an ESP32, ESP8266 or Pico W"
#endif

const unsigned long PUBLISH_EVERY_MS = 10000;

WiFiClient network;
PubSubClient mqtt(network);
unsigned long lastPublishMs = 0;

void joinWiFi() {
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  Serial.println("Joining " WIFI_SSID);
  while (WiFi.status() != WL_CONNECTED) {
    delay(500);
  }
  Serial.print("Joined, address ");
  Serial.println(WiFi.localIP());
}

void setLed(bool on) {
  digitalWrite(LED_PIN, on ? HIGH : LOW);
  // Retained, so anything that subscribes later still sees the state.
  mqtt.publish(TOPIC_LED_STATE, on ? "on" : "off", true);
  Serial.print("led: ");
  Serial.println(on ? 1 : 0);
}

void onMessage(char *topic, byte *payload, unsigned int length) {
  String message;
  for (unsigned int i = 0; i < length; i++) {
    message += (char)payload[i];
  }
  Serial.print("Message on ");
  Serial.print(topic);
  Serial.print(": ");
  Serial.println(message);
  if (message == "on") {
    setLed(true);
  } else if (message == "off") {
    setLed(false);
  }
}

void joinBroker() {
  // Each client needs its own id, so use the board's MAC address.
  String id = "omniflow-" + WiFi.macAddress();
  id.replace(":", "");
  while (!mqtt.connected()) {
    Serial.println("Joining the MQTT broker at " MQTT_HOST);
    if (mqtt.connect(id.c_str(), MQTT_USER, MQTT_PASSWORD)) {
      mqtt.subscribe(TOPIC_LED_SET);
      Serial.println("Joined the broker, send on or off to " TOPIC_LED_SET);
    } else {
      Serial.print("Broker refused, state ");
      Serial.print(mqtt.state());
      Serial.println(", trying again in 5 seconds");
      delay(5000);
    }
  }
}

void setup() {
  Serial.begin(115200);
  pinMode(LED_PIN, OUTPUT);
  joinWiFi();
  mqtt.setServer(MQTT_HOST, MQTT_PORT);
  mqtt.setCallback(onMessage);
}

void loop() {
  if (WiFi.status() != WL_CONNECTED) {
    joinWiFi();
  }
  if (!mqtt.connected()) {
    joinBroker();
  }
  // loop() reads incoming messages and keeps the connection alive.
  mqtt.loop();

  if (millis() - lastPublishMs >= PUBLISH_EVERY_MS) {
    lastPublishMs = millis();
    long rssi = WiFi.RSSI();
    mqtt.publish(TOPIC_RSSI, String(rssi).c_str());
    Serial.print("rssi: ");
    Serial.println(rssi);
  }
}
