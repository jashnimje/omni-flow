// IR send
//
// Sends one NEC remote control code every five seconds: address 0x00,
// command 0x45. A pin cannot drive an IR LED hard enough for a useful
// range, so it switches a transistor and the transistor drives the LED
// from 5 V. The library flashes the LED at 38 kHz, the carrier the
// receivers in TVs and air conditioners listen for.
//
// The ESP32 and ESP8266 use the IRremoteESP8266 library, the Pico W and
// Uno the IRremote library. Both send the same frame.

#if defined(ARDUINO_ARCH_ESP32)
const int IR_LED_PIN = 27;  // IO27
#elif defined(ESP8266)
const int IR_LED_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
const int IR_LED_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
// IRremote makes the 38 kHz with Timer2, which can only drive pin 3.
const int IR_LED_PIN = 3;
#else
#error "Add the IR LED pin for this board"
#endif

// Swap in the address and command the IR receive sample printed for your
// own remote.
const uint16_t NEC_ADDRESS = 0x00;
const uint8_t NEC_COMMAND = 0x45;

#if defined(ARDUINO_ARCH_ESP32) || defined(ESP8266)
#include <IRremoteESP8266.h>
#include <IRsend.h>
IRsend irsend(IR_LED_PIN);

void startIr() {
  irsend.begin();
}

void sendCode() {
  // This library takes the whole 32-bit NEC frame, so build it from the
  // address and command and their inverted copies.
  uint32_t data = irsend.encodeNEC(NEC_ADDRESS, NEC_COMMAND);
  irsend.sendNEC(data);
}
#else
// No LED flash on each frame: the Pico W's LED is on the radio chip, which
// the library's fast pin writes cannot reach.
#define NO_LED_FEEDBACK_CODE
#include <IRremote.hpp>

void startIr() {
#if defined(IR_SEND_PIN)
  IrSender.begin();  // the pin is fixed by the timer
#else
  IrSender.begin(IR_LED_PIN);
#endif
}

void sendCode() {
  IrSender.sendNEC(NEC_ADDRESS, NEC_COMMAND, 0);
}
#endif

void setup() {
  Serial.begin(115200);
  startIr();
  Serial.println("IR send started");
}

void loop() {
  sendCode();
  Serial.print("Sent NEC address 0x");
  Serial.print(NEC_ADDRESS, HEX);
  Serial.print(" command 0x");
  Serial.println(NEC_COMMAND, HEX);
  delay(5000);
}
