// BME280 temperature, humidity and pressure
//
// Reads a BME280 over I2C every two seconds. Breakouts answer at 0x76 or
// 0x77 depending on how their address pad is set, so both are tried.

#include <Wire.h>
#include <Adafruit_BME280.h>

#if defined(ARDUINO_ARCH_ESP32)
const int SDA_PIN = 21;  // IO21
const int SCL_PIN = 22;  // IO22
#elif defined(ESP8266)
const int SDA_PIN = D2;  // GPIO 4
const int SCL_PIN = D1;  // GPIO 5
#elif defined(ARDUINO_ARCH_RP2040)
const int SDA_PIN = 4;  // GP4, header pin 6
const int SCL_PIN = 5;  // GP5, header pin 7
#elif defined(ARDUINO_AVR_UNO)
// The Uno's I2C pins are fixed: SDA is A4 and SCL is A5.
#else
#error "Add the I2C pins for this board"
#endif

Adafruit_BME280 bme;

void startI2C() {
#if defined(ARDUINO_ARCH_ESP32) || defined(ESP8266)
  Wire.begin(SDA_PIN, SCL_PIN);
#elif defined(ARDUINO_ARCH_RP2040)
  Wire.setSDA(SDA_PIN);
  Wire.setSCL(SCL_PIN);
  Wire.begin();
#else
  Wire.begin();
#endif
}

void setup() {
  Serial.begin(115200);
  startI2C();
  if (!bme.begin(0x76, &Wire) && !bme.begin(0x77, &Wire)) {
    Serial.println("No BME280 at 0x76 or 0x77, check the wiring");
    while (true) {
      delay(1000);
    }
  }
  Serial.println("BME280 started");
}

void loop() {
  float temp = bme.readTemperature();
  float humidity = bme.readHumidity();
  // The sensor reports pascals. Hectopascals are the usual weather unit.
  float pressure = bme.readPressure() / 100.0;

  Serial.print("temp: ");
  Serial.print(temp, 1);
  Serial.print(" humidity: ");
  Serial.print(humidity, 1);
  Serial.print(" pressure: ");
  Serial.println(pressure, 1);
  delay(2000);
}
