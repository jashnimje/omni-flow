// Ultrasonic distance HC-SR04 (tank level)
//
// Measures the distance to the nearest surface twice a second and, with
// the sensor mounted over a tank looking down, how full the tank is. A
// 10 microsecond pulse on TRIG sends a burst of sound. ECHO then stays
// HIGH until the echo comes back, so its length gives the distance.
//
// ECHO gives 5 V. On the 3.3 V boards it goes through a divider (1k from
// ECHO to the pin, 2k from the pin to GND), which brings it to 3.3 V.

#if defined(ARDUINO_ARCH_ESP32)
const int TRIG_PIN = 27;  // IO27
const int ECHO_PIN = 26;  // IO26
#elif defined(ESP8266)
const int TRIG_PIN = D5;  // GPIO 14
const int ECHO_PIN = D6;  // GPIO 12
#elif defined(ARDUINO_ARCH_RP2040)
const int TRIG_PIN = 15;  // GP15, header pin 20
const int ECHO_PIN = 14;  // GP14, header pin 19
#elif defined(ARDUINO_AVR_UNO)
const int TRIG_PIN = 2;
const int ECHO_PIN = 4;
#else
#error "Add the TRIG and ECHO pins for this board"
#endif

// The distance from the sensor down to the bottom of an empty tank, and
// down to the water when it is full. Measure both with this sketch.
const float EMPTY_CM = 100.0;
const float FULL_CM = 20.0;

// No echo within 30 ms means nothing within about 5 metres.
const unsigned long ECHO_TIMEOUT_US = 30000;

void setup() {
  Serial.begin(115200);
  pinMode(TRIG_PIN, OUTPUT);
  digitalWrite(TRIG_PIN, LOW);
  pinMode(ECHO_PIN, INPUT);
  Serial.println("Ultrasonic sensor started");
}

void loop() {
  digitalWrite(TRIG_PIN, HIGH);
  delayMicroseconds(10);
  digitalWrite(TRIG_PIN, LOW);

  unsigned long echoUs = pulseIn(ECHO_PIN, HIGH, ECHO_TIMEOUT_US);
  if (echoUs == 0) {
    Serial.println("No echo, check the wiring or point the sensor at a surface");
  } else {
    // Sound covers 0.0343 cm per microsecond and the echo goes there and
    // back, so halve it.
    float distance = echoUs * 0.0343 / 2;
    float level = (EMPTY_CM - distance) * 100.0 / (EMPTY_CM - FULL_CM);
    level = constrain(level, 0.0, 100.0);

    Serial.print("distance: ");
    Serial.print(distance, 1);
    Serial.print(" level: ");
    Serial.println(level, 0);
  }
  delay(500);
}
