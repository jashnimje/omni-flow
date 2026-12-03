// SIM800L SMS alert
//
// Sends a text message when a button or a door contact closes, at most
// once a minute. The SIM800L is a mobile network modem driven with plain
// text AT commands over a serial port. Anything typed in the serial
// monitor goes straight to the modem too, so you can try commands such as
// AT+CSQ (signal strength) by hand.
//
// The modem needs its own supply: about 4 V that can give 2 A peaks when
// it transmits, such as a lithium cell. A USB port or the board's 3.3 V
// pin cannot, and the modem keeps restarting. Join its ground to the
// board's.

// The number to text, in international format.
#define PHONE_NUMBER "+15551234567"
#define ALERT_TEXT "OmniFlow alert: the sensor was triggered"

#if defined(ARDUINO_ARCH_ESP32)
const int MODEM_RX_PIN = 16;  // IO16, takes the modem's TXD
const int MODEM_TX_PIN = 17;  // IO17, goes to the modem's RXD
const int BUTTON_PIN = 27;    // IO27
HardwareSerial &modem = Serial2;
#elif defined(ESP8266)
// The ESP8266's one full serial port is the USB one, so the modem gets a
// software serial port.
#include <SoftwareSerial.h>
const int MODEM_RX_PIN = D5;  // GPIO 14
const int MODEM_TX_PIN = D6;  // GPIO 12
const int BUTTON_PIN = D7;    // GPIO 13
SoftwareSerial modem(MODEM_RX_PIN, MODEM_TX_PIN);
#elif defined(ARDUINO_ARCH_RP2040)
const int MODEM_TX_PIN = 8;  // GP8, header pin 11, goes to the modem's RXD
const int MODEM_RX_PIN = 9;  // GP9, header pin 12, takes the modem's TXD
const int BUTTON_PIN = 15;   // GP15, header pin 20
SerialUART &modem = Serial2;
#elif defined(ARDUINO_AVR_UNO)
// The Uno's one serial port is the USB one, so the modem gets a software
// serial port. Pin 3 sends 5 V, which the divider brings down for the
// modem's 2.8 V input.
#include <SoftwareSerial.h>
const int MODEM_RX_PIN = 2;
const int MODEM_TX_PIN = 3;
const int BUTTON_PIN = 4;
SoftwareSerial modem(MODEM_RX_PIN, MODEM_TX_PIN);
#else
#error "Add the modem and button pins for this board"
#endif

const long MODEM_BAUD = 9600;
const unsigned long MIN_GAP_MS = 60000;

unsigned long lastAlertMs = 0;
bool alertSent = false;

void startModemPort() {
#if defined(ARDUINO_ARCH_ESP32)
  modem.begin(MODEM_BAUD, SERIAL_8N1, MODEM_RX_PIN, MODEM_TX_PIN);
#elif defined(ARDUINO_ARCH_RP2040)
  modem.setTX(MODEM_TX_PIN);
  modem.setRX(MODEM_RX_PIN);
  modem.begin(MODEM_BAUD);
#else
  modem.begin(MODEM_BAUD);
#endif
}

// Copies whatever the modem says to the serial monitor for waitMs.
void showReply(unsigned long waitMs) {
  unsigned long start = millis();
  while (millis() - start < waitMs) {
    while (modem.available()) {
      Serial.write(modem.read());
    }
  }
}

void command(const char *text, unsigned long waitMs = 500) {
  modem.println(text);
  showReply(waitMs);
}

void sendSms() {
  Serial.println("Sending the alert to " PHONE_NUMBER);
  command("AT+CMGF=1");  // text mode, not PDU mode
  modem.print("AT+CMGS=\"" PHONE_NUMBER "\"\r");
  showReply(500);  // the modem answers with a > prompt
  modem.print(ALERT_TEXT);
  modem.write(26);  // Ctrl+Z ends the message and sends it
  showReply(5000);
}

void setup() {
  Serial.begin(115200);
  pinMode(BUTTON_PIN, INPUT_PULLUP);
  startModemPort();
  // The modem takes a few seconds to start and find the network.
  delay(3000);
  command("AT");        // OK means the modem hears the board
  command("AT+CSQ");    // signal: 10 or more is usable, 99 is none
  command("AT+CREG?");  // 0,1 or 0,5 means registered on the network
  Serial.println("Ready, close the button to send an alert");
}

void loop() {
  while (Serial.available()) {
    modem.write(Serial.read());
  }
  while (modem.available()) {
    Serial.write(modem.read());
  }

  bool pressed = digitalRead(BUTTON_PIN) == LOW;
  if (pressed && !alertSent && (lastAlertMs == 0 || millis() - lastAlertMs >= MIN_GAP_MS)) {
    sendSms();
    lastAlertMs = millis();
    alertSent = true;
  }
  // Wait for the button to open again before the next alert can go.
  if (!pressed) {
    alertSent = false;
  }
}
