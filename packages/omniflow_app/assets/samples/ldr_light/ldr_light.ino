// LDR light level
//
// Reads how bright it is with a light dependent resistor (LDR). The LDR
// and a 10k resistor make a voltage divider: the LDR's resistance falls in
// bright light, so the voltage at the middle, and the reading, rises.

#if defined(ARDUINO_ARCH_ESP32)
const int LIGHT_PIN = 34;  // IO34, an ADC1 pin, which still reads with Wi-Fi on
const int ADC_MAX = 4095;  // 12-bit readings
#elif defined(ESP8266)
const int LIGHT_PIN = A0;  // the only analog pin
const int ADC_MAX = 1023;
#elif defined(ARDUINO_ARCH_RP2040)
const int LIGHT_PIN = 26;  // GP26 (A0), header pin 31
const int ADC_MAX = 1023;
#elif defined(ARDUINO_AVR_UNO)
const int LIGHT_PIN = A0;
const int ADC_MAX = 1023;
#else
#error "Add the analog pin for this board"
#endif

void setup() {
  Serial.begin(115200);
  Serial.println("Light sensor started");
}

void loop() {
  int raw = analogRead(LIGHT_PIN);
  int percent = (long)raw * 100 / ADC_MAX;

  Serial.print("light: ");
  Serial.print(percent);
  Serial.print(" raw: ");
  Serial.println(raw);
  delay(500);
}
