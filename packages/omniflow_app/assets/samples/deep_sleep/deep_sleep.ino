// Deep sleep battery sensor
//
// Wakes once a minute, reads the battery voltage, prints it and goes back
// to sleep. Asleep, the chip draws a tiny fraction of its running current,
// which is what lets a sensor run for months on one cell. Put your own
// sensor's reading in report() next to the battery's.
//
// How each board sleeps:
// - ESP32: deep sleep with a timer. Waking restarts the sketch from
//   setup().
// - ESP8266: ESP.deepSleep. The timer wakes the chip by pulling D0 (GPIO
//   16) low, so D0 must be wired to RST. Take that wire off to upload.
// - Uno: the LowPower library powers the chip down for 8 seconds at a
//   time. The sketch carries on in loop() where it left off.

const unsigned long SLEEP_SECONDS = 60;

#if defined(ARDUINO_ARCH_ESP32)
// Two 100k resistors halve the battery voltage, so 4.2 V reads as 2.1 V.
const int BATTERY_PIN = 34;  // IO34

float readBattery() {
  return analogReadMilliVolts(BATTERY_PIN) * 2 / 1000.0;
}

void sleepNow() {
  esp_sleep_enable_timer_wakeup(SLEEP_SECONDS * 1000000ULL);
  esp_deep_sleep_start();
}
#elif defined(ESP8266)
// The NodeMCU board already has a divider on A0 that reads 3.3 V as full
// scale. The 100k resistor in front of it stretches that to 4.2 V.
const int BATTERY_PIN = A0;

float readBattery() {
  return analogRead(BATTERY_PIN) * 4.2 / 1023.0;
}

void sleepNow() {
  ESP.deepSleep(SLEEP_SECONDS * 1000000ULL);
}
#elif defined(ARDUINO_AVR_UNO)
#include <LowPower.h>
// Two 100k resistors halve the battery voltage. The Uno reads against its
// own supply, which is the regulator's 3.3 V here.
const int BATTERY_PIN = A0;
const float SUPPLY_VOLTS = 3.3;

float readBattery() {
  return analogRead(BATTERY_PIN) * SUPPLY_VOLTS / 1023.0 * 2;
}

void sleepNow() {
  // 8 seconds is the longest the watchdog timer can sleep in one go.
  for (unsigned long slept = 0; slept < SLEEP_SECONDS; slept += 8) {
    LowPower.powerDown(SLEEP_8S, ADC_OFF, BOD_OFF);
  }
}
#else
#error "This sample covers the ESP32, ESP8266 and Uno"
#endif

void report() {
  Serial.print("battery: ");
  Serial.println(readBattery(), 2);
}

void setup() {
  Serial.begin(115200);
  report();
}

void loop() {
  Serial.println("Sleeping");
  // Send everything still queued before the serial port powers down.
  Serial.flush();
  sleepNow();
  // Only the Uno gets here. The ESP boards start again from setup().
  report();
}
