// mmWave human presence LD2410
//
// Reports whether a person is in the room, even one sitting still, which
// a PIR sensor misses. The LD2410 is a small radar. Its OUT pin goes HIGH
// while it senses anyone, which works on every board.
//
// It also streams details over a serial port at 256000 baud: how far away
// the moving and the still targets are. A software serial port cannot
// keep up with that speed, so only the ESP32 and Pico W, which have a
// spare hardware serial port, read the details. The ESP8266 and Uno read
// the OUT pin alone.

#if defined(ARDUINO_ARCH_ESP32)
#include <ld2410.h>
const int OUT_PIN = 27;       // IO27
const int RADAR_RX_PIN = 16;  // IO16, takes the radar's TX
const int RADAR_TX_PIN = 17;  // IO17, goes to the radar's RX
HardwareSerial &radarPort = Serial2;
#define READ_DETAILS 1
#elif defined(ARDUINO_ARCH_RP2040)
#include <ld2410.h>
const int OUT_PIN = 15;      // GP15, header pin 20
const int RADAR_TX_PIN = 8;  // GP8, header pin 11, goes to the radar's RX
const int RADAR_RX_PIN = 9;  // GP9, header pin 12, takes the radar's TX
SerialUART &radarPort = Serial2;
#define READ_DETAILS 1
#elif defined(ESP8266)
const int OUT_PIN = D5;  // GPIO 14
#define READ_DETAILS 0
#elif defined(ARDUINO_AVR_UNO)
const int OUT_PIN = 2;
#define READ_DETAILS 0
#else
#error "Add the radar's pins for this board"
#endif

const long RADAR_BAUD = 256000;
unsigned long lastReportMs = 0;

#if READ_DETAILS
ld2410 radar;

void startRadar() {
#if defined(ARDUINO_ARCH_ESP32)
  radarPort.begin(RADAR_BAUD, SERIAL_8N1, RADAR_RX_PIN, RADAR_TX_PIN);
#else
  radarPort.setTX(RADAR_TX_PIN);
  radarPort.setRX(RADAR_RX_PIN);
  radarPort.begin(RADAR_BAUD);
#endif
  if (radar.begin(radarPort)) {
    Serial.println("LD2410 found on the serial port");
  } else {
    Serial.println("No LD2410 on the serial port, check TX and RX");
  }
}

void report() {
  Serial.print("presence: ");
  Serial.print(digitalRead(OUT_PIN) == HIGH ? 1 : 0);
  // Distances are in cm, and 0 when there is no such target.
  Serial.print(" moving: ");
  Serial.print(radar.movingTargetDetected() ? radar.movingTargetDistance() : 0);
  Serial.print(" still: ");
  Serial.println(radar.stationaryTargetDetected() ? radar.stationaryTargetDistance() : 0);
}
#else
void startRadar() {}

void report() {
  Serial.print("presence: ");
  Serial.println(digitalRead(OUT_PIN) == HIGH ? 1 : 0);
}
#endif

void setup() {
  Serial.begin(115200);
  pinMode(OUT_PIN, INPUT);
  startRadar();
}

void loop() {
#if READ_DETAILS
  // Reads whatever the radar has sent, so call it every time round.
  radar.read();
#endif
  if (millis() - lastReportMs >= 500) {
    lastReportMs = millis();
    report();
  }
}
