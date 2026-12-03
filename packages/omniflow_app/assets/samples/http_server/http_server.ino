// HTTP server with a web page and a JSON endpoint
//
// Joins Wi-Fi and serves two addresses on port 80: / is a small page that
// shows how long the board has been up, and /api/status returns the same
// facts as JSON for other programs to read. The page fetches the JSON
// every two seconds, so it updates without a reload. Open the address the
// serial monitor prints in a browser on the same network.
//
// Both addresses only read, so nobody on the network can change the
// board through them. Keep it that way, or add a password, before adding
// any address that switches something.

// Fill in your network's name and password before you upload.
#define WIFI_SSID "your-network-name"
#define WIFI_PASSWORD "your-password"

#if defined(ESP8266)
#include <ESP8266WiFi.h>
#include <ESP8266WebServer.h>
ESP8266WebServer server(80);
#elif defined(ARDUINO_ARCH_ESP32) || defined(ARDUINO_ARCH_RP2040)
#include <WiFi.h>
#include <WebServer.h>
WebServer server(80);
#else
#error "This sample needs a board with Wi-Fi: an ESP32, ESP8266 or Pico W"
#endif

const char PAGE[] = R"html(<!doctype html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>OmniFlow board</title>
<style>body{font-family:sans-serif;margin:2em}b{font-size:2em}</style>
</head>
<body>
<h1>OmniFlow board</h1>
<p>Up for <b id="up">-</b> seconds</p>
<p>Wi-Fi signal <span id="rssi">-</span> dBm</p>
<script>
async function update() {
  const status = await (await fetch('/api/status')).json();
  document.getElementById('up').textContent = status.uptime_s;
  document.getElementById('rssi').textContent = status.rssi;
}
update();
setInterval(update, 2000);
</script>
</body>
</html>
)html";

void joinWiFi() {
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  Serial.println("Joining " WIFI_SSID);
  while (WiFi.status() != WL_CONNECTED) {
    delay(500);
  }
}

void sendPage() {
  server.send(200, "text/html", PAGE);
}

void sendStatus() {
  String json = "{\"uptime_s\":";
  json += millis() / 1000;
  json += ",\"rssi\":";
  json += WiFi.RSSI();
  json += "}";
  server.send(200, "application/json", json);
}

void sendNotFound() {
  server.send(404, "text/plain", "Not found");
}

void setup() {
  Serial.begin(115200);
  joinWiFi();
  server.on("/", sendPage);
  server.on("/api/status", sendStatus);
  server.onNotFound(sendNotFound);
  server.begin();
  Serial.print("Open http://");
  Serial.print(WiFi.localIP());
  Serial.println("/ in a browser");
}

void loop() {
  // Answers any request that has come in since the last call.
  server.handleClient();
}
