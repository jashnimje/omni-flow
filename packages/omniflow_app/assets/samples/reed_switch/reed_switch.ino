// Reed switch door sensor
//
// Reports when a door opens or closes. The reed switch sits on the frame
// and the magnet on the door. With the door shut the magnet closes the
// switch, which pulls the pin to GND. Open the door and the internal
// pull-up takes the pin HIGH.

#if defined(ARDUINO_ARCH_ESP32)
const int REED_PIN = 27;  // IO27
#elif defined(ESP8266)
const int REED_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
const int REED_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
const int REED_PIN = 2;
#else
#error "Add the reed switch pin for this board"
#endif

// A reed switch bounces like a button, so a change must hold this long.
const unsigned long SETTLE_MS = 50;

int reported = -1;
int lastReading = -1;
unsigned long lastChangeMs = 0;

void setup() {
  Serial.begin(115200);
  pinMode(REED_PIN, INPUT_PULLUP);
}

void loop() {
  int reading = digitalRead(REED_PIN);
  if (reading != lastReading) {
    lastReading = reading;
    lastChangeMs = millis();
  }
  if (millis() - lastChangeMs >= SETTLE_MS && reading != reported) {
    reported = reading;
    bool isOpen = reading == HIGH;
    Serial.println(isOpen ? "Door open" : "Door closed");
    Serial.print("door_open: ");
    Serial.println(isOpen ? 1 : 0);
  }
}
