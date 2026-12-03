// NeoPixel WS2812 strip
//
// Runs a rainbow along a strip of WS2812B LEDs. Each LED takes its colour
// from one data wire and passes the rest on down the strip. The 330 ohm
// resistor on the data line stops ringing, and the 1000 uF capacitor
// across the supply soaks up the surge when the strip turns on.

#include <Adafruit_NeoPixel.h>

#if defined(ARDUINO_ARCH_ESP32)
const int DATA_PIN = 27;  // IO27
#elif defined(ESP8266)
const int DATA_PIN = D5;  // GPIO 14
#elif defined(ARDUINO_ARCH_RP2040)
const int DATA_PIN = 15;  // GP15, header pin 20
#elif defined(ARDUINO_AVR_UNO)
const int DATA_PIN = 6;
#else
#error "Add the strip's data pin for this board"
#endif

// Each LED draws up to 60 mA at full white, so size the 5 V supply for
// LED_COUNT x 60 mA. Brightness 50 of 255 keeps 8 LEDs well inside what
// the board's 5 V pin can give.
const int LED_COUNT = 8;
const uint8_t BRIGHTNESS = 50;

Adafruit_NeoPixel strip(LED_COUNT, DATA_PIN, NEO_GRB + NEO_KHZ800);
uint16_t firstHue = 0;
unsigned long lastReportMs = 0;

void setup() {
  Serial.begin(115200);
  strip.begin();
  strip.setBrightness(BRIGHTNESS);
  strip.show();  // all LEDs off
  Serial.println("NeoPixel strip started");
}

void loop() {
  // Spread one turn of the colour wheel along the strip, then turn the
  // wheel a little each frame so the colours flow.
  for (int i = 0; i < LED_COUNT; i++) {
    uint16_t hue = firstHue + (uint32_t)i * 65536 / LED_COUNT;
    strip.setPixelColor(i, strip.gamma32(strip.ColorHSV(hue)));
  }
  strip.show();
  firstHue += 256;

  if (millis() - lastReportMs >= 1000) {
    lastReportMs = millis();
    Serial.print("hue: ");
    Serial.println(firstHue);
  }
  delay(20);
}
