// OmniFlow node firmware: one sketch for ESP32, ESP32-S3, ESP8266 (and the
// ESP-01), Pico W and Uno.
//
// Flash it once and set it up with `omni board setup` over USB: Wi-Fi, node
// name, IR and RF pins are sent as commands and kept in flash, so no
// credentials are ever compiled in. The protocol lives in omni_core.cpp.
//
//   USB serial  115200 baud, one JSON command per line
//   Wi-Fi UDP   port 38950, taken only from the board's own subnet; replies
//               go to the sender, events to up to 3 hosts that sent describe
//               in the last 90 s; hello broadcast to 38951 on every join
//               and every 30 s; mDNS service _omniflow._udp
//
//   IR (NEC, 38 kHz carrier) and 433 MHz RF (RCSwitch protocols 1 to 3):
//     ESP32   RMT for both, carrier in hardware
//     Uno     IR on pin 3: Timer2 drives OC2B; other pins and RF: busy-wait
//     ESP8266, Pico W  busy-wait on the CPU cycle counter, direct pin writes
//
//   NFC readers, with only the SPI and Wire libraries every core ships: an
//   RC522 on the hardware SPI bus, driven register by register, and (not on
//   the Uno) a PN532 on the default I2C bus, asked with InListPassiveTarget
//   without blocking the loop.
//
//   Sensors: a DHT22 and a DS18B20 (1-Wire) on one data pin each, timed
//   here; on the Wi-Fi boards also a BME280, SHT3x, AHT20 and BH1750 on the
//   I2C bus, and a 16x2 LCD behind a PCF8574 backpack. Their protocols and
//   maths are in omni_core.cpp.
//   WS2812 strips through the pinned LED strip library, and IR and 433 MHz receivers,
//   whose bursts are timed by a pin interrupt (Wi-Fi boards only).
//
//   Tones on a PWM pin, timed by the core: LEDC on the ESP32 and S3 (on a
//   timer of the tone's own), tone() on the ESP8266 and Pico W, and Timer2
//   on the Uno.
//
//   Wireless updates (Wi-Fi boards): the image comes in over the board's own
//   UDP port, signed with the key set over USB, into the core's updater
//   (ESP32 and ESP8266: the second app slot; Pico W: LittleFS, which needs
//   the 1 MB filesystem flash layout). Deep sleep for battery boards.
#include <EEPROM.h>
#include <SPI.h>

#include "omni_core.h"
#if OMNI_HAS_I2C
#include <Wire.h>
#endif
#if OMNI_HAS_LEDS
#include <Adafruit_NeoPixel.h>
#endif
#if OMNI_HAS_UPDATE && defined(ARDUINO_ARCH_ESP32)
#include <Update.h>
#elif OMNI_HAS_UPDATE
#include <Updater.h>
#endif

#if defined(ARDUINO_ARCH_ESP32) && (defined(CONFIG_IDF_TARGET_ESP32) || defined(CONFIG_IDF_TARGET_ESP32S3))
#include <ESPmDNS.h>
#include <WiFi.h>
#include <WiFiUdp.h>
#include <driver/gpio.h>
#include <esp32-hal-periman.h>
#include <esp32-hal-rmt.h>
#include <esp_mac.h>
#include <esp_ota_ops.h>
#include <esp_random.h>
#include <esp_sleep.h>
#include <lwip/sockets.h>
#if defined(CONFIG_IDF_TARGET_ESP32S3)
#define OMNI_BOARD omni::BOARD_ESP32S3
#define OMNI_FW "omniflow-node/2 esp32s3"
#else
#define OMNI_BOARD omni::BOARD_ESP32
#define OMNI_FW "omniflow-node/2 esp32"
#endif
#define OMNI_ADC_MAX 4095
#elif defined(ARDUINO_ARCH_ESP32)
#error "OmniFlow's ESP32 pin profiles are for the classic ESP32 and the S3, not the S2, C3 or C6"
#elif defined(ARDUINO_ARCH_ESP8266)
#include <ESP8266WiFi.h>
#include <ESP8266mDNS.h>
#include <Servo.h>
#include <WiFiUdp.h>
// The ESP-01 is built as the core's Generic ESP8266 Module; every other
// ESP8266 board as the NodeMCU, whose pins an ESP-12 module brings out.
#if defined(ARDUINO_ESP8266_GENERIC)
#define OMNI_BOARD omni::BOARD_ESP01
#define OMNI_FW "omniflow-node/2 esp01"
#else
#define OMNI_BOARD omni::BOARD_ESP8266
#define OMNI_FW "omniflow-node/2 esp8266"
#endif
#define OMNI_ADC_MAX 1023
#elif defined(ARDUINO_RASPBERRY_PI_PICO_W)
#include <LEAmDNS.h>
#include <Servo.h>
#include <WiFi.h>
#include <WiFiUdp.h>
#define OMNI_BOARD omni::BOARD_PICO_W
#define OMNI_FW "omniflow-node/2 pico_w"
#define OMNI_ADC_MAX 1023
#elif defined(ARDUINO_AVR_UNO) || defined(ARDUINO_AVR_NANO)
#include <Servo.h>
#define OMNI_BOARD omni::BOARD_UNO
#define OMNI_FW "omniflow-node/2 uno"
#define OMNI_ADC_MAX 1023
#elif defined(ARDUINO_ARCH_AVR)
#error "OmniFlow's AVR pin profile is for the Uno and Nano (ATmega328P)"
#else
#error "OmniFlow supports ESP32, ESP32-S3, ESP8266, Pico W and Uno boards"
#endif

#define OMNI_WIFI OMNI_HAS_WIFI

// An S3 built with USB CDC on boot has two USB ports: the native one
// (Serial) and UART0 behind the board's USB serial chip (Serial0).
// Commands are taken from either, and every line goes out on both.
#if defined(CONFIG_IDF_TARGET_ESP32S3) && ARDUINO_USB_CDC_ON_BOOT
#define OMNI_SERIALS 2
#else
#define OMNI_SERIALS 1
#endif

using omni::Mode;

static const uint16_t UDP_PORT = 38950;
static const uint16_t HELLO_PORT = 38951;
static const unsigned long HELLO_EVERY_MS = 30000;

static omni::Settings settings;

static void saveSettings() {
  EEPROM.put(0, settings);
#if !defined(ARDUINO_ARCH_AVR)
  EEPROM.commit();
#endif
}

// Flash may hold an older layout, which is shorter: the core reads it and
// the board writes it back in the new one. On ESP32 EEPROM.begin keeps the
// old bytes when it grows the stored block.
static void loadSettings() {
#if !defined(ARDUINO_ARCH_AVR)
  EEPROM.begin(sizeof(settings));
#endif
  EEPROM.get(0, settings);
  if (omni::upgradeSettings(settings)) saveSettings();
  omni::sanitizeSettings(settings, OMNI_BOARD);
}

// ---------------------------------------------------------------- hardware

#if defined(ARDUINO_ARCH_ESP32)
// ESP32 has no Servo library in its core; LEDC drives both PWM and servos.
// (The S3 has 8 LEDC channels, the classic ESP32 16, one per pin.)
static const uint32_t PWM_HZ = 1000;
static const uint8_t PWM_BITS = 8;
static const uint8_t SERVO_BITS = 14;
static const uint8_t TONE_BITS = 10;
#else
// Servos come from a pool: the AVR library numbers them as they are
// constructed and drives only the first 12.
static const int SERVO_SLOTS = 12;
static Servo servos[SERVO_SLOTS];
static int8_t servoPins[SERVO_SLOTS];  // the pin each one drives, -1 when free
#endif

// ---------------------------------------------------------------- IR and RF

#if defined(ARDUINO_ARCH_ESP32)
// The RMT peripheral times every mark and space and adds the carrier, so
// neither Wi-Fi interrupts nor task switches can bend a frame. One tick is 1 us.
static const uint32_t RMT_TICK_HZ = 1000000;

// Puts the RMT on pin, first releasing the pin it held before (owned), so
// moving ir.pin or rf.pin never leaks a channel.
static bool rmtOn(int8_t& owned, int pin) {
  if (owned >= 0 && owned != pin && perimanGetPinBusType(owned) == ESP32_BUS_TYPE_RMT_TX) rmtDeinit(owned);
  owned = (int8_t)pin;
  // rmtInit returns at once when the pin already has this channel.
  return rmtInit(pin, RMT_TX_MODE, RMT_MEM_NUM_BLOCKS_1, RMT_TICK_HZ);
}

static rmt_data_t rmtSymbol(uint16_t highUs, uint16_t lowUs) {
  rmt_data_t symbol;
  symbol.level0 = 1;
  symbol.duration0 = highUs;
  symbol.level1 = 0;
  symbol.duration1 = lowUs ? lowUs : 1;  // a zero duration would end the frame early
  return symbol;
}

static int8_t irRmtPin = -1;
static int8_t rfRmtPin = -1;

static void transmitIr(int pin, uint32_t bits) {
  if (!rmtOn(irRmtPin, pin)) return;
  // The carrier goes on the high level: rmtSetCarrier's carrier_level is
  // passed to IDF as polarity_active_low, so false is the non-inverted carrier.
  if (!rmtSetCarrier(pin, true, false, omni::IR_CARRIER_HZ, 0.33f)) return;
  rmt_data_t frame[omni::NEC_PULSES];
  for (int i = 0; i < omni::NEC_PULSES; i++) {
    uint16_t mark, space;
    omni::necPulse(bits, i, &mark, &space);
    frame[i] = rmtSymbol(mark, space);
  }
  rmtWrite(pin, frame, omni::NEC_PULSES, 200);
}

// Raw marks and spaces on a carrier of khz. One RMT symbol holds a mark and
// the space after it, each up to 32767 ticks.
static void transmitIrRaw(int pin, const uint16_t* us, int count, uint16_t khz) {
  if (!rmtOn(irRmtPin, pin)) return;
  if (!rmtSetCarrier(pin, true, false, (uint32_t)khz * 1000, 0.33f)) return;
  static rmt_data_t frame[(omni::IR_RAW_MAX + 1) / 2];
  int n = 0;
  for (int i = 0; i < count && n < (int)(sizeof(frame) / sizeof(frame[0])); i += 2) {
    uint16_t mark = us[i] > 32767 ? 32767 : us[i];
    uint16_t space = i + 1 < count ? (us[i + 1] > 32767 ? 32767 : us[i + 1]) : 0;
    frame[n++] = rmtSymbol(mark, space);
  }
  rmtWrite(pin, frame, n, 1000);
}

static void transmitRf(int pin, const omni::RfProtocol& protocol, uint32_t code, uint8_t bits, uint8_t repeat) {
  if (!rmtOn(rfRmtPin, pin)) return;
  rmt_data_t frame[33];
  for (int i = 0; i <= bits; i++) {
    uint16_t high, low;
    omni::rfPulse(protocol, code, bits, i, &high, &low);
    frame[i] = rmtSymbol(high, low);
  }
  for (int r = 0; r < repeat; r++) rmtWrite(pin, frame, bits + 1, 200);
}

#else
// Everywhere else the CPU busy-waits on one absolute timeline, so the time a
// pin write or an interrupt takes never adds up over a frame: a late edge
// only shortens the wait that follows it. (A struct, because the sketch
// builder would declare free functions above the typedef.)
struct Clock {
#if defined(ARDUINO_ARCH_AVR)
  typedef unsigned long Ticks;  // micros(), which counts in steps of 4 us
  static Ticks now() { return micros(); }
  static Ticks perUs() { return 1; }
#else
  // The CPU cycle counter: CCOUNT on the ESP8266, SysTick extended by the
  // core on the RP2040.
  typedef uint32_t Ticks;
#if defined(ARDUINO_ARCH_ESP8266)
  static Ticks now() { return ESP.getCycleCount(); }
  static Ticks perUs() { return ESP.getCpuFreqMHz(); }
#else
  static Ticks now() { return rp2040.getCycleCount(); }
  static Ticks perUs() { return (Ticks)rp2040.f_cpu() / 1000000; }
#endif
#endif
  static void waitUntil(Ticks at) {
    while ((long)(now() - at) < 0) {
    }
  }
};
typedef Clock::Ticks Ticks;

#if defined(ARDUINO_ARCH_AVR)
// A cycle-counted carrier for pins without Timer2: each loop pass is exactly
// one 38 kHz period (421 cycles at 16 MHz, 38.005 kHz), toggling the pin
// through its PINx register, a single store that never races an interrupt
// changing other pins of the port. The waits leave room for the loop's own
// instructions, counted in the avr-gcc 7.3 listing: the delay borrows r31, so
// each store is movw (1) then st (2), and the pass ends with subi, sbc and a
// taken brne (4). Interrupts stay on, so the Timer0 tick (about 5 us every
// 1024 us) stretches one period in 39, about 0.5% low on average.
static const uint16_t AVR_PERIOD_CYCLES = (F_CPU + omni::IR_CARRIER_HZ / 2) / omni::IR_CARRIER_HZ;
static const uint16_t AVR_HIGH_CYCLES = AVR_PERIOD_CYCLES / 3;
static const uint16_t AVR_LOOP_HIGH = 1 + 2;  // movw and st that end the high part
static const uint16_t AVR_LOOP_LOW = 4 + 1 + 2;  // the loop, then movw and st that start the next period
static void __attribute__((noinline)) softCarrier(volatile uint8_t* toggle, uint8_t mask, uint16_t periods) {
  do {
    *toggle = mask;
    __builtin_avr_delay_cycles(AVR_HIGH_CYCLES - AVR_LOOP_HIGH);
    *toggle = mask;
    __builtin_avr_delay_cycles(AVR_PERIOD_CYCLES - AVR_HIGH_CYCLES - AVR_LOOP_LOW);
  } while (--periods);
}

// Pin 3 is OC2B: Timer2 makes the carrier in phase correct PWM with TOP in
// OCR2A, as IRremote does, and a mark only connects OC2B to the pin. The
// timer is put back afterwards, so analogWrite on 11 resumes; PWM on 11 is
// paused while a frame is sent.
static const uint8_t TIMER2_TOP = F_CPU / 2 / omni::IR_CARRIER_HZ;  // 210: 38.1 kHz
#endif

class Pulses {
 public:
  Pulses(int pin, bool ir, uint32_t carrierHz = omni::IR_CARRIER_HZ) : pin_(pin) {
    digitalWrite(pin, LOW);
    pinMode(pin, OUTPUT);
    perUs_ = Clock::perUs();
#if defined(ARDUINO_ARCH_AVR)
    (void)carrierHz;  // NEC only, at 38 kHz
    timer2_ = ir && pin == 3;
    if (timer2_) {
      savedA_ = TCCR2A;
      savedB_ = TCCR2B;
      savedTop_ = OCR2A;
      savedDuty_ = OCR2B;
      TCCR2A = _BV(WGM20);
      TCCR2B = _BV(WGM22) | _BV(CS20);
      OCR2A = TIMER2_TOP;
      OCR2B = TIMER2_TOP / 3;
      TCNT2 = 0;
    }
    toggle_ = portInputRegister(digitalPinToPort(pin));
    mask_ = digitalPinToBitMask(pin);
#else
    (void)ir;
    // One carrier period in cycles: 80 MHz / 2105 = 38.005 kHz on an ESP8266
    // (160 MHz / 4211 = 37.996 kHz), 200 MHz / 5263 = 38.001 kHz on a Pico W
    // (133 MHz / 3500 = 38.000 kHz).
    hz_ = carrierHz;
    period_ = (perUs_ * 1000000UL + hz_ / 2) / hz_;
#endif
    at_ = Clock::now();
  }
  ~Pulses() {
#if defined(ARDUINO_ARCH_AVR)
    if (timer2_) {
      TCCR2B = savedB_;
      TCCR2A = savedA_ & ~(_BV(COM2B1) | _BV(COM2B0));
      OCR2A = savedTop_;
      OCR2B = savedDuty_;
    }
#endif
    digitalWrite(pin_, LOW);
  }
  // A 38 kHz burst at about a third duty, as whole carrier periods.
  void carrier(uint16_t us) {
    Ticks end = at_ + us * perUs_;
#if defined(ARDUINO_ARCH_AVR)
    if (timer2_) {
      TCCR2A |= _BV(COM2B1);
      Clock::waitUntil(end);
      TCCR2A &= ~_BV(COM2B1);
    } else {
      uint16_t periods = (uint16_t)(((uint32_t)us * omni::IR_CARRIER_HZ + 500000UL) / 1000000UL);
      if (periods) softCarrier(toggle_, mask_, periods);
    }
#else
    Ticks high = period_ / 3;
    Ticks edge = at_;
    for (uint32_t n = ((uint32_t)us * hz_ + 500000UL) / 1000000UL; n; n--) {
      write(true);
      edge += high;
      Clock::waitUntil(edge);
      write(false);
      edge += period_ - high;
      Clock::waitUntil(edge);
    }
#endif
    at_ = end;
  }
  void level(bool high, uint16_t us) {
    write(high);
    at_ += us * perUs_;
    Clock::waitUntil(at_);
  }

 private:
  inline void write(bool high) {
#if defined(ARDUINO_ARCH_ESP8266)
    if (pin_ < 16) {
      if (high) {
        GPOS = 1UL << pin_;
      } else {
        GPOC = 1UL << pin_;
      }
    } else {
      GP16O = high ? 1 : 0;
    }
#elif defined(ARDUINO_RASPBERRY_PI_PICO_W)
    gpio_put(pin_, high);
#else
    digitalWrite(pin_, high ? HIGH : LOW);
#endif
  }

  int pin_;
  Ticks perUs_;
  Ticks at_;
#if defined(ARDUINO_ARCH_AVR)
  bool timer2_;
  uint8_t savedA_, savedB_, savedTop_, savedDuty_;
  volatile uint8_t* toggle_;
  uint8_t mask_;
#else
  Ticks period_;
  uint32_t hz_;
#endif
};

static void transmitIr(int pin, uint32_t bits) {
  Pulses tx(pin, true);
  for (int i = 0; i < omni::NEC_PULSES; i++) {
    uint16_t mark, space;
    omni::necPulse(bits, i, &mark, &space);
    tx.carrier(mark);
    tx.level(false, space);
  }
}

#if OMNI_HAS_RX
static void transmitIrRaw(int pin, const uint16_t* us, int count, uint16_t khz) {
  Pulses tx(pin, true, (uint32_t)khz * 1000);
  for (int i = 0; i < count; i += 2) {
    tx.carrier(us[i]);
    if (i + 1 < count) tx.level(false, us[i + 1]);
  }
}
#endif

static void transmitRf(int pin, const omni::RfProtocol& protocol, uint32_t code, uint8_t bits, uint8_t repeat) {
  Pulses tx(pin, false);
  for (int r = 0; r < repeat; r++) {
    for (int i = 0; i <= bits; i++) {
      uint16_t high, low;
      omni::rfPulse(protocol, code, bits, i, &high, &low);
      tx.level(true, high);
      tx.level(false, low);
    }
  }
}
#endif

// ---------------------------------------------------------------- NFC

// The core reserves each board's SPI and Wire pins from its profile, so they
// must be the ones SPI.begin() and Wire.begin() take.
#if defined(CONFIG_IDF_TARGET_ESP32S3)
// SS (10) is the default chip select; an S3 SPI master needs no SS output.
static_assert(SCK == 12 && MISO == 13 && MOSI == 11 && SS == 10 && SDA == 8 && SCL == 9, "BOARD_ESP32S3 bus pins");
#elif defined(ARDUINO_ARCH_ESP32)
static_assert(SCK == 18 && MISO == 19 && MOSI == 23 && SDA == 21 && SCL == 22, "BOARD_ESP32 bus pins");
#elif defined(ARDUINO_ESP8266_GENERIC)
// The ESP-01 has no SPI pins; its I2C is started on GPIO0 and GPIO2.
#elif defined(ARDUINO_ARCH_ESP8266)
static_assert(SCK == 14 && MISO == 12 && MOSI == 13 && SDA == 4 && SCL == 5, "BOARD_ESP8266 bus pins");
#elif defined(ARDUINO_RASPBERRY_PI_PICO_W)
static_assert(PIN_SPI0_SCK == 18 && PIN_SPI0_MISO == 16 && PIN_SPI0_MOSI == 19, "BOARD_PICO_W SPI pins");
static_assert(PIN_WIRE0_SDA == 4 && PIN_WIRE0_SCL == 5, "BOARD_PICO_W I2C pins");
#else
static_assert(SCK == 13 && MISO == 12 && MOSI == 11 && SS == 10, "BOARD_UNO SPI pins");
#endif

// An MFRC522 (datasheet 9.2), set up the way ISO 14443 type A needs it.
class Rc522 : public omni::NfcTransceiver {
 public:
  void begin(int ss, int rst) {
    ss_ = (int8_t)ss;
    rst_ = (int8_t)rst;
    digitalWrite(ss_, HIGH);
    pinMode(ss_, OUTPUT);
    SPI.begin();
    init();
  }
  void end() {
    if (ss_ < 0) return;
    SPI.end();
    pinMode(ss_, INPUT);
    if (rst_ >= 0) pinMode(rst_, INPUT);
    ss_ = -1;
  }
  int read(uint8_t* uid) {
    if (!ok_) {
      if (millis() - tried_ < RETRY_MS) return 0;
      init();
      if (!ok_) return 0;
    }
    // Bits after a collision are cleared, so a collision never looks like a UID.
    setReg(REG_COLL, reg(REG_COLL) & 0x7F);
    return omni::readTypeAUid(*this, uid);
  }
  int transceive(const uint8_t* tx, int txLen, uint8_t txLastBits, uint8_t* rx, int rxMax) override {
    setReg(REG_COMMAND, IDLE);
    setReg(REG_COM_IRQ, 0x7F);
    setReg(REG_FIFO_LEVEL, 0x80);
    for (int i = 0; i < txLen; i++) setReg(REG_FIFO_DATA, tx[i]);
    setReg(REG_BIT_FRAMING, txLastBits);
    setReg(REG_COMMAND, TRANSCEIVE);
    setReg(REG_BIT_FRAMING, 0x80 | txLastBits);  // StartSend
    // RxIRq or IdleIRq end it; TimerIRq is the 10 ms timer running out.
    unsigned long start = millis();
    for (;;) {
      uint8_t irq = reg(REG_COM_IRQ);
      if (irq & 0x30) break;
      if ((irq & 0x01) || millis() - start > 20) return -1;
    }
    // BufferOvfl, CollErr, ParityErr, ProtocolErr.
    if (reg(REG_ERROR) & 0x1B) return -1;
    int n = reg(REG_FIFO_LEVEL) & 0x7F;
    if (n > rxMax) return -1;
    for (int i = 0; i < n; i++) rx[i] = reg(REG_FIFO_DATA);
    return n;
  }

 private:
  enum Reg : uint8_t {
    REG_COMMAND = 0x01,
    REG_COM_IRQ = 0x04,
    REG_ERROR = 0x06,
    REG_FIFO_DATA = 0x09,
    REG_FIFO_LEVEL = 0x0A,
    REG_BIT_FRAMING = 0x0D,
    REG_COLL = 0x0E,
    REG_MODE = 0x11,
    REG_TX_MODE = 0x12,
    REG_RX_MODE = 0x13,
    REG_TX_CONTROL = 0x14,
    REG_TX_ASK = 0x15,
    REG_MOD_WIDTH = 0x24,
    REG_T_MODE = 0x2A,
    REG_T_PRESCALER = 0x2B,
    REG_T_RELOAD_H = 0x2C,
    REG_T_RELOAD_L = 0x2D,
    REG_VERSION = 0x37,
  };
  static const uint8_t IDLE = 0x00;
  static const uint8_t TRANSCEIVE = 0x0C;
  static const uint8_t SOFT_RESET = 0x0F;
  static const unsigned long RETRY_MS = 2000;

  void init() {
    tried_ = millis();
    if (rst_ >= 0) {
      digitalWrite(rst_, LOW);
      pinMode(rst_, OUTPUT);
      delayMicroseconds(2);
      digitalWrite(rst_, HIGH);
    } else {
      setReg(REG_COMMAND, SOFT_RESET);
    }
    delay(50);  // the oscillator start-up after a reset
    setReg(REG_TX_MODE, 0x00);
    setReg(REG_RX_MODE, 0x00);
    setReg(REG_MOD_WIDTH, 0x26);
    // The timer: 13.56 MHz / (2 * 169 + 1) = 40 kHz, 400 ticks = 10 ms, started
    // at the end of each send, so a field with no tag answers within 10 ms.
    setReg(REG_T_MODE, 0x80);
    setReg(REG_T_PRESCALER, 0xA9);
    setReg(REG_T_RELOAD_H, 0x01);
    setReg(REG_T_RELOAD_L, 0x90);
    setReg(REG_TX_ASK, 0x40);  // 100% ASK
    setReg(REG_MODE, 0x3D);  // CRC preset 6363, as ISO 14443 type A
    uint8_t antenna = reg(REG_TX_CONTROL);
    if ((antenna & 0x03) != 0x03) setReg(REG_TX_CONTROL, antenna | 0x03);
    uint8_t version = reg(REG_VERSION);
    ok_ = version != 0x00 && version != 0xFF;  // nothing on the bus reads 00 or FF
  }
  // The address byte is the register shifted left one, with bit 7 set to read.
  void setReg(uint8_t address, uint8_t value) {
    SPI.beginTransaction(SPISettings(4000000, MSBFIRST, SPI_MODE0));
    digitalWrite(ss_, LOW);
    SPI.transfer((uint8_t)((address << 1) & 0x7E));
    SPI.transfer(value);
    digitalWrite(ss_, HIGH);
    SPI.endTransaction();
  }
  uint8_t reg(uint8_t address) {
    SPI.beginTransaction(SPISettings(4000000, MSBFIRST, SPI_MODE0));
    digitalWrite(ss_, LOW);
    SPI.transfer((uint8_t)(0x80 | ((address << 1) & 0x7E)));
    uint8_t value = SPI.transfer(0);
    digitalWrite(ss_, HIGH);
    SPI.endTransaction();
    return value;
  }

  int8_t ss_ = -1;
  int8_t rst_ = -1;
  bool ok_ = false;
  unsigned long tried_ = 0;
};

#if OMNI_HAS_PN532
// A PN532 on I2C (user manual 6.2.4): every read starts with a status byte
// whose bit 0 says a frame is ready. A command is answered first by an ACK
// frame, then by its reply. The read runs as a state machine, one status
// check per call at most every 5 ms, so a slow reply never stalls the loop.
class Pn532 {
 public:
  // The I2C bus is started and stopped with the other I2C parts (i2cBus).
  void begin() {
    state_ = OFF;
    tried_ = millis() - RETRY_MS;
  }
  void end() { state_ = OFF; }
  int poll(uint8_t* uid) {
    unsigned long now = millis();
    if (state_ == OFF) {
      if (now - tried_ < RETRY_MS) return 0;
      tried_ = now;
      if (!configure()) return 0;
      state_ = IDLE;
    }
    if (state_ == IDLE) {
      // One target, 106 kbps type A.
      static const uint8_t LIST[] = {0x4A, 0x01, 0x00};
      if (!send(LIST, sizeof(LIST))) return fail();
      state_ = WAIT_ACK;
      since_ = checked_ = now;
      return -1;
    }
    if (now - checked_ < CHECK_MS) return -1;
    checked_ = now;
    unsigned long limit = REPLY_MS;
    if (state_ == WAIT_ACK) limit = ACK_MS;
    if (!ready()) return now - since_ > limit ? fail() : -1;
    if (state_ == WAIT_ACK) {
      if (!readAck()) return fail();
      state_ = WAIT_REPLY;
      since_ = now;
      return -1;
    }
    state_ = IDLE;
    uint8_t frame[32];
    const uint8_t* payload;
    int n = readFrame(frame, sizeof(frame)) ? omni::pn532Payload(frame, sizeof(frame), &payload) : -1;
    return n < 0 ? 0 : omni::pn532ListedUid(payload, n, uid);
  }

 private:
  enum State : uint8_t { OFF, IDLE, WAIT_ACK, WAIT_REPLY };
  static const uint8_t ADDRESS = 0x24;
  static const unsigned long RETRY_MS = 2000;
  static const unsigned long CHECK_MS = 5;
  static const unsigned long ACK_MS = 30;
  // One passive activation retry answers in well under this with no tag.
  static const unsigned long REPLY_MS = 300;

  // The reader stopped answering: set it up again after RETRY_MS.
  int fail() {
    state_ = OFF;
    return 0;
  }
  bool send(const uint8_t* command, int len) {
    uint8_t frame[16];
    int n = omni::pn532Frame(command, len, frame);
    Wire.beginTransmission(ADDRESS);
    Wire.write(frame, n);
    return Wire.endTransmission() == 0;
  }
  bool ready() {
    if (Wire.requestFrom(ADDRESS, (size_t)1, true) != 1) return false;
    return Wire.read() & 1;
  }
  // Reads len frame bytes after the status byte. False when none was ready.
  bool readFrame(uint8_t* frame, int len) {
    int got = (int)Wire.requestFrom(ADDRESS, (size_t)(len + 1), true);
    bool isReady = got > 0 && (Wire.read() & 1);
    for (int i = 0; i < len; i++) frame[i] = i + 1 < got ? (uint8_t)Wire.read() : 0;
    return isReady && got == len + 1;
  }
  bool readAck() {
    static const uint8_t ACK[] = {0x00, 0x00, 0xFF, 0x00, 0xFF, 0x00};
    uint8_t frame[sizeof(ACK)];
    return readFrame(frame, sizeof(frame)) && memcmp(frame, ACK, sizeof(ACK)) == 0;
  }
  bool waitReady(unsigned long ms) {
    unsigned long start = millis();
    while (!ready()) {
      if (millis() - start > ms) return false;
      delay(1);
    }
    return true;
  }
  // Sends a setup command and checks its reply code (the command plus one).
  bool command(const uint8_t* command, int len) {
    if (!send(command, len) || !waitReady(ACK_MS) || !readAck() || !waitReady(100)) return false;
    uint8_t frame[16];
    const uint8_t* payload;
    if (!readFrame(frame, sizeof(frame))) return false;
    return omni::pn532Payload(frame, sizeof(frame), &payload) >= 1 && payload[0] == command[0] + 1;
  }
  bool configure() {
    // SAMConfiguration: normal mode, no secure module. RFConfiguration item
    // 5: ATR and PSL retries as the defaults, one passive activation try, so
    // InListPassiveTarget answers "no tag" at once instead of waiting forever.
    static const uint8_t SAM[] = {0x14, 0x01, 0x14, 0x01};
    static const uint8_t RETRIES[] = {0x32, 0x05, 0xFF, 0x01, 0x01};
    return command(SAM, sizeof(SAM)) && command(RETRIES, sizeof(RETRIES));
  }

  State state_ = OFF;
  unsigned long tried_ = 0;
  unsigned long since_ = 0;
  unsigned long checked_ = 0;
};
#endif

static Rc522 rc522;
#if OMNI_HAS_PN532
static Pn532 pn532;
#endif
static uint8_t nfcRunning = omni::PERIPH_NONE;

static void startNfc(uint8_t type, int ss, int rst) {
  if (nfcRunning == omni::PERIPH_NFC_RC522) rc522.end();
#if OMNI_HAS_PN532
  if (nfcRunning == omni::PERIPH_NFC_PN532) pn532.end();
  if (type == omni::PERIPH_NFC_PN532) pn532.begin();
#endif
  if (type == omni::PERIPH_NFC_RC522) rc522.begin(ss, rst);
  nfcRunning = type;
}

static int pollNfc(uint8_t* uid) {
  if (nfcRunning == omni::PERIPH_NFC_RC522) return rc522.read(uid);
#if OMNI_HAS_PN532
  if (nfcRunning == omni::PERIPH_NFC_PN532) return pn532.poll(uid);
#endif
  return 0;
}

// ---------------------------------------------------------------- I2C bus

#if OMNI_HAS_I2C
// One bus for the PN532, the I2C sensors and the LCD, at 100 kHz, which
// they all take.
static bool i2cOn = false;

static void i2cBus(bool on) {
  if (on == i2cOn) return;
  i2cOn = on;
  if (on) {
#if defined(ARDUINO_ARCH_ESP8266)
    // Named, for the ESP-01, whose bus is not on the core's SDA and SCL.
    Wire.begin(OMNI_BOARD.i2c[0], OMNI_BOARD.i2c[1]);
#else
    Wire.begin();
#endif
    Wire.setClock(100000);
    return;
  }
#if defined(ARDUINO_ARCH_ESP8266)
  // The ESP8266's Wire has no end(); its I2C is bit-banged on plain pins.
  pinMode(OMNI_BOARD.i2c[0], INPUT);
  pinMode(OMNI_BOARD.i2c[1], INPUT);
#else
  Wire.end();
#endif
}

static bool i2cWrite(uint8_t address, const uint8_t* data, int len) {
  if (!i2cOn) return false;
  Wire.beginTransmission(address);
  if (len) Wire.write(data, (size_t)len);
  return Wire.endTransmission() == 0;
}

static bool i2cRead(uint8_t address, uint8_t* data, int len) {
  if (!i2cOn || (int)Wire.requestFrom(address, (size_t)len, true) != len) return false;
  for (int i = 0; i < len; i++) data[i] = (uint8_t)Wire.read();
  return true;
}
#endif

// ---------------------------------------------------------------- DHT22 and 1-Wire

// Both are one data pin with a pull-up (4.7 kOhm for 1-Wire; the DHT22
// module has its own): the board pulls the line low as an output and lets it
// go as an input.
static void lineLow(int pin) {
  digitalWrite(pin, LOW);
  pinMode(pin, OUTPUT);
}

static void lineRelease(int pin) { pinMode(pin, INPUT_PULLUP); }

// Counts loop passes while the pin stays at level, up to limit. The DHT22's
// bits are told apart by comparing two of these counts, so no timer is needed
// while interrupts are off.
static uint32_t levelFor(int pin, int level, uint32_t limit) {
  uint32_t n = 0;
  while (digitalRead(pin) == level) {
    if (++n >= limit) return 0;
  }
  return n;
}

// A DHT22 read: 1.1 ms low to start, then the part answers 80 us low and
// 80 us high, then 40 bits, each 50 us low then 26 us high for 0 or 70 us
// for 1 (AM2302 datasheet).
static bool readDht(int pin, uint8_t b[5]) {
  const uint32_t limit = microsecondsToClockCycles(1000) / 4;  // well over 1 ms of passes
  lineLow(pin);
  delayMicroseconds(1100);
  memset(b, 0, 5);
  noInterrupts();
  lineRelease(pin);
  delayMicroseconds(40);
  bool ok = levelFor(pin, LOW, limit) && levelFor(pin, HIGH, limit);
  for (int i = 0; ok && i < 40; i++) {
    uint32_t low = levelFor(pin, LOW, limit);
    uint32_t high = levelFor(pin, HIGH, limit);
    ok = low && high;
    if (high > low) b[i / 8] |= (uint8_t)(0x80 >> (i % 8));
  }
  interrupts();
  return ok;
}

// 1-Wire with its standard timings: reset 480 us, slots of 60 to 70 us.
static bool oneWireReset(int pin) {
  lineLow(pin);
  delayMicroseconds(480);
  noInterrupts();
  lineRelease(pin);
  delayMicroseconds(70);
  bool present = digitalRead(pin) == LOW;
  interrupts();
  delayMicroseconds(410);
  return present;
}

static void oneWireWrite(int pin, uint8_t value) {
  for (int i = 0; i < 8; i++) {
    bool one = (value >> i) & 1;
    noInterrupts();
    lineLow(pin);
    delayMicroseconds(one ? 6 : 60);
    lineRelease(pin);
    interrupts();
    delayMicroseconds(one ? 64 : 10);
  }
}

static uint8_t oneWireRead(int pin) {
  uint8_t value = 0;
  for (int i = 0; i < 8; i++) {
    noInterrupts();
    lineLow(pin);
    delayMicroseconds(6);
    lineRelease(pin);
    delayMicroseconds(9);
    if (digitalRead(pin)) value |= (uint8_t)(1 << i);
    interrupts();
    delayMicroseconds(55);
  }
  return value;
}

// ---------------------------------------------------------------- LED strips

#if OMNI_HAS_LEDS
// The colours set, kept apart from the strip, so brightness only scales
// what is shown and never loses a colour (the library's setBrightness does).
static Adafruit_NeoPixel strip(0, -1, NEO_GRB + NEO_KHZ800);
static uint8_t ledColours[omni::LED_MAX * 3];
static int8_t stripPin = -1;

static void setStrip(int pin, int count) {
  if (stripPin >= 0 && (pin != stripPin || count != (int)strip.numPixels())) {
    strip.clear();
    strip.show();
    pinMode(stripPin, INPUT);
    stripPin = -1;
  }
  if (pin < 0 || stripPin >= 0) return;
  strip.updateLength((uint16_t)count);
  strip.setPin((int16_t)pin);
  strip.begin();
  stripPin = (int8_t)pin;
}

static void ledSet(int i, uint8_t r, uint8_t g, uint8_t b) {
  if (i < 0 || i >= (int)strip.numPixels()) return;
  ledColours[3 * i] = r, ledColours[3 * i + 1] = g, ledColours[3 * i + 2] = b;
}

static void ledShow(uint8_t level) {
  if (stripPin < 0) return;
  for (uint16_t i = 0; i < strip.numPixels(); i++) {
    const uint8_t* c = ledColours + 3 * i;
    strip.setPixelColor(i, (uint8_t)(c[0] * level / 255), (uint8_t)(c[1] * level / 255), (uint8_t)(c[2] * level / 255));
  }
  strip.show();
}
#endif

// ---------------------------------------------------------------- IR and RF receivers

#if OMNI_HAS_RX
#if defined(ARDUINO_ARCH_ESP32)
#define OMNI_ISR ARDUINO_ISR_ATTR
#elif defined(ARDUINO_ARCH_ESP8266)
#define OMNI_ISR IRAM_ATTR
#else
#define OMNI_ISR
#endif

// A pin interrupt times every edge. An IR receiver module's output is low
// during a mark, and a burst ends after 10 ms with no edge. A 433 MHz
// receiver's output is high during a pulse, and a burst ends at a low longer
// than RF_GAP_US, the sync of every protocol, which is kept as its last
// value. Each holds one finished burst until the core takes it. (Static
// members, because the sketch builder declares free functions above the
// struct they take.)
struct Capture {
  volatile uint16_t us[omni::IR_RAW_MAX + 2];
  volatile int n;  // 0 waiting, -1 started with nothing timed yet
  volatile bool ready;
  volatile bool overflow;
  volatile uint32_t last;
  int8_t pin;
  int max;

  static Capture ir;
  static Capture rf;

  static void OMNI_ISR irEdge() {
    Capture& c = ir;
    uint32_t now = micros();
    uint32_t d = now - c.last;
    c.last = now;
    if (c.ready) return;
    if (c.n != 0 && d > 10000) {
      c.ready = c.n > 0;  // the burst before is over; this edge is lost
      if (!c.ready) c.n = 0;
      return;
    }
    bool mark = digitalRead(c.pin) == LOW;  // the level after this edge
    if (c.n == 0) {
      if (mark) c.n = -1;  // a burst starts with a mark
      return;
    }
    int at = c.n < 0 ? 0 : c.n;
    if (at >= c.max) {
      c.overflow = true;
      return;
    }
    c.us[at] = d > 65535 ? 65535 : (uint16_t)d;
    c.n = at + 1;
  }

  static void OMNI_ISR rfEdge() {
    Capture& c = rf;
    uint32_t now = micros();
    uint32_t d = now - c.last;
    c.last = now;
    if (c.ready) return;
    bool high = digitalRead(c.pin) == HIGH;  // the level after this edge
    int n = c.n;
    if (high && d > omni::RF_GAP_US) {
      // A long low ends the burst as its sync, and starts the next one.
      if (n > 0 && n < c.max && n % 2 == 1) {
        c.us[n] = d > 65535 ? 65535 : (uint16_t)d;
        c.n = n + 1;
        c.ready = true;
        return;
      }
      c.n = -1;
      return;
    }
    if (n == 0) return;  // waiting for the first long low
    int at = n < 0 ? 0 : n;
    if (at >= c.max - 1) {
      c.n = 0;  // longer than any code: wait for the next long low
      return;
    }
    c.us[at] = (uint16_t)d;
    c.n = at + 1;
  }

  void start(int at, void (*isr)()) {
    if (pin == at) return;
    if (pin >= 0) detachInterrupt(digitalPinToInterrupt(pin));
    n = 0;
    ready = false;
    overflow = false;
    pin = (int8_t)at;
    if (at < 0) return;
    pinMode(at, INPUT);
    last = micros();
    attachInterrupt(digitalPinToInterrupt(at), isr, CHANGE);
  }

  static int take(omni::Rx which, uint16_t* out, int room) {
    Capture& c = which == omni::RX_IR ? ir : rf;
    if (c.pin < 0) return 0;
    noInterrupts();
    // An IR burst is over once 10 ms pass with no edge.
    if (which == omni::RX_IR && !c.ready && c.n > 0 && micros() - c.last > 10000) c.ready = true;
    int count = 0;
    if (c.ready) {
      count = c.overflow || c.n > room ? 0 : c.n;
      for (int i = 0; i < count; i++) out[i] = c.us[i];
      c.n = 0;
      c.overflow = false;
      c.ready = false;
    }
    interrupts();
    return count;
  }
};

Capture Capture::ir = {{0}, 0, false, false, 0, -1, omni::IR_RAW_MAX};
Capture Capture::rf = {{0}, 0, false, false, 0, -1, 2 * 32 + 2};
#endif

// ---------------------------------------------------------------- tones

// The core plays one tone at a time and times every note; these only start
// a square wave on a pin in PWM mode and stop it, leaving the pin low.
#if defined(ARDUINO_ARCH_ESP32)
// ledcAttach puts every pin with the same frequency and resolution on one
// LEDC timer, and ledcWriteTone retunes the pin's timer, so a tone on one
// PWM pin would retune every other PWM pin with it (esp32-hal-ledc.c,
// find_matching_timer and ledcWriteTone). The tone pin is attached again at
// the tone's frequency and 10 bits instead, which no PWM (8 bits) or servo
// (14 bits) pin shares, so it gets a timer of its own. The S3 has 4 timers
// and the classic ESP32 8: PWM, servos and a tone take 3.
static int8_t tonePin = -1;

static bool playTone(int pin, uint16_t hz) {
  if (!hz) {
    if (tonePin != pin) return true;
    tonePin = -1;
    ledcDetach(pin);
    if (ledcAttach(pin, PWM_HZ, PWM_BITS)) ledcWrite(pin, 0);
    return true;
  }
  if (tonePin == pin) {
    if (!ledcChangeFrequency(pin, hz, TONE_BITS)) return false;
  } else {
    ledcDetach(pin);
    if (!ledcAttach(pin, hz, TONE_BITS)) {
      if (ledcAttach(pin, PWM_HZ, PWM_BITS)) ledcWrite(pin, 0);
      return false;
    }
    tonePin = (int8_t)pin;
  }
  ledcWrite(pin, 1u << (TONE_BITS - 1));  // half duty
  return true;
}
#elif defined(ARDUINO_ARCH_AVR)
// Timer2 in CTC mode, its compare interrupt toggling the pin through its
// PINx register, so any PWM pin can play a tone. Arduino's tone() does the
// same, but costs 730 bytes of flash and 19 of RAM the Uno does not have;
// this costs 3 bytes of RAM. Timer2 is also the PWM of pins 3 and 11, which
// stops while a tone plays, and the IR carrier on pin 3.
static volatile uint8_t* toneToggle = 0;
static uint8_t toneMask;

ISR(TIMER2_COMPA_vect) { *toneToggle = toneMask; }

static void stopTimerTone() {
  if (!toneToggle) return;
  TIMSK2 &= (uint8_t)~_BV(OCIE2A);
  // Back as Arduino's init() leaves it: phase correct PWM at clock / 64.
  TCCR2A = _BV(WGM20);
  TCCR2B = _BV(CS22);
  // PORTx is two registers above PINx on the ATmega328P (B, C and D).
  toneToggle[2] &= (uint8_t)~toneMask;
  toneToggle = 0;
}

// Half the timer clock for each prescaler CS22:0 = 1 to 7 (1, 8, 32, 64,
// 128, 256 and 1024): a compare match every top ticks toggles the pin at
// twice the tone's frequency.
static const uint32_t TONE_CLOCK[] PROGMEM = {F_CPU / 2, F_CPU / 16, F_CPU / 64, F_CPU / 128,
                                              F_CPU / 256, F_CPU / 512, F_CPU / 2048};

static bool playTone(int pin, uint16_t hz) {
  stopTimerTone();
  if (!hz) return true;
  uint8_t cs = 0;
  uint32_t top;
  // The smallest prescaler whose count fits Timer2's 8 bits. 31 Hz, the
  // lowest the core plays, fits 1024.
  while ((top = pgm_read_dword(&TONE_CLOCK[cs]) / hz) > 256) cs++;
  digitalWrite(pin, LOW);  // also takes the pin off its PWM timer
  uint8_t sreg = SREG;
  cli();
  TCCR2A = _BV(WGM21);
  TCCR2B = (uint8_t)(cs + 1);
  OCR2A = (uint8_t)(top - 1);
  TCNT2 = 0;
  toneToggle = portInputRegister(digitalPinToPort(pin));
  toneMask = digitalPinToBitMask(pin);
  TIFR2 = _BV(OCF2A);
  TIMSK2 |= _BV(OCIE2A);
  SREG = sreg;
  return true;
}
#else
// tone() takes the pin from its PWM (the ESP8266's waveform generator, a
// Pico W PIO state machine); after noTone it is PWM again at 0.
static int8_t tonePin = -1;

static bool playTone(int pin, uint16_t hz) {
  if (hz) {
    tone(pin, hz);
    tonePin = (int8_t)pin;
    return true;
  }
  if (tonePin == pin) {
    noTone(pin);
    tonePin = -1;
    analogWrite(pin, 0);
  }
  return true;
}
#endif

// ---------------------------------------------------------------- pins

// Sets the output latch while the pin is still an input, so an output starts
// at level from its first instant.
static void presetLevel(int pin, int level) {
#if defined(ARDUINO_ARCH_ESP32)
  // digitalWrite refuses a pin the GPIO driver has not claimed yet;
  // gpio_set_level writes the output register in any mode.
  gpio_set_level((gpio_num_t)pin, level);
#elif defined(ARDUINO_RASPBERRY_PI_PICO_W)
  // digitalWrite on an in_pullup pin only switches its direction, and
  // in_pullup cleared the latch; gpio_put sets the latch in any mode.
  gpio_put(pin, level);
#else
  // AVR and ESP8266 digitalWrite set the latch without enabling the output
  // (on AVR, HIGH also turns the pull-up on until the pin is an output).
  digitalWrite(pin, level ? HIGH : LOW);
#endif
}

class BoardHal : public omni::Hal {
 public:
  BoardHal() {
    for (int i = 0; i < omni::MAX_PINS; i++) modes[i] = omni::MODE_NONE;
#if !defined(ARDUINO_ARCH_ESP32)
    for (int i = 0; i < SERVO_SLOTS; i++) servoPins[i] = -1;
#endif
  }
  bool setMode(int pin, Mode mode, int level) override {
    if (!allowed(pin, mode)) return false;
    Mode old = modes[pin];
    // Set the level first too, so detaching PWM or a servo hands the pin
    // over at that level.
    if (mode == omni::MODE_OUT) presetLevel(pin, level);
    release(pin, mode);
    if (!apply(pin, mode, level)) {
      apply(pin, old, 0);
      return false;
    }
    modes[pin] = mode;
#if defined(ARDUINO_ARCH_AVR)
    if (old == omni::MODE_SERVO && !servoCount()) restoreTimer1();
#endif
    return true;
  }
  void writeDigital(int pin, int value) override { digitalWrite(pin, value ? HIGH : LOW); }
  int readDigital(int pin) override { return digitalRead(pin) == HIGH ? 1 : 0; }
  int readAnalogPercent(int pin) override {
    long raw = analogRead(pin);
    return (int)((raw * 100 + OMNI_ADC_MAX / 2) / OMNI_ADC_MAX);
  }
  void writePwmPercent(int pin, int percent) override {
#if defined(ARDUINO_ARCH_ESP32)
    ledcWrite(pin, (uint32_t)percent * ((1 << PWM_BITS) - 1) / 100);
#else
    analogWrite(pin, percent * 255 / 100);
#endif
  }
  void writeServo(int pin, int degrees) override {
#if defined(ARDUINO_ARCH_ESP32)
    // 500 to 2500 microseconds in a 20 ms frame.
    uint32_t us = 500 + (uint32_t)degrees * 2000 / 180;
    ledcWrite(pin, us * (1UL << SERVO_BITS) / 20000);
#else
    int slot = servoSlot(pin);
    if (slot >= 0) servos[slot].write(degrees);
#endif
  }
  bool hasIr() override { return settings.periph.irPin >= 0; }
  void sendIr(uint32_t bits) override {
#if defined(ARDUINO_ARCH_AVR)
    // The carrier needs Timer2 (pin 3) or a steady cycle count (any other
    // pin), so a tone stops first.
    stopTimerTone();
#endif
    if (settings.periph.irPin >= 0) transmitIr(settings.periph.irPin, bits);
  }
  bool tone(int pin, uint16_t hz) override {
#if defined(ARDUINO_ARCH_AVR)
    if (hz && ((pin != 3 && modes[3] == omni::MODE_PWM) || (pin != 11 && modes[11] == omni::MODE_PWM))) return false;
#endif
    return playTone(pin, hz);
  }
  bool hasRf() override { return settings.periph.rfPin >= 0; }
  void sendRf(const omni::RfProtocol& protocol, uint32_t code, uint8_t bits, uint8_t repeat) override {
    if (settings.periph.rfPin >= 0) transmitRf(settings.periph.rfPin, protocol, code, bits, repeat);
  }
  void startNfc(uint8_t type, int ss, int rst) override { ::startNfc(type, ss, rst); }
  int pollNfc(uint8_t* uid) override { return ::pollNfc(uid); }
#if OMNI_HAS_I2C || OMNI_HAS_LEDS || OMNI_HAS_RX
  void applyPeriphs(const omni::Periphs& p) override {
    const omni::Part* strip = 0;
    const omni::Part* ir = 0;
    const omni::Part* rf = 0;
    bool i2c = p.nfc == omni::PERIPH_NFC_PN532;
    for (int i = 0; i < omni::MAX_PARTS; i++) {
      const omni::Part& part = p.parts[i];
      if (omni::onI2c((omni::PeriphType)part.type)) i2c = true;
      if (part.type == omni::PERIPH_WS2812) strip = &part;
      if (part.type == omni::PERIPH_IR_RX) ir = &part;
      if (part.type == omni::PERIPH_RF_RX) rf = &part;
    }
#if OMNI_HAS_I2C
    ::i2cBus(i2c);
#endif
#if OMNI_HAS_LEDS
    setStrip(strip ? strip->pin : -1, strip ? strip->arg : 0);
#endif
#if OMNI_HAS_RX
    Capture::ir.start(ir ? ir->pin : -1, Capture::irEdge);
    Capture::rf.start(rf ? rf->pin : -1, Capture::rfEdge);
#endif
    (void)strip;
    (void)ir;
    (void)rf;
    (void)i2c;
  }
#endif
#if OMNI_HAS_I2C
  void i2cBus(bool on) override { ::i2cBus(on); }
  bool i2cWrite(uint8_t address, const uint8_t* data, int len) override { return ::i2cWrite(address, data, len); }
  bool i2cRead(uint8_t address, uint8_t* data, int len) override { return ::i2cRead(address, data, len); }
#endif
  bool readDht(int pin, uint8_t bytes[5]) override { return ::readDht(pin, bytes); }
  bool oneWireReset(int pin) override { return ::oneWireReset(pin); }
  void oneWireWrite(int pin, uint8_t value) override { ::oneWireWrite(pin, value); }
  uint8_t oneWireRead(int pin) override { return ::oneWireRead(pin); }
#if OMNI_HAS_LEDS
  void ledSet(int index, uint8_t r, uint8_t g, uint8_t b) override { ::ledSet(index, r, g, b); }
  void ledShow(uint8_t level) override { ::ledShow(level); }
#endif
#if OMNI_HAS_RX
  void sendIrRaw(const uint16_t* us, int count, uint16_t khz) override {
    if (settings.periph.irPin >= 0) transmitIrRaw(settings.periph.irPin, us, count, khz);
  }
  int takeRx(omni::Rx which, uint16_t* us, int max) override { return Capture::take(which, us, max); }
#endif
  unsigned long millis() override { return ::millis(); }

 private:
  Mode modes[omni::MAX_PINS];

  bool allowed(int pin, Mode mode) {
#if defined(ARDUINO_ARCH_AVR)
    // The Servo library takes Timer1, which is also the PWM on 9 and 10.
    if (mode == omni::MODE_PWM && (pin == 9 || pin == 10) && servoCount()) return false;
    if (mode == omni::MODE_SERVO && (modes[9] == omni::MODE_PWM || modes[10] == omni::MODE_PWM)) return false;
    // A tone holds Timer2, the PWM of 3 and 11.
    if (mode == omni::MODE_PWM && (pin == 3 || pin == 11) && toneToggle) return false;
#else
    (void)pin;
    (void)mode;
#endif
    return true;
  }
  // Returns false when no PWM or servo channel is free.
  bool apply(int pin, Mode mode, int level) {
    switch (mode) {
      case omni::MODE_IN: pinMode(pin, INPUT); return true;
      case omni::MODE_IN_PULLUP: pinMode(pin, INPUT_PULLUP); return true;
      case omni::MODE_OUT:
        presetLevel(pin, level);
        pinMode(pin, OUTPUT);
        return true;
      case omni::MODE_PWM:
#if defined(ARDUINO_ARCH_ESP32)
        if (!ledcAttach(pin, PWM_HZ, PWM_BITS)) return false;
        ledcWrite(pin, 0);
#else
        pinMode(pin, OUTPUT);
        analogWrite(pin, 0);
#endif
        return true;
      case omni::MODE_SERVO:
#if defined(ARDUINO_ARCH_ESP32)
        return ledcAttach(pin, 50, SERVO_BITS);
#else
        return attachServo(pin);
#endif
      default: pinMode(pin, INPUT); return true;  // MODE_ADC, and MODE_NONE releases the pin
    }
  }
  // next is the mode that follows. A pin going from PWM to an output goes
  // straight to its preset level, not through a low on the way.
  void release(int pin, Mode next) {
#if defined(ARDUINO_ARCH_ESP32)
    (void)next;
    if (modes[pin] == omni::MODE_PWM || modes[pin] == omni::MODE_SERVO) ledcDetach(pin);
#else
    if (modes[pin] == omni::MODE_PWM && next != omni::MODE_OUT) analogWrite(pin, 0);
    int slot = servoSlot(pin);
    if (slot >= 0) {
      servos[slot].detach();
      servoPins[slot] = -1;
    }
#endif
  }
#if !defined(ARDUINO_ARCH_ESP32)
  static int servoSlot(int pin) {
    for (int i = 0; i < SERVO_SLOTS; i++) {
      if (servoPins[i] == pin) return i;
    }
    return -1;
  }
  static bool attachServo(int pin) {
    int slot = servoSlot(-1);
    if (slot < 0) return false;
    servos[slot].attach(pin);
    if (!servos[slot].attached()) return false;
    servoPins[slot] = (int8_t)pin;
    return true;
  }
#endif
#if defined(ARDUINO_ARCH_AVR)
  static int servoCount() {
    int n = 0;
    for (int i = 0; i < SERVO_SLOTS; i++) n += servoPins[i] >= 0;
    return n;
  }
  // Servo.detach leaves Timer1 set up for servos; put back what Arduino's
  // init() sets, so analogWrite on 9 and 10 works again.
  static void restoreTimer1() {
    TIMSK1 &= ~_BV(OCIE1A);
    TCCR1A = _BV(WGM10);
    TCCR1B = _BV(CS11) | _BV(CS10);
  }
#endif
};

// ---------------------------------------------------------------- outputs

#if OMNI_WIFI
static void flushSerial() {
  Serial.flush();
#if OMNI_SERIALS == 2
  Serial0.flush();
#endif
}
#endif

class SerialOut : public omni::Out {
 public:
  void write(const char* text) override {
    Serial.print(text);
#if OMNI_SERIALS == 2
    Serial0.print(text);
#endif
  }
};

#if OMNI_WIFI
#if defined(ARDUINO_ARCH_ESP32)
// NetworkUDP sends at most 1460 bytes per datagram and puts the rest in a
// second one, which would cut a long describe in two. This socket sends each
// line as one datagram and lets lwIP fragment it.
class BoardUdp {
 public:
  void begin(uint16_t port) {
    stop();
    fd_ = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd_ < 0) return;
    int yes = 1;
    setsockopt(fd_, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    setsockopt(fd_, SOL_SOCKET, SO_BROADCAST, &yes, sizeof(yes));
    struct sockaddr_in addr = {};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    addr.sin_addr.s_addr = INADDR_ANY;
    if (bind(fd_, (struct sockaddr*)&addr, sizeof(addr)) != 0) return stop();
    fcntl(fd_, F_SETFL, O_NONBLOCK);
  }
  void stop() {
    if (fd_ >= 0) close(fd_);
    fd_ = -1;
  }
  // Returns the datagram's length, or 0 when none is waiting.
  int receive(char* buf, int size, IPAddress& ip, uint16_t& port) {
    if (fd_ < 0) return 0;
    struct sockaddr_in from = {};
    socklen_t fromLen = sizeof(from);
    int n = recvfrom(fd_, buf, size, MSG_DONTWAIT, (struct sockaddr*)&from, &fromLen);
    if (n <= 0 || from.sin_family != AF_INET) return 0;
    ip = IPAddress(from.sin_addr.s_addr);
    port = ntohs(from.sin_port);
    return n;
  }
  void send(const IPAddress& ip, uint16_t port, const char* data, size_t len) {
    if (fd_ < 0) return;
    struct sockaddr_in to = {};
    to.sin_family = AF_INET;
    to.sin_port = htons(port);
    to.sin_addr.s_addr = (uint32_t)ip;
    sendto(fd_, data, len, 0, (struct sockaddr*)&to, sizeof(to));
  }

 private:
  int fd_ = -1;
};
#else
class BoardUdp {
 public:
  void begin(uint16_t port) { udp_.begin(port); }
  void stop() { udp_.stop(); }
  int receive(char* buf, int size, IPAddress& ip, uint16_t& port) {
    if (udp_.parsePacket() <= 0) return 0;
    int n = udp_.read((uint8_t*)buf, size);
    ip = udp_.remoteIP();
    port = udp_.remotePort();
    return n > 0 ? n : 0;
  }
  void send(const IPAddress& ip, uint16_t port, const char* data, size_t len) {
    if (!udp_.beginPacket(ip, port)) return;
    udp_.write((const uint8_t*)data, len);
    udp_.endPacket();
  }

 private:
  WiFiUDP udp_;
};
#endif

static BoardUdp udp;

// Collects one line, then sends it as one datagram. Only one is written at a
// time, so they share the buffer; a describe with every pin set is about 2.4 KB.
static char udpLine[3072];

class UdpOut : public omni::Out {
 public:
  IPAddress ip;
  uint16_t port = 0;
  void write(const char* text) override {
    size_t n = strlen(text);
    if (len_ + n < sizeof(udpLine)) {
      memcpy(udpLine + len_, text, n);
      len_ += n;
    } else {
      overflow_ = true;
    }
  }
  void end() override {
    if (port && len_ && !overflow_) udp.send(ip, port, udpLine, len_);
    len_ = 0;
    overflow_ = false;
  }

 private:
  size_t len_ = 0;
  bool overflow_ = false;
};

// The hosts that get events. A hub sends describe on every hello, so one
// that missed three hellos is gone.
static const int MAX_PEERS = 3;
static const unsigned long PEER_TTL_MS = 3 * HELLO_EVERY_MS;

struct Peer {
  IPAddress ip;
  uint16_t port;  // 0 when the slot is free
  unsigned long seen;
};

static Peer peers[MAX_PEERS];

static void addPeer(IPAddress ip, uint16_t port) {
  Peer* slot = 0;
  for (int i = 0; i < MAX_PEERS; i++) {
    Peer& p = peers[i];
    if (p.port == port && p.ip == ip) {
      slot = &p;
      break;
    }
    if (!slot || !p.port || (slot->port && p.seen < slot->seen)) slot = &p;
  }
  slot->ip = ip;
  slot->port = port;
  slot->seen = millis();
}

static bool onSubnet(IPAddress ip) {
  IPAddress local = WiFi.localIP();
  IPAddress mask = WiFi.subnetMask();
  for (int i = 0; i < 4; i++) {
    if ((ip[i] & mask[i]) != (local[i] & mask[i])) return false;
  }
  return true;
}
#endif

// Events stream to serial and go to every peer as one datagram each, so the
// line is kept until it ends.
class EventOut : public omni::Out {
 public:
  void write(const char* text) override {
    serial.write(text);
#if OMNI_WIFI
    size_t n = strlen(text);
    if (len + n < sizeof(buf)) {
      memcpy(buf + len, text, n);
      len += n;
    } else {
      overflow = true;
    }
#endif
  }
  void end() override {
#if OMNI_WIFI
    unsigned long now = millis();
    for (int i = 0; i < MAX_PEERS; i++) {
      Peer& p = peers[i];
      if (!p.port) continue;
      if (now - p.seen > PEER_TTL_MS) {
        p.port = 0;
        continue;
      }
      if (!overflow) udp.send(p.ip, p.port, buf, len);
    }
    len = 0;
    overflow = false;
#endif
  }
  SerialOut serial;

 private:
#if OMNI_WIFI
  // A raw IR code is the longest event, up to 200 durations.
  char buf[1400];
  size_t len = 0;
  bool overflow = false;
#endif
};

// ---------------------------------------------------------------- setup commands

static BoardHal hal;
static omni::Core core("omniflow", OMNI_FW, OMNI_BOARD, hal);
static SerialOut serialOut;
static EventOut events;
#if OMNI_WIFI
static omni::Link netLink(HELLO_EVERY_MS);
static bool mdnsStarted = false;

static void stopMdns() {
  if (mdnsStarted) MDNS.end();
  mdnsStarted = false;
}

// Ends the old responder first: ESP32's MDNS.begin fails while one runs, and
// LEAmDNS keeps the old host name's services.
static void startMdns() {
  stopMdns();
  mdnsStarted = MDNS.begin(settings.node);
  if (mdnsStarted) MDNS.addService("omniflow", "udp", UDP_PORT);
}
#endif

#if defined(ARDUINO_RASPBERRY_PI_PICO_W)
// A Pico W join that fails is not retried by its core, so the sketch retries,
// backing off from 30 s to 5 min.
static const unsigned long WIFI_RETRY_FIRST_MS = 30000;
static const unsigned long WIFI_RETRY_MAX_MS = 300000;
static unsigned long wifiRetryMs = WIFI_RETRY_FIRST_MS;
static unsigned long wifiTriedAt = 0;
#endif

static void defaultNodeName() {
  if (settings.node[0]) return;
#if OMNI_WIFI
  uint8_t mac[6] = {0};
#if defined(ARDUINO_ARCH_ESP32)
  // WiFi.macAddress() writes nothing until the radio has started.
  esp_read_mac(mac, ESP_MAC_WIFI_STA);
#else
  WiFi.macAddress(mac);
#endif
  snprintf(settings.node, sizeof(settings.node), "omni_%s_%02x%02x%02x", OMNI_BOARD.name, mac[3], mac[4], mac[5]);
#else
  snprintf(settings.node, sizeof(settings.node), "omni_%s", OMNI_BOARD.name);
#endif
  saveSettings();
}

static void startWifi() {
#if OMNI_WIFI
  if (!settings.ssid[0]) return;
  stopMdns();
  netLink.reset();
  WiFi.mode(WIFI_STA);
#if defined(ARDUINO_RASPBERRY_PI_PICO_W)
  // begin() also waits for DHCP, for up to 30 s. beginNoBlock skips that wait
  // but is not fully non-blocking: CYW43::begin (lwIP_CYW43 CYW43shim.cpp)
  // still polls until the radio has joined or WiFi's 15 s timeout passes.
  WiFi.beginNoBlock(settings.ssid, settings.password);
  wifiTriedAt = millis();
#else
  WiFi.begin(settings.ssid, settings.password);
#endif
#endif
}

class BoardSetupHal : public omni::SetupHal {
 public:
  void saveSettings() override { ::saveSettings(); }
#if OMNI_WIFI
  void startWifi() override { ::startWifi(); }
  void stopWifi() override {
    stopMdns();
    udp.stop();
    netLink.reset();
    for (int i = 0; i < MAX_PEERS; i++) peers[i].port = 0;
#if defined(ARDUINO_ARCH_ESP32)
    WiFi.disconnect(true, true);  // also erases the network the core keeps
#elif defined(ARDUINO_ARCH_ESP8266)
    WiFi.disconnect(true);
#else
    WiFi.disconnect();
#endif
  }
  bool wifiConnected() override { return WiFi.status() == WL_CONNECTED; }
  void localIp(uint8_t ip[4]) override {
    IPAddress local = WiFi.localIP();
    for (int i = 0; i < 4; i++) ip[i] = local[i];
  }
  int rssi() override { return (int)WiFi.RSSI(); }
  void nodeRenamed() override { netLink.renamed(); }
#endif
#if OMNI_HAS_UPDATE
  // ESP32 and ESP8266 write the image to the app slot they are not running
  // from; the Pico W stages it in LittleFS for its OTA loader, so it needs a
  // filesystem as big as the image (the 1 MB filesystem flash layout).
  bool updateBegin(uint32_t size) override { return Update.begin(size); }
  bool updateWrite(const uint8_t* data, int len) override {
    return Update.write(const_cast<uint8_t*>(data), (size_t)len) == (size_t)len;
  }
  bool updateFinish() override { return Update.end(); }
  void updateAbort() override {
#if defined(ARDUINO_ARCH_ESP32)
    Update.abort();
#else
    // end(false) on an image that is not complete drops it. The core never
    // writes the last chunk of an image that does not match.
    if (!Update.isFinished()) Update.end(false);
#endif
  }
  void restart() override {
    flushSerial();
#if defined(ARDUINO_RASPBERRY_PI_PICO_W)
    rp2040.reboot();
#else
    ESP.restart();
#endif
  }
  uint32_t random32() override {
#if defined(ARDUINO_ARCH_ESP32)
    return esp_random();
#elif defined(ARDUINO_ARCH_ESP8266)
    return ESP.random();
#else
    return rp2040.hwrand32();
#endif
  }
#endif
#if OMNI_HAS_SLEEP
  bool canWakeOn(int pin) override {
#if defined(ARDUINO_ARCH_ESP32)
    // Only the RTC GPIOs wake an ESP32 from deep sleep.
    return esp_sleep_is_valid_wakeup_gpio((gpio_num_t)pin);
#elif defined(ARDUINO_ARCH_ESP8266)
    (void)pin;
    return false;  // only RST wakes it, and its timer needs GPIO16 wired to RST
#else
    return omni::picoWCaps(pin) & omni::CAP_IN;
#endif
  }
  void sleep(uint32_t seconds, int pin, int level) override {
    flushSerial();
#if defined(ARDUINO_ARCH_ESP32)
    esp_sleep_enable_timer_wakeup((uint64_t)seconds * 1000000ULL);
    if (pin >= 0) esp_sleep_enable_ext0_wakeup((gpio_num_t)pin, level);
    esp_deep_sleep_start();
#elif defined(ARDUINO_ARCH_ESP8266)
    (void)pin;
    (void)level;
    // The longest an ESP8266 can sleep is about 3.5 hours; it wakes then
    // and sleeps again.
    uint64_t us = (uint64_t)seconds * 1000000ULL;
    if (us > ESP.deepSleepMax()) us = ESP.deepSleepMax();
    ESP.deepSleep(us);
#else
    // The Pico W core has no deep sleep that wakes on a timer, so the radio
    // goes off, the board waits, and then starts again from reset.
    WiFi.disconnect();
    WiFi.end();
    unsigned long start = millis();
    while (millis() - start < seconds * 1000UL) {
      if (pin >= 0 && digitalRead(pin) == level) break;
      delay(20);
    }
    rp2040.reboot();
#endif
  }
#endif
};

#if OMNI_HAS_UPDATE
// The SHA-256 of the first size bytes of the image the board runs, which
// the host checks after an update.
static void hashRunningImage(uint32_t size, uint8_t out[32]) {
  omni::Sha256 sha;
  static uint8_t buf[512];
#if defined(ARDUINO_ARCH_ESP32)
  const esp_partition_t* running = esp_ota_get_running_partition();
  if (!running || size > running->size) return;
#endif
  for (uint32_t at = 0; at < size; at += sizeof(buf)) {
    uint32_t n = size - at < sizeof(buf) ? size - at : sizeof(buf);
#if defined(ARDUINO_ARCH_ESP32)
    if (esp_partition_read(running, at, buf, n) != ESP_OK) return;
#elif defined(ARDUINO_ARCH_ESP8266)
    if (!ESP.flashRead(at, buf, n)) return;
#else
    memcpy(buf, (const uint8_t*)XIP_BASE + at, n);
#endif
    sha.add(buf, n);
    yield();
  }
  sha.finish(out);
}
#endif

static BoardSetupHal setupHal;
static omni::Setup setupCommands(core, settings, setupHal, UDP_PORT);

// ---------------------------------------------------------------- main loop



void setup() {
#if OMNI_SERIALS == 2
#if ARDUINO_USB_MODE
  // Room for a whole describe, so a host that reads slowly never stalls the loop.
  Serial.setTxBufferSize(4096);
#endif
  Serial0.begin(115200);
#endif
  Serial.begin(115200);
  loadSettings();
  defaultNodeName();
  core.setNode(settings.node);
  core.setPeriphs(settings.periph);  // starts the NFC reader
  core.setExtension(&setupCommands);
#if OMNI_HAS_UPDATE
  if (settings.imageSize) {
    uint8_t image[32];
    memset(image, 0, sizeof(image));
    hashRunningImage(settings.imageSize, image);
    setupCommands.setImage(image);
  }
#endif
#if OMNI_HAS_SLEEP
  setupCommands.started(millis());
#endif
  core.boot(serialOut);
  startWifi();
}

// One line being read from a serial port. (A struct with a member, because
// the sketch builder declares free functions above the types they take.)
struct LineIn {
  char text[omni::LINE_LIMIT];
  size_t len;
  bool tooLong;

  void read(Stream& port) {
    while (port.available()) {
      char c = (char)port.read();
      if (c == '\n') {
        text[len] = 0;
        if (tooLong) {
          core.error(serialOut, -1, OMNI_P("line too long"));
        } else if (len) {
          setupCommands.fromSerial = true;
          core.handleLine(text, serialOut);
          setupCommands.fromSerial = false;
        }
        len = 0;
        tooLong = false;
      } else if (c != '\r') {
        if (len < sizeof(text) - 1) {
          text[len++] = c;
        } else {
          tooLong = true;
        }
      }
    }
  }
};
static LineIn serialLines[OMNI_SERIALS];

static void readSerial() {
  serialLines[0].read(Serial);
#if OMNI_SERIALS == 2
  serialLines[1].read(Serial0);
#endif
}

#if OMNI_WIFI
static void sendHello() {
  IPAddress ip = WiFi.localIP();
  IPAddress mask = WiFi.subnetMask();
  UdpOut hello;
  for (int i = 0; i < 4; i++) hello.ip[i] = ip[i] | (uint8_t)~mask[i];
  hello.port = HELLO_PORT;
  core.hello(hello, UDP_PORT);
}

#if defined(ARDUINO_RASPBERRY_PI_PICO_W)
static void retryWifi() {
  if (!settings.ssid[0]) return;
  if (WiFi.status() == WL_CONNECTED) {
    wifiRetryMs = WIFI_RETRY_FIRST_MS;
    return;
  }
  if (millis() - wifiTriedAt < wifiRetryMs) return;
  wifiRetryMs = wifiRetryMs * 2 > WIFI_RETRY_MAX_MS ? WIFI_RETRY_MAX_MS : wifiRetryMs * 2;
  startWifi();
}
#endif

static void serviceWifi() {
#if defined(ARDUINO_RASPBERRY_PI_PICO_W)
  retryWifi();
#endif
  bool connected = settings.ssid[0] && WiFi.status() == WL_CONNECTED;
  // A join or a rejoin after a drop starts everything again and says hello
  // at once, so a hub does not wait up to 30 s to see the board back.
  uint8_t todo = netLink.update(connected, millis());
  if (todo & omni::Link::START_UDP) {
    udp.begin(UDP_PORT);  // closes the old socket first
    setupCommands.wifiStatus(serialOut, -1);
  }
  if (todo & omni::Link::START_MDNS) startMdns();
  if (todo & omni::Link::HELLO) sendHello();
  if (!connected) return;
#if !defined(ARDUINO_ARCH_ESP32)
  if (mdnsStarted) MDNS.update();
#endif
  static char buf[omni::LINE_LIMIT];
  UdpOut reply;
  int n = udp.receive(buf, sizeof(buf) - 1, reply.ip, reply.port);
  if (n > 0 && onSubnet(reply.ip)) {
    buf[n] = 0;
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r')) buf[--n] = 0;
    // With a key set, only a command signed with it, and newer than the last.
    if (setupCommands.acceptWifi(buf, reply) && core.handleLine(buf, reply)) addPeer(reply.ip, reply.port);
  }
}
#endif

void loop() {
  readSerial();
#if OMNI_WIFI
  serviceWifi();
#endif
  core.poll(events);
}
