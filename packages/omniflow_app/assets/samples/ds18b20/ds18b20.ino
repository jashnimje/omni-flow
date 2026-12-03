// DS18B20 waterproof temperature
//
// Reads a DS18B20 every second. The sensor talks over one data wire
// (1-Wire), which needs a 4.7k pull-up to VCC. Several sensors can share
// the same wire: each one shows up as the next index.

#include <OneWire.h>
#include <DallasTemperature.h>

#if defined(ARDUINO_ARCH_ESP32)
const int ONE_WIRE_PIN = 27;  // IO27
#elif defined(ESP8266)
const int ONE_WIRE_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
const int ONE_WIRE_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
const int ONE_WIRE_PIN = 2;
#else
#error "Add the 1-Wire pin for this board"
#endif

OneWire oneWire(ONE_WIRE_PIN);
DallasTemperature sensors(&oneWire);

void setup() {
  Serial.begin(115200);
  sensors.begin();
  Serial.print("DS18B20 sensors found: ");
  Serial.println(sensors.getDeviceCount());
}

void loop() {
  sensors.requestTemperatures();
  float temp = sensors.getTempCByIndex(0);
  if (temp == DEVICE_DISCONNECTED_C) {
    Serial.println("No reading from the DS18B20, check the wiring and pull-up");
  } else {
    Serial.print("temp: ");
    Serial.println(temp, 2);
  }
  delay(1000);
}
