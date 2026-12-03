// A 16x2 HD44780 LCD behind a PCF8574 backpack, for the host tests: it
// decodes the bytes the board writes to the backpack into the screen they
// would show, and checks the 4-bit set up and its waits against the
// HD44780 datasheet (figure 24 and table 6).
//
// The backpack's pins: P0 RS, P1 RW, P2 E, P3 the backlight, P4 to P7 D4 to
// D7. The LCD latches D4 to D7 as E falls.
#ifndef OMNI_FAKE_LCD_H
#define OMNI_FAKE_LCD_H

#include <stdint.h>
#include <string.h>

#include <string>

class FakeLcd {
 public:
  FakeLcd() { reset(); }

  // The LCD as it is at power on: 8-bit mode, blank, off.
  void reset() {
    memset(ddram_, ' ', sizeof(ddram_));
    address_ = 0;
    fourBit = false;
    on = false;
    twoLines = false;
    light = false;
    setupOk = true;
    tooSoon = 0;
    nibbles8_ = 0;
    high_ = false;
    en_ = false;
    busyUntil_ = 0;
    last_ = 0;
  }

  // Bytes written to the backpack at ms.
  void write(const uint8_t* data, int len, unsigned long ms) {
    for (int i = 0; i < len; i++) {
      uint8_t b = data[i];
      light = (b & 0x08) != 0;
      bool en = (b & 0x04) != 0;
      if (en_ && !en) latch(last_, ms);
      en_ = en;
      last_ = b;
    }
  }

  // Row 0 or 1, the 16 characters as the LCD's codes.
  std::string line(int row) const {
    return std::string((const char*)ddram_ + (row ? 0x40 : 0), 16);
  }
  // Whether the set up finished as the datasheet asks.
  bool ready() const { return fourBit && on && twoLines && setupOk; }

  bool fourBit, on, twoLines, light;
  // False once a set up step came out of order or too soon after the last.
  bool setupOk;
  // Commands that came while the LCD was still busy with a clear.
  int tooSoon;

 private:
  void latch(uint8_t v, unsigned long ms) {
    uint8_t nibble = (uint8_t)(v >> 4);
    bool rs = v & 0x01;
    if (!fourBit) {
      // In 8-bit mode one nibble is a whole function set; D0 to D3 are not
      // wired. Set up is 3, 3, 3 (4.1 ms, then 100 us apart), then 2. The
      // clock counts in whole ms, so a 4.1 ms wait reads as at least 5.
      bool want3 = nibbles8_ < 3;
      if (rs || nibble != (want3 ? 0x3 : 0x2)) setupOk = false;
      if (nibbles8_ == 1 && ms - lastNibble_ < 5) setupOk = false;
      if (nibbles8_ >= 2 && ms - lastNibble_ < 1) setupOk = false;
      lastNibble_ = ms;
      nibbles8_++;
      if (nibble == 0x2) fourBit = true;
      return;
    }
    if (!high_) {
      hi_ = nibble;
      high_ = true;
      return;
    }
    high_ = false;
    uint8_t b = (uint8_t)((hi_ << 4) | nibble);
    if ((long)(ms - busyUntil_) < 0) tooSoon++;
    if (rs) {
      ddram_[address_ & 0x7F] = b;
      address_ = (uint8_t)((address_ + 1) & 0x7F);
    } else if (b & 0x80) {
      address_ = (uint8_t)(b & 0x7F);
    } else if (b & 0x40) {
      // CGRAM: no custom characters are drawn here.
    } else if (b & 0x20) {
      twoLines = (b & 0x08) != 0;
      if (b & 0x10) {
        // Back to 8-bit mode: the 3, 3 of a set up sent again to an LCD
        // already in 4-bit mode arrive as this one byte.
        fourBit = false;
        nibbles8_ = 2;
        lastNibble_ = ms;
      }
    } else if (b & 0x08) {
      on = (b & 0x04) != 0;
    } else if (b == 0x01 || (b & 0xFE) == 0x02) {
      if (b == 0x01) memset(ddram_, ' ', sizeof(ddram_));
      address_ = 0;
      // Clear and home take 1.52 ms. The next command must come after,
      // and at least 3 whole ms on this clock is more than 2 real ms.
      busyUntil_ = ms + 3;
    }
  }

  uint8_t ddram_[0x80];
  uint8_t address_;
  int nibbles8_;
  unsigned long lastNibble_ = 0;
  bool high_;
  uint8_t hi_ = 0;
  bool en_;
  uint8_t last_;
  unsigned long busyUntil_;
};

#endif
