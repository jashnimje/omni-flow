// IR receive and learn
//
// Prints the code of every button pressed on an IR remote pointed at the
// receiver. The receiver strips the 38 kHz carrier and hands the pin a
// clean on and off signal, which the library decodes. Note the protocol,
// address and command it prints, and the IR send sample can send them.
//
// The ESP32 and ESP8266 use the IRremoteESP8266 library, the Pico W and
// Uno the IRremote library. Both print the same line.

#if defined(ARDUINO_ARCH_ESP32)
const int IR_RECEIVE_PIN = 27;  // IO27
#elif defined(ESP8266)
const int IR_RECEIVE_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
const int IR_RECEIVE_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
const int IR_RECEIVE_PIN = 2;
#else
#error "Add the IR receiver pin for this board"
#endif

void printCode(const String &protocol, uint32_t address, uint32_t command) {
  Serial.print("Received ");
  Serial.print(protocol);
  Serial.print(" address 0x");
  Serial.print(address, HEX);
  Serial.print(" command 0x");
  Serial.println(command, HEX);
}

#if defined(ARDUINO_ARCH_ESP32) || defined(ESP8266)
#include <IRremoteESP8266.h>
#include <IRrecv.h>
#include <IRutils.h>
IRrecv irrecv(IR_RECEIVE_PIN);
decode_results results;

void startIr() {
  irrecv.enableIRIn();
}

void readIr() {
  if (irrecv.decode(&results)) {
    printCode(typeToString(results.decode_type), results.address, results.command);
    irrecv.resume();
  }
}
#else
// No LED flash on each frame: the Pico W's LED is on the radio chip, which
// the library's fast pin writes cannot reach.
#define NO_LED_FEEDBACK_CODE
#include <IRremote.hpp>

void startIr() {
  IrReceiver.begin(IR_RECEIVE_PIN, DISABLE_LED_FEEDBACK);
}

void readIr() {
  if (IrReceiver.decode()) {
    // Holding a button sends repeat frames, which carry no new code.
    if (!(IrReceiver.decodedIRData.flags & IRDATA_FLAGS_IS_REPEAT)) {
      printCode(getProtocolString(IrReceiver.decodedIRData.protocol),
                IrReceiver.decodedIRData.address,
                IrReceiver.decodedIRData.command);
    }
    IrReceiver.resume();
  }
}
#endif

void setup() {
  Serial.begin(115200);
  startIr();
  Serial.println("Point a remote at the receiver and press a button");
}

void loop() {
  readIr();
}
