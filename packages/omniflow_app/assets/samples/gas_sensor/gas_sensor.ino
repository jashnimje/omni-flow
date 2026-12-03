// MQ-2 or MQ-135 gas sensor
//
// Reads an MQ gas sensor module and warns when the level passes a limit.
// The sensor has a small heater and reads true only once it is hot, so
// the sketch waits a minute first. A brand new sensor needs a day or two
// of running before its readings settle.
//
// The module runs from 5 V and its analog output goes up to 5 V. On the
// 3.3 V boards it goes through a divider (10k from AO to the pin, 20k from
// the pin to GND), which brings 5 V down to 3.3 V.

#if defined(ARDUINO_ARCH_ESP32)
const int GAS_PIN = 34;  // IO34, an ADC1 pin, which still reads with Wi-Fi on
const int ALARM_RAW = 2000;  // 12-bit readings
#elif defined(ESP8266)
const int GAS_PIN = A0;
const int ALARM_RAW = 500;
#elif defined(ARDUINO_ARCH_RP2040)
const int GAS_PIN = 26;  // GP26 (A0), header pin 31
const int ALARM_RAW = 500;
#elif defined(ARDUINO_AVR_UNO)
const int GAS_PIN = A0;
const int ALARM_RAW = 500;
#else
#error "Add the analog pin for this board"
#endif

const unsigned long WARM_UP_SECONDS = 60;

bool alarmOn = false;

void setup() {
  Serial.begin(115200);
  Serial.println("Gas sensor warming up for 60 seconds");
  delay(WARM_UP_SECONDS * 1000);
  Serial.println("Gas sensor ready");
}

void loop() {
  // Clean air gives a low reading. Watch it for a while, then set
  // ALARM_RAW a good way above that.
  int raw = analogRead(GAS_PIN);
  Serial.print("gas: ");
  Serial.println(raw);

  bool high = raw >= ALARM_RAW;
  if (high != alarmOn) {
    alarmOn = high;
    Serial.println(high ? "Gas level high" : "Gas level back to normal");
  }
  delay(1000);
}
