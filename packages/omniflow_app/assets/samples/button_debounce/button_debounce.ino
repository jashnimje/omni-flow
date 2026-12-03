// Button with debounce
//
// Counts presses of a push button. The button joins the pin to GND and
// the pin's internal pull-up holds it HIGH otherwise, so no resistor is
// needed. A button's contacts bounce for a few milliseconds when they
// close, which would count as several presses, so a change only counts
// once the pin has held still for DEBOUNCE_MS.

#if defined(ARDUINO_ARCH_ESP32)
const int BUTTON_PIN = 27;  // IO27
#elif defined(ESP8266)
const int BUTTON_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
const int BUTTON_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
const int BUTTON_PIN = 2;
#else
#error "Add the button pin for this board"
#endif

// Raise this if a single press still counts twice.
const unsigned long DEBOUNCE_MS = 30;

int lastReading = HIGH;
int stableState = HIGH;
unsigned long lastChangeMs = 0;
unsigned long presses = 0;

void setup() {
  Serial.begin(115200);
  pinMode(BUTTON_PIN, INPUT_PULLUP);
  Serial.println("Press the button");
}

void loop() {
  int reading = digitalRead(BUTTON_PIN);

  // Any change restarts the wait, so bouncing contacts never get through.
  if (reading != lastReading) {
    lastReading = reading;
    lastChangeMs = millis();
  }

  if (millis() - lastChangeMs >= DEBOUNCE_MS && reading != stableState) {
    stableState = reading;
    // LOW means pressed, because the button pulls the pin to GND.
    if (stableState == LOW) {
      presses++;
      Serial.print("presses: ");
      Serial.println(presses);
    }
  }
}
