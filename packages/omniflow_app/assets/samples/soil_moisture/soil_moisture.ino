// Capacitive soil moisture
//
// Reads a capacitive soil moisture sensor and turns it into a percentage.
// Wetter soil gives a lower reading. Every sensor and soil differs, so
// calibrate: note the raw reading with the probe in dry air and set
// DRY_RAW, then with it in a glass of water and set WET_RAW.

#if defined(ARDUINO_ARCH_ESP32)
const int SOIL_PIN = 34;  // IO34, an ADC1 pin, which still reads with Wi-Fi on
const int DRY_RAW = 3000;  // 12-bit readings
const int WET_RAW = 1300;
#elif defined(ESP8266)
const int SOIL_PIN = A0;
const int DRY_RAW = 780;
const int WET_RAW = 330;
#elif defined(ARDUINO_ARCH_RP2040)
const int SOIL_PIN = 26;  // GP26 (A0), header pin 31
const int DRY_RAW = 780;
const int WET_RAW = 330;
#elif defined(ARDUINO_AVR_UNO)
const int SOIL_PIN = A0;
const int DRY_RAW = 520;  // the Uno reads against 5 V, so the numbers are lower
const int WET_RAW = 260;
#else
#error "Add the analog pin for this board"
#endif

void setup() {
  Serial.begin(115200);
  Serial.println("Soil moisture sensor started");
}

void loop() {
  int raw = analogRead(SOIL_PIN);
  long percent = (long)(DRY_RAW - raw) * 100 / (DRY_RAW - WET_RAW);
  percent = constrain(percent, 0, 100);

  Serial.print("moisture: ");
  Serial.print(percent);
  Serial.print(" raw: ");
  Serial.println(raw);
  delay(1000);
}
