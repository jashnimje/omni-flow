// Blink an LED
//
// Turns an LED on and off once a second. The LED's long leg goes to the
// pin through a 220 ohm resistor, which limits the current so neither the
// LED nor the pin is damaged. The short leg goes to GND.

#if defined(ARDUINO_ARCH_ESP32)
const int LED_PIN = 27;  // IO27
#elif defined(ESP8266)
const int LED_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
const int LED_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
const int LED_PIN = 2;
#else
#error "Add the LED pin for this board"
#endif

// Half a second on and half a second off is one blink a second. Change
// these to blink faster or slower.
const unsigned long ON_MS = 500;
const unsigned long OFF_MS = 500;

void setup() {
  Serial.begin(115200);
  pinMode(LED_PIN, OUTPUT);
  Serial.println("Blink started");
}

void loop() {
  digitalWrite(LED_PIN, HIGH);
  Serial.println("led: 1");
  delay(ON_MS);

  digitalWrite(LED_PIN, LOW);
  Serial.println("led: 0");
  delay(OFF_MS);
}
