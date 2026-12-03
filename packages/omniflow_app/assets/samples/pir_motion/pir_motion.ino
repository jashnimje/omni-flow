// PIR motion sensor
//
// Reports when a PIR sensor sees someone move. An HC-SR501 runs from 5 V
// but its output is 3.3 V, so it is safe on every board. An AM312 runs
// from 3.3 V and works the same way.

#if defined(ARDUINO_ARCH_ESP32)
const int PIR_PIN = 27;  // IO27
#elif defined(ESP8266)
const int PIR_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
const int PIR_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
const int PIR_PIN = 2;
#else
#error "Add the PIR pin for this board"
#endif

// The sensor gives false triggers for up to a minute after power on.
const unsigned long WARM_UP_MS = 30000;

int lastState = LOW;

void setup() {
  Serial.begin(115200);
  pinMode(PIR_PIN, INPUT);
  Serial.println("PIR warming up for 30 seconds");
  delay(WARM_UP_MS);
  Serial.println("PIR ready");
}

void loop() {
  int state = digitalRead(PIR_PIN);
  if (state != lastState) {
    lastState = state;
    Serial.println(state == HIGH ? "Motion detected" : "Motion ended");
    Serial.print("motion: ");
    Serial.println(state == HIGH ? 1 : 0);
  }
  delay(50);
}
