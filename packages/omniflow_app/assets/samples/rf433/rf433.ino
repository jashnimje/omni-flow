// 433 MHz send and receive
//
// Sends a 24-bit code on the 433 MHz transmitter every five seconds and
// prints every code the receiver hears, such as the ones from a plug-in
// remote socket's handset or a door contact. The receiver's pin raises an
// interrupt on every edge, so the library can time the pulses.

#include <RCSwitch.h>

#if defined(ARDUINO_ARCH_ESP32)
const int TX_PIN = 27;  // IO27
const int RX_PIN = 26;  // IO26
#elif defined(ESP8266)
const int TX_PIN = D6;  // GPIO 12
const int RX_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
const int TX_PIN = 14;  // GP14, header pin 19
const int RX_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
const int TX_PIN = 4;
const int RX_PIN = 2;  // pin 2 is one of the Uno's two interrupt pins
#else
#error "Add the radio pins for this board"
#endif

// Replace with a code the receiver printed to copy a handset's button.
const unsigned long CODE = 5393;
const int CODE_BITS = 24;
const unsigned long SEND_EVERY_MS = 5000;

RCSwitch radio;
unsigned long lastSendMs = 0;

void setup() {
  Serial.begin(115200);
  radio.enableReceive(digitalPinToInterrupt(RX_PIN));
  radio.enableTransmit(TX_PIN);
  // Sending the code several times makes up for a noisy band.
  radio.setRepeatTransmit(10);
  Serial.println("433 MHz radio started");
}

void loop() {
  if (radio.available()) {
    Serial.print("code: ");
    Serial.print(radio.getReceivedValue());
    Serial.print(" bits: ");
    Serial.print(radio.getReceivedBitlength());
    Serial.print(" protocol: ");
    Serial.println(radio.getReceivedProtocol());
    radio.resetAvailable();
  }

  if (millis() - lastSendMs >= SEND_EVERY_MS) {
    lastSendMs = millis();
    // The library turns the receiver off while it sends, so the board
    // does not hear its own code.
    radio.send(CODE, CODE_BITS);
    Serial.print("Sent code ");
    Serial.println(CODE);
  }
}
