// DHT22 temperature and humidity
//
// Reads a DHT22 every two seconds and prints the temperature in degrees C
// and the relative humidity in percent. The data line needs a 10k pull-up
// to VCC: many DHT22 boards have one fitted, a bare sensor does not.

#include <DHT.h>

#if defined(ARDUINO_ARCH_ESP32)
const int DHT_PIN = 27;  // IO27
#elif defined(ESP8266)
const int DHT_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
const int DHT_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
const int DHT_PIN = 2;
#else
#error "Add the DHT22 pin for this board"
#endif

// Change DHT22 to DHT11 for the blue DHT11 sensor.
DHT dht(DHT_PIN, DHT22);

void setup() {
  Serial.begin(115200);
  dht.begin();
  Serial.println("DHT22 started");
}

void loop() {
  // The DHT22 gives a new reading at most every two seconds.
  delay(2000);

  float humidity = dht.readHumidity();
  float temp = dht.readTemperature();
  if (isnan(humidity) || isnan(temp)) {
    Serial.println("No reading from the DHT22, check the wiring and pull-up");
    return;
  }

  Serial.print("temp: ");
  Serial.print(temp, 1);
  Serial.print(" humidity: ");
  Serial.println(humidity, 1);
}
