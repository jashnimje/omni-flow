// OLED SSD1306 display
//
// Shows a title and a seconds counter on a 128x64 I2C OLED at 0x3C. The
// library draws into a buffer in memory and display() sends the whole
// buffer to the screen, so draw everything first and then call it once.

#include <Wire.h>
#include <Adafruit_GFX.h>
#include <Adafruit_SSD1306.h>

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

const int SCREEN_WIDTH = 128;
const int SCREEN_HEIGHT = 64;
// Some screens answer at 0x3D instead.
const uint8_t SCREEN_ADDRESS = 0x3C;

// -1: the screen has no reset pin wired.
Adafruit_SSD1306 display(SCREEN_WIDTH, SCREEN_HEIGHT, &Wire, -1);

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
  startI2C();
  if (!display.begin(SSD1306_SWITCHCAPVCC, SCREEN_ADDRESS)) {
    Serial.println("No SSD1306 screen found, check the wiring and address");
    while (true) {
      delay(1000);
    }
  }
  Serial.println("OLED started");
}

void loop() {
  unsigned long seconds = millis() / 1000;

  display.clearDisplay();
  display.setTextColor(SSD1306_WHITE);
  display.setTextSize(1);
  display.setCursor(0, 0);
  display.println(F("OmniFlow"));
  display.setTextSize(3);
  display.setCursor(0, 24);
  display.print(seconds);
  display.setTextSize(1);
  display.print(F(" s"));
  display.display();

  Serial.print("seconds: ");
  Serial.println(seconds);
  delay(1000);
}
