// OmniFlow node protocol v2 core (docs/engine-design.md, "Universal board runtime").
//
// Plain C++ with no Arduino headers, no STL and no heap, so the same code runs
// on an Uno with 2 KB of RAM, on ESP32, ESP8266 and Pico W, and natively on a
// desktop as the virtual board the engine tests talk to.
#ifndef OMNI_CORE_H
#define OMNI_CORE_H

#include <stdint.h>

// String literals stay in flash on AVR, where RAM is only 2 KB.
#ifdef __AVR__
#include <avr/pgmspace.h>
#define OMNI_P(s) PSTR(s)
#else
#define OMNI_P(s) (s)
#endif

namespace omni {

// Pin capabilities, as a bitmask.
enum Cap : uint8_t {
  CAP_IN = 1,
  CAP_OUT = 2,
  CAP_PWM = 4,
  CAP_SERVO = 8,
  CAP_ADC = 16,
  CAP_PULLUP = 32,  // an internal pull-up, for in_pullup
  // A boot strapping pin: it works, but a part that pulls it the wrong way
  // at power on stops the board from starting. describe lists it as "strap".
  CAP_STRAP = 64,
};

enum Mode : uint8_t { MODE_NONE, MODE_IN, MODE_IN_PULLUP, MODE_OUT, MODE_PWM, MODE_SERVO, MODE_ADC };

// OMNI_SMALL builds the AVR limits natively, so the tests cover them too.
#if defined(__AVR__) || defined(OMNI_SMALL)
#define OMNI_SMALL_BOARD 1
#else
#define OMNI_SMALL_BOARD 0
#endif
#if OMNI_SMALL_BOARD
const int MAX_PINS = 20;
const int MAX_WATCHES = 6;
const int MAX_ARGS = 6;
// The parts beyond IR, RF and NFC a board holds at once (a sensor, an LED
// strip, a receiver). The Uno has RAM for one.
const int MAX_PARTS = 1;
#else
// GPIO 0 to 48, the ESP32-S3's range.
const int MAX_PINS = 49;
const int MAX_WATCHES = 12;
const int MAX_ARGS = 8;
const int MAX_PARTS = 8;
#endif
#ifndef OMNI_TEXT_MAX
#if OMNI_SMALL_BOARD
#define OMNI_TEXT_MAX 24
#else
#define OMNI_TEXT_MAX 72  // a Wi-Fi password is up to 64 characters
#endif
#endif
// The Uno is the only supported board without Wi-Fi.
#ifdef __AVR__
#define OMNI_HAS_WIFI 0
#else
#define OMNI_HAS_WIFI 1
#endif
// The I2C parts (the PN532 and the I2C sensors) need Wire, whose buffers
// take 182 bytes of the Uno's RAM, more than it has left. The LED strip, the
// IR and RF receivers and the IR protocols beyond NEC need buffers too. The
// Uno takes none of them.
#ifndef OMNI_HAS_I2C
#define OMNI_HAS_I2C (!OMNI_SMALL_BOARD)
#endif
#ifndef OMNI_HAS_PN532
#define OMNI_HAS_PN532 OMNI_HAS_I2C
#endif
#ifndef OMNI_HAS_LEDS
#define OMNI_HAS_LEDS (!OMNI_SMALL_BOARD)
#endif
#ifndef OMNI_HAS_RX
#define OMNI_HAS_RX (!OMNI_SMALL_BOARD)
#endif
// Wireless updates and deep sleep are for boards on Wi-Fi.
#define OMNI_HAS_UPDATE OMNI_HAS_WIFI
#define OMNI_HAS_SLEEP OMNI_HAS_WIFI

// The longest line a board takes. A raw IR code or an update chunk is long,
// so the Wi-Fi boards take 1 KB; the Uno keeps 96 bytes.
#if OMNI_SMALL_BOARD
const int LINE_LIMIT = 96;
#else
const int LINE_LIMIT = 1024;
#endif

// One parsed command: a JSON object of string, number and boolean values.
// One nested object of those is flattened, so {"pins":{"ss":10}} is the
// field "pins.ss". Parsing needs no heap. One string too long for a field
// and free of escapes (a raw IR code, an update chunk) is kept as a pointer
// into the line, which must outlive the Args.
struct Args {
  struct Field {
    char key[12];
    char text[OMNI_TEXT_MAX];  // a string, or a number as it was written
    long number;
    uint8_t kind;  // 1 string, 2 number, 3 bool, 4 null, 5 long string
  };
  Field fields[MAX_ARGS];
  int count;
  const char* longText;
  int longLen;

  const Field* get(const char* key) const;
  const char* str(const char* key) const;
  bool num(const char* key, long* out) const;
  // A whole number 0 to 4294967295, which a long cannot hold on 32-bit boards.
  bool u32(const char* key, uint32_t* out) const;
  // The long string under key, with its length, or 0.
  const char* longStr(const char* key, int* len) const;
};

// Returns 0 when the line parsed, otherwise the error to report (an OMNI_P literal).
const char* parseArgs(const char* line, Args& args);
// Compares a command name with a literal made with OMNI_P.
bool named(const char* cmd, const char* literal);

// The pins a board offers, and what each can do. Pins it must keep for itself
// (flash, radio, USB serial) report no capabilities and are never offered.
struct BoardProfile {
  const char* name;
  uint8_t (*caps)(int pin);
  // The hardware SPI bus: sck, miso, mosi, then the pin an SPI master must
  // keep as an output (the Uno's 10), or -1.
  int8_t spi[4];
  int8_t i2c[2];  // sda, scl of the default Wire bus
};

uint8_t esp32Caps(int pin);
uint8_t esp32s3Caps(int pin);
uint8_t esp8266Caps(int pin);
uint8_t esp01Caps(int pin);
uint8_t picoWCaps(int pin);
uint8_t unoCaps(int pin);
uint8_t hostCaps(int pin);

extern const BoardProfile BOARD_ESP32;
extern const BoardProfile BOARD_ESP32S3;
extern const BoardProfile BOARD_ESP8266;
// An ESP-01: GPIO0 and GPIO2 only, with no SPI bus. GPIO1 and GPIO3 are its
// serial port, which the setup commands need, so they are never offered.
extern const BoardProfile BOARD_ESP01;
extern const BoardProfile BOARD_PICO_W;
extern const BoardProfile BOARD_UNO;
extern const BoardProfile BOARD_HOST;

// A 433 MHz on-off keyed protocol from RCSwitch's table, in pulse lengths.
struct RfProtocol {
  uint8_t number;
  uint16_t pulseUs;
  uint8_t syncHigh, syncLow, zeroHigh, zeroLow, oneHigh, oneLow;
};

// The receivers a board can have: which one Hal::takeRx reads.
enum Rx : uint8_t { RX_IR, RX_RF };

// ---------------------------------------------------------------- peripherals

enum PeriphType : uint8_t {
  PERIPH_NONE,
  PERIPH_IR,
  PERIPH_RF,
  PERIPH_NFC_RC522,
  PERIPH_NFC_PN532,
  // The parts, each kept in Periphs::parts.
  PERIPH_DHT22,
  PERIPH_DS18B20,
  PERIPH_BME280,
  PERIPH_SHT3X,
  PERIPH_AHT20,
  PERIPH_BH1750,
  PERIPH_WS2812,
  PERIPH_IR_RX,
  PERIPH_RF_RX,
  // A 16x2 HD44780 LCD behind a PCF8574 or PCF8574A I2C backpack.
  PERIPH_LCD_I2C,
};
const uint8_t PERIPH_LAST = PERIPH_LCD_I2C;
// Returns PERIPH_NONE for a name this firmware does not know.
PeriphType periphFromName(const char* name);
const char* periphName(PeriphType type);
// Whether this build can drive the type (the Uno has no I2C parts).
bool periphBuiltIn(PeriphType type);
// Whether this board can take the type: built in, and its bus is wired out
// (the ESP-01 has no SPI bus).
bool periphAvailable(PeriphType type, const BoardProfile& board);
// A part kept in Periphs::parts rather than in a field of its own.
bool isPart(PeriphType type);
// A part on the I2C bus, which several parts share.
bool onI2c(PeriphType type);
bool isSensor(PeriphType type);

// One part: its type (PERIPH_NONE for a free slot, so zeroed flash is
// empty), its own pin (the data pin; none for an I2C part), one number (an
// LED strip's length, or an I2C part's address, 0 for its default) and a
// second pin for a part wired to two (a modem's TX and RX), -1 for none.
struct Part {
  uint8_t type;
  int8_t pin;
  uint16_t arg;
  int8_t pin2;
};

// What is attached to which pins. -1 is no pin. The field order is part of
// the stored Settings layout.
struct Periphs {
  int8_t irPin;
  int8_t rfPin;
  uint8_t nfc;  // PERIPH_NONE, PERIPH_NFC_RC522 or PERIPH_NFC_PN532
  int8_t nfcSs;  // RC522 chip select
  int8_t nfcRst;  // RC522 reset, or -1 for a soft reset
  Part parts[MAX_PARTS];  // at most one of each type
};
// No peripherals at all.
Periphs noPeriphs();
// The part of that type in p, or 0.
const Part* findPart(const Periphs& p, PeriphType type);
#if OMNI_HAS_I2C
// The I2C address an I2C part answers at: its own, or its default.
uint8_t partAddress(const Part& part);
// Whether an I2C part of that type can be set to answer at address.
bool i2cAddressValid(PeriphType type, long address);
#endif

// Why a set of peripherals cannot be on these pins.
enum PeriphIssue : uint8_t {
  PERIPH_OK,
  PERIPH_NOT_OUTPUT,  // a pin of its own is not an output pin on this board
  PERIPH_SAME_PIN,  // two of its own pins, or its pin and its bus, are one pin
  PERIPH_IS_IR,  // a pin it takes is the IR pin
  PERIPH_IS_RF,
  PERIPH_IS_NFC,
  PERIPH_NOT_INPUT,  // a receiver's pin is not an input pin on this board
  PERIPH_IS_PART,  // a pin it takes is held by another part
  PERIPH_SAME_ADDRESS,  // another I2C part answers at its address
  PERIPH_NO_BUS,  // it needs a bus this board does not wire out
};
// Checks every pin that changed takes (its own and its bus) against the
// board and against the other peripherals in p. I2C parts share the bus.
PeriphIssue checkPeriphs(const Periphs& p, const BoardProfile& board, PeriphType changed);
// Lists the pins type takes in p, its bus included, into pins (room for 7).
int periphPins(const Periphs& p, const BoardProfile& board, PeriphType type, int8_t* pins);
const int PERIPH_PINS_MAX = 7;

// ---------------------------------------------------------------- hardware

// The hardware under the core. Values are already in protocol units:
// digital 0 or 1, analog and PWM in percent 0..100, servo in degrees.
class Hal {
 public:
 protected:
  // Not virtual, and so not deletable through a base pointer: a virtual
  // destructor links operator delete, and with it malloc and free, 600
  // bytes of the Uno's flash.
  ~Hal() {}

 public:
  // Returns false, with the pin left in its old mode, when no PWM or servo
  // channel is free. MODE_NONE releases the pin to a plain input. For
  // MODE_OUT, level (0 or 1) is driven from the instant the pin is an output.
  virtual bool setMode(int pin, Mode mode, int level) = 0;
  virtual void writeDigital(int pin, int value) = 0;
  virtual int readDigital(int pin) = 0;
  virtual int readAnalogPercent(int pin) = 0;
  virtual void writePwmPercent(int pin, int percent) = 0;
  virtual void writeServo(int pin, int degrees) = 0;
  // 32 NEC frame bits; bit 0 is transmitted first. necPulse gives the timing.
  virtual void sendIr(uint32_t bitsInSendOrder) = 0;
#if OMNI_HAS_RX
  // Marks and spaces in microseconds, a mark first, on a khz carrier.
  virtual void sendIrRaw(const uint16_t* us, int count, uint16_t khz) {
    (void)us;
    (void)count;
    (void)khz;
  }
#endif
  virtual bool hasIr() = 0;
  // Sends the code repeat times on the RF pin; rfPulse gives the timing.
  virtual void sendRf(const RfProtocol& protocol, uint32_t code, uint8_t bits, uint8_t repeat) = 0;
  virtual bool hasRf() = 0;
  // Starts the NFC reader of that type (a PeriphType) on its pins, or stops
  // the one running for PERIPH_NONE.
  virtual void startNfc(uint8_t type, int ss, int rst) {
    (void)type;
    (void)ss;
    (void)rst;
  }
  // Starts or carries on one read of the tag in the field. Returns its UID
  // length, 0 for no tag, or -1 while the read is still going.
  virtual int pollNfc(uint8_t* uid) {
    (void)uid;
    return 0;
  }
  // (Each group is left out of a build without it: on the Uno a virtual
  // function costs RAM for its slot in every vtable.)
#if OMNI_HAS_I2C || OMNI_HAS_LEDS || OMNI_HAS_RX
  // The peripherals changed: start what is new (the I2C bus, an LED strip,
  // a receiver) and stop what went. Called before startNfc.
  virtual void applyPeriphs(const Periphs& periphs) { (void)periphs; }
#endif
#if OMNI_HAS_I2C
  // The I2C bus, on the board's default pins. Each returns false when the
  // part does not acknowledge. A zero-length write probes an address.
  virtual void i2cBus(bool on) { (void)on; }
  virtual bool i2cWrite(uint8_t address, const uint8_t* data, int len) {
    (void)address;
    (void)data;
    (void)len;
    return false;
  }
  virtual bool i2cRead(uint8_t address, uint8_t* data, int len) {
    (void)address;
    (void)data;
    (void)len;
    return false;
  }
#endif
  // A DHT22 read on its data pin: the 5 bytes as sent, false for no answer.
  virtual bool readDht(int pin, uint8_t bytes[5]) {
    (void)pin;
    (void)bytes;
    return false;
  }
  // 1-Wire on one pin: a reset (true when a part answers with presence),
  // then bytes, least significant bit first.
  virtual bool oneWireReset(int pin) {
    (void)pin;
    return false;
  }
  virtual void oneWireWrite(int pin, uint8_t value) {
    (void)pin;
    (void)value;
  }
  virtual uint8_t oneWireRead(int pin) {
    (void)pin;
    return 0xFF;
  }
#if OMNI_HAS_LEDS
  // Sets one pixel of the LED strip, then shows them all at a brightness of
  // 0 to 255.
  virtual void ledSet(int index, uint8_t r, uint8_t g, uint8_t b) {
    (void)index;
    (void)r;
    (void)g;
    (void)b;
  }
  virtual void ledShow(uint8_t brightness) { (void)brightness; }
#endif
#if OMNI_HAS_RX
  // One finished burst from a receiver: marks and spaces in microseconds, a
  // mark (or an RF high) first. Returns how many, 0 for none waiting.
  virtual int takeRx(Rx rx, uint16_t* us, int max) {
    (void)rx;
    (void)us;
    (void)max;
    return 0;
  }
#endif
  // A square wave of hz on a pin in PWM mode, until the next call; hz 0
  // stops it and leaves the pin low. Returns false when the board has no
  // timer free for it. The core times every note.
  virtual bool tone(int pin, uint16_t hz) {
    (void)pin;
    (void)hz;
    return false;
  }
  virtual unsigned long millis() = 0;
};

// Where the core writes its JSON lines (serial, a UDP reply, stdout).
class Out {
 public:
 protected:
  ~Out() {}

 public:
  virtual void write(const char* text) = 0;
  // Writes a literal made with OMNI_P.
  void writeP(const char* text);
  // Called after each complete line.
  virtual void end() {}
};

// ---------------------------------------------------------------- IR and RF

// NEC frame bits in send order for an 8-bit address (inverted copy follows)
// or a 16-bit extended address, and an 8-bit command. Each byte goes least
// significant bit first.
uint32_t necFrame(uint16_t address, uint8_t command);
// A 32-bit code written most significant bit first (old IRremote, LIRC).
uint32_t necFromMsbCode(uint32_t code);

// An NEC frame is NEC_PULSES carrier marks, each followed by a space: the
// 9 ms header, the 32 bits, then the stop mark, whose space is 0.
const int NEC_PULSES = 34;
const uint32_t IR_CARRIER_HZ = 38000;
void necPulse(uint32_t bitsInSendOrder, int i, uint16_t* markUs, uint16_t* spaceUs);

// RCSwitch protocols 1 to 3. Returns false for any other number.
bool rfProtocol(long number, RfProtocol* out);
// One RF frame is bits + 1 pulses, each high then low: the code most
// significant bit first, then the sync, as RCSwitch::send does it.
void rfPulse(const RfProtocol& protocol, uint32_t code, uint8_t bits, int i, uint16_t* highUs, uint16_t* lowUs);
const int RF_MAX_REPEAT = 20;

#if OMNI_HAS_RX
// The longest raw IR code a board takes or reports, in marks and spaces.
const int IR_RAW_MAX = 200;

// What an IR burst was, in the protocols the board knows.
struct IrCode {
  enum Protocol : uint8_t { NONE, NEC, SONY, RC5, RAW } protocol;
  uint16_t address;  // NEC 8 or 16 bits, RC5 5 bits
  uint8_t command;  // NEC 8 bits, RC5 7 bits (RC5X included)
  uint8_t toggle;  // RC5
  uint8_t bits;  // SONY: 12, 15 or 20
  uint32_t code;  // SONY: the bits, the first sent in bit 0
};
// Reads a burst from takeRx. A burst no protocol matches is RAW when it has
// at least IR_RAW_MIN marks and spaces, NONE when shorter (noise, an NEC
// repeat).
const int IR_RAW_MIN = 12;
IrCode decodeIr(const uint16_t* us, int count);
// The marks and spaces of a frame, a mark first. Return how many were
// written to us (room for IR_RAW_MAX). Sony is one frame: send it 3 times.
int sonyTimings(uint32_t code, uint8_t bits, uint16_t* us);
int rc5Timings(uint8_t address, uint8_t command, uint8_t toggle, uint16_t* us);
int necTimings(uint32_t bitsInSendOrder, uint16_t* us);
const uint16_t SONY_KHZ = 40;
const uint16_t RC5_KHZ = 36;
const uint16_t NEC_KHZ = 38;
const unsigned long SONY_FRAME_MS = 45;

// What a 433 MHz burst was: a code in one of the protocols rf.send sends.
struct RfCode {
  uint32_t code;
  uint8_t bits;  // 0 when no protocol matched
  uint8_t protocol;
  uint16_t pulseUs;
};
// A burst is the highs and lows of the bits, then the sync's high and its
// long low, which ends the burst.
RfCode decodeRf(const uint16_t* us, int count);
// A burst ends at a low this long, the sync of every protocol.
const uint16_t RF_GAP_US = 4000;
#endif

// ---------------------------------------------------------------- NFC

// ISO 14443-3 CRC_A, low byte first, as it goes on air.
void crcA(const uint8_t* data, int len, uint8_t out[2]);

// One ISO 14443 type A exchange through a reader (the RC522). txLastBits is
// how many bits of the last byte to send, 0 for all 8. Returns the bytes
// received, or -1 for a timeout, a collision or a bad frame.
class NfcTransceiver {
 public:
 protected:
  ~NfcTransceiver() {}

 public:
  virtual int transceive(const uint8_t* tx, int txLen, uint8_t txLastBits, uint8_t* rx, int rxMax) = 0;
};
const int NFC_UID_MAX = 10;
// Wakes the tag in the field (WUPA, so a halted one answers too), runs the
// cascade levels to read its UID, then halts it, so the next wake-up finds
// it again while it stays. Returns the UID length (4, 7 or 10), or 0.
int readTypeAUid(NfcTransceiver& reader, uint8_t uid[NFC_UID_MAX]);

#if OMNI_HAS_PN532
// PN532 host frames (user manual 6.2.1): preamble, start code, length and
// its checksum, TFI D4, the command and its data, data checksum, postamble.
// out needs len + 8 bytes. Returns the frame length.
int pn532Frame(const uint8_t* command, int len, uint8_t* out);
// Checks a frame from the PN532 and finds its payload after TFI D5. Returns
// the payload length, or -1.
int pn532Payload(const uint8_t* frame, int len, const uint8_t** payload);
// The UID in an InListPassiveTarget (4A) reply payload, or 0 for no target.
int pn532ListedUid(const uint8_t* payload, int len, uint8_t uid[NFC_UID_MAX]);
#endif

// Reports a tag once per presentation: a new UID at once, the same UID again
// only after the reader has not seen it for goneMs.
class NfcDebounce {
 public:
  explicit NfcDebounce(uint16_t goneMs) : goneMs_(goneMs) {}
  // Call with every UID the reader reads. Returns true to report it.
  bool seen(const uint8_t* uid, int len, unsigned long now);

 private:
  uint16_t goneMs_;
  uint8_t uid_[NFC_UID_MAX];
  uint8_t len_ = 0;
  unsigned long seen_ = 0;
};
const unsigned long NFC_POLL_MS = 100;
const uint16_t NFC_GONE_MS = 1000;

// ---------------------------------------------------------------- sensors

// A reading in hundredths: centi-degrees C, centi-percent humidity, pascals
// (hundredths of a hectopascal) and centi-lux. The Uno's sensors (DHT22,
// DS18B20) fit 16 bits.
#if OMNI_SMALL_BOARD
typedef int16_t Reading;
#else
typedef int32_t Reading;
#endif
// What a sensor reads, in the order Sensor::values holds them.
enum Quantity : uint8_t { Q_TEMPERATURE, Q_HUMIDITY, Q_PRESSURE, Q_LUX };

// The 1-Wire CRC-8 (a ROM and the DS18B20 scratchpad), and the CRC-8 the
// SHT3x and AHT20 use (polynomial 0x31, from 0xFF).
uint8_t crc8OneWire(const uint8_t* data, int len);
uint8_t crc8Poly31(const uint8_t* data, int len);

// The DHT22's 5 bytes as centi-degrees and centi-percent. False for a bad
// checksum.
bool dhtDecode(const uint8_t bytes[5], Reading* temperature, Reading* humidity);
// A DS18B20 scratchpad (9 bytes) as centi-degrees. False for a bad CRC.
bool ds18b20Decode(const uint8_t scratch[9], Reading* temperature);
#if OMNI_HAS_I2C
// SHT3x single shot reply (6 bytes) and AHT20 reply (7 bytes, status
// first). False for a bad CRC or, on the AHT20, a busy status.
bool sht3xDecode(const uint8_t reply[6], Reading* temperature, Reading* humidity);
bool aht20Decode(const uint8_t reply[7], Reading* temperature, Reading* humidity);
// BH1750 raw count in high resolution mode as centi-lux.
Reading bh1750Lux(uint16_t raw);

// BME280 trimming values (datasheet 4.2.2) and compensation (4.2.3).
struct Bme280Calib {
  uint16_t t1;
  int16_t t2, t3;
  uint16_t p1;
  int16_t p2, p3, p4, p5, p6, p7, p8, p9;
  uint8_t h1, h3;
  int16_t h2, h4, h5;
  int8_t h6;
};
// From registers 0x88..0xA1 (26 bytes) and 0xE1..0xE7 (7 bytes).
void bme280Calib(const uint8_t a[26], const uint8_t b[7], Bme280Calib* calib);
// From registers 0xF7..0xFE: centi-degrees, pascals and centi-percent.
void bme280Compensate(const Bme280Calib& calib, const uint8_t data[8], Reading* temperature, Reading* pressure,
                      Reading* humidity);
// The same from the raw ADC values, for the datasheet's example.
int32_t bme280Temperature(const Bme280Calib& calib, int32_t adcT, int32_t* tFine);
uint32_t bme280PressureQ24(const Bme280Calib& calib, int32_t adcP, int32_t tFine);
uint32_t bme280HumidityQ10(const Bme280Calib& calib, int32_t adcH, int32_t tFine);
// What usually answers at an I2C address, a literal for writeP, or 0.
const char* i2cPartName(uint8_t address);
#endif

// ---------------------------------------------------------------- LCD

#if OMNI_HAS_I2C
const int LCD_COLS = 16;
// One line of text as the LCD shows it: cut or padded with spaces to 16
// characters. Plain ASCII is kept, the UTF-8 degree sign becomes the LCD's
// 0xDF, and every other character (a control character, any other UTF-8
// sequence or a stray byte) becomes '?'.
void lcdLine(const char* utf8, uint8_t out[LCD_COLS]);
// The PCF8574 backpack's wiring of the LCD: P0 RS, P1 RW, P2 E, P3 the
// backlight, P4 to P7 D4 to D7.
const uint8_t LCD_RS = 0x01;
const uint8_t LCD_EN = 0x04;
const uint8_t LCD_LIGHT = 0x08;
// The HD44780 needs 40 ms after power before its set up starts, and one
// that stops answering is set up again after LCD_RETRY_MS.
const unsigned long LCD_POWER_MS = 50;
const unsigned long LCD_RETRY_MS = 2000;
#endif

// ---------------------------------------------------------------- tones

// pin.tone and pin.melody: hz 31 to 20000, 0 for a rest. A tone lasts up
// to 60 s, a melody note up to 10 s. The Uno plays single tones only.
const uint16_t TONE_MIN_HZ = 31;
const uint16_t TONE_MAX_HZ = 20000;
const long TONE_MAX_MS = 60000;
const long NOTE_MAX_MS = 10000;
#if OMNI_SMALL_BOARD
const int MELODY_MAX = 1;
#else
const int MELODY_MAX = 64;
#endif
struct Note {
  uint16_t hz;  // 0 for a rest
  uint16_t ms;
};
// Reads "hz:ms,hz:ms,..." (len characters) into notes. Returns how many, or
// -1 for anything else or more than max.
int parseNotes(const char* text, int len, Note* notes, int max);

// ---------------------------------------------------------------- updates

#if OMNI_HAS_UPDATE
// SHA-256 (FIPS 180-4) and HMAC-SHA256 (RFC 2104), for checking an update.
class Sha256 {
 public:
  Sha256() { reset(); }
  void reset();
  void add(const uint8_t* data, uint32_t len);
  void finish(uint8_t out[32]);

 private:
  void block(const uint8_t* p);
  uint32_t h_[8];
  uint8_t buf_[64];
  uint32_t used_;
  uint64_t total_;
};
void hmacSha256(const uint8_t* key, int keyLen, const uint8_t* data, int len, uint8_t out[32]);
// Writes 2 * len lower case hex digits and a terminator.
void toHex(const uint8_t* data, int len, char* out);
// Reads exactly 2 * len hex digits. False for anything else.
bool fromHex(const char* text, uint8_t* out, int len);
// Decodes standard base64 (with padding) into out. Returns the byte count,
// or -1 for bad input or more than max bytes.
int base64Decode(const char* text, int len, uint8_t* out, int max);
// The largest chunk ota.data takes, decoded.
const int OTA_CHUNK_MAX = 512;
#endif

class Out;

// Board-specific commands (Wi-Fi setup, flash settings) that the core does
// not know. Returns false to leave the command to the core.
class Extension {
 public:
 protected:
  ~Extension() {}

 public:
  virtual bool handle(const char* cmd, const Args& args, long id, Out& out) = 0;
#if OMNI_HAS_WIFI
  // Adds fields to describe and hello, after the core's own.
  virtual void describeExtra(Out& out) { (void)out; }
  virtual void helloExtra(Out& out) { (void)out; }
  // Called from Core::poll with the events output.
  virtual void poll(Out& out, unsigned long now) {
    (void)out;
    (void)now;
  }
#endif
};

class Core {
 public:
  Core(const char* node, const char* firmware, const BoardProfile& board, Hal& hal);

  // Handles one command line and writes the reply line. Returns true for a
  // describe, which is how a host on the network subscribes to events.
  bool handleLine(const char* line, Out& out);
  // Checks watched pins and writes a pin.changed line for each change. Call often.
  void poll(Out& out);
  // The hello announcement, with the UDP port the board listens on.
  void hello(Out& out, int udpPort);
  void boot(Out& out);

  Mode modeOf(int pin) const { return (pin >= 0 && pin < MAX_PINS) ? modes_[pin] : MODE_NONE; }
  void setExtension(Extension* extension) { extension_ = extension; }
  const char* node() const { return node_; }
  void setNode(const char* node) { node_ = node; }
  const BoardProfile& board() const { return board_; }
  Hal& hal() { return hal_; }
  // The peripherals' pins (and an NFC reader's bus) are kept from pin
  // commands and describe. Starts or stops the NFC reader when it changed.
  void setPeriphs(const Periphs& periphs);
  const Periphs& periphs() const { return periph_; }
  int irPin() const { return periph_.irPin; }
  int rfPin() const { return periph_.rfPin; }
  // What a pin offers to pin commands: its profile capabilities, or none for
  // a peripheral's pins and pins outside the profile.
  uint8_t capsOf(int pin) const;
#if OMNI_HAS_SLEEP
  // When the last command line arrived, by the board's millis().
  unsigned long lastCommand() const { return lastCommand_; }
#endif
  // Writes a sensor line for every sensor that has a reading, as a board
  // does before it sleeps.
  void reportReadings(Out& out);

  void error(Out& out, long id, const char* message);
  void ack(Out& out, long id, const char* cmd, int pin, bool hasValue, int value);
  void periphAck(Out& out, long id, const char* cmd, PeriphType type);
  // The head of a line: {"node":"...","event":"<event literal>". The caller
  // writes the rest, then "}\n" and calls end().
  void head(Out& out, const char* event);

 private:
  struct Watch {
    int8_t pin;
    uint16_t ms;
    uint8_t delta;
    int last;
    unsigned long checked;
  };
  // One attached sensor's schedule and last reading, by part slot.
  struct Sensor {
    uint16_t everyS;
    uint8_t step;  // 0 idle, 1 measuring, 2 failed (last read)
    uint8_t has;  // how many values hold a reading
    unsigned long due;
    Reading values[3];
  };

  int readValue(int pin);
  void describe(Out& out, long id);
  void describePeriphs(Out& out);
  void pollNfc(Out& out, unsigned long now);
  Watch* findWatch(int pin);
  void setPinMode(Out& out, long id, int pin, Mode mode, int level);
  void sendRf(Out& out, long id, const Args& m);
  void sendIr(Out& out, long id, const Args& m);
  bool levelWritten(int pin) const { return (levelSet_[pin / 8] >> (pin % 8)) & 1; }
  void markWritten(int pin, bool on);
  // Sensors: commands, the schedule, and the reads.
  bool sensorCommand(const char* cmd, const Args& m, long id, Out& out);
  void pollSensors(Out& out, unsigned long now);
  bool startSensor(const Part& part, Sensor& s);
  bool finishSensor(const Part& part, Sensor& s);
  void writeReading(Out& out, const Part& part, const Sensor& s, bool event);
  int sensorSlot(PeriphType type) const;
#if OMNI_HAS_I2C
  void scanI2c(Out& out, long id);
  bool readRegs(uint8_t address, uint8_t reg, uint8_t* data, int len);
  Bme280Calib bme_;
  bool bmeCalibrated_ = false;
#endif
#if OMNI_HAS_LEDS
  bool ledCommand(const char* cmd, const Args& m, long id, Out& out);
  void pollLeds(unsigned long now);
  void showLeds(unsigned long now);
  struct Leds {
    uint8_t on, r, g, b, brightness, effect, speed;
    bool custom;  // pixels set one by one
    unsigned long shown;
  } leds_;
#endif
#if OMNI_HAS_I2C
  // The LCD: commands change the text kept here, and pollLcd sets the LCD up
  // one step at a time, then writes each line that changed.
  bool lcdCommand(const char* cmd, const Args& m, long id, Out& out);
  void pollLcd(unsigned long now);
  bool lcdByte(uint8_t address, uint8_t value, bool data);
  bool lcdNibble(uint8_t address, uint8_t nibble);
  struct Lcd {
    uint8_t text[2][LCD_COLS];
    uint8_t step;  // the setup step next, LCD_READY once it is set up
    uint8_t dirty;  // bit 0 line 1, bit 1 line 2, bit 2 the backlight
    bool light;
    unsigned long due;
  } lcd_;
#endif
  // The tone or melody playing, on tonePin_ (-1 for none).
  bool toneCommand(const char* cmd, const Args& m, long id, int pin, Out& out);
  bool playNote(unsigned long now);
  void stopTone();
  void pollTone(unsigned long now);
  int8_t tonePin_ = -1;
  unsigned long noteEnd_ = 0;
#if !OMNI_SMALL_BOARD
  uint8_t noteAt_ = 0;
  uint8_t noteCount_ = 0;
  Note notes_[MELODY_MAX];
#endif
#if OMNI_HAS_RX
  void pollRx(Out& out, unsigned long now);
  uint32_t irLast_ = 0;
  unsigned long irAt_ = 0;
  uint32_t rfLast_ = 0;
  unsigned long rfAt_ = 0;
#endif

  const char* node_;
  const char* firmware_;
  const BoardProfile& board_;
  Hal& hal_;
  Extension* extension_ = 0;
  Periphs periph_;
  bool nfcBusy_ = false;
  unsigned long nfcPolled_ = 0;
#if OMNI_HAS_SLEEP
  unsigned long lastCommand_ = 0;
#endif
  NfcDebounce nfcSeen_{NFC_GONE_MS};
  Mode modes_[MAX_PINS];
  int written_[MAX_PINS];
  // Set once pin.write has chosen an output's level, so a resent pin.mode
  // out with a value no longer changes it.
  uint8_t levelSet_[(MAX_PINS + 7) / 8];
  Watch watches_[MAX_WATCHES];
  Sensor sensors_[MAX_PARTS];
};

// A sensor reads every 60 s unless sensor.every says otherwise, and first
// 2 s after it is attached or the board starts.
const uint16_t SENSOR_EVERY_S = 60;
const unsigned long SENSOR_FIRST_MS = 2000;
// The most LEDs a strip may have.
const uint16_t LED_MAX = 300;

#if OMNI_HAS_SLEEP
// Deep sleep for a battery board: wake every minutes (or on a pin), report,
// and sleep again. minutes 0 is off.
struct SleepSettings {
  uint16_t minutes;
  int8_t pin;  // a pin that wakes the board, -1 for none
  uint8_t level;  // the level on pin that wakes it
  uint8_t awakeS;  // how long it stays up once on Wi-Fi
};
#endif

// What the board keeps in flash. The field order is the stored layout.
struct Settings {
  uint32_t magic;
#if OMNI_HAS_WIFI
  char ssid[33];
  char password[65];
#endif
  char node[24];
  // Version 2 stored only irPin, version 3 added rfPin, version 4 the NFC
  // reader, version 5 the parts and everything below, version 6 a second
  // pin per part. Older ones are read with the later fields set to none.
  Periphs periph;
#if OMNI_HAS_UPDATE
  // The board's key, set over USB, which an update must be signed with.
  uint8_t key[32];
  uint8_t hasKey;
  // The size of the image the last update wrote, 0 for none.
  uint32_t imageSize;
  // Every signed command over Wi-Fi carries a counter higher than the last
  // one taken. This is a floor at or above any counter taken, so a restart
  // never takes an old one again; it is written once per COUNTER_RESERVE.
  uint64_t counter;
#endif
#if OMNI_HAS_SLEEP
  SleepSettings sleep;
#endif
};

// The stored layout's version: "OMN6", and the older ones a board may hold.
const uint32_t SETTINGS_MAGIC = 0x4F4D4E36;
const uint32_t SETTINGS_MAGIC_V5 = 0x4F4D4E35;
const uint32_t SETTINGS_MAGIC_V4 = 0x4F4D4E34;
const uint32_t SETTINGS_MAGIC_V3 = 0x4F4D4E33;
const uint32_t SETTINGS_MAGIC_V2 = 0x4F4D4E32;

// The version 5 layout, which had no second pin per part. Versions 2 to 4
// are its first fields, so they are read through it too.
struct PartV5 {
  uint8_t type;
  int8_t pin;
  uint16_t arg;
};
struct PeriphsV5 {
  int8_t irPin;
  int8_t rfPin;
  uint8_t nfc;
  int8_t nfcSs;
  int8_t nfcRst;
  PartV5 parts[MAX_PARTS];
};
struct SettingsV5 {
  uint32_t magic;
#if OMNI_HAS_WIFI
  char ssid[33];
  char password[65];
#endif
  char node[24];
  PeriphsV5 periph;
#if OMNI_HAS_UPDATE
  uint8_t key[32];
  uint8_t hasKey;
  uint32_t imageSize;
  uint64_t counter;
#endif
#if OMNI_HAS_SLEEP
  SleepSettings sleep;
#endif
};

// settings holds the bytes read from flash, in whatever layout they were
// written. Rewrites them in the current one: a version 5 board keeps every
// field and its parts get no second pin; versions 2 to 4 keep what they had;
// anything else starts empty. Returns true when the layout changed, so the
// board writes it back. sanitizeSettings checks the values after.
bool upgradeSettings(Settings& settings);

// A node name is a lower case letter, then up to 22 lower case letters,
// digits, _ or -, so it never needs escaping in JSON.
bool validNodeName(const char* name);
// Makes settings read back from flash safe to use: terminates the strings,
// drops a node name that is not valid, so the board builds its default again,
// and drops each peripheral the board cannot take, in the order IR, RF, NFC,
// then the parts.
void sanitizeSettings(Settings& settings, const BoardProfile& board);

// What the setup commands need from the board.
class SetupHal {
 public:
 protected:
  ~SetupHal() {}

 public:
  virtual void saveSettings() = 0;
#if OMNI_HAS_WIFI
  virtual void startWifi() = 0;
  virtual void stopWifi() = 0;
  virtual bool wifiConnected() = 0;
  virtual void localIp(uint8_t ip[4]) = 0;
  virtual int rssi() = 0;
#endif
#if OMNI_HAS_UPDATE
  // Writing an update: room for size bytes, the bytes in order, then
  // finish() makes the board start the new image at its next boot. abort()
  // drops what was written.
  virtual bool updateBegin(uint32_t size) {
    (void)size;
    return false;
  }
  virtual bool updateWrite(const uint8_t* data, int len) {
    (void)data;
    (void)len;
    return false;
  }
  virtual bool updateFinish() { return false; }
  virtual void updateAbort() {}
  virtual void restart() {}
  // A random number from the hardware generator.
  virtual uint32_t random32() { return 0; }
#endif
#if OMNI_HAS_SLEEP
  // Whether a pin can wake the board from deep sleep.
  virtual bool canWakeOn(int pin) {
    (void)pin;
    return false;
  }
  // Sleeps for seconds (or until the pin reaches level) and starts again.
  virtual void sleep(uint32_t seconds, int pin, int level) {
    (void)seconds;
    (void)pin;
    (void)level;
  }
#endif
  // node.set changed the name, which mDNS announces.
  virtual void nodeRenamed() {}
  // Lets the virtual board add test-only fields to wifi.status.
  virtual void statusExtra(Out&) {}
};

// The setup commands: wifi.set, wifi.clear, wifi.status, node.set,
// periph.set, periph.clear, key.set, sleep.set, and ir.pin and rf.pin, the
// older form of periph.set for IR and RF. All but wifi.status change how the
// board joins the network, what it is called, what is wired to it or who
// may update it, so they are taken only from USB serial, never from the
// Wi-Fi. Also the update commands (ota.*, signed with the key) and
// sleep.hold, which any link may send.
class Setup : public Extension {
 public:
  Setup(Core& core, Settings& settings, SetupHal& hal, int udpPort);
  bool handle(const char* cmd, const Args& args, long id, Out& out) override;
#if OMNI_HAS_WIFI
  void describeExtra(Out& out) override;
  void helloExtra(Out& out) override;
  void poll(Out& out, unsigned long now) override;
#endif
  void wifiStatus(Out& out, long id);
  // Set while a serial line is handled.
  bool fromSerial = false;
#if OMNI_HAS_UPDATE
  // The SHA-256 of the image the board runs, when an update wrote it.
  void setImage(const uint8_t hash[32]);
  // A line that came over Wi-Fi. Once the board has a key it takes only a
  // command signed with it: the line ends ,"mac":"<HMAC-SHA256 of the line
  // as it was before the mac, with its closing brace>"} and carries a "ctr"
  // higher than any taken before. Strips the mac and returns true to handle
  // the line, or answers an error and returns false. A board with no key
  // takes every line.
  bool acceptWifi(char* line, Out& out);
#endif
#if OMNI_HAS_SLEEP
  // The board started: in sleep mode it sleeps again soon.
  void started(unsigned long now) { wokeAt_ = now; }
  // Wi-Fi is up, so the awake time counts from now.
  void joined(unsigned long now);
  bool sleeping() const;
#endif

 private:
  void setPeriph(Out& out, long id, const Args& args, bool alias, PeriphType type);
  void clearPeriph(Out& out, long id, PeriphType type);
  void applyPeriphs(Out& out, long id, const Periphs& next, PeriphType changed, bool alias);
#if OMNI_HAS_UPDATE
  bool update(const char* cmd, const Args& args, long id, Out& out);
  uint64_t lastCounter_ = 0;
  bool counterLoaded_ = false;
  void stopUpdate();
  uint8_t nonce_[16];
  bool nonceSet_ = false;
  bool updating_ = false;
  uint32_t updateSize_ = 0;
  uint32_t written_ = 0;
  uint8_t expected_[32];
  Sha256 hash_;
  unsigned long updateSeen_ = 0;
  unsigned long restartAt_ = 0;
  uint8_t image_[32];
  bool hasImage_ = false;
#endif
#if OMNI_HAS_SLEEP
  bool sleepCommand(const char* cmd, const Args& args, long id, Out& out);
  unsigned long wokeAt_ = 0;
  unsigned long joinedAt_ = 0;
  bool joined_ = false;
  unsigned long holdUntil_ = 0;
  bool hold_ = false;
#endif

  Core& core_;
  Settings& settings_;
  SetupHal& hal_;
  int udpPort_;
};

#if OMNI_HAS_UPDATE
// An update session with no chunk for this long is dropped.
const unsigned long UPDATE_IDLE_MS = 30000;
// The board restarts this long after ota.end, so its ack gets out first.
const unsigned long UPDATE_RESTART_MS = 300;
// How far ahead of the counter it last took the board keeps its floor.
const uint64_t COUNTER_RESERVE = 1000;
#endif
#if OMNI_HAS_SLEEP
// A sleeping board that has not joined Wi-Fi this long after waking sleeps
// again, and it stays up this long after the last command it was sent.
const unsigned long SLEEP_JOIN_MS = 20000;
const unsigned long SLEEP_AFTER_COMMAND_MS = 3000;
#endif

#if OMNI_HAS_WIFI
// When a board on Wi-Fi (re)starts its network services and says hello. A
// hello goes out the moment the board joins or rejoins, then every period.
class Link {
 public:
  enum Action : uint8_t {
    START_UDP = 1,  // (re)open the UDP socket and report wifi.status
    START_MDNS = 2,  // restart mDNS under the current node name
    HELLO = 4,
  };
  explicit Link(unsigned long helloEveryMs) : every_(helloEveryMs) {}
  // Call every loop with whether Wi-Fi is up. Returns Action bits to do now.
  uint8_t update(bool connected, unsigned long now);
  // The node name changed: restart mDNS and say hello at once.
  void renamed() { renamed_ = true; }
  // Wi-Fi was set up again or cleared: the next join starts everything again.
  void reset() { up_ = false; }

 private:
  unsigned long every_;
  unsigned long lastHello_ = 0;
  bool up_ = false;
  bool renamed_ = false;
};
#endif

}  // namespace omni

#endif
