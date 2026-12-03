// I2C LCD 16x2
//
// Writes two lines on a 16x2 character LCD with an I2C backpack at 0x27:
// a greeting and a seconds counter. The backpack turns the display's
// many wires into the two I2C wires. Turn the blue trimmer on the back if
// the screen lights up but shows no text: it sets the contrast.

#include <Wire.h>
#include <LiquidCrystal_I2C.h>

#if defined(ARDUINO_ARCH_ESP32)
const int SDA_PIN = 21;  // IO21
const int SCL_PIN = 22;  // IO22
#elif defined(ESP8266)
const int SDA_PIN = D2;  // GPIO 4
const int SCL_PIN = D1;  // GPIO 5
#elif defined(ARDUINO_ARCH_RP2040)
const int SDA_PIN = 4;  // GP4, header pin 6
const int SCL_PIN = 5;  // GP5, header pin 7
#elif defined(ARDUINO_AVR_UNO)
// The Uno's I2C pins are fixed: SDA is A4 and SCL is A5.
#else
#error "Add the I2C pins for this board"
#endif

// Backpacks with the PCF8574A chip answer at 0x3F instead.
LiquidCrystal_I2C lcd(0x27, 16, 2);

void startI2C() {
#if defined(ARDUINO_ARCH_ESP32) || defined(ESP8266)
  Wire.begin(SDA_PIN, SCL_PIN);
#elif defined(ARDUINO_ARCH_RP2040)
  Wire.setSDA(SDA_PIN);
  Wire.setSCL(SCL_PIN);
  Wire.begin();
#else
  Wire.begin();
#endif
}

void setup() {
  Serial.begin(115200);
  // lcd.init() starts I2C as well, so start it on the pins above first.
  startI2C();
  lcd.init();
  lcd.backlight();
  lcd.setCursor(0, 0);
  lcd.print("Hello, OmniFlow");
  Serial.println("LCD started");
}

void loop() {
  unsigned long seconds = millis() / 1000;
  lcd.setCursor(0, 1);
  lcd.print("Up ");
  lcd.print(seconds);
  lcd.print(" s   ");  // the spaces clear digits left by a longer number

  Serial.print("seconds: ");
  Serial.println(seconds);
  delay(1000);
}
