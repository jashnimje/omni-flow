// Buzzer melody
//
// Plays a short tune on a passive piezo buzzer, then waits five seconds
// and plays it again. tone() makes a square wave at the note's pitch on
// the pin. A passive buzzer plays that pitch, while an active buzzer has
// its own fixed tone and only beeps.

#if defined(ARDUINO_ARCH_ESP32)
const int BUZZER_PIN = 27;  // IO27
#elif defined(ESP8266)
const int BUZZER_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
const int BUZZER_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
const int BUZZER_PIN = 2;
#else
#error "Add the buzzer pin for this board"
#endif

// Note pitches in Hz, and 0 for a rest.
const int NOTE_C5 = 523;
const int NOTE_D5 = 587;
const int NOTE_E5 = 659;
const int NOTE_G5 = 784;
const int NOTE_C6 = 1047;
const int REST = 0;

const int MELODY[] = {NOTE_C5, NOTE_E5, NOTE_G5, NOTE_C6, REST, NOTE_G5, NOTE_E5, NOTE_D5, NOTE_C5};
// How long each note lasts, in milliseconds.
const int DURATIONS[] = {200, 200, 200, 400, 200, 200, 200, 200, 600};
const int NOTE_COUNT = sizeof(MELODY) / sizeof(MELODY[0]);

void setup() {
  Serial.begin(115200);
  pinMode(BUZZER_PIN, OUTPUT);
  Serial.println("Buzzer melody started");
}

void loop() {
  for (int i = 0; i < NOTE_COUNT; i++) {
    Serial.print("note: ");
    Serial.println(MELODY[i]);
    if (MELODY[i] != REST) {
      tone(BUZZER_PIN, MELODY[i], DURATIONS[i]);
    }
    // A short gap after each note keeps repeated notes apart.
    delay(DURATIONS[i] * 13 / 10);
    noTone(BUZZER_PIN);
  }
  delay(5000);
}
