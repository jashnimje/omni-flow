// A virtual OmniFlow board: the real protocol core and setup commands with
// simulated pins, for tests that need a board without hardware.
//
//   host_board [--node NAME] [--pty] [--udp PORT] [--hello-to PORT] [--hello-every MS]
//              [--key HEX] [--minute-ms MS]
//
// Serial: commands on stdin, replies and events on stdout. With --pty it opens
// a pseudo-terminal instead and prints the path to open, so the engine talks
// to it exactly as to a USB board; it exits when stdin closes. UDP: listens on
// 127.0.0.1:PORT like a board on Wi-Fi, replies to the sender, and sends
// events to the last three hosts that sent describe in the past 90 s. Hello
// goes to 127.0.0.1:hello-to. --key sets the board's update key, as key.set
// over USB does, and --minute-ms is how long a minute of deep sleep lasts.
//
// Extra test commands: {"cmd":"sim.set","pin":3,"value":1} sets an input, and
// {"cmd":"sim.wifi","connected":false} drops the simulated Wi-Fi link (true
// brings it back, which sends a hello at once, as a board does on a rejoin).
// Every IR frame is reported as {"event":"sim.ir","bits":"0x..."}, every other
// IR send as {"event":"sim.irraw","khz":36,"count":25,"raw":"..."}, and every
// RF send as {"event":"sim.rf","protocol":1,"code":5393,"bits":24,"repeat":10}.
// {"cmd":"sim.nfc","uid":"04a1b2c3d4e5f6","ms":500} holds a tag on the NFC
// reader set with periph.set (either type) for ms milliseconds, or for one
// read without ms. The core reads it like a real tag, so the board reports
// {"event":"nfc.scanned","uid":"04a1b2c3d4e5f6"} once per presentation.
//
// Every sensor type answers on its simulated bus as the real part does:
// {"cmd":"sim.sensor","type":"sht3x","t":2150,"h":4000} sets what it reads, in
// hundredths (t for degrees C, h for percent, lux), and "missing":true takes
// it off the bus. The BME280 reads the datasheet's example, 25.08 C and
// 1006.53 hPa. {"cmd":"sim.rx","which":"ir","raw":"9000,4500,..."} hands the
// core one burst from the IR or RF receiver, and {"cmd":"sim.leds"} answers
// the strip's level and first 8 pixels.
//
// A 16x2 LCD behind a PCF8574 backpack sits on the I2C bus at 0x27, and
// decodes what the board writes to it (host/fake_lcd.h). {"cmd":"sim.lcd"}
// answers what it shows: {"event":"sim.lcd","ready":true,"light":true,
// "l1":"...","l2":"...","tooSoon":0}, each LCD code outside printable ASCII
// as \u00XX (the degree sign is \u00df). "address" moves it, "missing":true
// takes it off the bus, and "power":true starts it again as if just powered.
// Every tone the board plays is reported as
// {"event":"sim.tone","pin":5,"hz":440}, hz 0 when it stops.
//
// An update is written to memory. When the board restarts (after ota.end, or
// after a deep sleep) it starts again from boot with the same settings, and
// reports the SHA-256 of the image the update wrote as the image it runs.
// Wi-Fi joins at once and reports the loopback address, and wifi.status adds
// "passwordLength" so a test can see the password arrived. A node.set that
// changes the name sends a hello under the new name at once.
#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#include <vector>

#include "../omni_core.h"
#include "fake_lcd.h"

using namespace omni;

static int simValue[MAX_PINS];
static Out* irOut = 0;
static Core* simCore = 0;
static bool simWifiUp = true;
static bool udpMode = false;
static Link* simLink = 0;
// The simulated tag on the reader: its UID, and until when it stays.
static uint8_t simUid[NFC_UID_MAX];
static int simUidLen = 0;
static bool simUidOnce = false;
static unsigned long simUidUntil = 0;
static uint8_t simReader = PERIPH_NONE;

static unsigned long monotonicMs() {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (unsigned long)ts.tv_sec * 1000UL + (unsigned long)(ts.tv_nsec / 1000000);
}

// ---------------------------------------------------------------- simulated parts

// What each sensor reads, in hundredths, and whether it is on its bus.
struct SimSensor {
  long t, h, lux;
  bool missing;
};
static SimSensor simSensors[PERIPH_LAST + 1];

static int simLevel = -1;  // the strip's last shown level, -1 for never
static uint8_t simPixels[LED_MAX * 3];

static std::vector<uint16_t> simBursts[2];

static FakeLcd simLcd;
static uint8_t simLcdAddress = 0x27;
static bool simLcdMissing = false;

// The BMP280 datasheet's example (3.12): 25.08 C and 100653.27 Pa, with
// humidity trimming values in the range real parts have.
static const uint16_t BME_T1 = 27504;
static const int16_t BME_T2 = 26435, BME_T3 = -1000;
static const uint16_t BME_P1 = 36477;
static const int16_t BME_P[8] = {-10685, 3024, 2855, 140, -7, 15500, -14600, 6000};
static const uint8_t BME_H1 = 75, BME_H3 = 0;
static const int16_t BME_H2 = 362, BME_H4 = 313, BME_H5 = 50;
static const int8_t BME_H6 = 30;
static const int32_t BME_ADC_T = 519888, BME_ADC_P = 415148, BME_ADC_H = 30000;

static uint8_t bmeRegs[256];
static uint8_t bmePointer = 0;
static uint8_t i2cCommand[128];

static void put16(uint8_t* p, uint16_t v) {
  p[0] = (uint8_t)v;
  p[1] = (uint8_t)(v >> 8);
}

static void setupBme() {
  memset(bmeRegs, 0, sizeof(bmeRegs));
  bmeRegs[0xD0] = 0x60;
  put16(bmeRegs + 0x88, BME_T1);
  put16(bmeRegs + 0x8A, (uint16_t)BME_T2);
  put16(bmeRegs + 0x8C, (uint16_t)BME_T3);
  put16(bmeRegs + 0x8E, BME_P1);
  for (int i = 0; i < 8; i++) put16(bmeRegs + 0x90 + 2 * i, (uint16_t)BME_P[i]);
  bmeRegs[0xA1] = BME_H1;
  put16(bmeRegs + 0xE1, (uint16_t)BME_H2);
  bmeRegs[0xE3] = BME_H3;
  bmeRegs[0xE4] = (uint8_t)(BME_H4 >> 4);
  bmeRegs[0xE5] = (uint8_t)((BME_H4 & 0x0F) | ((BME_H5 & 0x0F) << 4));
  bmeRegs[0xE6] = (uint8_t)(BME_H5 >> 4);
  bmeRegs[0xE7] = (uint8_t)BME_H6;
  uint32_t p = (uint32_t)BME_ADC_P, t = (uint32_t)BME_ADC_T;
  bmeRegs[0xF7] = (uint8_t)(p >> 12), bmeRegs[0xF8] = (uint8_t)(p >> 4), bmeRegs[0xF9] = (uint8_t)((p & 0xF) << 4);
  bmeRegs[0xFA] = (uint8_t)(t >> 12), bmeRegs[0xFB] = (uint8_t)(t >> 4), bmeRegs[0xFC] = (uint8_t)((t & 0xF) << 4);
  bmeRegs[0xFD] = (uint8_t)(BME_ADC_H >> 8), bmeRegs[0xFE] = (uint8_t)BME_ADC_H;
}

// Which simulated part answers at an address.
static PeriphType simAt(uint8_t address) {
  PeriphType types[] = {PERIPH_BME280, PERIPH_SHT3X, PERIPH_AHT20, PERIPH_BH1750};
  for (unsigned i = 0; i < sizeof(types) / sizeof(types[0]); i++) {
    if (simSensors[types[i]].missing) continue;
    Part part = {(uint8_t)types[i], -1, 0, -1};
    if (partAddress(part) == address) return types[i];
  }
  return PERIPH_NONE;
}

static void writeCrc(uint8_t* p) { p[2] = crc8Poly31(p, 2); }

// ---------------------------------------------------------------- hal

class SimHal : public Hal {
 public:
  // Counts from start like a board's millis(), so it wraps the same way.
  unsigned long start = monotonicMs();
  bool setMode(int, Mode, int) override { return true; }
  void writeDigital(int, int) override {}
  int readDigital(int pin) override { return simValue[pin] ? 1 : 0; }
  int readAnalogPercent(int pin) override { return simValue[pin]; }
  void writePwmPercent(int, int) override {}
  void writeServo(int, int) override {}
  bool hasIr() override { return true; }
  void sendIr(uint32_t bits) override {
    if (!irOut) return;
    char buf[96];
    snprintf(buf, sizeof(buf), "{\"node\":\"%s\",\"event\":\"sim.ir\",\"bits\":\"0x%08x\"}\n", simCore->node(), bits);
    irOut->write(buf);
    irOut->end();
  }
  void sendIrRaw(const uint16_t* us, int count, uint16_t khz) override {
    if (!irOut) return;
    char buf[96];
    snprintf(buf, sizeof(buf), "{\"node\":\"%s\",\"event\":\"sim.irraw\",\"khz\":%u,\"count\":%d,\"raw\":\"", simCore->node(),
             khz, count);
    irOut->write(buf);
    for (int i = 0; i < count; i++) {
      snprintf(buf, sizeof(buf), i ? ",%u" : "%u", us[i]);
      irOut->write(buf);
    }
    irOut->write("\"}\n");
    irOut->end();
  }
  bool hasRf() override { return true; }
  void sendRf(const RfProtocol& protocol, uint32_t code, uint8_t bits, uint8_t repeat) override {
    if (!irOut) return;
    char buf[128];
    snprintf(buf, sizeof(buf), "{\"node\":\"%s\",\"event\":\"sim.rf\",\"protocol\":%u,\"code\":%lu,\"bits\":%u,\"repeat\":%u}\n",
             simCore->node(), protocol.number, (unsigned long)code, bits, repeat);
    irOut->write(buf);
    irOut->end();
  }
  void startNfc(uint8_t type, int, int) override {
    simReader = type;
    simUidLen = 0;
  }
  int pollNfc(uint8_t* uid) override {
    if (!simUidLen) return 0;
    if (!simUidOnce && (long)(millis() - simUidUntil) >= 0) {
      simUidLen = 0;
      return 0;
    }
    simUidOnce = false;
    memcpy(uid, simUid, (size_t)simUidLen);
    return simUidLen;
  }
  void applyPeriphs(const Periphs&) override {}
  void i2cBus(bool) override {}
  bool i2cWrite(uint8_t address, const uint8_t* data, int len) override {
    if (address == simLcdAddress && !simLcdMissing) {
      simLcd.write(data, len, millis());
      return true;
    }
    PeriphType type = simAt(address);
    if (type == PERIPH_NONE) return false;
    if (type == PERIPH_BME280 && len >= 1) bmePointer = data[0];
    if (len >= 1) i2cCommand[address & 0x7F] = data[0];
    return true;
  }
  bool i2cRead(uint8_t address, uint8_t* data, int len) override {
    PeriphType type = simAt(address);
    if (type == PERIPH_NONE) return false;
    const SimSensor& s = simSensors[type];
    uint8_t reply[8] = {0};
    if (type == PERIPH_BME280) {
      for (int i = 0; i < len; i++) data[i] = bmeRegs[(uint8_t)(bmePointer + i)];
      return true;
    }
    if (type == PERIPH_SHT3X && len == 6) {
      uint32_t t = (uint32_t)((s.t + 4500) * 65535 / 17500);
      uint32_t h = (uint32_t)(s.h * 65535 / 10000);
      reply[0] = (uint8_t)(t >> 8), reply[1] = (uint8_t)t;
      reply[3] = (uint8_t)(h >> 8), reply[4] = (uint8_t)h;
      writeCrc(reply);
      writeCrc(reply + 3);
    } else if (type == PERIPH_AHT20) {
      reply[0] = 0x18;  // calibrated, not busy
      if (len == 7) {
        uint32_t h = (uint32_t)(((uint64_t)s.h << 20) / 10000);
        uint32_t t = (uint32_t)(((uint64_t)(s.t + 5000) << 20) / 20000);
        reply[1] = (uint8_t)(h >> 12), reply[2] = (uint8_t)(h >> 4);
        reply[3] = (uint8_t)(((h & 0x0F) << 4) | ((t >> 16) & 0x0F));
        reply[4] = (uint8_t)(t >> 8), reply[5] = (uint8_t)t;
        reply[6] = crc8Poly31(reply, 6);
      }
    } else if (type == PERIPH_BH1750 && len == 2) {
      uint32_t raw = (uint32_t)(s.lux * 12 / 1000);
      reply[0] = (uint8_t)(raw >> 8), reply[1] = (uint8_t)raw;
    } else {
      return false;
    }
    memcpy(data, reply, (size_t)len);
    return true;
  }
  bool readDht(int, uint8_t b[5]) override {
    const SimSensor& s = simSensors[PERIPH_DHT22];
    if (s.missing) return false;
    uint16_t h = (uint16_t)(s.h / 10);
    uint16_t t = (uint16_t)((s.t < 0 ? -s.t : s.t) / 10) | (s.t < 0 ? 0x8000 : 0);
    b[0] = (uint8_t)(h >> 8), b[1] = (uint8_t)h, b[2] = (uint8_t)(t >> 8), b[3] = (uint8_t)t;
    b[4] = (uint8_t)(b[0] + b[1] + b[2] + b[3]);
    return true;
  }
  // A DS18B20 on the wire: Skip ROM, then Convert T or Read Scratchpad.
  bool oneWireReset(int) override {
    oneWireStep_ = 0;
    return !simSensors[PERIPH_DS18B20].missing;
  }
  void oneWireWrite(int, uint8_t value) override {
    if (value == 0xBE) {
      int16_t raw = (int16_t)(simSensors[PERIPH_DS18B20].t * 16 / 100);
      uint8_t s[9] = {(uint8_t)raw, (uint8_t)((uint16_t)raw >> 8), 0x4B, 0x46, 0x7F, 0xFF, 0x0C, 0x10, 0};
      s[8] = crc8OneWire(s, 8);
      memcpy(scratch_, s, sizeof(s));
      oneWireStep_ = 1;
      readAt_ = 0;
    }
  }
  uint8_t oneWireRead(int) override { return oneWireStep_ == 1 && readAt_ < 9 ? scratch_[readAt_++] : 0xFF; }
  void ledSet(int index, uint8_t r, uint8_t g, uint8_t b) override {
    if (index < 0 || index >= LED_MAX) return;
    simPixels[3 * index] = r, simPixels[3 * index + 1] = g, simPixels[3 * index + 2] = b;
  }
  void ledShow(uint8_t level) override { simLevel = level; }
  bool tone(int pin, uint16_t hz) override {
    if (!irOut) return true;
    char buf[96];
    snprintf(buf, sizeof(buf), "{\"node\":\"%s\",\"event\":\"sim.tone\",\"pin\":%d,\"hz\":%u}\n", simCore->node(), pin, hz);
    irOut->write(buf);
    irOut->end();
    return true;
  }
  int takeRx(Rx which, uint16_t* us, int max) override {
    std::vector<uint16_t>& burst = simBursts[which];
    if (burst.empty()) return 0;
    int n = (int)burst.size() > max ? 0 : (int)burst.size();
    for (int i = 0; i < n; i++) us[i] = burst[i];
    burst.clear();
    return n;
  }
  unsigned long millis() override { return monotonicMs() - start; }

 private:
  int oneWireStep_ = 0;
  int readAt_ = 0;
  uint8_t scratch_[9];
};

static int hexDigit(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

// Reads hex, with any ':' between bytes ignored. Returns the byte count, or
// 0 unless it is a type A UID length (4, 7 or 10).
static int parseUid(const char* text, uint8_t* uid) {
  int n = 0;
  for (const char* p = text; *p;) {
    if (*p == ':') {
      p++;
      continue;
    }
    int hi = hexDigit(p[0]);
    int lo = hi < 0 ? -1 : hexDigit(p[1]);
    if (lo < 0 || n == NFC_UID_MAX) return 0;
    uid[n++] = (uint8_t)(hi * 16 + lo);
    p += 2;
  }
  return n == 4 || n == 7 || n == 10 ? n : 0;
}

static Settings settings;
// The image the last update wrote, and whether the board is to restart.
static std::vector<uint8_t> writing;
static std::vector<uint8_t> running;
static bool restartNow = false;
static unsigned long minuteMs = 60000;
static unsigned long sleepFor = 0;  // ms of simulated deep sleep asked for

class SimSetupHal : public SetupHal {
 public:
  void saveSettings() override {}
  void startWifi() override {}
  void stopWifi() override {}
  bool wifiConnected() override { return udpMode ? simWifiUp : settings.ssid[0] != 0; }
  void localIp(uint8_t ip[4]) override {
    ip[0] = 127;
    ip[1] = 0;
    ip[2] = 0;
    ip[3] = 1;
  }
  int rssi() override { return -50; }
  void nodeRenamed() override {
    if (simLink) simLink->renamed();
  }
  void statusExtra(Out& out) override {
    char buf[32];
    snprintf(buf, sizeof(buf), ",\"passwordLength\":%d", (int)strlen(settings.password));
    out.write(buf);
  }
  // Room for 4 MB, the size of the largest board's flash.
  bool updateBegin(uint32_t size) override {
    if (size > 4u * 1024 * 1024) return false;
    writing.clear();
    writing.reserve(size);
    return true;
  }
  bool updateWrite(const uint8_t* data, int len) override {
    writing.insert(writing.end(), data, data + len);
    return true;
  }
  bool updateFinish() override {
    running = writing;
    return true;
  }
  void updateAbort() override { writing.clear(); }
  void restart() override { restartNow = true; }
  uint32_t random32() override { return ((uint32_t)rand() << 16) ^ (uint32_t)rand(); }
  bool canWakeOn(int pin) override { return pin >= 0 && pin < 16; }
  void sleep(uint32_t seconds, int, int) override {
    sleepFor = (unsigned long)((uint64_t)seconds * minuteMs / 60);
    if (!sleepFor) sleepFor = 1;
  }
};

class FdOut : public Out {
 public:
  int fd = STDOUT_FILENO;
  void write(const char* text) override {
    size_t n = strlen(text);
    while (n) {
      ssize_t w = ::write(fd, text, n);
      if (w <= 0) return;
      text += w;
      n -= (size_t)w;
    }
  }
};

// Opens a pseudo-terminal in raw mode and returns the master side. The slave
// stays open here too, so the master never reads EOF between test clients.
static int openPty() {
  int master = posix_openpt(O_RDWR | O_NOCTTY);
  if (master < 0 || grantpt(master) != 0 || unlockpt(master) != 0) return -1;
  const char* name = ptsname(master);
  int slave = open(name, O_RDWR | O_NOCTTY);
  if (slave < 0) return -1;
  struct termios t;
  tcgetattr(slave, &t);
  cfmakeraw(&t);
  tcsetattr(slave, TCSANOW, &t);
  printf("%s\n", name);
  fflush(stdout);
  return master;
}

// Collects one line, then sends it as one datagram.
class UdpOut : public Out {
 public:
  int fd = -1;
  sockaddr_in to{};
  bool set = false;
  char buf[3072];
  size_t len = 0;
  void write(const char* text) override {
    size_t n = strlen(text);
    if (len + n < sizeof(buf)) {
      memcpy(buf + len, text, n);
      len += n;
    }
  }
  void sendTo(const sockaddr_in& addr) {
    if (fd >= 0 && len) sendto(fd, buf, len, 0, (const sockaddr*)&addr, sizeof(addr));
  }
  void end() override {
    if (set) sendTo(to);
    len = 0;
  }
};

// The hosts that get events, like the firmware's peer table.
static const int MAX_PEERS = 3;
static const unsigned long PEER_TTL_MS = 90000;

struct Peer {
  sockaddr_in addr;
  unsigned long seen;
  bool used;
};

static Peer peers[MAX_PEERS];

static void addPeer(const sockaddr_in& from, unsigned long now) {
  Peer* slot = 0;
  for (int i = 0; i < MAX_PEERS; i++) {
    Peer& p = peers[i];
    bool same = p.used && p.addr.sin_addr.s_addr == from.sin_addr.s_addr && p.addr.sin_port == from.sin_port;
    if (same) {
      slot = &p;
      break;
    }
    if (!slot || !p.used || (slot->used && p.seen < slot->seen)) slot = &p;
  }
  slot->addr = from;
  slot->seen = now;
  slot->used = true;
}

// Sends every line to serial and to every live peer.
class EventOut : public Out {
 public:
  EventOut(Out& serial, UdpOut& udp, Hal& hal) : serial_(serial), udp_(udp), hal_(hal) {}
  void write(const char* text) override {
    serial_.write(text);
    udp_.write(text);
  }
  void end() override {
    serial_.end();
    unsigned long now = hal_.millis();
    for (int i = 0; i < MAX_PEERS; i++) {
      if (!peers[i].used) continue;
      if (now - peers[i].seen > PEER_TTL_MS) {
        peers[i].used = false;
        continue;
      }
      udp_.sendTo(peers[i].addr);
    }
    udp_.len = 0;
  }

 private:
  Out& serial_;
  UdpOut& udp_;
  Hal& hal_;
};

static void simAck(Out& out, long id) {
  char buf[96];
  if (id >= 0) {
    snprintf(buf, sizeof(buf), "{\"node\":\"%s\",\"event\":\"sim.ack\",\"id\":%ld}\n", simCore->node(), id);
  } else {
    snprintf(buf, sizeof(buf), "{\"node\":\"%s\",\"event\":\"sim.ack\"}\n", simCore->node());
  }
  out.write(buf);
  out.end();
}

static bool simNfc(const Args& args, Out& out, unsigned long now) {
  long id = -1, ms = 0;
  args.num("id", &id);
  args.num("ms", &ms);
  uint8_t uid[NFC_UID_MAX];
  const char* text = args.str("uid");
  int n = text ? parseUid(text, uid) : 0;
  if (simReader == PERIPH_NONE) {
    simCore->error(out, id, "no NFC reader is set, send periph.set first");
  } else if (!n) {
    simCore->error(out, id, "uid is 4, 7 or 10 bytes of hex");
  } else if (ms < 0 || ms > 600000) {
    simCore->error(out, id, "ms is 0 to 600000");
  } else {
    memcpy(simUid, uid, (size_t)n);
    simUidLen = n;
    simUidOnce = true;
    simUidUntil = now + (unsigned long)ms;
    simAck(out, id);
  }
  return true;
}

static void simSensor(const Args& args, Out& out, long id) {
  const char* name = args.str("type");
  PeriphType type = name ? periphFromName(name) : PERIPH_NONE;
  if (!isSensor(type)) return simCore->error(out, id, "type is a sensor type");
  SimSensor& s = simSensors[type];
  args.num("t", &s.t);
  args.num("h", &s.h);
  args.num("lux", &s.lux);
  long missing = 0;
  if (args.num("missing", &missing)) s.missing = missing != 0;
  simAck(out, id);
}

static void simRx(const Args& args, Out& out, long id) {
  const char* which = args.str("which");
  int len = 0;
  const char* raw = args.longStr("raw", &len);
  if (!raw && (raw = args.str("raw"))) len = (int)strlen(raw);
  if (!which || (strcmp(which, "ir") && strcmp(which, "rf")) || !raw) {
    return simCore->error(out, id, "needs which (ir or rf) and raw");
  }
  std::vector<uint16_t>& burst = simBursts[strcmp(which, "ir") ? RX_RF : RX_IR];
  burst.clear();
  for (const char* p = raw; p < raw + len;) {
    char* end;
    burst.push_back((uint16_t)strtol(p, &end, 10));
    p = *end == ',' ? end + 1 : raw + len;
  }
  simAck(out, id);
}

static void simLeds(Out& out, long id) {
  char buf[160];
  int n = snprintf(buf, sizeof(buf), "{\"node\":\"%s\",\"event\":\"sim.leds\",\"level\":%d,\"pixels\":\"", simCore->node(),
                   simLevel);
  for (int i = 0; i < 8; i++) {
    n += snprintf(buf + n, sizeof(buf) - (size_t)n, "%s%02x%02x%02x", i ? "," : "", simPixels[3 * i], simPixels[3 * i + 1],
                  simPixels[3 * i + 2]);
  }
  out.write(buf);
  out.write("\"");
  if (id >= 0) {
    snprintf(buf, sizeof(buf), ",\"id\":%ld", id);
    out.write(buf);
  }
  out.write("}\n");
  out.end();
}

// One LCD line as JSON text: printable ASCII as it is, every other code
// as \u00XX.
static void writeLcdLine(Out& out, const std::string& line) {
  out.write("\"");
  for (unsigned char c : line) {
    char buf[8];
    if (c >= 0x20 && c < 0x7F && c != '"' && c != '\\') {
      buf[0] = (char)c;
      buf[1] = 0;
    } else {
      snprintf(buf, sizeof(buf), "\\u%04x", c);
    }
    out.write(buf);
  }
  out.write("\"");
}

static void simLcdCommand(const Args& args, Out& out, long id) {
  long value;
  if (args.num("address", &value)) simLcdAddress = (uint8_t)value;
  if (args.num("missing", &value)) simLcdMissing = value != 0;
  if (args.num("power", &value) && value) simLcd.reset();
  char buf[128];
  snprintf(buf, sizeof(buf), "{\"node\":\"%s\",\"event\":\"sim.lcd\",\"ready\":%s,\"light\":%s,\"l1\":", simCore->node(),
           simLcd.ready() ? "true" : "false", simLcd.light ? "true" : "false");
  out.write(buf);
  writeLcdLine(out, simLcd.line(0));
  out.write(",\"l2\":");
  writeLcdLine(out, simLcd.line(1));
  snprintf(buf, sizeof(buf), ",\"tooSoon\":%d", simLcd.tooSoon);
  out.write(buf);
  if (id >= 0) {
    snprintf(buf, sizeof(buf), ",\"id\":%ld", id);
    out.write(buf);
  }
  out.write("}\n");
  out.end();
}

static bool simCommand(const char* line, Out& out, unsigned long now) {
  if (!strstr(line, "\"sim.")) return false;
  Args args;
  if (parseArgs(line, args)) return false;
  const char* cmd = args.str("cmd");
  if (!cmd || strncmp(cmd, "sim.", 4) != 0) return false;
  long id = -1;
  args.num("id", &id);
  if (!strcmp(cmd, "sim.nfc")) return simNfc(args, out, now);
  if (!strcmp(cmd, "sim.sensor")) {
    simSensor(args, out, id);
  } else if (!strcmp(cmd, "sim.rx")) {
    simRx(args, out, id);
  } else if (!strcmp(cmd, "sim.leds")) {
    simLeds(out, id);
  } else if (!strcmp(cmd, "sim.lcd")) {
    simLcdCommand(args, out, id);
  } else if (!strcmp(cmd, "sim.wifi")) {
    long connected = 1;
    args.num("connected", &connected);
    simWifiUp = connected != 0;
    simAck(out, id);
  } else if (!strcmp(cmd, "sim.set")) {
    long pin = -1, value = 0;
    args.num("pin", &pin);
    args.num("value", &value);
    if (pin >= 0 && pin < MAX_PINS) simValue[pin] = (int)value;
    simAck(out, id);
  } else {
    return false;
  }
  return true;
}

// What stays across a restart: the links, and the settings in flash.
struct Links {
  int serialIn;
  FdOut serial;
  bool usePty;
  int udpFd;
  int udpPort;
  int helloTo;
  int helloEvery;
};

// Reads what came in while the board slept, which a sleeping board never sees.
static bool drainWhileAsleep(Links& io, unsigned long ms) {
  unsigned long until = monotonicMs() + ms;
  while ((long)(until - monotonicMs()) > 0) {
    pollfd fds[3] = {{io.serialIn, POLLIN, 0}, {io.udpFd, POLLIN, 0}, {io.usePty ? STDIN_FILENO : -1, POLLIN, 0}};
    int n = poll(fds, 3, 10);
    char chunk[1024];
    if (n > 0 && (fds[2].revents & (POLLIN | POLLHUP)) && read(STDIN_FILENO, chunk, 1) <= 0) return false;
    if (n > 0 && (fds[0].revents & (POLLIN | POLLHUP))) {
      ssize_t got = read(io.serialIn, chunk, sizeof(chunk));
      if (got <= 0 && !io.usePty) return false;
    }
    if (n > 0 && io.udpFd >= 0 && (fds[1].revents & POLLIN)) recv(io.udpFd, chunk, sizeof(chunk), 0);
  }
  return true;
}

// Runs the board from boot until it restarts. Returns false when the test
// closed stdin.
static bool runBoard(Links& io) {
  SimHal hal;
  Core core(settings.node, "omniflow-node/2 host", BOARD_HOST, hal);
  SimSetupHal setupHal;
  Setup setup(core, settings, setupHal, io.udpPort);
  simCore = &core;
  core.setExtension(&setup);
  core.setPeriphs(settings.periph);
  if (settings.imageSize && running.size() == settings.imageSize) {
    Sha256 sha;
    uint8_t hash[32];
    sha.add(running.data(), (uint32_t)running.size());
    sha.finish(hash);
    setup.setImage(hash);
  }
  setup.started(hal.millis());
  for (int i = 0; i < MAX_PEERS; i++) peers[i].used = false;
  UdpOut udp;
  udp.fd = io.udpFd;
  EventOut events(io.serial, udp, hal);
  irOut = &events;
  UdpOut hello;
  if (io.helloTo && io.udpFd >= 0) {
    hello.fd = io.udpFd;
    hello.to.sin_family = AF_INET;
    hello.to.sin_port = htons(io.helloTo);
    hello.to.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    hello.set = true;
  }

  core.boot(io.serial);
  Link link((unsigned long)io.helloEvery);
  simLink = &link;
  // The same line limit as the firmware on a Wi-Fi board.
  static char line[LINE_LIMIT];
  size_t lineLen = 0;
  bool lineTooLong = false;
  while (true) {
    pollfd fds[3] = {{io.serialIn, POLLIN, 0}, {io.udpFd, POLLIN, 0}, {io.usePty ? STDIN_FILENO : -1, POLLIN, 0}};
    int n = poll(fds, 3, 10);
    if (n > 0 && (fds[2].revents & (POLLIN | POLLHUP))) {
      char c;
      if (read(STDIN_FILENO, &c, 1) <= 0) return false;  // the test closed stdin
    }
    if (n > 0 && (fds[0].revents & (POLLIN | POLLHUP))) {
      char chunk[256];
      ssize_t got = read(io.serialIn, chunk, sizeof(chunk));
      if (got <= 0 && !io.usePty) return false;  // stdin closed: the test is done
      for (ssize_t k = 0; k < got; k++) {
        char c = chunk[k];
        if (c == '\n') {
          line[lineLen] = 0;
          if (lineTooLong) {
            core.error(io.serial, -1, "line too long");
          } else if (lineLen && !simCommand(line, io.serial, hal.millis())) {
            setup.fromSerial = true;
            core.handleLine(line, io.serial);
            setup.fromSerial = false;
          }
          lineLen = 0;
          lineTooLong = false;
        } else if (c != '\r') {
          if (lineLen < sizeof(line) - 1) {
            line[lineLen++] = c;
          } else {
            lineTooLong = true;
          }
        }
      }
    }
    if (io.udpFd >= 0 && n > 0 && (fds[1].revents & POLLIN)) {
      static char buf[sizeof(line)];
      sockaddr_in from{};
      socklen_t fromLen = sizeof(from);
      ssize_t got = recvfrom(io.udpFd, buf, sizeof(buf) - 1, 0, (sockaddr*)&from, &fromLen);
      if (got > 0) {
        buf[got] = 0;
        UdpOut reply;
        reply.fd = io.udpFd;
        reply.to = from;
        reply.set = true;
        if (!simCommand(buf, reply, hal.millis()) && setup.acceptWifi(buf, reply) && core.handleLine(buf, reply)) {
          addPeer(from, hal.millis());
        }
      }
    }
    // The first update is the join, which says hello at once.
    if ((link.update(simWifiUp, hal.millis()) & Link::HELLO) && hello.set) core.hello(hello, io.udpPort);
    core.poll(events);
    if (restartNow) {
      restartNow = false;
      return true;
    }
    if (sleepFor) {
      unsigned long ms = sleepFor;
      sleepFor = 0;
      return drainWhileAsleep(io, ms);
    }
  }
}

int main(int argc, char** argv) {
  Links io;
  io.udpPort = 0;
  io.helloTo = 0;
  io.helloEvery = 30000;
  io.usePty = false;
  io.udpFd = -1;
  const char* node = "host_board";
  const char* key = 0;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "--pty")) {
      io.usePty = true;
      continue;
    }
    if (i + 1 >= argc) break;
    if (!strcmp(argv[i], "--node")) node = argv[i + 1];
    if (!strcmp(argv[i], "--udp")) io.udpPort = atoi(argv[i + 1]);
    if (!strcmp(argv[i], "--hello-to")) io.helloTo = atoi(argv[i + 1]);
    if (!strcmp(argv[i], "--hello-every")) io.helloEvery = atoi(argv[i + 1]);
    if (!strcmp(argv[i], "--key")) key = argv[i + 1];
    if (!strcmp(argv[i], "--minute-ms")) minuteMs = (unsigned long)atol(argv[i + 1]);
    i++;
  }
  srand((unsigned)time(0) ^ (unsigned)getpid());
  settings.periph = noPeriphs();
  settings.sleep.awakeS = 15;
  snprintf(settings.node, sizeof(settings.node), "%s", node);
  if (key && strlen(key) == 64 && fromHex(key, settings.key, 32)) settings.hasKey = 1;
  setupBme();
  io.serialIn = STDIN_FILENO;
  if (io.usePty) {
    io.serialIn = openPty();
    if (io.serialIn < 0) {
      perror("pty");
      return 1;
    }
    io.serial.fd = io.serialIn;
  }
  if (io.udpPort) {
    udpMode = true;
    io.udpFd = socket(AF_INET, SOCK_DGRAM, 0);
    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(io.udpPort);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(io.udpFd, (sockaddr*)&addr, sizeof(addr)) != 0) {
      perror("bind");
      return 1;
    }
  }
  while (runBoard(io)) {
  }
  return 0;
}
