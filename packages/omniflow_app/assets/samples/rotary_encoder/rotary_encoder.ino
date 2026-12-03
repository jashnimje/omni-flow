// Rotary encoder dimmer
//
// Turn the knob to dim an LED up and down, press it to switch the LED off
// and on. The encoder's CLK and DT pins make two square waves a quarter
// step apart, and which one changes first gives the direction. Each click
// of the knob is four changes.
//
// The ESP32 counts in hardware with the ESP32Encoder library. The ESP8266
// and Uno use the Encoder library. That library has no support for the
// Pico W's core, so on the Pico W the sketch counts the steps itself.

#if defined(ARDUINO_ARCH_ESP32)
#include <ESP32Encoder.h>
const int CLK_PIN = 27;  // IO27
const int DT_PIN = 26;   // IO26
const int SW_PIN = 25;   // IO25
const int LED_PIN = 33;  // IO33
#elif defined(ESP8266)
#include <Encoder.h>
const int CLK_PIN = D5;  // GPIO 14
const int DT_PIN = D6;   // GPIO 12
const int SW_PIN = D7;   // GPIO 13
const int LED_PIN = D1;  // GPIO 5
#elif defined(ARDUINO_ARCH_RP2040)
const int CLK_PIN = 15;  // GP15, header pin 20
const int DT_PIN = 14;   // GP14, header pin 19
const int SW_PIN = 13;   // GP13, header pin 17
const int LED_PIN = 12;  // GP12, header pin 16
#elif defined(ARDUINO_AVR_UNO)
#include <Encoder.h>
// 2 and 3 are the Uno's interrupt pins, so no step is missed.
const int CLK_PIN = 2;
const int DT_PIN = 3;
const int SW_PIN = 4;
const int LED_PIN = 5;  // a PWM pin
#else
#error "Add the encoder and LED pins for this board"
#endif

const int STEPS_PER_CLICK = 4;
const int MAX_LEVEL = 20;
const unsigned long DEBOUNCE_MS = 30;

#if defined(ARDUINO_ARCH_ESP32)
ESP32Encoder knob;

void startKnob() {
  ESP32Encoder::useInternalWeakPullResistors = puType::up;
  knob.attachFullQuad(CLK_PIN, DT_PIN);
  knob.clearCount();
}

long knobSteps() {
  return (long)knob.getCount();
}
#elif defined(ARDUINO_ARCH_RP2040)
volatile long steps = 0;
volatile uint8_t lastAB = 0;

// The step each pair of old and new CLK and DT levels means: +1, -1 or 0
// for no move (or a bounce that cancels out).
const int8_t STEP_TABLE[16] = {0, -1, 1, 0, 1, 0, 0, -1, -1, 0, 0, 1, 0, 1, -1, 0};

void onKnobEdge() {
  uint8_t ab = (digitalRead(CLK_PIN) << 1) | digitalRead(DT_PIN);
  steps += STEP_TABLE[(lastAB << 2) | ab];
  lastAB = ab;
}

void startKnob() {
  pinMode(CLK_PIN, INPUT_PULLUP);
  pinMode(DT_PIN, INPUT_PULLUP);
  lastAB = (digitalRead(CLK_PIN) << 1) | digitalRead(DT_PIN);
  attachInterrupt(digitalPinToInterrupt(CLK_PIN), onKnobEdge, CHANGE);
  attachInterrupt(digitalPinToInterrupt(DT_PIN), onKnobEdge, CHANGE);
}

long knobSteps() {
  noInterrupts();
  long now = steps;
  interrupts();
  return now;
}
#else
Encoder knob(CLK_PIN, DT_PIN);

void startKnob() {}

long knobSteps() {
  return knob.read();
}
#endif

int level = MAX_LEVEL / 2;
bool lightOn = true;
long lastClicks = 0;
int lastButton = HIGH;
int stableButton = HIGH;
unsigned long buttonChangeMs = 0;

void showLevel() {
  int duty = lightOn ? level * 255 / MAX_LEVEL : 0;
  analogWrite(LED_PIN, duty);
  Serial.print("level: ");
  Serial.print(lightOn ? level : 0);
  Serial.print(" duty: ");
  Serial.println(duty);
}

void setup() {
  Serial.begin(115200);
  pinMode(SW_PIN, INPUT_PULLUP);
  pinMode(LED_PIN, OUTPUT);
  startKnob();
  showLevel();
}

void loop() {
  long clicks = knobSteps() / STEPS_PER_CLICK;
  if (clicks != lastClicks) {
    level = constrain(level + (int)(clicks - lastClicks), 0, MAX_LEVEL);
    lastClicks = clicks;
    lightOn = true;
    showLevel();
  }

  int reading = digitalRead(SW_PIN);
  if (reading != lastButton) {
    lastButton = reading;
    buttonChangeMs = millis();
  }
  if (millis() - buttonChangeMs >= DEBOUNCE_MS && reading != stableButton) {
    stableButton = reading;
    if (stableButton == LOW) {
      lightOn = !lightOn;
      showLevel();
    }
  }
}
