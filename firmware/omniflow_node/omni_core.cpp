#include "omni_core.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

namespace omni {

void Out::writeP(const char* text) {
#ifdef __AVR__
  char buf[17];
  uint8_t n = 0;
  char c;
  while ((c = (char)pgm_read_byte(text++))) {
    buf[n++] = c;
    if (n == sizeof(buf) - 1) {
      buf[n] = 0;
      write(buf);
      n = 0;
    }
  }
  buf[n] = 0;
  if (n) write(buf);
#else
  write(text);
#endif
}

bool named(const char* cmd, const char* literal) {
#ifdef __AVR__
  return strcmp_P(cmd, literal) == 0;
#else
  return strcmp(cmd, literal) == 0;
#endif
}

// Whether text starts with a literal made with OMNI_P.
static bool prefixed(const char* text, const char* literal) {
#ifdef __AVR__
  return strncmp_P(text, literal, strlen_P(literal)) == 0;
#else
  return strncmp(text, literal, strlen(literal)) == 0;
#endif
}

// ---------------------------------------------------------------- profiles

static const uint8_t DIGITAL = CAP_IN | CAP_PULLUP | CAP_OUT;

uint8_t esp32Caps(int pin) {
  if (pin < 0 || pin > 39) return 0;
  if (pin == 1 || pin == 3) return 0;  // UART0, the USB serial port
  if (pin >= 6 && pin <= 11) return 0;  // SPI flash
  if (pin == 20 || pin == 24 || (pin >= 28 && pin <= 31)) return 0;  // not bonded out
  if (pin >= 34) return CAP_IN | CAP_ADC;  // input only, with no pull-up
  uint8_t caps = DIGITAL | CAP_PWM | CAP_SERVO;
  // Only ADC1 (32 to 39) reads while Wi-Fi is on; ADC2 pins are left digital.
  if (pin == 32 || pin == 33) caps |= CAP_ADC;
  if (pin == 0 || pin == 2 || pin == 5 || pin == 12 || pin == 15) caps |= CAP_STRAP;
  return caps;
}

// An ESP32-S3 module with 16 MB of quad flash and 8 MB of octal PSRAM
// (N16R8). GPIO 22 to 25 do not exist.
uint8_t esp32s3Caps(int pin) {
  if (pin < 0 || pin > 48 || (pin >= 22 && pin <= 25)) return 0;
  if (pin == 19 || pin == 20) return 0;  // the native USB port
  if (pin >= 26 && pin <= 32) return 0;  // the SPI flash
  if (pin >= 33 && pin <= 37) return 0;  // the octal PSRAM
  if (pin == 43 || pin == 44) return 0;  // UART0, the second USB port's bridge
  if (pin == 45) return 0;  // strapping: high at boot picks 1.8 V flash
  uint8_t caps = DIGITAL | CAP_PWM | CAP_SERVO;
  // ADC1 is 1 to 10; ADC2 (11 to 20) does not read while Wi-Fi is on.
  if (pin >= 1 && pin <= 10) caps |= CAP_ADC;
  if (pin == 0 || pin == 3 || pin == 46) caps |= CAP_STRAP;
  return caps;
}

uint8_t esp8266Caps(int pin) {
  if (pin == 17) return CAP_ADC;  // A0 is analog only
  if (pin == 0 || pin == 2 || pin == 15) return DIGITAL | CAP_PWM | CAP_SERVO | CAP_STRAP;
  if (pin == 4 || pin == 5 || (pin >= 12 && pin <= 14)) return DIGITAL | CAP_PWM | CAP_SERVO;
  if (pin == 16) return CAP_IN | CAP_OUT;  // a pull-down, not a pull-up
  return 0;  // 1 and 3 are serial, 6 to 11 are flash
}

// Both of the ESP-01's GPIOs must be high at boot, or it starts in its
// flash loader (GPIO0) or not at all (GPIO2).
uint8_t esp01Caps(int pin) { return (pin == 0 || pin == 2) ? DIGITAL | CAP_PWM | CAP_SERVO | CAP_STRAP : 0; }

uint8_t picoWCaps(int pin) {
  if (pin >= 0 && pin <= 22) return DIGITAL | CAP_PWM | CAP_SERVO;
  if (pin >= 26 && pin <= 28) return DIGITAL | CAP_PWM | CAP_SERVO | CAP_ADC;
  return 0;  // 23, 24, 25 and 29 belong to the CYW43 radio
}

uint8_t unoCaps(int pin) {
  if (pin >= 2 && pin <= 13) {
    bool pwm = pin == 3 || pin == 5 || pin == 6 || pin == 9 || pin == 10 || pin == 11;
    // The Servo library takes Timer1, which is the PWM on 9 and 10.
    bool servo = pin != 9 && pin != 10;
    return DIGITAL | (servo ? CAP_SERVO : 0) | (pwm ? CAP_PWM : 0);
  }
  if (pin >= 14 && pin <= 19) return DIGITAL | CAP_ADC;  // A0..A5
  return 0;  // 0 and 1 are the USB serial port
}

uint8_t hostCaps(int pin) {
  if (pin >= 0 && pin <= 15) return DIGITAL | CAP_PWM | CAP_SERVO;
  if (pin >= 16 && pin <= 19) return CAP_IN | CAP_PULLUP | CAP_ADC;
  return 0;
}

// The bus pins are each core's SPI and Wire defaults (pins_arduino.h), which
// omniflow_node.ino checks at compile time.
const BoardProfile BOARD_ESP32 = {"esp32", esp32Caps, {18, 19, 23, -1}, {21, 22}};
// The S3's SPI master needs no SS output; 10 is only the default chip select.
const BoardProfile BOARD_ESP32S3 = {"esp32s3", esp32s3Caps, {12, 13, 11, -1}, {8, 9}};
const BoardProfile BOARD_ESP8266 = {"esp8266", esp8266Caps, {14, 12, 13, -1}, {4, 5}};
// The ESP-01 has no SPI pins, and its I2C goes on its only two GPIOs, which
// a part's pull-ups keep high at boot as they must be.
const BoardProfile BOARD_ESP01 = {"esp01", esp01Caps, {-1, -1, -1, -1}, {0, 2}};
const BoardProfile BOARD_PICO_W = {"pico_w", picoWCaps, {18, 16, 19, -1}, {4, 5}};
// An AVR SPI master drops out of master mode when its SS pin (10) is an
// input pulled low, so 10 stays an output while the RC522 is on.
const BoardProfile BOARD_UNO = {"uno", unoCaps, {13, 12, 11, 10}, {18, 19}};
const BoardProfile BOARD_HOST = {"host", hostCaps, {13, 12, 11, -1}, {14, 15}};

// ---------------------------------------------------------------- NEC

uint32_t necFrame(uint16_t address, uint8_t command) {
  uint8_t b0, b1;
  if (address <= 0xFF) {
    b0 = (uint8_t)address;
    b1 = (uint8_t)(~address & 0xFF);
  } else {
    b0 = (uint8_t)(address & 0xFF);
    b1 = (uint8_t)(address >> 8);
  }
  return (uint32_t)b0 | ((uint32_t)b1 << 8) | ((uint32_t)command << 16) | ((uint32_t)(uint8_t)~command << 24);
}

uint32_t necFromMsbCode(uint32_t code) {
  uint32_t out = 0;
  for (int i = 0; i < 32; i++) {
    if (code & (1UL << (31 - i))) out |= (1UL << i);
  }
  return out;
}

void necPulse(uint32_t bits, int i, uint16_t* markUs, uint16_t* spaceUs) {
  if (i == 0) {
    *markUs = 9000;
    *spaceUs = 4500;
    return;
  }
  *markUs = 562;
  if (i > 32) {
    *spaceUs = 0;
    return;
  }
  *spaceUs = (bits >> (i - 1)) & 1 ? 1687 : 562;
}

// ---------------------------------------------------------------- 433 MHz RF

// RCSwitch's protocols 1 to 3 (RCSwitch.cpp, proto[]): the pulse length, then
// sync, zero and one as high and low pulse counts.
#ifdef __AVR__
#define OMNI_FLASH PROGMEM
#else
#define OMNI_FLASH
#endif
static const RfProtocol RF_PROTOCOLS[] OMNI_FLASH = {
    {1, 350, 1, 31, 1, 3, 3, 1},
    {2, 650, 1, 10, 1, 2, 2, 1},
    {3, 100, 30, 71, 4, 11, 9, 6},
};

bool rfProtocol(long number, RfProtocol* out) {
  if (number < 1 || number > (long)(sizeof(RF_PROTOCOLS) / sizeof(RF_PROTOCOLS[0]))) return false;
#ifdef __AVR__
  memcpy_P(out, &RF_PROTOCOLS[number - 1], sizeof(*out));
#else
  *out = RF_PROTOCOLS[number - 1];
#endif
  return true;
}

void rfPulse(const RfProtocol& p, uint32_t code, uint8_t bits, int i, uint16_t* highUs, uint16_t* lowUs) {
  uint8_t high = p.syncHigh, low = p.syncLow;
  if (i < bits) {
    bool one = (code >> (bits - 1 - i)) & 1;
    high = one ? p.oneHigh : p.zeroHigh;
    low = one ? p.oneLow : p.zeroLow;
  }
  *highUs = (uint16_t)(high * p.pulseUs);
  *lowUs = (uint16_t)(low * p.pulseUs);
}

// ---------------------------------------------------------------- peripherals

static const char NAME_IR[] OMNI_FLASH = "ir";
static const char NAME_RF[] OMNI_FLASH = "rf";
static const char NAME_RC522[] OMNI_FLASH = "nfc_rc522";
static const char NAME_PN532[] OMNI_FLASH = "nfc_pn532";
static const char NAME_DHT22[] OMNI_FLASH = "dht22";
static const char NAME_DS18B20[] OMNI_FLASH = "ds18b20";
static const char NAME_BME280[] OMNI_FLASH = "bme280";
static const char NAME_SHT3X[] OMNI_FLASH = "sht3x";
static const char NAME_AHT20[] OMNI_FLASH = "aht20";
static const char NAME_BH1750[] OMNI_FLASH = "bh1750";
static const char NAME_WS2812[] OMNI_FLASH = "ws2812";
static const char NAME_IR_RX[] OMNI_FLASH = "ir_rx";
static const char NAME_RF_RX[] OMNI_FLASH = "rf_rx";
static const char NAME_LCD[] OMNI_FLASH = "lcd_i2c";

// By type, in flash; a switch here would become a table in the Uno's RAM.
static const char* const PERIPH_NAMES[] OMNI_FLASH = {
    0,           NAME_IR,    NAME_RF,     NAME_RC522,  NAME_PN532, NAME_DHT22, NAME_DS18B20, NAME_BME280,
    NAME_SHT3X,  NAME_AHT20, NAME_BH1750, NAME_WS2812, NAME_IR_RX, NAME_RF_RX, NAME_LCD,
};

// A literal for Out::writeP.
const char* periphName(PeriphType type) {
  if (type > PERIPH_LAST) return 0;
#ifdef __AVR__
  return (const char*)pgm_read_word(&PERIPH_NAMES[type]);
#else
  return PERIPH_NAMES[type];
#endif
}

PeriphType periphFromName(const char* name) {
  for (uint8_t t = PERIPH_IR; t <= PERIPH_LAST; t++) {
    if (named(name, periphName((PeriphType)t))) return (PeriphType)t;
  }
  return PERIPH_NONE;
}

bool isPart(PeriphType type) { return type >= PERIPH_DHT22 && type <= PERIPH_LAST; }

bool onI2c(PeriphType type) {
  return type == PERIPH_NFC_PN532 || type == PERIPH_BME280 || type == PERIPH_SHT3X || type == PERIPH_AHT20 ||
         type == PERIPH_BH1750 || type == PERIPH_LCD_I2C;
}

bool isSensor(PeriphType type) { return type >= PERIPH_DHT22 && type <= PERIPH_BH1750; }

bool periphBuiltIn(PeriphType type) {
  if (type == PERIPH_NONE || type > PERIPH_LAST) return false;
  if (type == PERIPH_NFC_PN532) return OMNI_HAS_PN532;
  if (onI2c(type)) return OMNI_HAS_I2C;
  if (type == PERIPH_WS2812) return OMNI_HAS_LEDS;
  if (type == PERIPH_IR_RX || type == PERIPH_RF_RX) return OMNI_HAS_RX;
  return true;
}

bool periphAvailable(PeriphType type, const BoardProfile& board) {
#if OMNI_SMALL_BOARD
  // The Uno wires out its SPI bus, and takes no I2C part.
  (void)board;
  return periphBuiltIn(type);
#else
  if (!periphBuiltIn(type)) return false;
  if (type == PERIPH_NFC_RC522) return board.spi[0] >= 0;
  return !onI2c(type) || board.i2c[0] >= 0;
#endif
}

Periphs noPeriphs() {
  Periphs p;
  memset(&p, 0, sizeof(p));
  p.irPin = p.rfPin = p.nfcSs = p.nfcRst = -1;
  p.nfc = PERIPH_NONE;
  return p;
}

const Part* findPart(const Periphs& p, PeriphType type) {
  for (int i = 0; i < MAX_PARTS; i++) {
    if (type != PERIPH_NONE && p.parts[i].type == type) return &p.parts[i];
  }
  return 0;
}

#if OMNI_HAS_I2C
// Each I2C part's default address. (If chains, not a switch: on AVR a
// switch's lookup table is kept in RAM.)
static uint8_t defaultAddress(PeriphType type) {
  if (type == PERIPH_BME280) return 0x76;
  if (type == PERIPH_SHT3X) return 0x44;
  if (type == PERIPH_AHT20) return 0x38;
  if (type == PERIPH_BH1750) return 0x23;
  if (type == PERIPH_NFC_PN532) return 0x24;
  if (type == PERIPH_LCD_I2C) return 0x27;
  return 0;
}

// The default, or the other address the part's address pin picks. An LCD
// backpack's three address jumpers pick 0x20 to 0x27 on a PCF8574 and 0x38
// to 0x3F on a PCF8574A.
bool i2cAddressValid(PeriphType type, long a) {
  if (a == defaultAddress(type)) return a != 0;
  if (type == PERIPH_BME280) return a == 0x77;
  if (type == PERIPH_SHT3X) return a == 0x45;
  if (type == PERIPH_BH1750) return a == 0x5C;
  if (type == PERIPH_LCD_I2C) return (a >= 0x20 && a <= 0x27) || (a >= 0x38 && a <= 0x3F);
  return false;
}

uint8_t partAddress(const Part& part) {
  return part.arg ? (uint8_t)part.arg : defaultAddress((PeriphType)part.type);
}

// The address the I2C peripheral of that type in p answers at.
static uint8_t addressIn(const Periphs& p, PeriphType type) {
  const Part* part = findPart(p, type);
  return part ? partAddress(*part) : defaultAddress(type);
}
#endif

// What each part's own pin must be able to do: drive (a transmitter, an LED
// strip), drive and read (DHT22 and 1-Wire data), or read (a receiver).
static uint8_t ownPinNeeds(PeriphType type) {
  if (type == PERIPH_DHT22 || type == PERIPH_DS18B20) return CAP_OUT | CAP_IN;
  if (type == PERIPH_IR_RX || type == PERIPH_RF_RX) return CAP_IN;
  return CAP_OUT;
}

static bool pinCan(int pin, const BoardProfile& board, uint8_t needs) {
  return pin >= 0 && pin < MAX_PINS && (board.caps(pin) & needs) == needs;
}

// The pins type takes in p: its own first (*own of them), then its bus.
static int pinsOf(const Periphs& p, const BoardProfile& board, PeriphType type, int8_t* pins, int* own) {
  int n = 0;
  *own = 0;
  if (type == PERIPH_IR && p.irPin >= 0) pins[n++] = p.irPin;
  if (type == PERIPH_RF && p.rfPin >= 0) pins[n++] = p.rfPin;
  if (type == PERIPH_NFC_RC522 && p.nfc == PERIPH_NFC_RC522) {
    pins[n++] = p.nfcSs;
    if (p.nfcRst >= 0) pins[n++] = p.nfcRst;
  }
  const Part* part = isPart(type) ? findPart(p, type) : 0;
  if (part && !onI2c(type)) pins[n++] = part->pin;
  if (part && part->pin2 >= 0) pins[n++] = part->pin2;
  *own = n;
  if (type == PERIPH_NFC_RC522 && p.nfc == PERIPH_NFC_RC522) {
    for (int i = 0; i < 3; i++) pins[n++] = board.spi[i];
    int8_t keep = board.spi[3];
    if (keep >= 0 && keep != p.nfcSs && keep != p.nfcRst) pins[n++] = keep;
  }
  if ((type == PERIPH_NFC_PN532 && p.nfc == PERIPH_NFC_PN532) || (part && onI2c(type))) {
    pins[n++] = board.i2c[0];
    pins[n++] = board.i2c[1];
  }
  return n;
}

int periphPins(const Periphs& p, const BoardProfile& board, PeriphType type, int8_t* pins) {
  int own;
  return pinsOf(p, board, type, pins, &own);
}

// Every type set in p, IR, RF and the NFC reader first.
static int typesIn(const Periphs& p, PeriphType* out) {
  int n = 0;
  if (p.irPin >= 0) out[n++] = PERIPH_IR;
  if (p.rfPin >= 0) out[n++] = PERIPH_RF;
  if (p.nfc != PERIPH_NONE) out[n++] = (PeriphType)p.nfc;
  for (int i = 0; i < MAX_PARTS; i++) {
    if (p.parts[i].type != PERIPH_NONE) out[n++] = (PeriphType)p.parts[i].type;
  }
  return n;
}

PeriphIssue checkPeriphs(const Periphs& p, const BoardProfile& board, PeriphType changed) {
#if !OMNI_SMALL_BOARD
  if (!periphAvailable(changed, board) && periphBuiltIn(changed)) return PERIPH_NO_BUS;
#endif
  int8_t mine[PERIPH_PINS_MAX];
  int own;
  int n = pinsOf(p, board, changed, mine, &own);
  uint8_t needs = ownPinNeeds(changed);
  for (int i = 0; i < own; i++) {
    if (!pinCan(mine[i], board, needs)) return needs == CAP_IN ? PERIPH_NOT_INPUT : PERIPH_NOT_OUTPUT;
  }
  for (int i = 0; i < n; i++) {
    for (int j = 0; j < i; j++) {
      if (mine[i] == mine[j]) return PERIPH_SAME_PIN;
    }
  }
  PeriphType others[3 + MAX_PARTS];
  int count = typesIn(p, others);
  for (int t = 0; t < count; t++) {
    if (others[t] == changed) continue;
    int8_t theirs[PERIPH_PINS_MAX];
    int theirOwn;
    int m = pinsOf(p, board, others[t], theirs, &theirOwn);
    // Parts on the I2C bus share its two pins, but each needs an address
    // of its own.
    bool shareBus = onI2c(changed) && onI2c(others[t]);
#if OMNI_HAS_I2C
    if (shareBus && addressIn(p, changed) == addressIn(p, others[t])) return PERIPH_SAME_ADDRESS;
#endif
    for (int i = 0; i < (shareBus ? own : n); i++) {
      for (int j = 0; j < (shareBus ? theirOwn : m); j++) {
        if (mine[i] != theirs[j]) continue;
        if (others[t] == PERIPH_IR) return PERIPH_IS_IR;
        if (others[t] == PERIPH_RF) return PERIPH_IS_RF;
        return isPart(others[t]) ? PERIPH_IS_PART : PERIPH_IS_NFC;
      }
    }
  }
  return PERIPH_OK;
}

// ---------------------------------------------------------------- NFC

// ISO 14443-3 annex B: CRC-16 with x^16 + x^12 + x^5 + 1, reflected, from 6363.
void crcA(const uint8_t* data, int len, uint8_t out[2]) {
  uint16_t crc = 0x6363;
  for (int i = 0; i < len; i++) {
    uint8_t b = (uint8_t)(data[i] ^ (uint8_t)(crc & 0xFF));
    b = (uint8_t)(b ^ (uint8_t)(b << 4));
    crc = (uint16_t)((crc >> 8) ^ ((uint16_t)b << 8) ^ ((uint16_t)b << 3) ^ (b >> 4));
  }
  out[0] = (uint8_t)(crc & 0xFF);
  out[1] = (uint8_t)(crc >> 8);
}

// ISO 14443-3 commands: WUPA (7 bits), the select codes of cascade levels 1
// to 3, and HLTA. A UID part that starts with the cascade tag 88 continues
// at the next level, which the SAK's bit 2 also says.
static const uint8_t WUPA = 0x52;
static const uint8_t CASCADE_TAG = 0x88;
static const uint8_t SAK_MORE = 0x04;

int readTypeAUid(NfcTransceiver& reader, uint8_t uid[NFC_UID_MAX]) {
  uint8_t rx[5];
  if (reader.transceive(&WUPA, 1, 7, rx, sizeof(rx)) != 2) return 0;
  int len = 0;
  for (int level = 0; level < 3; level++) {
    uint8_t cmd[9] = {(uint8_t)(0x93 + 2 * level), 0x20};
    if (reader.transceive(cmd, 2, 0, rx, sizeof(rx)) != 5) return 0;
    if ((rx[0] ^ rx[1] ^ rx[2] ^ rx[3]) != rx[4]) return 0;
    cmd[1] = 0x70;
    memcpy(cmd + 2, rx, 5);
    crcA(cmd, 7, cmd + 7);
    uint8_t sak[3], crc[2];
    if (reader.transceive(cmd, 9, 0, sak, sizeof(sak)) != 3) return 0;
    crcA(sak, 1, crc);
    if (crc[0] != sak[1] || crc[1] != sak[2]) return 0;
    if (!(sak[0] & SAK_MORE)) {
      memcpy(uid + len, rx, 4);
      uint8_t halt[4] = {0x50, 0x00};
      crcA(halt, 2, halt + 2);
      reader.transceive(halt, 4, 0, rx, sizeof(rx));  // a halted tag never answers
      return len + 4;
    }
    if (rx[0] != CASCADE_TAG) return 0;
    memcpy(uid + len, rx + 1, 3);
    len += 3;
  }
  return 0;
}

#if OMNI_HAS_PN532
static const uint8_t PN532_TO = 0xD4;
static const uint8_t PN532_FROM = 0xD5;

int pn532Frame(const uint8_t* command, int len, uint8_t* out) {
  out[0] = 0x00;
  out[1] = 0x00;
  out[2] = 0xFF;
  out[3] = (uint8_t)(len + 1);
  out[4] = (uint8_t)(0x100 - out[3]);
  out[5] = PN532_TO;
  uint8_t sum = PN532_TO;
  for (int i = 0; i < len; i++) {
    out[6 + i] = command[i];
    sum = (uint8_t)(sum + command[i]);
  }
  out[6 + len] = (uint8_t)(0x100 - sum);
  out[7 + len] = 0x00;
  return len + 8;
}

int pn532Payload(const uint8_t* frame, int len, const uint8_t** payload) {
  int i = 0;
  while (i < len && frame[i] == 0x00) i++;
  if (i == 0 || i + 3 > len || frame[i] != 0xFF) return -1;
  uint8_t n = frame[i + 1];
  if (n < 2 || (uint8_t)(n + frame[i + 2]) != 0 || i + 4 + n > len || frame[i + 3] != PN532_FROM) return -1;
  uint8_t sum = 0;
  for (int k = 0; k <= n; k++) sum = (uint8_t)(sum + frame[i + 3 + k]);
  if (sum) return -1;
  *payload = frame + i + 4;
  return n - 1;
}

int pn532ListedUid(const uint8_t* payload, int len, uint8_t uid[NFC_UID_MAX]) {
  // 4B, the number of targets, then the target: Tg, SENS_RES (2), SEL_RES,
  // the NFCID1 length and the NFCID1.
  if (len < 7 || payload[0] != 0x4B || payload[1] < 1) return 0;
  int n = payload[6];
  if ((n != 4 && n != 7 && n != 10) || 7 + n > len) return 0;
  memcpy(uid, payload + 7, n);
  return n;
}
#endif

bool NfcDebounce::seen(const uint8_t* uid, int len, unsigned long now) {
  if (len <= 0 || len > NFC_UID_MAX) return false;
  bool same = len == len_ && memcmp(uid, uid_, len) == 0;
  bool report = !same || now - seen_ >= goneMs_;
  memcpy(uid_, uid, len);
  len_ = (uint8_t)len;
  seen_ = now;
  return report;
}

// ---------------------------------------------------------------- tiny JSON

const Args::Field* Args::get(const char* key) const {
  for (int i = 0; i < count; i++) {
    if (strcmp(fields[i].key, key) == 0) return &fields[i];
  }
  return 0;
}

const char* Args::str(const char* key) const {
  const Field* f = get(key);
  return (f && f->kind == 1) ? f->text : 0;
}

bool Args::num(const char* key, long* out) const {
  const Field* f = get(key);
  if (!f || (f->kind != 2 && f->kind != 3)) return false;
  *out = f->number;
  return true;
}

bool Args::u32(const char* key, uint32_t* out) const {
  const Field* f = get(key);
  if (!f || f->kind != 2 || !f->text[0]) return false;
  uint32_t value = 0;
  for (const char* p = f->text; *p; p++) {
    if (*p < '0' || *p > '9') return false;
    uint32_t digit = (uint32_t)(*p - '0');
    if (value > (0xFFFFFFFFUL - digit) / 10) return false;
    value = value * 10 + digit;
  }
  *out = value;
  return true;
}

const char* Args::longStr(const char* key, int* len) const {
  const Field* f = get(key);
  if (!f || f->kind != 5) return 0;
  *len = longLen;
  return longText;
}

static const char* skipSpace(const char* p) {
  while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
  return p;
}

static char unescape(char c) {
  switch (c) {
    case '"':
    case '\\':
    case '/': return c;
    case 'n': return '\n';
    case 't': return '\t';
    case 'r': return '\r';
    case 'b': return '\b';
    case 'f': return '\f';
    default: return 0;  // \u and anything else
  }
}

// OMNI_P cannot be used outside a function, so these are flash arrays.
// Literals used in more than one place, stored once.
static const char S_END[] OMNI_FLASH = "}\n";
static const char S_ACK[] OMNI_FLASH = "ack";
static const char S_ERROR[] OMNI_FLASH = "error";
static const char S_NO_PIN[] OMNI_FLASH = "pin not available on this board";
static const char S_UNKNOWN[] OMNI_FLASH = "unknown command";
static const char S_PIN_MODE[] OMNI_FLASH = "pin.mode";
static const char S_PIN_WRITE[] OMNI_FLASH = "pin.write";
static const char S_PWM_WRITE[] OMNI_FLASH = "pwm.write";
static const char S_PIN_WATCH[] OMNI_FLASH = "pin.watch";
static const char S_PIN_TONE[] OMNI_FLASH = "pin.tone";
static const char S_IR_SEND[] OMNI_FLASH = "ir.send";
static const char S_PWM_FIRST[] OMNI_FLASH = "set pin.mode pwm first";
static const char NOT_JSON[] OMNI_FLASH = "not a JSON command";
static const char TOO_LONG[] OMNI_FLASH = "value too long";

// Reads a JSON string into dest. On failure returns 0 and sets *error.
static const char* readString(const char* p, char* dest, int size, const char** error) {
  *error = NOT_JSON;
  if (*p != '"') return 0;
  p++;
  int n = 0;
  while (*p && *p != '"') {
    char c = *p++;
    if (c == '\\') {
      c = unescape(*p++);
      if (!c) return 0;
    }
    if (n >= size - 1) {
      *error = TOO_LONG;
      return 0;
    }
    dest[n++] = c;
  }
  if (*p != '"') return 0;
  dest[n] = 0;
  return p + 1;
}

// The id of a line that did not parse, so its error still answers the request.
static long scanId(const char* line) {
  const char* p = strstr(line, "\"id\"");
  if (!p) return -1;
  p = skipSpace(p + 4);
  if (*p != ':') return -1;
  p = skipSpace(p + 1);
  if (*p < '0' || *p > '9') return -1;
  return strtol(p, 0, 10);
}

// Reads a string, number, boolean or null into f. On failure returns 0 and
// sets *error.
// The keys whose value may be longer than a field: a raw IR code, an
// update chunk and a melody.
static bool longKey(const char* key) {
  return strcmp(key, "raw") == 0 || strcmp(key, "data") == 0 || strcmp(key, "notes") == 0;
}

static const char* readScalar(const char* p, Args& msg, Args::Field& f, const char** error) {
  *error = NOT_JSON;
  if (*p == '"') {
    const char* end = readString(p, f.text, sizeof(f.text), error);
    f.kind = 1;
    if (end || *error != TOO_LONG || msg.longText || !longKey(f.key)) return end;
    // One long string per line, kept where it is: it must have no escapes.
    const char* close = p + 1;
    while (*close && *close != '"' && *close != '\\') close++;
    if (*close != '"') return 0;
    msg.longText = p + 1;
    msg.longLen = (int)(close - p - 1);
    f.kind = 5;
    f.text[0] = 0;
    return close + 1;
  }
  if (strncmp(p, "true", 4) == 0) {
    f.kind = 3;
    f.number = 1;
    return p + 4;
  }
  if (strncmp(p, "false", 5) == 0) {
    f.kind = 3;
    return p + 5;
  }
  if (strncmp(p, "null", 4) == 0) {
    f.kind = 4;
    return p + 4;
  }
  if (*p != '-' && (*p < '0' || *p > '9')) return 0;  // arrays and deeper objects are not commands
  char* end;
  f.number = strtol(p, &end, 10);
  if (*end == '.') {  // keep the integer part of a decimal
    end++;
    while (*end >= '0' && *end <= '9') end++;
  }
  // The literal too, for numbers a long cannot hold.
  size_t n = (size_t)(end - p);
  if (n < sizeof(f.text)) {
    memcpy(f.text, p, n);
    f.text[n] = 0;
  }
  f.kind = 2;
  return end;
}

// Reads "key": value pairs up to the closing brace. Inside a nested object,
// prefix is its key, and each field is named prefix.key.
static const char* readMembers(const char* p, Args& msg, const char* prefix, const char** error) {
  *error = NOT_JSON;
  p = skipSpace(p);
  if (*p == '}') return p + 1;
  while (*p) {
    if (msg.count >= (int)(sizeof(msg.fields) / sizeof(msg.fields[0]))) return 0;
    Args::Field& f = msg.fields[msg.count];
    f.kind = 0;
    f.number = 0;
    f.text[0] = 0;
    char key[sizeof(f.key)];
    p = readString(p, key, sizeof(key), error);
    if (!p) return 0;
    if (prefix) {
      size_t head = strlen(prefix);
      size_t tail = strlen(key);
      if (head + 1 + tail >= sizeof(f.key)) {
        *error = TOO_LONG;
        return 0;
      }
      memcpy(f.key, prefix, head);
      f.key[head] = '.';
      memcpy(f.key + head + 1, key, tail + 1);
    } else {
      memcpy(f.key, key, sizeof(key));
    }
    p = skipSpace(p);
    if (*p != ':') return 0;
    p = skipSpace(p + 1);
    if (*p == '{' && !prefix) {
      p = readMembers(p + 1, msg, key, error);
    } else {
      p = readScalar(p, msg, f, error);
      if (p) msg.count++;
    }
    if (!p) return 0;
    *error = NOT_JSON;
    p = skipSpace(p);
    if (*p == '}') return p + 1;
    if (*p != ',') return 0;
    p = skipSpace(p + 1);
  }
  return 0;
}

const char* parseArgs(const char* line, Args& msg) {
  msg.count = 0;
  msg.longText = 0;
  msg.longLen = 0;
  const char* p = skipSpace(line);
  if (*p != '{') return NOT_JSON;
  const char* error;
  return readMembers(p + 1, msg, 0, &error) ? 0 : error;
}

// ---------------------------------------------------------------- core

// By Mode, in flash, so the Uno keeps them out of its RAM.
static const char MODE_NAMES[][10] OMNI_FLASH = {"none", "in", "in_pullup", "out", "pwm", "servo", "adc"};

// A literal for Out::writeP.
static const char* modeName(Mode m) { return MODE_NAMES[m <= MODE_ADC ? m : MODE_NONE]; }

static bool modeFromName(const char* name, Mode* out) {
  for (uint8_t m = MODE_NONE; m <= MODE_ADC; m++) {
    if (named(name, MODE_NAMES[m])) {
      *out = (Mode)m;
      return true;
    }
  }
  return false;
}

static bool isInput(Mode m) { return m == MODE_IN || m == MODE_IN_PULLUP || m == MODE_ADC; }

static uint8_t capFor(Mode m) {
  switch (m) {
    case MODE_IN: return CAP_IN;
    case MODE_IN_PULLUP: return CAP_PULLUP;
    case MODE_OUT: return CAP_OUT;
    case MODE_PWM: return CAP_PWM;
    case MODE_SERVO: return CAP_SERVO;
    case MODE_ADC: return CAP_ADC;
    default: return 0;
  }
}

Core::Core(const char* node, const char* firmware, const BoardProfile& board, Hal& hal)
    : node_(node), firmware_(firmware), board_(board), hal_(hal), periph_(noPeriphs()) {
  memset(sensors_, 0, sizeof(sensors_));
#if OMNI_HAS_I2C
  memset(&lcd_, 0, sizeof(lcd_));
#endif
#if OMNI_HAS_LEDS
  leds_ = {1, 255, 255, 255, 100, 0, 50, false, 0};
#endif
  for (int i = 0; i < MAX_PINS; i++) {
    modes_[i] = MODE_NONE;
    written_[i] = 0;
  }
  memset(levelSet_, 0, sizeof(levelSet_));
  for (int i = 0; i < MAX_WATCHES; i++) watches_[i].pin = -1;
}

void Core::markWritten(int pin, bool on) {
  uint8_t bit = (uint8_t)(1 << (pin % 8));
  if (on) {
    levelSet_[pin / 8] |= bit;
  } else {
    levelSet_[pin / 8] &= (uint8_t)~bit;
  }
}

void Core::head(Out& out, const char* event) {
  out.writeP(OMNI_P("{\"node\":\""));
  out.write(node_);
  out.writeP(OMNI_P("\",\"event\":\""));
  out.writeP(event);
  out.writeP(OMNI_P("\""));
}

static void writeHead(Out& out, const char* node, const char* event) {
  out.writeP(OMNI_P("{\"node\":\""));
  out.write(node);
  out.writeP(OMNI_P("\",\"event\":\""));
  out.writeP(event);
  out.writeP(OMNI_P("\""));
}

static void writeNumber(Out& out, const char* key, long value) {
  char buf[40];
  snprintf(buf, sizeof(buf), ",\"%s\":%ld", key, value);
  out.write(buf);
}

static void writeId(Out& out, long id) {
  if (id >= 0) writeNumber(out, "id", id);
}

void Core::error(Out& out, long id, const char* message) {
  writeHead(out, node_, S_ERROR);
  out.writeP(OMNI_P(",\"message\":\""));
  out.writeP(message);
  out.writeP(OMNI_P("\""));
  writeId(out, id);
  out.writeP(S_END);
  out.end();
}

void Core::ack(Out& out, long id, const char* cmd, int pin, bool hasValue, int value) {
  writeHead(out, node_, S_ACK);
  out.writeP(OMNI_P(",\"cmd\":\""));
  out.writeP(cmd);
  out.writeP(OMNI_P("\""));
  if (pin >= 0) writeNumber(out, "pin", pin);
  if (hasValue) writeNumber(out, "value", value);
  writeId(out, id);
  out.writeP(S_END);
  out.end();
}

// The capabilities in the order describe lists them, in flash.
static const uint8_t CAP_BITS[] OMNI_FLASH = {CAP_IN, CAP_PULLUP, CAP_OUT, CAP_PWM, CAP_SERVO, CAP_ADC, CAP_STRAP};
static const char CAP_NAMES[][7] OMNI_FLASH = {"in", "pullup", "out", "pwm", "servo", "adc", "strap"};

void Core::describe(Out& out, long id) {
  writeHead(out, node_, OMNI_P("describe"));
  out.writeP(OMNI_P(",\"proto\":2,\"fw\":\""));
  out.write(firmware_);
  out.writeP(OMNI_P("\",\"board\":\""));
  out.write(board_.name);
  out.writeP(OMNI_P("\",\"ir\":"));
  out.write(hal_.hasIr() ? "true" : "false");
  out.writeP(OMNI_P(",\"rf\":"));
  out.write(hal_.hasRf() ? "true" : "false");
  writeNumber(out, "watches", MAX_WATCHES);
  describePeriphs(out);
  out.writeP(OMNI_P(",\"pins\":["));
  bool first = true;
  for (int pin = 0; pin < MAX_PINS; pin++) {
    uint8_t caps = capsOf(pin);
    if (!caps) continue;
    char buf[24];
    snprintf(buf, sizeof(buf), "%s{\"pin\":%d,\"caps\":[", first ? "" : ",", pin);
    out.write(buf);
    first = false;
    bool firstCap = true;
    for (unsigned i = 0; i < sizeof(CAP_BITS); i++) {
#ifdef __AVR__
      uint8_t bit = pgm_read_byte(&CAP_BITS[i]);
#else
      uint8_t bit = CAP_BITS[i];
#endif
      if (!(caps & bit)) continue;
      out.writeP(firstCap ? OMNI_P("\"") : OMNI_P(",\""));
      out.writeP(CAP_NAMES[i]);
      out.writeP(OMNI_P("\""));
      firstCap = false;
    }
    out.writeP(OMNI_P("]}"));
  }
  // The pins that have a mode now, so the host can plan its setup.
  out.writeP(OMNI_P("],\"set\":["));
  first = true;
  for (int pin = 0; pin < MAX_PINS; pin++) {
    if (modes_[pin] == MODE_NONE) continue;
    char buf[32];
    snprintf(buf, sizeof(buf), "%s{\"pin\":%d,\"mode\":\"", first ? "" : ",", pin);
    out.write(buf);
    out.writeP(modeName(modes_[pin]));
    out.writeP(OMNI_P("\"}"));
    first = false;
  }
  out.writeP(OMNI_P("]"));
#if OMNI_HAS_WIFI
  if (extension_) extension_->describeExtra(out);
#endif
  writeId(out, id);
  out.writeP(S_END);
  out.end();
}

// The peripherals with the pins they take, and the types this build knows,
// so the host can tell an Uno (no PN532) from a board that is not set up.
// The name of the i-th pin pinsOf lists, own pins first: a literal for writeP.
static const char* pinKey(PeriphType type, int i, int own) {
  if (type == PERIPH_IR || type == PERIPH_RF) return OMNI_P("tx");
  if (isPart(type) && i < own) {
    if (i || onI2c(type)) return OMNI_P("pin2");
    return (type == PERIPH_IR_RX || type == PERIPH_RF_RX) ? OMNI_P("rx") : OMNI_P("data");
  }
  if (onI2c(type)) return i - own ? OMNI_P("scl") : OMNI_P("sda");
  if (i < own) return i ? OMNI_P("rst") : OMNI_P("ss");
  switch (i - own) {
    case 0: return OMNI_P("sck");
    case 1: return OMNI_P("miso");
    case 2: return OMNI_P("mosi");
    default: return OMNI_P("hw_ss");
  }
}

void Core::describePeriphs(Out& out) {
  out.writeP(OMNI_P(",\"periph\":["));
  PeriphType types[3 + MAX_PARTS];
  int count = typesIn(periph_, types);
  for (int t = 0; t < count; t++) {
    int8_t pins[PERIPH_PINS_MAX];
    int own;
    int n = pinsOf(periph_, board_, types[t], pins, &own);
    out.writeP(t ? OMNI_P(",{\"type\":\"") : OMNI_P("{\"type\":\""));
    out.writeP(periphName(types[t]));
    out.writeP(OMNI_P("\",\"pins\":{"));
    for (int i = 0; i < n; i++) {
      out.writeP(i ? OMNI_P(",\"") : OMNI_P("\""));
      out.writeP(pinKey(types[t], i, own));
      char buf[8];
      snprintf(buf, sizeof(buf), "\":%d", pins[i]);
      out.write(buf);
    }
    out.writeP(OMNI_P("}"));
    const Part* part = findPart(periph_, types[t]);
    if (part && part->type == PERIPH_WS2812) writeNumber(out, "count", part->arg);
#if OMNI_HAS_I2C
    if (part && onI2c(types[t])) writeNumber(out, "address", partAddress(*part));
#endif
    out.writeP(OMNI_P("}"));
  }
  out.writeP(OMNI_P("],\"periphTypes\":["));
  bool first = true;
  for (uint8_t t = PERIPH_IR; t <= PERIPH_LAST; t++) {
    if (!periphAvailable((PeriphType)t, board_)) continue;
    out.writeP(first ? OMNI_P("\"") : OMNI_P(",\""));
    out.writeP(periphName((PeriphType)t));
    out.writeP(OMNI_P("\""));
    first = false;
  }
  out.writeP(OMNI_P("]"));
}

uint8_t Core::capsOf(int pin) const {
  if (pin < 0 || pin >= MAX_PINS) return 0;
  PeriphType types[3 + MAX_PARTS];
  int count = typesIn(periph_, types);
  for (int t = 0; t < count; t++) {
    int8_t pins[PERIPH_PINS_MAX];
    int n = periphPins(periph_, board_, types[t], pins);
    for (int i = 0; i < n; i++) {
      if (pins[i] == pin) return 0;
    }
  }
  return board_.caps(pin);
}

void Core::setPeriphs(const Periphs& p) {
  bool nfcChanged = p.nfc != periph_.nfc || p.nfcSs != periph_.nfcSs || p.nfcRst != periph_.nfcRst;
  // A sensor that is new, or moved, reads again from the start.
  unsigned long now = hal_.millis();
  for (int i = 0; i < MAX_PARTS; i++) {
    const Part& next = p.parts[i];
    const Part& was = periph_.parts[i];
    if (next.type == was.type && next.pin == was.pin && next.arg == was.arg && next.pin2 == was.pin2) continue;
    Sensor& s = sensors_[i];
    memset(&s, 0, sizeof(s));
    s.everyS = SENSOR_EVERY_S;
    s.due = now + SENSOR_FIRST_MS;
#if OMNI_HAS_I2C
    if (next.type == PERIPH_BME280) bmeCalibrated_ = false;
    // A new or moved LCD is set up from the start, blank and lit.
    if (next.type == PERIPH_LCD_I2C) {
      memset(lcd_.text, ' ', sizeof(lcd_.text));
      lcd_.step = 0;
      lcd_.dirty = 7;
      lcd_.light = true;
      lcd_.due = now + LCD_POWER_MS;
    }
#endif
  }
  periph_ = p;
#if OMNI_HAS_I2C || OMNI_HAS_LEDS || OMNI_HAS_RX
  hal_.applyPeriphs(p);
#endif
#if OMNI_HAS_LEDS
  leds_.shown = 0;  // shows the strip at once
#endif
  if (!nfcChanged) return;
  nfcBusy_ = false;
  hal_.startNfc(p.nfc, p.nfcSs, p.nfcRst);
}

void Core::periphAck(Out& out, long id, const char* cmd, PeriphType type) {
  writeHead(out, node_, S_ACK);
  out.writeP(OMNI_P(",\"cmd\":\""));
  out.writeP(cmd);
  out.writeP(OMNI_P("\",\"type\":\""));
  out.writeP(periphName(type));
  out.writeP(OMNI_P("\""));
  writeId(out, id);
  out.writeP(S_END);
  out.end();
}

// One read every NFC_POLL_MS, carried on every call while the reader is busy.
void Core::pollNfc(Out& out, unsigned long now) {
  if (periph_.nfc == PERIPH_NONE) return;
  if (!nfcBusy_) {
    if (now - nfcPolled_ < NFC_POLL_MS) return;
    nfcPolled_ = now;
  }
  uint8_t uid[NFC_UID_MAX];
  int n = hal_.pollNfc(uid);
  nfcBusy_ = n < 0;
  if (n <= 0 || n > NFC_UID_MAX || !nfcSeen_.seen(uid, n, hal_.millis())) return;
  writeHead(out, node_, OMNI_P("nfc.scanned"));
  out.writeP(OMNI_P(",\"uid\":\""));
  char hex[2 * NFC_UID_MAX + 1];
  for (int i = 0; i < n; i++) {
    for (int half = 0; half < 2; half++) {
      uint8_t digit = (uint8_t)((uid[i] >> (half ? 0 : 4)) & 0x0F);
      hex[2 * i + half] = (char)(digit < 10 ? '0' + digit : 'a' + digit - 10);
    }
  }
  hex[2 * n] = 0;
  out.write(hex);
  out.writeP(OMNI_P("\"}\n"));
  out.end();
}

void Core::hello(Out& out, int udpPort) {
  writeHead(out, node_, OMNI_P("hello"));
  out.writeP(OMNI_P(",\"proto\":2,\"board\":\""));
  out.write(board_.name);
  out.writeP(OMNI_P("\""));
  writeNumber(out, "port", udpPort);
  writeNumber(out, "up", (long)(hal_.millis() / 1000));
  // How many pins have a mode: 0 after a reboot tells the host to set them up.
  int set = 0;
  for (int i = 0; i < MAX_PINS; i++) {
    if (modes_[i] != MODE_NONE) set++;
  }
  writeNumber(out, "set", set);
#if OMNI_HAS_WIFI
  if (extension_) extension_->helloExtra(out);
#endif
  out.writeP(S_END);
  out.end();
}

void Core::boot(Out& out) {
  writeHead(out, node_, OMNI_P("boot"));
  out.writeP(OMNI_P(",\"proto\":2,\"fw\":\""));
  out.write(firmware_);
  out.writeP(OMNI_P("\"}\n"));
  out.end();
}

int Core::readValue(int pin) {
  switch (modes_[pin]) {
    case MODE_ADC: return hal_.readAnalogPercent(pin);
    case MODE_OUT:
    case MODE_PWM:
    case MODE_SERVO: return written_[pin];
    default: return hal_.readDigital(pin);
  }
}

Core::Watch* Core::findWatch(int pin) {
  for (int i = 0; i < MAX_WATCHES; i++) {
    if (watches_[i].pin == pin) return &watches_[i];
  }
  return 0;
}

// level is the output level to start at, or -1 for none given.
void Core::setPinMode(Out& out, long id, int pin, Mode mode, int level) {
  // Setting the mode a pin already has changes nothing, so the host can
  // re-send its whole pin setup at any time without switching outputs off.
  // A start level still applies until pin.write has chosen one.
  if (modes_[pin] == mode) {
    if (level >= 0 && !levelWritten(pin) && written_[pin] != level) {
      hal_.writeDigital(pin, level);
      written_[pin] = level;
    }
    return ack(out, id, S_PIN_MODE, pin, level >= 0, written_[pin]);
  }
  if (pin == tonePin_) stopTone();
  if (!hal_.setMode(pin, mode, level > 0 ? 1 : 0)) {
    // The hardware is back in the old mode, so put its output level back too.
    if (modes_[pin] == MODE_OUT) hal_.writeDigital(pin, written_[pin]);
    if (modes_[pin] == MODE_PWM) hal_.writePwmPercent(pin, written_[pin]);
    if (modes_[pin] == MODE_SERVO) hal_.writeServo(pin, written_[pin]);
    return error(out, id, OMNI_P("no free PWM or servo channel"));
  }
  // A watch reads the pin, so it only stays while the pin is an input.
  if (!isInput(mode)) {
    Watch* w = findWatch(pin);
    if (w) w->pin = -1;
  }
  modes_[pin] = mode;
  written_[pin] = level > 0 ? 1 : 0;
  markWritten(pin, false);
  // Every board's servo starts at the middle, the same as Servo.attach.
  if (mode == MODE_SERVO) {
    written_[pin] = 90;
    hal_.writeServo(pin, 90);
  }
  ack(out, id, S_PIN_MODE, pin, level >= 0, written_[pin]);
}

void Core::sendRf(Out& out, long id, const Args& m) {
  if (!hal_.hasRf()) return error(out, id, OMNI_P("this board has no RF output"));
  uint32_t code;
  long bits, protocolNumber = 1, repeat = 10;
  if (!m.u32("code", &code) || !m.num("bits", &bits)) {
    return error(out, id, OMNI_P("needs code (a whole number) and bits"));
  }
  if (bits < 1 || bits > 32) return error(out, id, OMNI_P("bits is 1 to 32"));
  if (bits < 32 && (code >> bits)) return error(out, id, OMNI_P("code has more bits than bits"));
  m.num("protocol", &protocolNumber);
  RfProtocol protocol;
  if (!rfProtocol(protocolNumber, &protocol)) return error(out, id, OMNI_P("protocol is 1 to 3"));
  m.num("repeat", &repeat);
  if (repeat < 1 || repeat > RF_MAX_REPEAT) return error(out, id, OMNI_P("repeat is 1 to 20"));
  hal_.sendRf(protocol, code, (uint8_t)bits, (uint8_t)repeat);
  ack(out, id, OMNI_P("rf.send"), -1, false, 0);
}

// ir.send: NEC by address and command or by its 32-bit MSB-first hex (the
// only kind the Uno sends), and on the other boards SONY by code and bits,
// RC5 by address and command, and raw marks and spaces.
void Core::sendIr(Out& out, long id, const Args& m) {
  if (!hal_.hasIr()) return error(out, id, OMNI_P("this board has no IR output"));
  const char* protocol = m.str("protocol");
  long address, command;
  if (!protocol || named(protocol, OMNI_P("NEC"))) {
    if (m.num("address", &address) && m.num("command", &command)) {
      if (address < 0 || address > 0xFFFF || command < 0 || command > 0xFF) {
        return error(out, id, OMNI_P("address or command out of range"));
      }
      hal_.sendIr(necFrame((uint16_t)address, (uint8_t)command));
    } else if (m.str("hex")) {
      char* end;
      unsigned long code = strtoul(m.str("hex"), &end, 16);
      if (*end) return error(out, id, OMNI_P("hex is not a number"));
      hal_.sendIr(necFromMsbCode((uint32_t)code));
    } else {
      return error(out, id, OMNI_P("needs address and command, or hex"));
    }
    return ack(out, id, S_IR_SEND, -1, false, 0);
  }
#if OMNI_HAS_RX
  uint16_t us[IR_RAW_MAX];
  int n = 0;
  uint16_t khz = NEC_KHZ;
  if (named(protocol, OMNI_P("SONY"))) {
    uint32_t code;
    long bits;
    if (!m.u32("code", &code) || !m.num("bits", &bits)) return error(out, id, OMNI_P("SONY needs code and bits"));
    if (bits != 12 && bits != 15 && bits != 20) return error(out, id, OMNI_P("SONY bits is 12, 15 or 20"));
    if (code >> bits) return error(out, id, OMNI_P("code has more bits than bits"));
    // A Sony receiver wants the frame at least 3 times, one every 45 ms.
    int one = sonyTimings(code, (uint8_t)bits, us);
    uint32_t frameUs = 0;
    for (int i = 0; i < one; i++) frameUs += us[i];
    for (int f = 1; f < 3; f++) {
      us[n + one] = (uint16_t)(SONY_FRAME_MS * 1000 - frameUs);
      n += one + 1;
      memcpy(us + n, us, one * sizeof(us[0]));
    }
    n += one;
    khz = SONY_KHZ;
  } else if (named(protocol, OMNI_P("RC5"))) {
    long toggle = 0;
    if (!m.num("address", &address) || !m.num("command", &command)) {
      return error(out, id, OMNI_P("RC5 needs address and command"));
    }
    if (address < 0 || address > 31 || command < 0 || command > 127) {
      return error(out, id, OMNI_P("RC5 address is 0 to 31 and command 0 to 127"));
    }
    m.num("toggle", &toggle);
    n = rc5Timings((uint8_t)address, (uint8_t)command, toggle ? 1 : 0, us);
    khz = RC5_KHZ;
  } else if (named(protocol, OMNI_P("raw"))) {
    int len;
    const char* text = m.longStr("raw", &len);
    if (!text) {
      text = m.str("raw");
      len = text ? (int)strlen(text) : 0;
    }
    if (!text) return error(out, id, OMNI_P("raw needs raw, marks and spaces in us"));
    long carrier = NEC_KHZ;
    m.num("khz", &carrier);
    if (carrier < 30 || carrier > 60) return error(out, id, OMNI_P("khz is 30 to 60"));
    khz = (uint16_t)carrier;
    const char* p = text;
    const char* stop = text + len;
    while (p < stop) {
      char* end;
      long v = strtol(p, &end, 10);
      if (end == p || v < 1 || v > 65535 || n == IR_RAW_MAX) {
        return error(out, id, OMNI_P("raw is up to 200 comma separated durations of 1 to 65535 us"));
      }
      us[n++] = (uint16_t)v;
      p = end;
      if (p < stop && *p != ',') {
        return error(out, id, OMNI_P("raw is up to 200 comma separated durations of 1 to 65535 us"));
      }
      if (p < stop) p++;
    }
    if (!n) return error(out, id, OMNI_P("raw needs raw, marks and spaces in us"));
  } else {
    return error(out, id, OMNI_P("protocol is NEC, SONY, RC5 or raw"));
  }
  hal_.sendIrRaw(us, n, khz);
  ack(out, id, S_IR_SEND, -1, false, 0);
#else
  error(out, id, OMNI_P("this board's firmware sends NEC only"));
#endif
}

bool Core::handleLine(const char* line, Out& out) {
  Args m;
  const char* parseError = parseArgs(line, m);
  if (parseError) {
    error(out, scanId(line), parseError);
    return false;
  }
#if OMNI_HAS_SLEEP
  lastCommand_ = hal_.millis();
#endif
  long id = -1;
  m.num("id", &id);
  const char* cmd = m.str("cmd");
  if (!cmd) {
    error(out, id, OMNI_P("missing cmd"));
    return false;
  }

  if (named(cmd, OMNI_P("describe"))) {
    describe(out, id);
    return true;
  }

  if (named(cmd, S_IR_SEND) || named(cmd, OMNI_P("ir_send"))) {
    sendIr(out, id, m);
    return false;
  }

  if (named(cmd, OMNI_P("rf.send"))) {
    sendRf(out, id, m);
    return false;
  }

  if (sensorCommand(cmd, m, id, out)) return false;
#if OMNI_HAS_LEDS
  if (ledCommand(cmd, m, id, out)) return false;
#endif
#if OMNI_HAS_I2C
  if (lcdCommand(cmd, m, id, out)) return false;
#endif
#if OMNI_HAS_I2C
  if (named(cmd, OMNI_P("i2c.scan"))) {
    scanI2c(out, id);
    return false;
  }
#endif

  // A pin is a whole number on the board; true, 2.5 or "4" is not a pin.
  const Args::Field* pinField = m.get("pin");
  bool hasPin = pinField && pinField->kind == 2 && pinField->number >= 0 && pinField->number < MAX_PINS;
  int pin = hasPin ? (int)pinField->number : -1;
  uint8_t caps = hasPin ? capsOf(pin) : 0;
  if (hasPin && !caps) hasPin = false;

  if (named(cmd, S_PIN_MODE)) {
    if (!hasPin) {
      error(out, id, S_NO_PIN);
      return false;
    }
    Mode mode;
    const char* name = m.str("mode");
    if (!name || !modeFromName(name, &mode)) {
      error(out, id, OMNI_P("mode must be none, in, in_pullup, out, pwm, servo or adc"));
    } else if (mode != MODE_NONE && !(caps & capFor(mode))) {
      error(out, id, OMNI_P("this pin cannot do that mode"));
    } else {
      // An output may name the level it starts at, so an active-low relay
      // never clicks on while the board sets it up.
      const Args::Field* value = m.get("value");
      int level = -1;
      if (value && ((value->kind != 2 && value->kind != 3) || value->number < 0 || value->number > 1)) {
        error(out, id, OMNI_P("value is 0 or 1"));
      } else if (value && mode != MODE_OUT) {
        error(out, id, OMNI_P("value is only taken with mode out"));
      } else {
        if (value) level = (int)value->number;
        setPinMode(out, id, pin, mode, level);
      }
    }
    return false;
  }

  // v1 compatibility: gpio_write sets the pin to output on first use.
  if (named(cmd, OMNI_P("gpio_write"))) {
    if (!hasPin || !(caps & CAP_OUT)) {
      error(out, id, OMNI_P("pin not allowed"));
      return false;
    }
    if (modes_[pin] != MODE_OUT) {
      long value = 0;
      m.num("value", &value);
      if (pin == tonePin_) stopTone();
      Watch* w = findWatch(pin);
      if (w) w->pin = -1;
      modes_[pin] = MODE_OUT;
      hal_.setMode(pin, MODE_OUT, value ? 1 : 0);
    }
    cmd = "pin.write";
  }

  if (named(cmd, S_PIN_WRITE) || named(cmd, S_PWM_WRITE) || named(cmd, OMNI_P("servo.write"))) {
    long value;
    if (!hasPin) {
      error(out, id, S_NO_PIN);
    } else if (!m.num("value", &value)) {
      error(out, id, OMNI_P("needs value"));
    } else if (named(cmd, S_PIN_WRITE)) {
      if (modes_[pin] != MODE_OUT) {
        error(out, id, OMNI_P("set pin.mode out first"));
      } else {
        int v = value ? 1 : 0;
        hal_.writeDigital(pin, v);
        written_[pin] = v;
        markWritten(pin, true);
        ack(out, id, S_PIN_WRITE, pin, true, v);
      }
    } else if (named(cmd, S_PWM_WRITE)) {
      if (modes_[pin] != MODE_PWM) {
        error(out, id, S_PWM_FIRST);
      } else if (value < 0 || value > 100) {
        error(out, id, OMNI_P("pwm value is 0 to 100"));
      } else {
        if (pin == tonePin_) stopTone();
        hal_.writePwmPercent(pin, (int)value);
        written_[pin] = (int)value;
        ack(out, id, S_PWM_WRITE, pin, true, (int)value);
      }
    } else if (modes_[pin] != MODE_SERVO) {
      error(out, id, OMNI_P("set pin.mode servo first"));
    } else if (value < 0 || value > 180) {
      error(out, id, OMNI_P("servo value is 0 to 180"));
    } else {
      hal_.writeServo(pin, (int)value);
      written_[pin] = (int)value;
      ack(out, id, OMNI_P("servo.write"), pin, true, (int)value);
    }
    return false;
  }

  if (toneCommand(cmd, m, id, hasPin ? pin : -1, out)) return false;

  if (named(cmd, OMNI_P("pin.read"))) {
    if (!hasPin) {
      error(out, id, S_NO_PIN);
    } else if (modes_[pin] == MODE_NONE) {
      error(out, id, OMNI_P("set pin.mode first"));
    } else {
      ack(out, id, OMNI_P("pin.read"), pin, true, readValue(pin));
    }
    return false;
  }

  if (named(cmd, S_PIN_WATCH)) {
    if (!hasPin) {
      error(out, id, S_NO_PIN);
      return false;
    }
    Watch* w = findWatch(pin);
    long off = 0;
    // Turning a watch off works in any mode, so a stale watch can always go.
    if (m.num("off", &off) && off) {
      if (w) w->pin = -1;
      ack(out, id, S_PIN_WATCH, pin, false, 0);
      return false;
    }
    if (!isInput(modes_[pin])) {
      error(out, id, OMNI_P("only input pins can be watched"));
      return false;
    }
    if (!w) w = findWatch(-1);
    if (!w) {
      error(out, id, OMNI_P("too many watched pins"));
      return false;
    }
    long ms = 50, delta = 0;
    m.num("ms", &ms);
    m.num("delta", &delta);
    if (ms < 10) ms = 10;
    if (ms > 60000) ms = 60000;
    if (delta < 0) delta = 0;
    w->pin = (int8_t)pin;
    w->ms = (uint16_t)ms;
    w->delta = (uint8_t)(delta > 100 ? 100 : delta);
    w->last = readValue(pin);
    w->checked = hal_.millis();
    ack(out, id, S_PIN_WATCH, pin, true, w->last);
    return false;
  }

  if (!extension_ || !extension_->handle(cmd, m, id, out)) error(out, id, S_UNKNOWN);
  return false;
}

void Core::poll(Out& out) {
  unsigned long now = hal_.millis();
  for (int i = 0; i < MAX_WATCHES; i++) {
    Watch& w = watches_[i];
    if (w.pin < 0 || now - w.checked < w.ms) continue;
    w.checked = now;
    int value = readValue(w.pin);
    int diff = value - w.last;
    if (diff < 0) diff = -diff;
    if (value == w.last || diff <= w.delta) continue;
    w.last = value;
    writeHead(out, node_, OMNI_P("pin.changed"));
    writeNumber(out, "pin", w.pin);
    writeNumber(out, "value", value);
    out.writeP(S_END);
    out.end();
  }
  pollNfc(out, now);
  pollSensors(out, now);
  pollTone(now);
#if OMNI_HAS_I2C
  pollLcd(now);
#endif
#if OMNI_HAS_LEDS
  pollLeds(now);
#endif
#if OMNI_HAS_RX
  pollRx(out, now);
#endif
#if OMNI_HAS_WIFI
  if (extension_) extension_->poll(out, now);
#endif
}

// ---------------------------------------------------------------- sensors

uint8_t crc8OneWire(const uint8_t* data, int len) {
  uint8_t crc = 0;
  for (int i = 0; i < len; i++) {
    uint8_t b = data[i];
    for (int bit = 0; bit < 8; bit++) {
      bool mix = (crc ^ b) & 1;
      crc >>= 1;
      if (mix) crc ^= 0x8C;
      b >>= 1;
    }
  }
  return crc;
}

uint8_t crc8Poly31(const uint8_t* data, int len) {
  uint8_t crc = 0xFF;
  for (int i = 0; i < len; i++) {
    crc ^= data[i];
    for (int bit = 0; bit < 8; bit++) crc = (uint8_t)((crc & 0x80) ? (crc << 1) ^ 0x31 : crc << 1);
  }
  return crc;
}

// DHT22 (AM2302): humidity then temperature, each tenths in 16 bits, the
// temperature's top bit its sign, then the low byte of the sum.
bool dhtDecode(const uint8_t b[5], Reading* temperature, Reading* humidity) {
  if ((uint8_t)(b[0] + b[1] + b[2] + b[3]) != b[4]) return false;
  int raw = ((b[2] & 0x7F) << 8) | b[3];
  *humidity = (Reading)((((uint16_t)b[0] << 8) | b[1]) * 10);
  *temperature = (Reading)((b[2] & 0x80) ? -raw * 10 : raw * 10);
  return true;
}

// The scratchpad's first two bytes are the temperature in 1/16 degrees.
bool ds18b20Decode(const uint8_t s[9], Reading* temperature) {
  if (crc8OneWire(s, 8) != s[8]) return false;
  // A scratchpad of all ones is a bus with nothing on it, which the CRC passes.
  if (s[4] == 0xFF && s[0] == 0xFF) return false;
  int16_t raw = (int16_t)(((uint16_t)s[1] << 8) | s[0]);
  *temperature = (Reading)((long)raw * 25 / 4);
  return true;
}

#if OMNI_HAS_I2C
// SHT3x datasheet 4.13: T = -45 + 175 * raw / 65535, RH = 100 * raw / 65535.
bool sht3xDecode(const uint8_t r[6], Reading* temperature, Reading* humidity) {
  if (crc8Poly31(r, 2) != r[2] || crc8Poly31(r + 3, 2) != r[5]) return false;
  uint32_t t = ((uint32_t)r[0] << 8) | r[1];
  uint32_t h = ((uint32_t)r[3] << 8) | r[4];
  *temperature = (Reading)((int32_t)((t * 17500 + 32767) / 65535) - 4500);
  *humidity = (Reading)((h * 10000 + 32767) / 65535);
  return true;
}

// AHT20 datasheet 5.4: status, 20 bits of humidity, 20 of temperature, CRC.
bool aht20Decode(const uint8_t r[7], Reading* temperature, Reading* humidity) {
  if ((r[0] & 0x80) || crc8Poly31(r, 6) != r[6]) return false;
  uint32_t h = ((uint32_t)r[1] << 12) | ((uint32_t)r[2] << 4) | (r[3] >> 4);
  uint32_t t = ((uint32_t)(r[3] & 0x0F) << 16) | ((uint32_t)r[4] << 8) | r[5];
  *humidity = (Reading)(((uint64_t)h * 10000 + (1 << 19)) >> 20);
  *temperature = (Reading)((int32_t)(((uint64_t)t * 20000 + (1 << 19)) >> 20) - 5000);
  return true;
}

// BH1750 datasheet: lux = count / 1.2 in high resolution mode.
Reading bh1750Lux(uint16_t raw) { return (Reading)((uint32_t)raw * 250 / 3); }

static uint16_t le16(const uint8_t* p) { return (uint16_t)(p[0] | (p[1] << 8)); }

void bme280Calib(const uint8_t a[26], const uint8_t b[7], Bme280Calib* c) {
  c->t1 = le16(a);
  c->t2 = (int16_t)le16(a + 2);
  c->t3 = (int16_t)le16(a + 4);
  c->p1 = le16(a + 6);
  int16_t* p[] = {&c->p2, &c->p3, &c->p4, &c->p5, &c->p6, &c->p7, &c->p8, &c->p9};
  for (int i = 0; i < 8; i++) *p[i] = (int16_t)le16(a + 8 + 2 * i);
  c->h1 = a[25];  // 0xA1, after the unused 0xA0
  c->h2 = (int16_t)le16(b);
  c->h3 = b[2];
  c->h4 = (int16_t)(((int16_t)(int8_t)b[3] << 4) | (b[4] & 0x0F));
  c->h5 = (int16_t)(((int16_t)(int8_t)b[5] << 4) | (b[4] >> 4));
  c->h6 = (int8_t)b[6];
}

// The datasheet's integer compensation (BST-BME280-DS002, 4.2.3).
int32_t bme280Temperature(const Bme280Calib& c, int32_t adcT, int32_t* tFine) {
  int32_t var1 = ((((adcT >> 3) - ((int32_t)c.t1 << 1))) * ((int32_t)c.t2)) >> 11;
  int32_t var2 = (((((adcT >> 4) - ((int32_t)c.t1)) * ((adcT >> 4) - ((int32_t)c.t1))) >> 12) * ((int32_t)c.t3)) >> 14;
  *tFine = var1 + var2;
  return (*tFine * 5 + 128) >> 8;
}

uint32_t bme280PressureQ24(const Bme280Calib& c, int32_t adcP, int32_t tFine) {
  int64_t var1 = ((int64_t)tFine) - 128000;
  int64_t var2 = var1 * var1 * (int64_t)c.p6;
  var2 = var2 + ((var1 * (int64_t)c.p5) * 131072);
  var2 = var2 + (((int64_t)c.p4) * 34359738368LL);
  var1 = ((var1 * var1 * (int64_t)c.p3) / 256) + ((var1 * (int64_t)c.p2) * 4096);
  var1 = ((((int64_t)1) * 140737488355328LL) + var1) * ((int64_t)c.p1) / 8589934592LL;
  if (var1 == 0) return 0;
  int64_t p = 1048576 - adcP;
  p = (((p * 2147483648LL) - var2) * 3125) / var1;
  var1 = (((int64_t)c.p9) * (p / 8192) * (p / 8192)) / 33554432;
  var2 = (((int64_t)c.p8) * p) / 524288;
  p = ((p + var1 + var2) / 256) + (((int64_t)c.p7) * 16);
  return (uint32_t)p;
}

uint32_t bme280HumidityQ10(const Bme280Calib& c, int32_t adcH, int32_t tFine) {
  int32_t v = tFine - ((int32_t)76800);
  v = (((((adcH << 14) - (((int32_t)c.h4) << 20) - (((int32_t)c.h5) * v)) + ((int32_t)16384)) >> 15) *
       (((((((v * ((int32_t)c.h6)) >> 10) * (((v * ((int32_t)c.h3)) >> 11) + ((int32_t)32768))) >> 10) +
          ((int32_t)2097152)) *
             ((int32_t)c.h2) +
         8192) >>
        14));
  v = (v - (((((v >> 15) * (v >> 15)) >> 7) * ((int32_t)c.h1)) >> 4));
  v = v < 0 ? 0 : v;
  v = v > 419430400 ? 419430400 : v;
  return (uint32_t)(v >> 12);
}

void bme280Compensate(const Bme280Calib& c, const uint8_t d[8], Reading* temperature, Reading* pressure,
                      Reading* humidity) {
  int32_t adcP = (int32_t)(((uint32_t)d[0] << 12) | ((uint32_t)d[1] << 4) | (d[2] >> 4));
  int32_t adcT = (int32_t)(((uint32_t)d[3] << 12) | ((uint32_t)d[4] << 4) | (d[5] >> 4));
  int32_t adcH = (int32_t)(((uint32_t)d[6] << 8) | d[7]);
  int32_t tFine;
  *temperature = bme280Temperature(c, adcT, &tFine);
  *pressure = (Reading)(bme280PressureQ24(c, adcP, tFine) / 256);
  *humidity = (Reading)(((uint32_t)bme280HumidityQ10(c, adcH, tFine) * 100 + 512) / 1024);
}

static const char PART_BH1750[] OMNI_FLASH = "bh1750";
static const char PART_PN532[] OMNI_FLASH = "nfc_pn532";
static const char PART_DS3231[] OMNI_FLASH = "ds3231 or mpu6050";
static const char PART_SSD1306[] OMNI_FLASH = "ssd1306";
static const char PART_LCD[] OMNI_FLASH = "pcf8574 (lcd backpack)";
static const char PART_ADS1115[] OMNI_FLASH = "ads1115";
static const char PART_INA219[] OMNI_FLASH = "ina219";
static const char PART_VL53[] OMNI_FLASH = "vl53l0x";

const char* i2cPartName(uint8_t a) {
  switch (a) {
    case 0x23:
    case 0x5C: return PART_BH1750;
    case 0x24: return PART_PN532;
    case 0x29: return PART_VL53;
    case 0x38: return NAME_AHT20;
    case 0x3C:
    case 0x3D: return PART_SSD1306;
    case 0x40: return PART_INA219;
    case 0x44:
    case 0x45: return NAME_SHT3X;
    case 0x48: return PART_ADS1115;
    case 0x68: return PART_DS3231;
    case 0x76:
    case 0x77: return NAME_BME280;
    default:
      // An LCD backpack: a PCF8574 at 0x20 to 0x27, a PCF8574A at 0x38 to 0x3F.
      return (a >= 0x20 && a <= 0x27) || (a >= 0x39 && a <= 0x3F) ? PART_LCD : 0;
  }
}
#endif

// What each sensor reads, in the order its values are kept.
static int quantitiesOf(PeriphType type, Quantity* q) {
  q[0] = Q_TEMPERATURE;
  q[1] = Q_HUMIDITY;
  q[2] = Q_PRESSURE;
  if (type == PERIPH_DS18B20) return 1;
  if (type == PERIPH_BME280) return 3;
  if (type == PERIPH_BH1750) {
    q[0] = Q_LUX;
    return 1;
  }
  return 2;  // DHT22, SHT3x, AHT20
}

static const char* quantityKey(Quantity q) {
  if (q == Q_TEMPERATURE) return OMNI_P(",\"temperature\":");
  if (q == Q_HUMIDITY) return OMNI_P(",\"humidity\":");
  if (q == Q_PRESSURE) return OMNI_P(",\"pressure\":");
  return OMNI_P(",\"lux\":");
}

// A value in hundredths, as a decimal with two places.
static void writeHundredths(Out& out, long v) {
  char buf[16];
  unsigned long whole = (unsigned long)(v < 0 ? -v : v);
  char* p = buf + sizeof(buf) - 1;
  *p = 0;
  for (int digits = 0; digits < 3 || whole; digits++) {
    if (digits == 2) *--p = '.';
    *--p = (char)('0' + whole % 10);
    whole /= 10;
  }
  if (v < 0) *--p = '-';
  out.write(p);
}

int Core::sensorSlot(PeriphType type) const {
  for (int i = 0; i < MAX_PARTS; i++) {
    if (isSensor(type) && periph_.parts[i].type == type) return i;
  }
  return -1;
}

void Core::writeReading(Out& out, const Part& part, const Sensor& s, bool event) {
  out.writeP(OMNI_P(",\"type\":\""));
  out.writeP(periphName((PeriphType)part.type));
  out.writeP(OMNI_P("\""));
  if (event && s.step == 2) {
    out.writeP(OMNI_P(",\"error\":\"no reading: check the wiring\""));
    return;
  }
  Quantity q[3];
  int n = quantitiesOf((PeriphType)part.type, q);
  for (int i = 0; i < n && i < s.has; i++) {
    out.writeP(quantityKey(q[i]));
    writeHundredths(out, s.values[i]);
  }
}

void Core::reportReadings(Out& out) {
  for (int i = 0; i < MAX_PARTS; i++) {
    const Part& part = periph_.parts[i];
    if (!isSensor((PeriphType)part.type) || !sensors_[i].has) continue;
    head(out, OMNI_P("sensor"));
    writeReading(out, part, sensors_[i], false);
    out.writeP(S_END);
    out.end();
  }
}

// sensor.read answers with the last reading, sensor.every sets how often a
// sensor reads (1 to 43200 s, 2 for the DHT22, which needs that between
// reads). Neither is kept in flash: the host sends sensor.every again when
// it sets the board up.
bool Core::sensorCommand(const char* cmd, const Args& m, long id, Out& out) {
  bool read = named(cmd, OMNI_P("sensor.read"));
  bool every = named(cmd, OMNI_P("sensor.every"));
  if (!read && !every) return false;
  const char* name = m.str("type");
  PeriphType type = name ? periphFromName(name) : PERIPH_NONE;
  int slot = sensorSlot(type);
  if (slot < 0) {
    error(out, id, OMNI_P("no sensor of that type is set, periph.set it first"));
    return true;
  }
  Sensor& s = sensors_[slot];
  const Part& part = periph_.parts[slot];
  if (read) {
    if (!s.has) {
      error(out, id, s.step == 2 ? OMNI_P("no reading: check the wiring") : OMNI_P("no reading yet"));
      return true;
    }
    head(out, S_ACK);
    out.writeP(OMNI_P(",\"cmd\":\"sensor.read\""));
    writeReading(out, part, s, false);
  } else {
    long seconds;
    long least = type == PERIPH_DHT22 ? 2 : 1;
    if (!m.num("s", &seconds) || seconds < least || seconds > 43200) {
      error(out, id, OMNI_P("s is 1 to 43200 seconds, 2 or more for the DHT22"));
      return true;
    }
    s.everyS = (uint16_t)seconds;
    unsigned long now = hal_.millis();
    if (s.step != 1 && (long)(s.due - now) > (long)(seconds * 1000)) s.due = now;
    head(out, S_ACK);
    out.writeP(OMNI_P(",\"cmd\":\"sensor.every\",\"type\":\""));
    out.writeP(periphName(type));
    out.writeP(OMNI_P("\""));
    writeNumber(out, "s", seconds);
  }
  writeId(out, id);
  out.writeP(S_END);
  out.end();
  return true;
}

#if OMNI_HAS_I2C
bool Core::readRegs(uint8_t address, uint8_t reg, uint8_t* data, int len) {
  return hal_.i2cWrite(address, &reg, 1) && hal_.i2cRead(address, data, len);
}
#endif

// Starts a measurement, setting when it is done (step 1), or when the AHT20
// has calibrated (step 3). False when the part did not answer.
bool Core::startSensor(const Part& part, Sensor& s) {
  unsigned long now = hal_.millis();
  unsigned long wait = 0;
  switch (part.type) {
    case PERIPH_DHT22: {
      uint8_t b[5];
      if (!hal_.readDht(part.pin, b) || !dhtDecode(b, &s.values[0], &s.values[1])) return false;
      s.has = 2;
      break;
    }
    case PERIPH_DS18B20:
      // Skip ROM (one sensor on the wire), then Convert T, which takes up to 750 ms.
      if (!hal_.oneWireReset(part.pin)) return false;
      hal_.oneWireWrite(part.pin, 0xCC);
      hal_.oneWireWrite(part.pin, 0x44);
      wait = 750;
      break;
#if OMNI_HAS_I2C
    case PERIPH_BME280: {
      uint8_t a = partAddress(part);
      if (!bmeCalibrated_) {
        uint8_t id, low[26], high[7];
        if (!readRegs(a, 0xD0, &id, 1) || id != 0x60) return false;
        if (!readRegs(a, 0x88, low, 26) || !readRegs(a, 0xE1, high, 7)) return false;
        bme280Calib(low, high, &bme_);
        bmeCalibrated_ = true;
      }
      // Humidity, then temperature and pressure, each oversampled once, forced mode.
      const uint8_t hum[] = {0xF2, 0x01};
      const uint8_t meas[] = {0xF4, 0x25};
      if (!hal_.i2cWrite(a, hum, 2) || !hal_.i2cWrite(a, meas, 2)) {
        bmeCalibrated_ = false;
        return false;
      }
      wait = 12;
      break;
    }
    case PERIPH_SHT3X: {
      const uint8_t single[] = {0x24, 0x00};  // high repeatability, no clock stretching
      if (!hal_.i2cWrite(partAddress(part), single, 2)) return false;
      wait = 16;
      break;
    }
    case PERIPH_AHT20: {
      uint8_t status;
      if (!hal_.i2cRead(partAddress(part), &status, 1)) return false;
      if (!(status & 0x08)) {
        if (s.step == 4) return false;  // it was asked to calibrate and did not
        const uint8_t init[] = {0xBE, 0x08, 0x00};
        if (!hal_.i2cWrite(partAddress(part), init, 3)) return false;
        s.step = 3;
        s.due = now + 10;
        return true;
      }
      const uint8_t trigger[] = {0xAC, 0x33, 0x00};
      if (!hal_.i2cWrite(partAddress(part), trigger, 3)) return false;
      wait = 80;
      break;
    }
    case PERIPH_BH1750: {
      const uint8_t on = 0x01, once = 0x20;  // power on, one high resolution reading
      if (!hal_.i2cWrite(partAddress(part), &on, 1) || !hal_.i2cWrite(partAddress(part), &once, 1)) return false;
      wait = 180;
      break;
    }
#endif
    default: return false;
  }
  s.step = 1;
  s.due = now + wait;
  return true;
}

// Reads a finished measurement into s.
bool Core::finishSensor(const Part& part, Sensor& s) {
  switch (part.type) {
    case PERIPH_DHT22: return s.has != 0;
    case PERIPH_DS18B20: {
      uint8_t scratch[9];
      if (!hal_.oneWireReset(part.pin)) return false;
      hal_.oneWireWrite(part.pin, 0xCC);
      hal_.oneWireWrite(part.pin, 0xBE);
      for (int i = 0; i < 9; i++) scratch[i] = hal_.oneWireRead(part.pin);
      if (!ds18b20Decode(scratch, &s.values[0])) return false;
      s.has = 1;
      return true;
    }
#if OMNI_HAS_I2C
    case PERIPH_BME280: {
      uint8_t d[8];
      if (!readRegs(partAddress(part), 0xF7, d, 8)) {
        bmeCalibrated_ = false;
        return false;
      }
      bme280Compensate(bme_, d, &s.values[0], &s.values[2], &s.values[1]);
      s.has = 3;
      return true;
    }
    case PERIPH_SHT3X: {
      uint8_t r[6];
      if (!hal_.i2cRead(partAddress(part), r, 6) || !sht3xDecode(r, &s.values[0], &s.values[1])) return false;
      s.has = 2;
      return true;
    }
    case PERIPH_AHT20: {
      uint8_t r[7];
      if (!hal_.i2cRead(partAddress(part), r, 7) || !aht20Decode(r, &s.values[0], &s.values[1])) return false;
      s.has = 2;
      return true;
    }
    case PERIPH_BH1750: {
      uint8_t r[2];
      if (!hal_.i2cRead(partAddress(part), r, 2)) return false;
      s.values[0] = bh1750Lux((uint16_t)((r[0] << 8) | r[1]));
      s.has = 1;
      return true;
    }
#endif
    default: return false;
  }
}

// Each sensor reads on its own schedule. A reading goes out as a sensor
// line, and a sensor that stops answering says so once, until it reads again.
void Core::pollSensors(Out& out, unsigned long now) {
  for (int i = 0; i < MAX_PARTS; i++) {
    const Part& part = periph_.parts[i];
    Sensor& s = sensors_[i];
    if (!isSensor((PeriphType)part.type) || (long)(now - s.due) < 0) continue;
    bool failedBefore = s.step == 2;
    bool ok;
    if (s.step == 3) {
      // The AHT20 has had time to calibrate: start the measurement.
      s.step = 4;
      ok = startSensor(part, s);
      if (ok) continue;
    } else if (s.step != 1) {
      ok = startSensor(part, s);
      if (ok && (s.step == 3 || (long)(s.due - now) > 0)) continue;
    } else {
      ok = true;
    }
    if (ok) ok = finishSensor(part, s);
    s.step = ok ? 0 : 2;
    s.due = now + (unsigned long)s.everyS * 1000UL;
    if (!ok) s.has = 0;
    if (!ok && failedBefore) continue;
    head(out, OMNI_P("sensor"));
    writeReading(out, part, s, true);
    out.writeP(S_END);
    out.end();
  }
}

#if OMNI_HAS_I2C
// Lists every address on the I2C bus that acknowledges, with the part that
// usually sits there (a BME280 and a BMP280 told apart by their chip id).
void Core::scanI2c(Out& out, long id) {
  bool busUp = false;
  PeriphType types[3 + MAX_PARTS];
  int count = typesIn(periph_, types);
  for (int t = 0; t < count; t++) busUp = busUp || onI2c(types[t]);
  int sda = board_.i2c[0], scl = board_.i2c[1];
  if (!busUp && (capsOf(sda) == 0 || capsOf(scl) == 0)) {
    return error(out, id, OMNI_P("the I2C pins are held by another part"));
  }
  if (!busUp && (modes_[sda] != MODE_NONE || modes_[scl] != MODE_NONE)) {
    return error(out, id, OMNI_P("the I2C pins have a mode, set pin.mode none first"));
  }
  if (!busUp) hal_.i2cBus(true);
  head(out, S_ACK);
  out.writeP(OMNI_P(",\"cmd\":\"i2c.scan\""));
  writeNumber(out, "sda", sda);
  writeNumber(out, "scl", scl);
  out.writeP(OMNI_P(",\"found\":["));
  bool first = true;
  for (uint8_t a = 0x08; a <= 0x77; a++) {
    if (!hal_.i2cWrite(a, 0, 0)) continue;
    char buf[24];
    snprintf(buf, sizeof(buf), "%s{\"address\":%u", first ? "" : ",", a);
    out.write(buf);
    first = false;
    const char* part = i2cPartName(a);
    if (a == 0x76 || a == 0x77) {
      uint8_t chip = 0;
      static const char BMP280[] OMNI_FLASH = "bmp280";
      if (readRegs(a, 0xD0, &chip, 1) && chip == 0x58) part = BMP280;
    }
    if (part) {
      out.writeP(OMNI_P(",\"part\":\""));
      out.writeP(part);
      out.writeP(OMNI_P("\""));
    }
    out.writeP(OMNI_P("}"));
  }
  out.writeP(OMNI_P("]"));
  if (!busUp) hal_.i2cBus(false);
  writeId(out, id);
  out.writeP(S_END);
  out.end();
}
#endif

// ---------------------------------------------------------------- LED strips

#if OMNI_HAS_LEDS
enum LedEffect : uint8_t { EFFECT_SOLID, EFFECT_RAINBOW, EFFECT_BREATHE, EFFECT_CHASE };
static const char EFFECT_NAMES[][8] OMNI_FLASH = {"solid", "rainbow", "breathe", "chase"};

// A hue of 0 to 65535 at full saturation and value.
static void hueColor(uint16_t hue, uint8_t* r, uint8_t* g, uint8_t* b) {
  uint8_t sector = (uint8_t)(((uint32_t)hue * 6) >> 16);
  uint8_t rise = (uint8_t)((((uint32_t)hue * 6) >> 8) & 0xFF);
  uint8_t fall = (uint8_t)(255 - rise);
  switch (sector) {
    case 0: *r = 255, *g = rise, *b = 0; break;
    case 1: *r = fall, *g = 255, *b = 0; break;
    case 2: *r = 0, *g = 255, *b = rise; break;
    case 3: *r = 0, *g = fall, *b = 255; break;
    case 4: *r = rise, *g = 0, *b = 255; break;
    default: *r = 255, *g = 0, *b = fall; break;
  }
}

static bool colorArgs(const Args& m, uint8_t* rgb) {
  const char* keys[] = {"r", "g", "b"};
  for (int i = 0; i < 3; i++) {
    long v;
    if (!m.num(keys[i], &v) || v < 0 || v > 255) return false;
    rgb[i] = (uint8_t)v;
  }
  return true;
}

// led.power, led.fill, led.pixel, led.brightness and led.effect, for the
// strip set with periph.set ws2812. None is kept in flash.
bool Core::ledCommand(const char* cmd, const Args& m, long id, Out& out) {
  if (strncmp(cmd, "led.", 4) != 0) return false;
  const Part* strip = findPart(periph_, PERIPH_WS2812);
  if (!strip) {
    error(out, id, OMNI_P("no LED strip is set, periph.set ws2812 first"));
    return true;
  }
  long value = 0;
  uint8_t rgb[3];
  bool hasValue = false;
  if (named(cmd, OMNI_P("led.power"))) {
    if (!m.num("value", &value)) {
      error(out, id, OMNI_P("needs value, true or false"));
      return true;
    }
    leds_.on = value ? 1 : 0;
    value = leds_.on;
    hasValue = true;
  } else if (named(cmd, OMNI_P("led.fill"))) {
    if (!colorArgs(m, rgb)) {
      error(out, id, OMNI_P("needs r, g and b, each 0 to 255"));
      return true;
    }
    leds_.r = rgb[0], leds_.g = rgb[1], leds_.b = rgb[2];
    leds_.effect = EFFECT_SOLID;
    leds_.custom = false;
    leds_.on = 1;
  } else if (named(cmd, OMNI_P("led.pixel"))) {
    long index;
    if (!m.num("index", &index) || index < 0 || index >= strip->arg) {
      error(out, id, OMNI_P("index is 0 to the strip's count less one"));
      return true;
    }
    if (!colorArgs(m, rgb)) {
      error(out, id, OMNI_P("needs r, g and b, each 0 to 255"));
      return true;
    }
    // The strip keeps what it showed, so one pixel changes and the rest stay.
    if (!leds_.custom || leds_.effect != EFFECT_SOLID) {
      for (int i = 0; i < strip->arg; i++) hal_.ledSet(i, leds_.r, leds_.g, leds_.b);
    }
    hal_.ledSet((int)index, rgb[0], rgb[1], rgb[2]);
    leds_.custom = true;
    leds_.effect = EFFECT_SOLID;
    leds_.on = 1;
  } else if (named(cmd, OMNI_P("led.brightness"))) {
    if (!m.num("value", &value) || value < 0 || value > 100) {
      error(out, id, OMNI_P("value is 0 to 100"));
      return true;
    }
    leds_.brightness = (uint8_t)value;
    hasValue = true;
  } else if (named(cmd, OMNI_P("led.effect"))) {
    const char* name = m.str("name");
    int effect = -1;
    for (int i = 0; name && i < 4; i++) {
      if (named(name, EFFECT_NAMES[i])) effect = i;
    }
    long speed = leds_.speed;
    m.num("speed", &speed);
    if (effect < 0) {
      error(out, id, OMNI_P("name is solid, rainbow, breathe or chase"));
      return true;
    }
    if (speed < 1 || speed > 100) {
      error(out, id, OMNI_P("speed is 1 to 100"));
      return true;
    }
    leds_.effect = (uint8_t)effect;
    leds_.speed = (uint8_t)speed;
    leds_.custom = false;
    leds_.on = 1;
  } else {
    error(out, id, S_UNKNOWN);
    return true;
  }
  leds_.shown = 0;
  showLeds(hal_.millis());
  ack(out, id, cmd, -1, hasValue, (int)value);
  return true;
}

void Core::pollLeds(unsigned long now) {
  if (!findPart(periph_, PERIPH_WS2812)) return;
  bool animated = leds_.on && leds_.effect != EFFECT_SOLID;
  if (leds_.shown && (!animated || now - leds_.shown < 20)) return;
  showLeds(now);
}

void Core::showLeds(unsigned long now) {
  const Part* strip = findPart(periph_, PERIPH_WS2812);
  if (!strip) return;
  leds_.shown = now ? now : 1;
  int count = strip->arg;
  uint8_t level = (uint8_t)((uint16_t)leds_.brightness * 255 / 100);
  if (!leds_.on) return hal_.ledShow(0);
  if (leds_.custom) return hal_.ledShow(level);
  uint8_t speed = leds_.speed;
  for (int i = 0; i < count; i++) {
    uint8_t r = leds_.r, g = leds_.g, b = leds_.b;
    if (leds_.effect == EFFECT_RAINBOW) {
      unsigned long period = 10000UL - speed * 95UL;
      uint32_t base = (uint32_t)((now % period) * 65536UL / period);
      hueColor((uint16_t)(base + (uint32_t)i * 65536UL / (uint32_t)count), &r, &g, &b);
    } else if (leds_.effect == EFFECT_CHASE) {
      unsigned long step = 500UL - speed * 9UL / 2;
      if ((i + now / step) % 3) r = g = b = 0;
    }
    hal_.ledSet(i, r, g, b);
  }
  if (leds_.effect == EFFECT_BREATHE) {
    unsigned long period = 6000UL - speed * 50UL;
    uint32_t phase = (uint32_t)((now % period) * 512UL / period);
    uint32_t wave = phase < 256 ? phase : 511 - phase;
    level = (uint8_t)((uint32_t)level * (20 + wave * 235 / 255) / 255);
  }
  hal_.ledShow(level);
}
#endif

// ---------------------------------------------------------------- tones

// Reads one whole number of up to 5 digits at *p.
static bool readUint(const char** p, const char* stop, long* out) {
  const char* q = *p;
  long v = 0;
  while (q < stop && *q >= '0' && *q <= '9' && q - *p < 5) v = v * 10 + (*q++ - '0');
  if (q == *p || (q < stop && *q >= '0' && *q <= '9')) return false;
  *p = q;
  *out = v;
  return true;
}

int parseNotes(const char* text, int len, Note* notes, int max) {
  const char* p = text;
  const char* stop = text + len;
  int n = 0;
  while (p < stop) {
    long hz, ms;
    if (n == max || !readUint(&p, stop, &hz) || p == stop || *p++ != ':' || !readUint(&p, stop, &ms)) return -1;
    if ((hz && (hz < TONE_MIN_HZ || hz > TONE_MAX_HZ)) || ms < 1 || ms > NOTE_MAX_MS) return -1;
    notes[n].hz = (uint16_t)hz;
    notes[n].ms = (uint16_t)ms;
    n++;
    if (p < stop && *p++ != ',') return -1;
    if (p == stop && p[-1] == ',') return -1;
  }
  return n ? n : -1;
}

void Core::stopTone() {
  if (tonePin_ < 0) return;
  hal_.tone(tonePin_, 0);
  written_[tonePin_] = 0;
  tonePin_ = -1;
}

#if !OMNI_SMALL_BOARD
// Starts notes_[noteAt_], timed from when the note before it ended.
bool Core::playNote(unsigned long start) {
  const Note& note = notes_[noteAt_];
  noteEnd_ = start + note.ms;
  return hal_.tone(tonePin_, note.hz);
}
#endif

// pin.tone {pin, hz, ms} and pin.melody {pin, notes:"hz:ms,..."}, on a pin
// in PWM mode. One plays at a time: a new one stops the one before.
bool Core::toneCommand(const char* cmd, const Args& m, long id, int pin, Out& out) {
  bool one = named(cmd, S_PIN_TONE);
  bool melody = named(cmd, OMNI_P("pin.melody"));
  if (!one && !melody) return false;
  if (pin < 0) {
    error(out, id, S_NO_PIN);
    return true;
  }
  if (modes_[pin] != MODE_PWM) {
    error(out, id, S_PWM_FIRST);
    return true;
  }
  unsigned long now = hal_.millis();
  long hz = 0, ms = 0;
  if (one) {
    if (!m.num("hz", &hz) || (hz && (hz < TONE_MIN_HZ || hz > TONE_MAX_HZ))) {
      error(out, id, OMNI_P("hz is 0 to stop, or 31 to 20000"));
      return true;
    }
    if (hz && (!m.num("ms", &ms) || ms < 1 || ms > TONE_MAX_MS)) {
      error(out, id, OMNI_P("ms is 1 to 60000"));
      return true;
    }
    if (!hz) {
      if (pin == tonePin_) stopTone();
      ack(out, id, S_PIN_TONE, pin, false, 0);
      return true;
    }
  }
#if OMNI_SMALL_BOARD
  if (melody) {
    error(out, id, OMNI_P("this board plays single tones only"));
    return true;
  }
  stopTone();
  tonePin_ = (int8_t)pin;
  noteEnd_ = now + (unsigned long)ms;
  bool ok = hal_.tone(pin, (uint16_t)hz);
#else
  Note parsed[MELODY_MAX];
  int count = 1;
  if (melody) {
    int len;
    const char* text = m.longStr("notes", &len);
    if (!text && (text = m.str("notes"))) len = (int)strlen(text);
    count = text ? parseNotes(text, len, parsed, MELODY_MAX) : -1;
    if (count < 0) {
      error(out, id, OMNI_P("notes is up to 64 hz:ms pairs, hz 0 for a rest or 31 to 20000, ms 1 to 10000"));
      return true;
    }
  } else {
    parsed[0].hz = (uint16_t)hz;
    parsed[0].ms = (uint16_t)ms;
  }
  stopTone();
  memcpy(notes_, parsed, sizeof(Note) * (size_t)count);
  noteCount_ = (uint8_t)count;
  noteAt_ = 0;
  tonePin_ = (int8_t)pin;
  bool ok = playNote(now);
#endif
  if (!ok) {
    stopTone();
#if OMNI_SMALL_BOARD
    error(out, id, OMNI_P("a tone takes the PWM of pins 3 and 11"));
#else
    error(out, id, OMNI_P("no timer is free for a tone"));
#endif
    return true;
  }
  ack(out, id, one ? S_PIN_TONE : OMNI_P("pin.melody"), pin, false, 0);
  return true;
}

void Core::pollTone(unsigned long now) {
  if (tonePin_ < 0 || (long)(now - noteEnd_) < 0) return;
#if !OMNI_SMALL_BOARD
  if (++noteAt_ < noteCount_ && playNote(noteEnd_)) return;
#endif
  stopTone();
}

// ---------------------------------------------------------------- LCD

#if OMNI_HAS_I2C
// The HD44780's 4-bit set up (datasheet figure 24): more than 40 ms after
// power, function set 3 three times (4.1 ms, then 100 us between them),
// then 2 for 4-bit mode. Each step waits a millisecond more than it needs,
// since millis() may tick at any point of the first one.


void lcdLine(const char* s, uint8_t out[LCD_COLS]) {
  int n = 0;
  const uint8_t* p = (const uint8_t*)s;
  while (*p && n < LCD_COLS) {
    uint8_t c = *p++;
    if (c >= 0x20 && c < 0x7F) {
      out[n++] = c;
      continue;
    }
    // A UTF-8 lead byte and its continuation bytes are one character.
    int more = (c & 0xE0) == 0xC0 ? 1 : (c & 0xF0) == 0xE0 ? 2 : (c & 0xF8) == 0xF0 ? 3 : 0;
    bool degree = c == 0xC2 && *p == 0xB0;
    while (more-- && (*p & 0xC0) == 0x80) p++;
    out[n++] = degree ? 0xDF : '?';
  }
  while (n < LCD_COLS) out[n++] = ' ';
}

// One 4-bit transfer: the nibble on D4 to D7, latched as E falls.
bool Core::lcdNibble(uint8_t address, uint8_t nibble) {
  uint8_t v = (uint8_t)((nibble << 4) | (lcd_.light ? LCD_LIGHT : 0));
  const uint8_t bytes[] = {v, (uint8_t)(v | LCD_EN), v};
  return hal_.i2cWrite(address, bytes, 3);
}

// A command or (data) a character, high nibble first, in one transfer.
bool Core::lcdByte(uint8_t address, uint8_t value, bool data) {
  uint8_t low = (uint8_t)((data ? LCD_RS : 0) | (lcd_.light ? LCD_LIGHT : 0));
  uint8_t hi = (uint8_t)((value & 0xF0) | low);
  uint8_t lo = (uint8_t)((value << 4) | low);
  const uint8_t bytes[] = {hi, (uint8_t)(hi | LCD_EN), hi, lo, (uint8_t)(lo | LCD_EN), lo};
  return hal_.i2cWrite(address, bytes, 6);
}

// Sets the LCD up a step per call, never waiting in the loop, then writes
// the backlight and each line that changed, one line per call.
void Core::pollLcd(unsigned long now) {
  const Part* part = findPart(periph_, PERIPH_LCD_I2C);
  if (!part || (long)(now - lcd_.due) < 0) return;
  uint8_t a = partAddress(*part);
  bool ok = true;
  unsigned long wait = 2;
  switch (lcd_.step) {
    case 0: {
      uint8_t light = lcd_.light ? LCD_LIGHT : 0;
      ok = hal_.i2cWrite(a, &light, 1) && lcdNibble(a, 0x3);
      wait = 6;
      break;
    }
    case 1:
    case 2: ok = lcdNibble(a, 0x3); break;
    case 3: ok = lcdNibble(a, 0x2); break;
    case 4:
      // Two lines of 5x8 dots, the display off, then clear, which takes 1.52 ms.
      ok = lcdByte(a, 0x28, false) && lcdByte(a, 0x08, false) && lcdByte(a, 0x01, false);
      wait = 3;
      break;
    case 5:
      // The cursor moves right, and the display on with no cursor.
      ok = lcdByte(a, 0x06, false) && lcdByte(a, 0x0C, false);
      break;
    default:
      // Set up: the backlight, then each line that changed.
      if (lcd_.dirty & 4) {
        uint8_t light = lcd_.light ? LCD_LIGHT : 0;
        ok = hal_.i2cWrite(a, &light, 1);
        if (ok) lcd_.dirty &= (uint8_t)~4;
      } else if (lcd_.dirty & 3) {
        int row = (lcd_.dirty & 1) ? 0 : 1;
        ok = lcdByte(a, (uint8_t)(0x80 | (row ? 0x40 : 0)), false);
        for (int i = 0; ok && i < LCD_COLS; i++) ok = lcdByte(a, lcd_.text[row][i], true);
        if (ok) lcd_.dirty &= (uint8_t)~(1 << row);
      }
      if (!ok) break;
      return;
  }
  if (!ok) {
    // It stopped answering: set it up again later, and show everything again.
    lcd_.step = 0;
    lcd_.dirty = 7;
    lcd_.due = now + LCD_RETRY_MS;
    return;
  }
  lcd_.step++;
  lcd_.due = now + wait;
}

// lcd.text {l1, l2} (each optional), lcd.clear and lcd.backlight {value}.
// The text is kept, and goes to the LCD as soon as it is set up.
bool Core::lcdCommand(const char* cmd, const Args& m, long id, Out& out) {
  if (!prefixed(cmd, OMNI_P("lcd."))) return false;
  if (!findPart(periph_, PERIPH_LCD_I2C)) {
    error(out, id, OMNI_P("no LCD is set, periph.set lcd_i2c first"));
    return true;
  }
  long value = 0;
  bool hasValue = false;
  if (named(cmd, OMNI_P("lcd.text"))) {
    const Args::Field* lines[2] = {m.get("l1"), m.get("l2")};
    if (!lines[0] && !lines[1]) {
      error(out, id, OMNI_P("needs l1, l2 or both"));
      return true;
    }
    for (int row = 0; row < 2; row++) {
      if (lines[row] && lines[row]->kind != 1) {
        error(out, id, OMNI_P("l1 and l2 are text"));
        return true;
      }
    }
    for (int row = 0; row < 2; row++) {
      if (!lines[row]) continue;
      lcdLine(lines[row]->text, lcd_.text[row]);
      lcd_.dirty |= (uint8_t)(1 << row);
    }
  } else if (named(cmd, OMNI_P("lcd.clear"))) {
    memset(lcd_.text, ' ', sizeof(lcd_.text));
    lcd_.dirty |= 3;
  } else if (named(cmd, OMNI_P("lcd.backlight"))) {
    if (!m.num("value", &value)) {
      error(out, id, OMNI_P("needs value, true or false"));
      return true;
    }
    lcd_.light = value != 0;
    value = lcd_.light;
    hasValue = true;
    lcd_.dirty |= 4;
  } else {
    error(out, id, S_UNKNOWN);
    return true;
  }
  ack(out, id, cmd, -1, hasValue, (int)value);
  return true;
}
#endif

// ---------------------------------------------------------------- IR and RF receive

#if OMNI_HAS_RX
// Within 30% of want, and never closer than 150 us, as receivers stretch
// marks and shorten spaces by up to 100 us.
static bool near(uint16_t v, uint16_t want) {
  long tol = (long)want * 3 / 10;
  if (tol < 150) tol = 150;
  return (long)v >= (long)want - tol && (long)v <= (long)want + tol;
}

static bool decodeNec(const uint16_t* us, int count, IrCode* c) {
  if (count < 67 || !near(us[0], 9000) || !near(us[1], 4500)) return false;
  uint32_t bits = 0;
  for (int i = 0; i < 32; i++) {
    if (!near(us[2 + 2 * i], 562)) return false;
    uint16_t space = us[3 + 2 * i];
    if (near(space, 1687)) {
      bits |= 1UL << i;
    } else if (!near(space, 562)) {
      return false;
    }
  }
  uint8_t b0 = (uint8_t)bits, b1 = (uint8_t)(bits >> 8), b2 = (uint8_t)(bits >> 16), b3 = (uint8_t)(bits >> 24);
  if ((uint8_t)(b2 ^ b3) != 0xFF) return false;
  c->protocol = IrCode::NEC;
  c->command = b2;
  c->address = (uint8_t)(b0 ^ b1) == 0xFF ? b0 : (uint16_t)(b0 | (b1 << 8));
  return true;
}

static bool decodeSony(const uint16_t* us, int count, IrCode* c) {
  if ((count != 25 && count != 31 && count != 41) || !near(us[0], 2400) || !near(us[1], 600)) return false;
  int bits = (count - 1) / 2;
  uint32_t code = 0;
  for (int i = 0; i < bits; i++) {
    uint16_t mark = us[2 + 2 * i];
    if (near(mark, 1200)) {
      code |= 1UL << i;
    } else if (!near(mark, 600)) {
      return false;
    }
    if (3 + 2 * i < count && !near(us[3 + 2 * i], 600)) return false;
  }
  c->protocol = IrCode::SONY;
  c->bits = (uint8_t)bits;
  c->code = code;
  return true;
}

// RC5 is 14 bits, each two halves of 889 us: a 1 is space then mark, a 0
// mark then space, most significant bit first. The first half of the first
// bit (always 1) is a space, so a burst starts in its second half.
static bool decodeRc5(const uint16_t* us, int count, IrCode* c) {
  uint8_t halves[28];
  int n = 0;
  halves[n++] = 0;
  for (int i = 0; i < count; i++) {
    int k = near(us[i], 889) ? 1 : near(us[i], 1778) ? 2 : 0;
    if (!k || n + k > 28) return false;
    for (int j = 0; j < k; j++) halves[n++] = (uint8_t)(i % 2 == 0);
  }
  if (n == 27) halves[n++] = 0;  // the last space runs into the gap
  if (n != 28) return false;
  uint16_t word = 0;
  for (int bit = 0; bit < 14; bit++) {
    uint8_t first = halves[2 * bit], second = halves[2 * bit + 1];
    if (first == second) return false;
    word = (uint16_t)((word << 1) | second);
  }
  if (!(word & 0x2000)) return false;
  c->protocol = IrCode::RC5;
  c->toggle = (uint8_t)((word >> 11) & 1);
  c->address = (uint16_t)((word >> 6) & 0x1F);
  c->command = (uint8_t)((word & 0x3F) | ((word & 0x1000) ? 0 : 0x40));
  return true;
}

IrCode decodeIr(const uint16_t* us, int count) {
  IrCode c;
  memset(&c, 0, sizeof(c));
  c.protocol = IrCode::NONE;
  if (decodeNec(us, count, &c) || decodeSony(us, count, &c) || decodeRc5(us, count, &c)) return c;
  if (count >= IR_RAW_MIN) c.protocol = IrCode::RAW;
  return c;
}

int necTimings(uint32_t bits, uint16_t* us) {
  int n = 0;
  for (int i = 0; i < NEC_PULSES; i++) {
    uint16_t mark, space;
    necPulse(bits, i, &mark, &space);
    us[n++] = mark;
    if (space) us[n++] = space;
  }
  return n;
}

int sonyTimings(uint32_t code, uint8_t bits, uint16_t* us) {
  int n = 0;
  us[n++] = 2400;
  us[n++] = 600;
  for (int i = 0; i < bits; i++) {
    us[n++] = (code >> i) & 1 ? 1200 : 600;
    if (i + 1 < bits) us[n++] = 600;
  }
  return n;
}

int rc5Timings(uint8_t address, uint8_t command, uint8_t toggle, uint16_t* us) {
  uint16_t word = (uint16_t)(0x2000 | ((command & 0x40) ? 0 : 0x1000) | ((toggle & 1) << 11) | ((address & 0x1F) << 6) |
                             (command & 0x3F));
  int n = 0;
  int level = -1;
  // Halves from the second one on (the first is the idle space), joined
  // into marks and spaces.
  for (int half = 1; half < 28; half++) {
    int bit = (word >> (13 - half / 2)) & 1;
    int mark = (half % 2) ? bit : !bit;
    if (mark == level) {
      us[n - 1] = (uint16_t)(us[n - 1] + 889);
    } else {
      us[n++] = 889;
      level = mark;
    }
  }
  if (level == 0) n--;  // a trailing space is the gap after the frame
  return n;
}

RfCode decodeRf(const uint16_t* us, int count) {
  RfCode c = {0, 0, 0, 0};
  if (count % 2 || count < 2 * 8 + 2 || count > 2 * 32 + 2) return c;
  int bits = count / 2 - 1;
  uint16_t syncHigh = us[count - 2], syncLow = us[count - 1];
  for (uint8_t number = 1; number <= 3; number++) {
    RfProtocol p;
    rfProtocol(number, &p);
    long pulse = syncLow / p.syncLow;
    long tol = pulse * 60 / 100;
    if (!pulse) continue;
    long d = (long)syncHigh - pulse * p.syncHigh;
    if (d > tol || -d > tol) continue;
    uint32_t code = 0;
    bool fit = true;
    for (int i = 0; i < bits && fit; i++) {
      long h = us[2 * i], l = us[2 * i + 1];
      bool zero = labs(h - pulse * p.zeroHigh) < tol && labs(l - pulse * p.zeroLow) < tol;
      bool one = labs(h - pulse * p.oneHigh) < tol && labs(l - pulse * p.oneLow) < tol;
      fit = zero || one;
      code = (code << 1) | (one ? 1 : 0);
    }
    if (!fit) continue;
    c.code = code;
    c.bits = (uint8_t)bits;
    c.protocol = number;
    c.pulseUs = (uint16_t)pulse;
    return c;
  }
  return c;
}

static const char PROTO_NEC[] OMNI_FLASH = "NEC";
static const char PROTO_SONY[] OMNI_FLASH = "SONY";
static const char PROTO_RC5[] OMNI_FLASH = "RC5";
static const char PROTO_RAW[] OMNI_FLASH = "raw";

// A held key repeats a frame, so the same code within this long counts once.
static const unsigned long IR_REPEAT_MS = 250;
static const unsigned long RF_REPEAT_MS = 500;

void Core::pollRx(Out& out, unsigned long now) {
  static uint16_t us[IR_RAW_MAX];
  if (findPart(periph_, PERIPH_IR_RX)) {
    int n = hal_.takeRx(RX_IR, us, IR_RAW_MAX);
    IrCode c = n > 0 ? decodeIr(us, n) : IrCode();
    if (n > 0 && c.protocol != IrCode::NONE) {
      uint32_t sig = ((uint32_t)c.protocol << 28) ^ ((uint32_t)c.address << 16) ^ ((uint32_t)c.command << 8) ^ c.code ^
                     ((uint32_t)c.toggle << 27) ^ (c.protocol == IrCode::RAW ? (uint32_t)n : 0);
      bool repeat = sig == irLast_ && now - irAt_ < IR_REPEAT_MS;
      irLast_ = sig;
      irAt_ = now;
      if (!repeat) {
        head(out, OMNI_P("ir.received"));
        out.writeP(OMNI_P(",\"protocol\":\""));
        const char* names[] = {0, PROTO_NEC, PROTO_SONY, PROTO_RC5, PROTO_RAW};
        out.writeP(names[c.protocol]);
        out.writeP(OMNI_P("\""));
        if (c.protocol == IrCode::NEC || c.protocol == IrCode::RC5) {
          writeNumber(out, "address", c.address);
          writeNumber(out, "command", c.command);
        }
        if (c.protocol == IrCode::RC5) writeNumber(out, "toggle", c.toggle);
        if (c.protocol == IrCode::SONY) {
          writeNumber(out, "code", (long)c.code);
          writeNumber(out, "bits", c.bits);
        }
        if (c.protocol == IrCode::RAW) {
          out.writeP(OMNI_P(",\"raw\":\""));
          for (int i = 0; i < n; i++) {
            char buf[8];
            snprintf(buf, sizeof(buf), i ? ",%u" : "%u", us[i]);
            out.write(buf);
          }
          out.writeP(OMNI_P("\""));
        }
        out.writeP(S_END);
        out.end();
      }
    }
  }
  if (findPart(periph_, PERIPH_RF_RX)) {
    int n = hal_.takeRx(RX_RF, us, 2 * 32 + 2);
    RfCode c = n > 0 ? decodeRf(us, n) : RfCode();
    if (n > 0 && c.bits) {
      uint32_t sig = c.code ^ ((uint32_t)c.bits << 24) ^ ((uint32_t)c.protocol << 30);
      bool repeat = sig == rfLast_ && now - rfAt_ < RF_REPEAT_MS;
      rfLast_ = sig;
      rfAt_ = now;
      if (!repeat) {
        head(out, OMNI_P("rf.received"));
        char buf[80];
        snprintf(buf, sizeof(buf), ",\"code\":%lu,\"bits\":%u,\"protocol\":%u,\"pulse\":%u}\n", (unsigned long)c.code,
                 c.bits, c.protocol, c.pulseUs);
        out.write(buf);
        out.end();
      }
    }
  }
}
#endif

// ---------------------------------------------------------------- setup

bool validNodeName(const char* name) {
  if (!name || name[0] < 'a' || name[0] > 'z') return false;
  int n = 0;
  for (; name[n]; n++) {
    char c = name[n];
    if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-')) return false;
  }
  return n < (int)sizeof(Settings::node);
}

void sanitizeSettings(Settings& settings, const BoardProfile& board) {
#if OMNI_HAS_WIFI
  settings.ssid[sizeof(settings.ssid) - 1] = 0;
  settings.password[sizeof(settings.password) - 1] = 0;
#endif
  settings.node[sizeof(settings.node) - 1] = 0;
  if (!validNodeName(settings.node)) settings.node[0] = 0;
  // Each peripheral is checked against the ones before it.
  const Periphs& stored = settings.periph;
  Periphs kept = noPeriphs();
  kept.irPin = stored.irPin;
  if (kept.irPin < 0 || checkPeriphs(kept, board, PERIPH_IR)) kept.irPin = -1;
  kept.rfPin = stored.rfPin;
  if (kept.rfPin < 0 || checkPeriphs(kept, board, PERIPH_RF)) kept.rfPin = -1;
  PeriphType nfc = (PeriphType)stored.nfc;
  if ((nfc == PERIPH_NFC_RC522 || nfc == PERIPH_NFC_PN532) && periphBuiltIn(nfc)) {
    kept.nfc = nfc;
    if (nfc == PERIPH_NFC_RC522) {
      kept.nfcSs = stored.nfcSs;
      kept.nfcRst = stored.nfcRst < 0 ? -1 : stored.nfcRst;
    }
    if (checkPeriphs(kept, board, nfc)) {
      kept.nfc = PERIPH_NONE;
      kept.nfcSs = -1;
      kept.nfcRst = -1;
    }
  }
  int slot = 0;
  for (int i = 0; i < MAX_PARTS; i++) {
    Part part = stored.parts[i];
    PeriphType type = (PeriphType)part.type;
    if (!isPart(type) || !periphBuiltIn(type) || findPart(kept, type)) continue;
    if (type == PERIPH_WS2812 && (part.arg < 1 || part.arg > LED_MAX)) continue;
    if (onI2c(type)) {
#if OMNI_HAS_I2C
      if (part.arg && !i2cAddressValid(type, part.arg)) continue;
#endif
      part.pin = -1;
    } else if (type != PERIPH_WS2812) {
      part.arg = 0;
    }
    // No part this firmware drives takes a second pin yet.
    part.pin2 = -1;
    kept.parts[slot] = part;
    if (checkPeriphs(kept, board, type)) {
      memset(&kept.parts[slot], 0, sizeof(Part));
      continue;
    }
    slot++;
  }
  settings.periph = kept;
#if OMNI_HAS_UPDATE
  if (settings.hasKey != 1) {
    settings.hasKey = 0;
    memset(settings.key, 0, sizeof(settings.key));
  }
#endif
#if OMNI_HAS_SLEEP
  SleepSettings& sleep = settings.sleep;
  if (sleep.minutes > 1440) sleep.minutes = 0;
  if (sleep.pin < -1 || sleep.pin >= MAX_PINS || (sleep.pin >= 0 && !board.caps(sleep.pin))) sleep.pin = -1;
  if (sleep.level > 1) sleep.level = 0;
  if (sleep.awakeS < 5 || sleep.awakeS > 120) sleep.awakeS = 15;
#endif
}

static_assert(sizeof(SettingsV5) <= sizeof(Settings), "flash holds a version 5 layout in the room of the new one");

bool upgradeSettings(Settings& s) {
  uint32_t magic = s.magic;
  if (magic == SETTINGS_MAGIC) return false;
  bool v5 = magic == SETTINGS_MAGIC_V5;
  bool v4 = v5 || magic == SETTINGS_MAGIC_V4;
  bool v3 = v4 || magic == SETTINGS_MAGIC_V3;
  bool known = v3 || magic == SETTINGS_MAGIC_V2;
  SettingsV5 old;
  memcpy(&old, &s, sizeof(old));
  memset(&s, 0, sizeof(s));
  s.magic = SETTINGS_MAGIC;
  s.periph = noPeriphs();
  if (!known) return false;  // never set up: nothing to write back yet
#if OMNI_HAS_WIFI
  memcpy(s.ssid, old.ssid, sizeof(s.ssid));
  memcpy(s.password, old.password, sizeof(s.password));
#endif
  memcpy(s.node, old.node, sizeof(s.node));
  // Each version's fields are where version 5 has them; the rest were never written.
  s.periph.irPin = old.periph.irPin;
  if (v3) s.periph.rfPin = old.periph.rfPin;
  if (v4) {
    s.periph.nfc = old.periph.nfc;
    s.periph.nfcSs = old.periph.nfcSs;
    s.periph.nfcRst = old.periph.nfcRst;
  }
  if (!v5) return true;
  for (int i = 0; i < MAX_PARTS; i++) {
    Part& part = s.periph.parts[i];
    part.type = old.periph.parts[i].type;
    part.pin = old.periph.parts[i].pin;
    part.arg = old.periph.parts[i].arg;
    part.pin2 = -1;
  }
#if OMNI_HAS_UPDATE
  memcpy(s.key, old.key, sizeof(s.key));
  s.hasKey = old.hasKey;
  s.imageSize = old.imageSize;
  s.counter = old.counter;
#endif
#if OMNI_HAS_SLEEP
  s.sleep = old.sleep;
#endif
  return true;
}

#if OMNI_HAS_WIFI
// Empty for an open network, a WPA passphrase of 8 to 63 characters, or a
// raw 64-digit hex key. Anything else the radio refuses later, silently.
static bool validPassword(const char* password) {
  size_t n = strlen(password);
  if (n == 0) return true;
  if (n < 8 || n > 64) return false;
  if (n < 64) return true;
  for (size_t i = 0; i < n; i++) {
    if (!isxdigit((unsigned char)password[i])) return false;
  }
  return true;
}
#endif

Setup::Setup(Core& core, Settings& settings, SetupHal& hal, int udpPort)
    : core_(core), settings_(settings), hal_(hal), udpPort_(udpPort) {}

void Setup::wifiStatus(Out& out, long id) {
  writeHead(out, core_.node(), OMNI_P("wifi"));
#if OMNI_HAS_WIFI
  bool up = hal_.wifiConnected();
  out.writeP(OMNI_P(",\"configured\":"));
  out.write(settings_.ssid[0] ? "true" : "false");
  out.writeP(OMNI_P(",\"connected\":"));
  out.write(up ? "true" : "false");
  if (up) {
    uint8_t ip[4];
    hal_.localIp(ip);
    char buf[64];
    snprintf(buf, sizeof(buf), ",\"ip\":\"%u.%u.%u.%u\",\"port\":%d,\"rssi\":%d", ip[0], ip[1], ip[2], ip[3], udpPort_,
             hal_.rssi());
    out.write(buf);
  }
#else
  out.writeP(OMNI_P(",\"configured\":false,\"connected\":false"));
#endif
  hal_.statusExtra(out);
  writeId(out, id);
  out.writeP(S_END);
  out.end();
}

bool Setup::handle(const char* cmd, const Args& args, long id, Out& out) {
  bool wifiSet = named(cmd, OMNI_P("wifi.set"));
  bool wifiClear = named(cmd, OMNI_P("wifi.clear"));
  bool nodeSet = named(cmd, OMNI_P("node.set"));
  bool irPin = named(cmd, OMNI_P("ir.pin"));
  bool rfPin = named(cmd, OMNI_P("rf.pin"));
  bool periphSet = named(cmd, OMNI_P("periph.set"));
  bool periphClear = named(cmd, OMNI_P("periph.clear"));
  bool keySet = named(cmd, OMNI_P("key.set"));
  bool sleepSet = named(cmd, OMNI_P("sleep.set"));
  if ((wifiSet || wifiClear || nodeSet || irPin || rfPin || periphSet || periphClear || keySet || sleepSet) &&
      !fromSerial) {
    core_.error(out, id, OMNI_P("setup commands are only taken over USB"));
    return true;
  }
  if (keySet) {
#if OMNI_HAS_UPDATE
    const char* key = args.str("key");
    if (!key || strlen(key) != 64 || !fromHex(key, settings_.key, 32)) {
      core_.error(out, id, OMNI_P("key is 64 hex digits"));
      return true;
    }
    settings_.hasKey = 1;
    // A new key starts its counter again.
    settings_.counter = 0;
    lastCounter_ = 0;
    counterLoaded_ = true;
    hal_.saveSettings();
    core_.ack(out, id, OMNI_P("key.set"), -1, false, 0);
#else
    core_.error(out, id, OMNI_P("this board has no Wi-Fi, so it takes no update key"));
#endif
    return true;
  }
#if OMNI_HAS_UPDATE
  if (update(cmd, args, id, out)) return true;
#endif
#if OMNI_HAS_SLEEP
  if (sleepCommand(cmd, args, id, out)) return true;
#else
  if (sleepSet || named(cmd, OMNI_P("sleep.hold"))) {
    core_.error(out, id, OMNI_P("this board has no Wi-Fi, so it does not sleep and report"));
    return true;
  }
#endif
  if (wifiSet || wifiClear) {
#if OMNI_HAS_WIFI
    if (wifiClear) {
      settings_.ssid[0] = 0;
      settings_.password[0] = 0;
      hal_.saveSettings();
      core_.ack(out, id, OMNI_P("wifi.clear"), -1, false, 0);
      hal_.stopWifi();
      return true;
    }
    const char* ssid = args.str("ssid");
    const char* password = args.str("password");
    if (!password) password = "";
    if (!ssid || !ssid[0] || strlen(ssid) >= sizeof(settings_.ssid)) {
      core_.error(out, id, OMNI_P("ssid is 1 to 32 characters"));
    } else if (!validPassword(password)) {
      core_.error(out, id, OMNI_P("password is empty, 8 to 63 characters, or 64 hex digits"));
    } else {
      strcpy(settings_.ssid, ssid);
      strcpy(settings_.password, password);
      hal_.saveSettings();
      // Joining can block for seconds on some boards, so the ack goes first.
      core_.ack(out, id, OMNI_P("wifi.set"), -1, false, 0);
      hal_.startWifi();
    }
#else
    core_.error(out, id, OMNI_P("this board has no Wi-Fi"));
#endif
    return true;
  }
  if (named(cmd, OMNI_P("wifi.status"))) {
    wifiStatus(out, id);
    return true;
  }
  if (nodeSet) {
    const char* name = args.str("name");
    if (!validNodeName(name)) {
      core_.error(out, id, OMNI_P("name is lower case letters, digits, _ and -"));
      return true;
    }
    bool renamed = strcmp(settings_.node, name) != 0;
    strcpy(settings_.node, name);
    core_.setNode(settings_.node);
    hal_.saveSettings();
    core_.ack(out, id, OMNI_P("node.set"), -1, false, 0);
    if (renamed) hal_.nodeRenamed();
    return true;
  }
  if (periphSet || periphClear) {
    const char* name = args.str("type");
    PeriphType type = name ? periphFromName(name) : PERIPH_NONE;
    if (!type) {
#if OMNI_SMALL_BOARD
      core_.error(out, id, OMNI_P("type is ir, rf, nfc_rc522, dht22 or ds18b20"));
#else
      core_.error(out, id,
                  OMNI_P("type is ir, rf, nfc_rc522, nfc_pn532, dht22, ds18b20, bme280, sht3x, aht20, bh1750, "
                         "ws2812, ir_rx, rf_rx or lcd_i2c"));
#endif
    } else if (!periphBuiltIn(type)) {
      core_.error(out, id, OMNI_P("this board's firmware has no driver for that type"));
    } else if (periphSet) {
      setPeriph(out, id, args, false, type);
    } else {
      clearPeriph(out, id, type);
    }
    return true;
  }
  if (irPin || rfPin) {
    setPeriph(out, id, args, true, irPin ? PERIPH_IR : PERIPH_RF);
    return true;
  }
  return false;
}

// A pin number, -1 for none, or -2 for anything that is not one.
static int pinValue(const Args::Field* f) {
  if (!f || f->kind != 2 || f->number < -1 || f->number >= MAX_PINS) return -2;
  return (int)f->number;
}

// alias is ir.pin or rf.pin, {"pin": n} with -1 for none.
void Setup::setPeriph(Out& out, long id, const Args& args, bool alias, PeriphType type) {
  Periphs next = core_.periphs();
  if (alias) {
    int pin = pinValue(args.get("pin"));
    if (pin == -2) return core_.error(out, id, OMNI_P("pin must be an output pin, or -1 for none"));
    if (type == PERIPH_IR) {
      next.irPin = (int8_t)pin;
    } else {
      next.rfPin = (int8_t)pin;
    }
    return applyPeriphs(out, id, next, type, true);
  }
  // pins.tx for IR and RF, pins.ss and the optional pins.rst for the RC522,
  // pins.data for the DHT22, DS18B20 and LED strip, pins.rx for a receiver,
  // and none for the PN532 and the I2C sensors, whose bus is fixed.
  bool tx = type == PERIPH_IR || type == PERIPH_RF;
  bool rx = type == PERIPH_IR_RX || type == PERIPH_RF_RX;
  bool data = isPart(type) && !onI2c(type) && !rx;
  const Args::Field* own[2] = {0, 0};
  for (int i = 0; i < args.count; i++) {
    const char* key = args.fields[i].key;
    if (named(key, OMNI_P("pins"))) return core_.error(out, id, OMNI_P("pins is an object of pin numbers"));
    if (!prefixed(key, OMNI_P("pins."))) continue;
    key += 5;
    int slot = -1;
    if (tx && named(key, OMNI_P("tx"))) slot = 0;
    if (rx && named(key, OMNI_P("rx"))) slot = 0;
    if (data && named(key, OMNI_P("data"))) slot = 0;
    if (type == PERIPH_NFC_RC522 && named(key, OMNI_P("ss"))) slot = 0;
    if (type == PERIPH_NFC_RC522 && named(key, OMNI_P("rst"))) slot = 1;
    if (slot < 0) return core_.error(out, id, OMNI_P("pins has a name this type does not take"));
    own[slot] = &args.fields[i];
  }
  int first = pinValue(own[0]);
  int second = own[1] ? pinValue(own[1]) : -1;
  bool takesPin = tx || rx || data || type == PERIPH_NFC_RC522;
  if (takesPin && !own[0]) {
    if (data) return core_.error(out, id, OMNI_P("needs pins.data"));
    if (rx) return core_.error(out, id, OMNI_P("needs pins.rx"));
    return core_.error(out, id, OMNI_P("needs pins.tx for ir and rf, pins.ss for nfc_rc522"));
  }
  if ((takesPin && first < 0) || second == -2) {
    return core_.error(out, id, rx ? OMNI_P("pins.rx must be an input pin on this board")
                                   : OMNI_P("pins must be output pins on this board"));
  }
  if (type == PERIPH_IR) {
    next.irPin = (int8_t)first;
  } else if (type == PERIPH_RF) {
    next.rfPin = (int8_t)first;
  } else if (isPart(type)) {
    Part part = {(uint8_t)type, (int8_t)(takesPin ? first : -1), 0, -1};
    long arg = 0;
    if (type == PERIPH_WS2812) {
      if (!args.num("count", &arg) || arg < 1 || arg > LED_MAX) {
        return core_.error(out, id, OMNI_P("count is the number of LEDs, 1 to 300"));
      }
    }
#if OMNI_HAS_I2C
    else if (onI2c(type) && args.num("address", &arg)) {
      if (!i2cAddressValid(type, arg)) return core_.error(out, id, OMNI_P("address is not one this part answers at"));
      if (arg == defaultAddress(type)) arg = 0;
    }
#endif
    part.arg = (uint16_t)arg;
    // Setting a type again moves it; a new one takes a free slot.
    Part* slot = 0;
    for (int i = 0; i < MAX_PARTS && !slot; i++) {
      if (next.parts[i].type == type) slot = &next.parts[i];
    }
    for (int i = 0; i < MAX_PARTS && !slot; i++) {
      if (next.parts[i].type == PERIPH_NONE) slot = &next.parts[i];
    }
    if (!slot) {
      return core_.error(out, id, MAX_PARTS == 1 ? OMNI_P("this board takes one part at a time, periph.clear it first")
                                                 : OMNI_P("this board holds 8 parts, periph.clear one first"));
    }
    *slot = part;
  } else {
    if (next.nfc != PERIPH_NONE && next.nfc != type) {
      return core_.error(out, id, OMNI_P("the board has the other NFC reader, periph.clear it first"));
    }
    next.nfc = type;
    next.nfcSs = type == PERIPH_NFC_RC522 ? (int8_t)first : -1;
    next.nfcRst = type == PERIPH_NFC_RC522 ? (int8_t)second : -1;
  }
  applyPeriphs(out, id, next, type, false);
}

void Setup::applyPeriphs(Out& out, long id, const Periphs& next, PeriphType changed, bool alias) {
  const BoardProfile& board = core_.board();
  bool nfc = changed == PERIPH_NFC_RC522 || changed == PERIPH_NFC_PN532;
  bool part = isPart(changed);
  PeriphIssue issue = checkPeriphs(next, board, changed);
#if !OMNI_SMALL_BOARD
  if (issue == PERIPH_NO_BUS) return core_.error(out, id, OMNI_P("this board has no pins for that part's bus"));
#endif
  if (issue == PERIPH_NOT_OUTPUT) {
    return core_.error(out, id, alias ? OMNI_P("pin must be an output pin, or -1 for none")
                                      : OMNI_P("pins must be output pins on this board"));
  }
  if (issue == PERIPH_NOT_INPUT) return core_.error(out, id, OMNI_P("pins.rx must be an input pin on this board"));
  int8_t pins[PERIPH_PINS_MAX];
  int n = periphPins(next, board, changed, pins);
  for (int i = 0; i < n; i++) {
    if (core_.modeOf(pins[i]) == MODE_NONE) continue;
    return core_.error(out, id, nfc    ? OMNI_P("a pin the reader needs has a mode, set pin.mode none first")
                                : part ? OMNI_P("a pin the part needs has a mode, set pin.mode none first")
                                       : OMNI_P("that pin has a mode, set pin.mode none first"));
  }
  switch (issue) {
    case PERIPH_SAME_PIN:
      return core_.error(out, id, part ? OMNI_P("that pin is on a bus the board uses")
                                       : OMNI_P("ss and rst must be two pins, neither on the SPI bus"));
    case PERIPH_IS_IR:
      return core_.error(out, id, nfc ? OMNI_P("a pin the reader needs is the IR pin") : OMNI_P("that pin is the IR pin"));
    case PERIPH_IS_RF:
      return core_.error(out, id, nfc ? OMNI_P("a pin the reader needs is the RF pin") : OMNI_P("that pin is the RF pin"));
    case PERIPH_IS_NFC: return core_.error(out, id, OMNI_P("that pin is used by the NFC reader"));
    case PERIPH_IS_PART:
      return core_.error(out, id, OMNI_P("that pin is used by another part, see periph in describe"));
#if OMNI_HAS_I2C
    case PERIPH_SAME_ADDRESS:
      return core_.error(out, id, OMNI_P("another I2C part answers at that address, give one its other address"));
#endif
    default: break;
  }
  settings_.periph = next;
  core_.setPeriphs(next);
  hal_.saveSettings();
  if (!alias) return core_.periphAck(out, id, OMNI_P("periph.set"), changed);
  bool ir = changed == PERIPH_IR;
  core_.ack(out, id, ir ? OMNI_P("ir.pin") : OMNI_P("rf.pin"), ir ? next.irPin : next.rfPin, false, 0);
}

void Setup::clearPeriph(Out& out, long id, PeriphType type) {
  Periphs next = core_.periphs();
  if (type == PERIPH_IR) next.irPin = -1;
  if (type == PERIPH_RF) next.rfPin = -1;
  if (next.nfc == type) {
    next.nfc = PERIPH_NONE;
    next.nfcSs = -1;
    next.nfcRst = -1;
  }
  for (int i = 0; i < MAX_PARTS; i++) {
    if (next.parts[i].type == type) memset(&next.parts[i], 0, sizeof(Part));
  }
  settings_.periph = next;
  core_.setPeriphs(next);
  hal_.saveSettings();
  core_.periphAck(out, id, OMNI_P("periph.clear"), type);
}

// ---------------------------------------------------------------- updates

#if OMNI_HAS_UPDATE
static const uint32_t SHA_K[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
};

static uint32_t ror(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }

void Sha256::reset() {
  static const uint32_t start[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
                                    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
  memcpy(h_, start, sizeof(h_));
  used_ = 0;
  total_ = 0;
}

void Sha256::block(const uint8_t* p) {
  uint32_t w[64];
  for (int i = 0; i < 16; i++) {
    w[i] = ((uint32_t)p[4 * i] << 24) | ((uint32_t)p[4 * i + 1] << 16) | ((uint32_t)p[4 * i + 2] << 8) | p[4 * i + 3];
  }
  for (int i = 16; i < 64; i++) {
    uint32_t s0 = ror(w[i - 15], 7) ^ ror(w[i - 15], 18) ^ (w[i - 15] >> 3);
    uint32_t s1 = ror(w[i - 2], 17) ^ ror(w[i - 2], 19) ^ (w[i - 2] >> 10);
    w[i] = w[i - 16] + s0 + w[i - 7] + s1;
  }
  uint32_t a = h_[0], b = h_[1], c = h_[2], d = h_[3], e = h_[4], f = h_[5], g = h_[6], h = h_[7];
  for (int i = 0; i < 64; i++) {
    uint32_t t1 = h + (ror(e, 6) ^ ror(e, 11) ^ ror(e, 25)) + ((e & f) ^ (~e & g)) + SHA_K[i] + w[i];
    uint32_t t2 = (ror(a, 2) ^ ror(a, 13) ^ ror(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
    h = g;
    g = f;
    f = e;
    e = d + t1;
    d = c;
    c = b;
    b = a;
    a = t1 + t2;
  }
  h_[0] += a, h_[1] += b, h_[2] += c, h_[3] += d, h_[4] += e, h_[5] += f, h_[6] += g, h_[7] += h;
}

void Sha256::add(const uint8_t* data, uint32_t len) {
  total_ += len;
  while (len) {
    uint32_t n = 64 - used_ < len ? 64 - used_ : len;
    memcpy(buf_ + used_, data, n);
    used_ += n;
    data += n;
    len -= n;
    if (used_ == 64) {
      block(buf_);
      used_ = 0;
    }
  }
}

void Sha256::finish(uint8_t out[32]) {
  uint64_t bits = total_ * 8;
  uint8_t pad = 0x80;
  add(&pad, 1);
  pad = 0;
  while (used_ != 56) add(&pad, 1);
  uint8_t length[8];
  for (int i = 0; i < 8; i++) length[i] = (uint8_t)(bits >> (56 - 8 * i));
  add(length, 8);
  for (int i = 0; i < 8; i++) {
    for (int j = 0; j < 4; j++) out[4 * i + j] = (uint8_t)(h_[i] >> (24 - 8 * j));
  }
  reset();
}

void hmacSha256(const uint8_t* key, int keyLen, const uint8_t* data, int len, uint8_t out[32]) {
  uint8_t pad[64];
  uint8_t inner[32];
  Sha256 sha;
  memset(pad, 0, sizeof(pad));
  if (keyLen > 64) {
    sha.add(key, (uint32_t)keyLen);
    sha.finish(pad);
  } else {
    memcpy(pad, key, (size_t)keyLen);
  }
  for (int i = 0; i < 64; i++) pad[i] ^= 0x36;
  sha.add(pad, 64);
  sha.add(data, (uint32_t)len);
  sha.finish(inner);
  for (int i = 0; i < 64; i++) pad[i] ^= 0x36 ^ 0x5C;
  sha.add(pad, 64);
  sha.add(inner, 32);
  sha.finish(out);
}

void toHex(const uint8_t* data, int len, char* out) {
  static const char digits[] = "0123456789abcdef";
  for (int i = 0; i < len; i++) {
    out[2 * i] = digits[data[i] >> 4];
    out[2 * i + 1] = digits[data[i] & 15];
  }
  out[2 * len] = 0;
}

static int hexValue(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

bool fromHex(const char* text, uint8_t* out, int len) {
  for (int i = 0; i < len; i++) {
    int hi = hexValue(text[2 * i]);
    int lo = hi < 0 ? -1 : hexValue(text[2 * i + 1]);
    if (lo < 0) return false;
    out[i] = (uint8_t)(hi * 16 + lo);
  }
  return text[2 * len] == 0;
}

static int base64Value(char c) {
  if (c >= 'A' && c <= 'Z') return c - 'A';
  if (c >= 'a' && c <= 'z') return c - 'a' + 26;
  if (c >= '0' && c <= '9') return c - '0' + 52;
  if (c == '+') return 62;
  if (c == '/') return 63;
  return -1;
}

int base64Decode(const char* text, int len, uint8_t* out, int max) {
  if (len % 4) return -1;
  int n = 0;
  for (int i = 0; i < len; i += 4) {
    int v[4];
    int pad = 0;
    for (int j = 0; j < 4; j++) {
      char c = text[i + j];
      // Padding only in the last group, and only at its end.
      if (c == '=' && i + 4 == len && j >= 2 && (j == 3 || text[i + 3] == '=')) {
        v[j] = 0;
        pad++;
        continue;
      }
      if (pad || (v[j] = base64Value(c)) < 0) return -1;
    }
    uint32_t word = ((uint32_t)v[0] << 18) | ((uint32_t)v[1] << 12) | ((uint32_t)v[2] << 6) | (uint32_t)v[3];
    for (int j = 0; j < 3 - pad; j++) {
      if (n == max) return -1;
      out[n++] = (uint8_t)(word >> (16 - 8 * j));
    }
  }
  return n;
}

// Compares two secrets in the same time whatever they hold.
static bool sameBytes(const uint8_t* a, const uint8_t* b, int len) {
  uint8_t diff = 0;
  for (int i = 0; i < len; i++) diff |= (uint8_t)(a[i] ^ b[i]);
  return diff == 0;
}

void Setup::setImage(const uint8_t hash[32]) {
  memcpy(image_, hash, 32);
  hasImage_ = true;
}

// A whole number 0 to 18446744073709551615 from a field as written.
static bool u64Of(const Args::Field* f, uint64_t* out) {
  if (!f || f->kind != 2 || !f->text[0]) return false;
  uint64_t value = 0;
  for (const char* p = f->text; *p; p++) {
    if (*p < '0' || *p > '9') return false;
    uint64_t digit = (uint64_t)(*p - '0');
    if (value > (UINT64_MAX - digit) / 10) return false;
    value = value * 10 + digit;
  }
  *out = value;
  return true;
}

// A 64-bit number as decimal: printf's %llu is missing on some cores.
static void writeU64(Out& out, const char* key, uint64_t v) {
  char buf[32];
  char* p = buf + sizeof(buf) - 1;
  *p = 0;
  do {
    *--p = (char)('0' + v % 10);
    v /= 10;
  } while (v);
  out.write(",\"");
  out.write(key);
  out.write("\":");
  out.write(p);
}

bool Setup::acceptWifi(char* line, Out& out) {
  if (!settings_.hasKey) return true;
  if (!counterLoaded_) {
    lastCounter_ = settings_.counter;
    counterLoaded_ = true;
  }
  long id = scanId(line);
  size_t n = strlen(line);
  const size_t tail = 8 + 64 + 2;  // ,"mac":" then the 64 hex digits then "}
  uint8_t mac[32];
  char hex[65];
  if (n <= tail || strncmp(line + n - tail, ",\"mac\":\"", 8) != 0 || line[n - 2] != '"' || line[n - 1] != '}') {
    core_.error(out, id, OMNI_P("this board takes only signed commands over Wi-Fi"));
    return false;
  }
  memcpy(hex, line + n - tail + 8, 64);
  hex[64] = 0;
  if (!fromHex(hex, mac, 32)) {
    core_.error(out, id, OMNI_P("this board takes only signed commands over Wi-Fi"));
    return false;
  }
  // The line as it was signed: everything before the mac, then its brace.
  char* cut = line + n - tail;
  cut[0] = '}';
  cut[1] = 0;
  uint8_t want[32];
  hmacSha256(settings_.key, 32, (const uint8_t*)line, (int)(cut + 1 - line), want);
  if (!sameBytes(want, mac, 32)) {
    core_.error(out, id, OMNI_P("the command is not signed with this board's key"));
    return false;
  }
  Args args;
  uint64_t counter = 0;
  if (parseArgs(line, args) || !u64Of(args.get("ctr"), &counter)) {
    core_.error(out, id, OMNI_P("a signed command needs ctr, a whole number"));
    return false;
  }
  if (counter <= lastCounter_) {
    // The counter it must pass, so an engine that restarted catches up. A
    // command seen before never passes it again.
    core_.head(out, S_ERROR);
    out.writeP(OMNI_P(",\"message\":\"that command is old or was sent before\""));
    writeU64(out, "counter", lastCounter_);
    writeId(out, id);
    out.writeP(S_END);
    out.end();
    return false;
  }
  lastCounter_ = counter;
  if (counter >= settings_.counter) {
    settings_.counter = counter + COUNTER_RESERVE;
    hal_.saveSettings();
  }
  return true;
}

void Setup::stopUpdate() {
  if (updating_) hal_.updateAbort();
  updating_ = false;
}

// An error that also says where the next chunk starts.
static void chunkError(Core& core, Out& out, long id, const char* message, uint32_t next) {
  core.head(out, S_ERROR);
  out.writeP(OMNI_P(",\"message\":\""));
  out.writeP(message);
  out.writeP(OMNI_P("\""));
  writeNumber(out, "next", (long)next);
  writeId(out, id);
  out.writeP(S_END);
  out.end();
}

// A wireless update, over whichever link the commands come by:
//   ota.nonce           the board answers 16 random bytes, used once
//   ota.begin           size, sha256 and sig, where sig is HMAC-SHA256 with
//                       the board's key of "ota.begin:<nonce>:<size>:<sha256>"
//   ota.data            at and data (base64, up to 512 bytes), in order
//   ota.end             the board checks the image's SHA-256, switches to
//                       it and restarts
//   ota.abort           drops what was written
// Nothing is changed until the whole image matches the signed SHA-256.
bool Setup::update(const char* cmd, const Args& args, long id, Out& out) {
  if (!prefixed(cmd, OMNI_P("ota."))) return false;
  bool nonce = named(cmd, OMNI_P("ota.nonce"));
  bool begin = named(cmd, OMNI_P("ota.begin"));
  bool data = named(cmd, OMNI_P("ota.data"));
  bool end = named(cmd, OMNI_P("ota.end"));
  bool abort = named(cmd, OMNI_P("ota.abort"));
  if (!nonce && !begin && !data && !end && !abort) return false;
  unsigned long now = core_.hal().millis();
  if (abort) {
    stopUpdate();
    core_.ack(out, id, OMNI_P("ota.abort"), -1, false, 0);
    return true;
  }
  if (!settings_.hasKey) {
    core_.error(out, id, OMNI_P("this board has no update key: set one over USB with key.set"));
    return true;
  }
  char hex[65];
  if (nonce) {
    for (int i = 0; i < 4; i++) {
      uint32_t r = hal_.random32();
      memcpy(nonce_ + 4 * i, &r, 4);
    }
    nonceSet_ = true;
    toHex(nonce_, 16, hex);
    core_.head(out, S_ACK);
    out.writeP(OMNI_P(",\"cmd\":\"ota.nonce\",\"nonce\":\""));
    out.write(hex);
    out.writeP(OMNI_P("\""));
    writeId(out, id);
    out.writeP(S_END);
    out.end();
    return true;
  }
  if (begin) {
    uint32_t size;
    const char* sha = args.str("sha256");
    const char* mac = args.str("sig");
    uint8_t expected[32], given[32];
    if (!args.u32("size", &size) || !size || !sha || !mac || !fromHex(sha, expected, 32) || !fromHex(mac, given, 32)) {
      core_.error(out, id, OMNI_P("needs size, sha256 and sig (64 hex digits each)"));
      return true;
    }
    if (!nonceSet_) {
      core_.error(out, id, OMNI_P("ask for ota.nonce first"));
      return true;
    }
    nonceSet_ = false;  // one try per nonce
    char message[140];
    char nonceHex[33];
    toHex(nonce_, 16, nonceHex);
    toHex(expected, 32, hex);
    int len = snprintf(message, sizeof(message), "ota.begin:%s:%lu:%s", nonceHex, (unsigned long)size, hex);
    uint8_t want[32];
    hmacSha256(settings_.key, 32, (const uint8_t*)message, len, want);
    if (!sameBytes(want, given, 32)) {
      core_.error(out, id, OMNI_P("the update is not signed with this board's key"));
      return true;
    }
    stopUpdate();
    if (!hal_.updateBegin(size)) {
      core_.error(out, id, OMNI_P("the board has no room for an image that size"));
      return true;
    }
    updating_ = true;
    updateSize_ = size;
    written_ = 0;
    memcpy(expected_, expected, 32);
    hash_.reset();
    updateSeen_ = now;
    core_.head(out, S_ACK);
    out.writeP(OMNI_P(",\"cmd\":\"ota.begin\""));
    writeNumber(out, "size", (long)size);
    writeId(out, id);
    out.writeP(S_END);
    out.end();
    return true;
  }
  if (!updating_) {
    core_.error(out, id, OMNI_P("no update is running, send ota.begin"));
    return true;
  }
  if (data) {
    uint32_t at;
    int len;
    const char* text = args.longStr("data", &len);
    if (!text) {
      text = args.str("data");
      len = text ? (int)strlen(text) : 0;
    }
    uint8_t chunk[OTA_CHUNK_MAX];
    int n = text ? base64Decode(text, len, chunk, sizeof(chunk)) : -1;
    if (!args.u32("at", &at) || n <= 0) {
      core_.error(out, id, OMNI_P("needs at and data, base64 of up to 512 bytes"));
      return true;
    }
    if (at != written_ && !(at < written_ && at + (uint32_t)n <= written_)) {
      chunkError(core_, out, id, OMNI_P("that chunk is not the next one"), written_);
      return true;
    }
    if (at == written_) {
      if (written_ + (uint32_t)n > updateSize_) {
        stopUpdate();
        core_.error(out, id, OMNI_P("more data than the size, the update was dropped"));
        return true;
      }
      // The last chunk is checked before it is written, so an image that
      // does not match is never complete on the board, and dropping it
      // cannot leave it to start.
      if (written_ + (uint32_t)n == updateSize_) {
        Sha256 whole = hash_;
        whole.add(chunk, (uint32_t)n);
        uint8_t got[32];
        whole.finish(got);
        if (!sameBytes(got, expected_, 32)) {
          stopUpdate();
          core_.error(out, id, OMNI_P("the image's SHA-256 does not match, nothing was changed"));
          return true;
        }
      }
      if (!hal_.updateWrite(chunk, n)) {
        stopUpdate();
        core_.error(out, id, OMNI_P("writing the image failed, the update was dropped"));
        return true;
      }
      hash_.add(chunk, (uint32_t)n);
      written_ += (uint32_t)n;
    }
    // A chunk sent again (its ack was lost) is acked again and not written.
    updateSeen_ = now;
    core_.head(out, S_ACK);
    out.writeP(OMNI_P(",\"cmd\":\"ota.data\""));
    writeNumber(out, "next", (long)written_);
    writeId(out, id);
    out.writeP(S_END);
    out.end();
    return true;
  }
  if (written_ != updateSize_) {
    chunkError(core_, out, id, OMNI_P("the image is not complete"), written_);
    return true;
  }
  uint8_t got[32];
  hash_.finish(got);
  if (!sameBytes(got, expected_, 32) || !hal_.updateFinish()) {
    stopUpdate();
    core_.error(out, id, OMNI_P("the board could not switch to the new image"));
    return true;
  }
  updating_ = false;
  settings_.imageSize = updateSize_;
  hal_.saveSettings();
  restartAt_ = (now + UPDATE_RESTART_MS) | 1;
  toHex(got, 32, hex);
  core_.head(out, S_ACK);
  out.writeP(OMNI_P(",\"cmd\":\"ota.end\",\"sha256\":\""));
  out.write(hex);
  out.writeP(OMNI_P("\""));
  writeId(out, id);
  out.writeP(S_END);
  out.end();
  return true;
}
#endif

// ---------------------------------------------------------------- sleep

#if OMNI_HAS_SLEEP
void Setup::joined(unsigned long now) {
  joinedAt_ = now;
  joined_ = true;
}

bool Setup::sleeping() const { return settings_.sleep.minutes > 0; }

// sleep.set (over USB, kept in flash): minutes 1 to 1440, or 0 for off, an
// optional wake pin and level, and how long to stay up once on Wi-Fi.
// sleep.hold (over any link, not kept): stay up s seconds, 0 to let go.
bool Setup::sleepCommand(const char* cmd, const Args& args, long id, Out& out) {
  bool set = named(cmd, OMNI_P("sleep.set"));
  bool hold = named(cmd, OMNI_P("sleep.hold"));
  if (!set && !hold) return false;
  unsigned long now = core_.hal().millis();
  long value = 0;
  if (hold) {
    if (!args.num("s", &value) || value < 0 || value > 3600) {
      core_.error(out, id, OMNI_P("s is 0 to 3600 seconds"));
      return true;
    }
    hold_ = value > 0;
    holdUntil_ = now + (unsigned long)value * 1000UL;
    core_.head(out, S_ACK);
    out.writeP(OMNI_P(",\"cmd\":\"sleep.hold\""));
    writeNumber(out, "s", value);
    writeId(out, id);
    out.writeP(S_END);
    out.end();
    return true;
  }
  SleepSettings next = settings_.sleep;
  long pin = -1, level = 0, awake = next.awakeS;
  if (!args.num("minutes", &value) || value < 0 || value > 1440) {
    core_.error(out, id, OMNI_P("minutes is 1 to 1440, or 0 to stop sleeping"));
    return true;
  }
  args.num("pin", &pin);
  args.num("level", &level);
  args.num("awake", &awake);
  if (pin != -1 && (pin < 0 || pin >= MAX_PINS || !core_.capsOf((int)pin) || !hal_.canWakeOn((int)pin))) {
    core_.error(out, id, OMNI_P("this board cannot wake on that pin"));
    return true;
  }
  if (level != 0 && level != 1) {
    core_.error(out, id, OMNI_P("level is 0 or 1"));
    return true;
  }
  if (awake < 5 || awake > 120) {
    core_.error(out, id, OMNI_P("awake is 5 to 120 seconds"));
    return true;
  }
  next.minutes = (uint16_t)value;
  next.pin = (int8_t)pin;
  next.level = (uint8_t)level;
  next.awakeS = (uint8_t)awake;
  settings_.sleep = next;
  hal_.saveSettings();
  // The time awake counts from now, so a board just set up does not sleep at once.
  wokeAt_ = now;
  if (joined_) joinedAt_ = now;
  core_.head(out, S_ACK);
  out.writeP(OMNI_P(",\"cmd\":\"sleep.set\""));
  writeNumber(out, "minutes", value);
  writeId(out, id);
  out.writeP(S_END);
  out.end();
  return true;
}
#endif

#if OMNI_HAS_WIFI
void Setup::describeExtra(Out& out) {
#if OMNI_HAS_UPDATE
  out.writeP(settings_.hasKey ? OMNI_P(",\"key\":true") : OMNI_P(",\"key\":false"));
  if (hasImage_) {
    char hex[65];
    toHex(image_, 32, hex);
    out.writeP(OMNI_P(",\"image\":\""));
    out.write(hex);
    out.writeP(OMNI_P("\""));
  }
#endif
#if OMNI_HAS_SLEEP
  const SleepSettings& s = settings_.sleep;
  if (s.minutes) {
    char buf[64];
    snprintf(buf, sizeof(buf), ",\"sleep\":{\"minutes\":%u,\"pin\":%d,\"level\":%u,\"awake\":%u}", s.minutes, s.pin,
             s.level, s.awakeS);
    out.write(buf);
  }
#endif
  (void)out;
}

void Setup::helloExtra(Out& out) {
#if OMNI_HAS_SLEEP
  if (settings_.sleep.minutes) writeNumber(out, "sleep", (long)settings_.sleep.minutes * 60);
#endif
  (void)out;
}

void Setup::poll(Out& out, unsigned long now) {
#if OMNI_HAS_UPDATE
  if (updating_ && now - updateSeen_ > UPDATE_IDLE_MS) stopUpdate();
  if (restartAt_ && (long)(now - restartAt_) >= 0) {
    restartAt_ = 0;
    hal_.restart();
    return;
  }
#endif
#if OMNI_HAS_SLEEP
  const SleepSettings& s = settings_.sleep;
  if (!s.minutes) return;
#if OMNI_HAS_UPDATE
  if (updating_ || restartAt_) return;
#endif
  if (!joined_ && hal_.wifiConnected()) joined(now);
  unsigned long deadline;
  if (!joined_) {
    deadline = wokeAt_ + SLEEP_JOIN_MS;
  } else {
    deadline = joinedAt_ + (unsigned long)s.awakeS * 1000UL;
    unsigned long last = core_.lastCommand();
    if ((long)(last - joinedAt_) > 0 && (long)(last + SLEEP_AFTER_COMMAND_MS - deadline) > 0) {
      deadline = last + SLEEP_AFTER_COMMAND_MS;
    }
  }
  if (hold_ && (long)(holdUntil_ - deadline) > 0) deadline = holdUntil_;
  if ((long)(now - deadline) < 0) return;
  // The last readings go out again, now that the host has had time to send
  // describe, then the board says how long it sleeps.
  core_.reportReadings(out);
  uint32_t seconds = (uint32_t)s.minutes * 60;
  core_.head(out, OMNI_P("sleep"));
  writeNumber(out, "s", (long)seconds);
  out.writeP(S_END);
  out.end();
  joined_ = false;
  hold_ = false;
  hal_.sleep(seconds, s.pin, s.level);
  wokeAt_ = core_.hal().millis();
#else
  (void)out;
  (void)now;
#endif
}
#endif

#if OMNI_HAS_WIFI
uint8_t Link::update(bool connected, unsigned long now) {
  if (!connected) {
    up_ = false;
    return 0;
  }
  uint8_t todo = 0;
  if (!up_) {
    up_ = true;
    renamed_ = false;
    todo = START_UDP | START_MDNS | HELLO;
  } else if (renamed_) {
    renamed_ = false;
    todo = START_MDNS | HELLO;
  } else if (now - lastHello_ >= every_) {
    todo = HELLO;
  }
  if (todo & HELLO) lastHello_ = now;
  return todo;
}
#endif

}  // namespace omni
