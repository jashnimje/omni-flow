// BLE beacon for presence
//
// Sends a Bluetooth Low Energy beacon advert several times a second: a
// 16-byte UUID that names your group of beacons, then a major and a minor
// number that tell beacons in the group apart. A phone or another board
// that hears it can tell it is near, and roughly how near from the signal
// strength. Give each beacon its own minor number.
//
// The ESP32 uses its core's BLE library. The Pico W uses the BTstack
// library in its core, which needs the Bluetooth stack turned on in the
// board options (IP/Bluetooth Stack: IPv4 + Bluetooth).

// Make your own UUID and put it in both forms below.
#define BEACON_UUID_TEXT "8F3B6A2E-5C1D-4E7A-9B0F-2D4C6E8A1B3C"
const uint8_t BEACON_UUID[16] = {0x8F, 0x3B, 0x6A, 0x2E, 0x5C, 0x1D, 0x4E, 0x7A,
                                 0x9B, 0x0F, 0x2D, 0x4C, 0x6E, 0x8A, 0x1B, 0x3C};
const uint16_t BEACON_MAJOR = 1;
const uint16_t BEACON_MINOR = 1;
// The signal strength a listener sees 1 metre away, in dBm. Listeners
// compare it with what they hear to guess the distance.
const int8_t POWER_AT_1M = -59;

#define BEACON_NAME "OmniFlow beacon"

#if defined(ARDUINO_ARCH_ESP32)
#include <BLEDevice.h>
#include <BLEAdvertising.h>
#include <BLEBeacon.h>

void startBeacon() {
  BLEDevice::init(BEACON_NAME);

  BLEBeacon beacon;
  // The company id and the beacon type bytes this advert layout uses.
  beacon.setManufacturerId(0x4C00);
  // The library sends the UUID's bytes in the order it stores them, so
  // hand it the bytes as they should go out.
  beacon.setProximityUUID(BLEUUID((uint8_t *)BEACON_UUID, 16, false));
  beacon.setMajor(BEACON_MAJOR);
  beacon.setMinor(BEACON_MINOR);
  beacon.setSignalPower(POWER_AT_1M);

  BLEAdvertisementData advert;
  // LE only, discoverable: the board has no classic Bluetooth to offer.
  advert.setFlags(0x06);
  advert.setManufacturerData(beacon.getData());

  BLEAdvertising *advertising = BLEDevice::getAdvertising();
  advertising->setAdvertisementData(advert);
  advertising->start();
}

void runBeacon() {}
#elif defined(ARDUINO_ARCH_RP2040)
#include <BTstackLib.h>

UUID beaconUuid(BEACON_UUID_TEXT);

void startBeacon() {
  BTstack.setup(BEACON_NAME);
  BTstack.iBeaconConfigure(&beaconUuid, BEACON_MAJOR, BEACON_MINOR, (uint8_t)POWER_AT_1M);
  BTstack.startAdvertising();
}

void runBeacon() {
  // BTstack does its work here, so loop() must not block for long.
  BTstack.loop();
}
#else
#error "This sample needs a board with Bluetooth LE: an ESP32 or Pico W"
#endif

unsigned long lastReportMs = 0;

void setup() {
  Serial.begin(115200);
  startBeacon();
  Serial.println("Beacon advertising " BEACON_UUID_TEXT);
}

void loop() {
  runBeacon();
  if (millis() - lastReportMs >= 10000) {
    lastReportMs = millis();
    Serial.print("major: ");
    Serial.print(BEACON_MAJOR);
    Serial.print(" minor: ");
    Serial.println(BEACON_MINOR);
  }
}
