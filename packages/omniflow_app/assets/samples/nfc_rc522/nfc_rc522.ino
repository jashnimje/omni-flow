// RC522 NFC reader
//
// Prints the ID (UID) of every NFC card or key fob held to an RC522
// reader. The reader talks over SPI: SCK clocks the bits, MOSI carries
// them to the reader, MISO back, and SS picks the reader on a shared bus.
// The RC522 runs from 3.3 V only. 5 V on its VCC pin damages it.
//
// A UID is easy to copy, so use it to tell your own tags apart, not as a
// lock.

#include <SPI.h>
#include <MFRC522.h>

#if defined(ARDUINO_ARCH_ESP32)
const int SCK_PIN = 18;   // IO18
const int MISO_PIN = 19;  // IO19
const int MOSI_PIN = 23;  // IO23
const int SS_PIN = 4;     // IO4
const int RST_PIN = 27;   // IO27
#elif defined(ESP8266)
// SCK D5, MISO D6 and MOSI D7 are the ESP8266's fixed SPI pins.
const int SS_PIN = D2;   // GPIO 4
const int RST_PIN = D1;  // GPIO 5
#elif defined(ARDUINO_ARCH_RP2040)
const int MISO_PIN = 16;  // GP16, header pin 21
const int SS_PIN = 17;    // GP17, header pin 22
const int SCK_PIN = 18;   // GP18, header pin 24
const int MOSI_PIN = 19;  // GP19, header pin 25
const int RST_PIN = 22;   // GP22, header pin 29
#elif defined(ARDUINO_AVR_UNO)
// SCK 13, MISO 12 and MOSI 11 are the Uno's fixed SPI pins.
const int SS_PIN = 10;
const int RST_PIN = 9;
#else
#error "Add the reader's pins for this board"
#endif

MFRC522 reader(SS_PIN, RST_PIN);

void startSpi() {
#if defined(ARDUINO_ARCH_ESP32)
  SPI.begin(SCK_PIN, MISO_PIN, MOSI_PIN, SS_PIN);
#elif defined(ARDUINO_ARCH_RP2040)
  SPI.setRX(MISO_PIN);
  SPI.setSCK(SCK_PIN);
  SPI.setTX(MOSI_PIN);
  SPI.begin();
#else
  SPI.begin();
#endif
}

void setup() {
  Serial.begin(115200);
  startSpi();
  reader.PCD_Init();
  // 0x00 or 0xFF means no reader answered, so check the wiring. Any other
  // value is the reader chip's version.
  byte version = reader.PCD_ReadRegister(MFRC522::VersionReg);
  Serial.print("Reader version 0x");
  Serial.println(version, HEX);
  Serial.println("Hold a card to the reader");
}

void loop() {
  if (!reader.PICC_IsNewCardPresent() || !reader.PICC_ReadCardSerial()) {
    delay(50);
    return;
  }

  Serial.print("Card UID:");
  for (byte i = 0; i < reader.uid.size; i++) {
    Serial.print(reader.uid.uidByte[i] < 0x10 ? " 0" : " ");
    Serial.print(reader.uid.uidByte[i], HEX);
  }
  Serial.println();

  // Tell the card to go quiet, so it is not read again while it stays put.
  reader.PICC_HaltA();
}
