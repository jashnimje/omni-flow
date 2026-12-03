// Servo sweep
//
// Sweeps a hobby servo from 0 to 180 degrees and back. A servo turns to
// the angle set by the width of a pulse sent 50 times a second, about
// 0.5 ms for 0 degrees and 2.4 ms for 180. The ESP32 uses the ESP32Servo
// library, the other boards a Servo library with the same calls.

#if defined(ARDUINO_ARCH_ESP32)
#include <ESP32Servo.h>
const int SERVO_PIN = 27;  // IO27
#elif defined(ESP8266)
#include <Servo.h>
const int SERVO_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
#include <Servo.h>
const int SERVO_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
#include <Servo.h>
// The Servo library takes Timer1, which stops PWM on pins 9 and 10.
const int SERVO_PIN = 5;
#else
#error "Add the servo pin for this board"
#endif

// Narrow these if the servo buzzes or strains at either end.
const int MIN_PULSE_US = 500;
const int MAX_PULSE_US = 2400;
const int STEP_DELAY_MS = 15;

Servo servo;

void moveTo(int angle) {
  servo.write(angle);
  if (angle % 10 == 0) {
    Serial.print("angle: ");
    Serial.println(angle);
  }
  delay(STEP_DELAY_MS);
}

void setup() {
  Serial.begin(115200);
  servo.attach(SERVO_PIN, MIN_PULSE_US, MAX_PULSE_US);
  Serial.println("Servo sweep started");
}

void loop() {
  for (int angle = 0; angle <= 180; angle++) {
    moveTo(angle);
  }
  for (int angle = 180; angle >= 0; angle--) {
    moveTo(angle);
  }
}
