// Unit tests for the protocol core, built and run natively:
//   c++ -std=c++11 -Wall -Wextra -Werror -o /tmp/core_test host/core_test.cpp omni_core.cpp && /tmp/core_test
// Add -DOMNI_SMALL to run them with the Uno's limits.
#include <stdio.h>
#include <string.h>

#include <algorithm>
#include <string>
#include <vector>

#include "../omni_core.h"
#include "fake_lcd.h"

using namespace omni;

static int failures = 0;
#define CHECK(cond)                                              \
  do {                                                           \
    if (!(cond)) {                                               \
      printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond);     \
      failures++;                                                \
    }                                                            \
  } while (0)

class FakeHal : public Hal {
 public:
  int digital[MAX_PINS] = {0};
  int analog[MAX_PINS] = {0};
  int pwm[MAX_PINS] = {0};
  int servo[MAX_PINS] = {0};
  Mode modes[MAX_PINS] = {MODE_NONE};
  std::vector<uint32_t> ir;
  struct RfSend {
    RfProtocol protocol;
    uint32_t code;
    uint8_t bits, repeat;
  };
  std::vector<RfSend> rf;
  // Every level each output pin was driven at, in order, from the moment it
  // became an output.
  std::vector<int> levels[MAX_PINS];
  unsigned long now = 1000;
  // Set to act like a board with no free PWM or servo channel.
  bool refuse = false;
  bool setMode(int pin, Mode mode, int level) override {
    if (refuse) return false;
    modes[pin] = mode;
    if (mode == MODE_OUT) {
      digital[pin] = level;
      levels[pin].push_back(level);
    }
    return true;
  }
  void writeDigital(int pin, int value) override {
    digital[pin] = value;
    levels[pin].push_back(value);
  }
  int readDigital(int pin) override { return digital[pin]; }
  int readAnalogPercent(int pin) override { return analog[pin]; }
  void writePwmPercent(int pin, int percent) override { pwm[pin] = percent; }
  void writeServo(int pin, int degrees) override { servo[pin] = degrees; }
  void sendIr(uint32_t bits) override { ir.push_back(bits); }
  bool hasIr() override { return true; }
  void sendRf(const RfProtocol& protocol, uint32_t code, uint8_t bits, uint8_t repeat) override {
    rf.push_back({protocol, code, bits, repeat});
  }
  bool hasRf() override { return rfPresent; }
  bool rfPresent = true;
  // The reader the core started last, and what each read returns: busyReads
  // reads still going, then the tag in nfcUid (none when empty).
  int nfcType = -1, nfcSs = -2, nfcRst = -2, nfcStarts = 0, nfcReads = 0, busyReads = 0;
  std::vector<uint8_t> nfcUid;
  void startNfc(uint8_t type, int ss, int rst) override {
    nfcType = type;
    nfcSs = ss;
    nfcRst = rst;
    nfcStarts++;
  }
  int pollNfc(uint8_t* uid) override {
    nfcReads++;
    if (busyReads) {
      busyReads--;
      return -1;
    }
    for (size_t i = 0; i < nfcUid.size(); i++) uid[i] = nfcUid[i];
    return (int)nfcUid.size();
  }
  // Sensors: a DHT22 that answers dht, a 1-Wire part that answers each read
  // from wire, and I2C parts at the addresses in i2c, which answer reads
  // from replies[address] and record every write.
  bool dhtOk = true;
  uint8_t dht[5] = {0};
  int dhtReads = 0;
  bool wirePresent = true;
  std::vector<uint8_t> wire;
  std::vector<uint8_t> wireWrites;
  bool oneWireReset(int) override { return wirePresent; }
  void oneWireWrite(int, uint8_t v) override { wireWrites.push_back(v); }
  uint8_t oneWireRead(int) override {
    if (wire.empty()) return 0xFF;
    uint8_t v = wire.front();
    wire.erase(wire.begin());
    return v;
  }
  bool readDht(int, uint8_t b[5]) override {
    dhtReads++;
    memcpy(b, dht, 5);
    return dhtOk;
  }
  // Every tone call, as pin and hz; toneOk false acts like a board with no
  // timer free for one.
  struct ToneCall {
    int pin, hz;
    unsigned long at;
  };
  std::vector<ToneCall> tones;
  bool toneOk = true;
  bool tone(int pin, uint16_t hz) override {
    tones.push_back({pin, (int)hz, now});
    return toneOk || !hz;
  }
#if OMNI_HAS_I2C
  bool busOn = false;
  std::vector<uint8_t> i2c;
  std::vector<uint8_t> replies[128];
  std::vector<std::vector<uint8_t>> writes[128];
  // An LCD backpack at lcdAt (0 for none), and the transfers written to it.
  FakeLcd lcd;
  uint8_t lcdAt = 0;
  int lcdWrites = 0;
  void i2cBus(bool on) override { busOn = on; }
  bool i2cWrite(uint8_t a, const uint8_t* d, int n) override {
    if (lcdAt && a == lcdAt) {
      lcd.write(d, n, now);
      lcdWrites++;
      return true;
    }
    if (std::find(i2c.begin(), i2c.end(), a) == i2c.end()) return false;
    writes[a].push_back(std::vector<uint8_t>(d, d + n));
    return true;
  }
  bool i2cRead(uint8_t a, uint8_t* d, int n) override {
    if (std::find(i2c.begin(), i2c.end(), a) == i2c.end() || (int)replies[a].size() < n) return false;
    memcpy(d, replies[a].data(), (size_t)n);
    return true;
  }
#endif
#if OMNI_HAS_I2C || OMNI_HAS_LEDS || OMNI_HAS_RX
  int applied = 0;
  void applyPeriphs(const Periphs&) override { applied++; }
#endif
#if OMNI_HAS_LEDS
  uint8_t pixels[LED_MAX][3];
  std::vector<int> shows;
  void ledSet(int i, uint8_t r, uint8_t g, uint8_t b) override {
    pixels[i][0] = r;
    pixels[i][1] = g;
    pixels[i][2] = b;
  }
  void ledShow(uint8_t level) override { shows.push_back(level); }
#endif
#if OMNI_HAS_RX
  struct RawSend {
    std::vector<uint16_t> us;
    uint16_t khz;
  };
  std::vector<RawSend> raw;
  void sendIrRaw(const uint16_t* us, int n, uint16_t khz) override {
    raw.push_back({std::vector<uint16_t>(us, us + n), khz});
  }
  std::vector<uint16_t> burst[2];
  int takeRx(Rx which, uint16_t* us, int max) override {
    int n = (int)burst[which].size();
    if (!n || n > max) return 0;
    for (int i = 0; i < n; i++) us[i] = burst[which][i];
    burst[which].clear();
    return n;
  }
#endif
  unsigned long millis() override { return now; }
};

class Capture : public Out {
 public:
  std::string text;
  void write(const char* t) override { text += t; }
  std::string take() {
    std::string s = text;
    text.clear();
    return s;
  }
};

static bool has(const std::string& s, const char* part) { return s.find(part) != std::string::npos; }

// IR, RF and NFC peripherals with no parts.
static Periphs periphs(int ir, int rf, uint8_t nfc, int ss, int rst) {
  Periphs p = noPeriphs();
  p.irPin = (int8_t)ir;
  p.rfPin = (int8_t)rf;
  p.nfc = nfc;
  p.nfcSs = (int8_t)ss;
  p.nfcRst = (int8_t)rst;
  return p;
}

static std::string run(Core& core, const char* line) {
  Capture out;
  core.handleLine(line, out);
  return out.take();
}

static void testProfiles() {
  // Board profiles keep their reserved pins.
  CHECK(picoWCaps(25) == 0 && picoWCaps(23) == 0 && picoWCaps(29) == 0);
  CHECK(picoWCaps(26) & CAP_ADC);
  CHECK(esp32Caps(6) == 0 && esp32Caps(11) == 0);
  CHECK(esp32Caps(1) == 0 && esp32Caps(3) == 0);  // UART0, the USB serial port
  CHECK(esp32Caps(34) == (CAP_IN | CAP_ADC));
  CHECK(!(esp32Caps(4) & CAP_ADC));  // ADC2: not while Wi-Fi is on
  CHECK(esp8266Caps(17) == CAP_ADC && esp8266Caps(1) == 0 && esp8266Caps(9) == 0);
  CHECK(unoCaps(0) == 0 && unoCaps(1) == 0);
  CHECK((unoCaps(9) & CAP_PWM) && !(unoCaps(8) & CAP_PWM));
  // The Servo library takes Timer1, the PWM timer of 9 and 10.
  CHECK(!(unoCaps(9) & CAP_SERVO) && !(unoCaps(10) & CAP_SERVO) && (unoCaps(8) & CAP_SERVO));

  // Every input has a pull-up except ESP32 34 to 39 and ESP8266 16.
  for (int pin = 0; pin < 49; pin++) {
    uint8_t (*profiles[])(int) = {esp32Caps, esp32s3Caps, esp8266Caps, esp01Caps, picoWCaps, unoCaps, hostCaps};
    for (unsigned i = 0; i < sizeof(profiles) / sizeof(profiles[0]); i++) {
      uint8_t caps = profiles[i](pin);
      bool noPullup = (profiles[i] == esp32Caps && pin >= 34) || (profiles[i] == esp8266Caps && pin == 16);
      if (caps & CAP_IN) CHECK(!(caps & CAP_PULLUP) == noPullup);
      if (!(caps & CAP_IN)) CHECK(!(caps & CAP_PULLUP));
    }
  }

  // ESP8266 16 has no pull-up and A0 (17) is analog only.
  FakeHal hal;
  Core core("test_node", "fw", BOARD_ESP8266, hal);
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":16,\"mode\":\"in_pullup\"}"), "cannot do that mode"));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":16,\"mode\":\"in\"}"), "\"event\":\"ack\""));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":17,\"mode\":\"in\"}"), "cannot do that mode"));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":17,\"mode\":\"adc\"}"), "\"event\":\"ack\""));
  CHECK(has(run(core, "{\"cmd\":\"describe\"}"), "{\"pin\":17,\"caps\":[\"adc\"]}"));
}

static void testParser() {
  Args a;
  CHECK(parseArgs("{\"s\":\"a\\nb\\t\\/\\\"\\\\\"}", a) == 0);
  CHECK(strcmp(a.str("s"), "a\nb\t/\"\\") == 0);
  CHECK(parseArgs("{\"s\":\"\\u0041\"}", a) != 0);
  CHECK(parseArgs("{\"s\":\"\\q\"}", a) != 0);

  // Too long is an error, never a cut value.
  std::string fits(OMNI_TEXT_MAX - 1, 'x');
  std::string over(OMNI_TEXT_MAX, 'x');
  CHECK(parseArgs(("{\"s\":\"" + fits + "\"}").c_str(), a) == 0);
  CHECK(a.str("s") && strlen(a.str("s")) == fits.size());
  const char* error = parseArgs(("{\"s\":\"" + over + "\"}").c_str(), a);
  CHECK(error && strcmp(error, "value too long") == 0);
  error = parseArgs("{\"averyverylongkey\":1}", a);
  CHECK(error && strcmp(error, "value too long") == 0);

  FakeHal hal;
  Core core("test_node", "fw", BOARD_HOST, hal);
  // A line that does not parse still answers with its id.
  std::string r = run(core, "{\"cmd\":\"pin.mode\",\"id\":42,\"a\":[1]}");
  CHECK(has(r, "\"event\":\"error\"") && has(r, "\"id\":42}"));
  r = run(core, ("{\"cmd\":\"node.set\",\"name\":\"" + over + "\",\"id\":43}").c_str());
  CHECK(has(r, "value too long") && has(r, "\"id\":43}"));

  // The pin is a whole number in range; nothing else counts as a pin.
  const char* badPins[] = {"true", "\"4\"", "-1", "20", "40", "99999999999", "null"};
  for (unsigned i = 0; i < sizeof(badPins) / sizeof(badPins[0]); i++) {
    std::string line = std::string("{\"cmd\":\"pin.mode\",\"mode\":\"out\",\"pin\":") + badPins[i] + "}";
    CHECK(has(run(core, line.c_str()), "pin not available"));
  }
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"mode\":\"out\",\"pin\":1}"), "\"event\":\"ack\""));
}

static void testPinModes() {
  FakeHal hal;
  Core core("test_node", "fw", BOARD_HOST, hal);
  Capture out;

  // A watch goes when the pin stops being an input.
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"in\"}");
  CHECK(has(run(core, "{\"cmd\":\"pin.watch\",\"pin\":4,\"ms\":10}"), "\"event\":\"ack\""));
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"out\"}");
  run(core, "{\"cmd\":\"pin.write\",\"pin\":4,\"value\":1}");
  hal.now += 100;
  core.poll(out);
  CHECK(out.take().empty());
  // Turning a watch off is taken in any mode.
  CHECK(has(run(core, "{\"cmd\":\"pin.watch\",\"pin\":4,\"off\":true,\"id\":3}"), "\"cmd\":\"pin.watch\",\"pin\":4,\"id\":3"));
  CHECK(has(run(core, "{\"cmd\":\"pin.watch\",\"pin\":4}"), "only input pins"));
  // gpio_write moves a watched input to output too.
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":8,\"mode\":\"in\"}");
  run(core, "{\"cmd\":\"pin.watch\",\"pin\":8,\"ms\":10}");
  run(core, "{\"cmd\":\"gpio_write\",\"pin\":8,\"value\":1}");
  hal.now += 100;
  core.poll(out);
  CHECK(out.take().empty());

  // none releases a pin and its watch.
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":5,\"mode\":\"in_pullup\"}");
  run(core, "{\"cmd\":\"pin.watch\",\"pin\":5,\"ms\":10}");
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":5,\"mode\":\"none\",\"id\":4}"), "\"cmd\":\"pin.mode\",\"pin\":5,\"id\":4"));
  CHECK(hal.modes[5] == MODE_NONE);
  hal.digital[5] = 1;
  hal.now += 100;
  core.poll(out);
  CHECK(out.take().empty());
  CHECK(has(run(core, "{\"cmd\":\"pin.read\",\"pin\":5}"), "set pin.mode first"));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":9,\"mode\":\"none\"}"), "\"event\":\"ack\""));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":30,\"mode\":\"none\"}"), "pin not available"));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":9,\"mode\":\"fast\"}"), "mode must be none, in"));

  // A servo starts at 90 degrees on every board.
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":7,\"mode\":\"servo\"}");
  CHECK(hal.servo[7] == 90);
  CHECK(has(run(core, "{\"cmd\":\"pin.read\",\"pin\":7}"), "\"value\":90"));

  // A refused PWM or servo attach is an error, and the pin keeps its old mode and level.
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":6,\"mode\":\"out\"}");
  run(core, "{\"cmd\":\"pin.write\",\"pin\":6,\"value\":1}");
  hal.refuse = true;
  hal.digital[6] = 0;
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":6,\"mode\":\"pwm\",\"id\":5}"), "no free PWM or servo channel\",\"id\":5"));
  hal.refuse = false;
  CHECK(hal.modes[6] == MODE_OUT && hal.digital[6] == 1);
  CHECK(has(run(core, "{\"cmd\":\"pin.read\",\"pin\":6}"), "\"value\":1"));
  CHECK(has(run(core, "{\"cmd\":\"pwm.write\",\"pin\":6,\"value\":5}"), "set pin.mode pwm first"));

  // describe reports the watch limit and the pins that have a mode.
  std::string d = run(core, "{\"cmd\":\"describe\"}");
  char watches[24];
  snprintf(watches, sizeof(watches), "\"watches\":%d", MAX_WATCHES);
  CHECK(has(d, watches));
  CHECK(has(d, "{\"pin\":0,\"caps\":[\"in\",\"pullup\",\"out\",\"pwm\",\"servo\"]}"));
  CHECK(has(d, "\"set\":[{\"pin\":4,\"mode\":\"out\"},{\"pin\":6,\"mode\":\"out\"},{\"pin\":7,\"mode\":\"servo\"},"
               "{\"pin\":8,\"mode\":\"out\"}]"));
}

class FakeSetupHal : public SetupHal {
 public:
  Capture* out = 0;
  int saves = 0;
  int starts = 0;
  int stops = 0;
  int renames = 0;
  bool ackedBeforeStart = false;
  void saveSettings() override { saves++; }
  void nodeRenamed() override { renames++; }
  void startWifi() override {
    starts++;
    ackedBeforeStart = out && has(out->text, "\"event\":\"ack\"");
  }
  void stopWifi() override { stops++; }
  bool wifiConnected() override { return true; }
  void localIp(uint8_t ip[4]) override {
    ip[0] = 192;
    ip[1] = 168;
    ip[2] = 1;
    ip[3] = 9;
  }
  int rssi() override { return -61; }
  // Updates go to written; sleeping is recorded.
  std::vector<uint8_t> written;
  int begins = 0, finishes = 0, aborts = 0, restarts = 0;
  bool updateBegin(uint32_t size) override {
    begins++;
    written.clear();
    return size <= 1000000;
  }
  bool updateWrite(const uint8_t* d, int n) override {
    written.insert(written.end(), d, d + n);
    return true;
  }
  bool updateFinish() override {
    finishes++;
    return true;
  }
  void updateAbort() override { aborts++; }
  void restart() override { restarts++; }
  uint32_t random32() override { return 0x01020304u * (uint32_t)(++draws); }
  int draws = 0;
  bool canWakeOn(int pin) override { return pin == 4; }
  uint32_t slept = 0;
  int sleptPin = -2;
  void sleep(uint32_t seconds, int pin, int) override {
    slept = seconds;
    sleptPin = pin;
  }
};

static void testSetup() {
  FakeHal hal;
  Settings settings;
  memset(&settings, 0, sizeof(settings));
  settings.periph.irPin = -1;
  settings.periph.rfPin = -1;
  strcpy(settings.node, "fresh");
  Core core(settings.node, "fw", BOARD_HOST, hal);
  FakeSetupHal setupHal;
  Setup setup(core, settings, setupHal, 38950);
  core.setExtension(&setup);
  Capture out;
  setupHal.out = &out;

  // Nothing that changes the setup is taken over the network.
  const char* setupLines[] = {"{\"cmd\":\"wifi.set\",\"ssid\":\"net\",\"password\":\"longenough\"}",
                              "{\"cmd\":\"wifi.clear\"}", "{\"cmd\":\"node.set\",\"name\":\"evil\"}",
                              "{\"cmd\":\"ir.pin\",\"pin\":3}", "{\"cmd\":\"rf.pin\",\"pin\":3}"};
  for (unsigned i = 0; i < sizeof(setupLines) / sizeof(setupLines[0]); i++) {
    CHECK(has(run(core, setupLines[i]), "setup commands are only taken over USB"));
  }
  CHECK(setupHal.saves == 0 && strcmp(settings.node, "fresh") == 0);
  CHECK(has(run(core, "{\"cmd\":\"wifi.status\"}"), "\"configured\":false"));

  setup.fromSerial = true;
  CHECK(has(run(core, "{\"cmd\":\"wifi.set\",\"ssid\":\"\"}"), "ssid is 1 to 32"));
  if (OMNI_TEXT_MAX > 33) {
    CHECK(has(run(core, "{\"cmd\":\"wifi.set\",\"ssid\":\"123456789012345678901234567890123\"}"), "ssid is 1 to 32"));
  }
  CHECK(has(run(core, "{\"cmd\":\"wifi.set\",\"ssid\":\"net\",\"password\":\"seven77\"}"), "password is empty, 8 to 63"));
  if (OMNI_TEXT_MAX > 64) {
    std::string notHex(64, 'g');
    std::string hex(64, 'a');
    CHECK(has(run(core, ("{\"cmd\":\"wifi.set\",\"ssid\":\"net\",\"password\":\"" + notHex + "\"}").c_str()),
              "password is empty, 8 to 63"));
    CHECK(has(run(core, ("{\"cmd\":\"wifi.set\",\"ssid\":\"net\",\"password\":\"" + hex + "\"}").c_str()),
              "\"cmd\":\"wifi.set\""));
  }
  CHECK(setupHal.starts == (OMNI_TEXT_MAX > 64 ? 1 : 0));
  // The ack goes out before the board starts joining, which can block.
  core.handleLine("{\"cmd\":\"wifi.set\",\"ssid\":\"net\",\"password\":\"longenough\",\"id\":8}", out);
  CHECK(has(out.take(), "\"cmd\":\"wifi.set\",\"id\":8"));
  CHECK(setupHal.ackedBeforeStart);
  CHECK(strcmp(settings.ssid, "net") == 0 && strcmp(settings.password, "longenough") == 0);
  CHECK(has(run(core, "{\"cmd\":\"wifi.status\",\"id\":9}"),
            "{\"node\":\"fresh\",\"event\":\"wifi\",\"configured\":true,\"connected\":true,"
            "\"ip\":\"192.168.1.9\",\"port\":38950,\"rssi\":-61,\"id\":9}"));
  int stops = setupHal.stops;
  CHECK(has(run(core, "{\"cmd\":\"wifi.clear\"}"), "\"cmd\":\"wifi.clear\""));
  CHECK(setupHal.stops == stops + 1 && settings.ssid[0] == 0 && settings.password[0] == 0);
  CHECK(has(run(core, "{\"cmd\":\"wifi.status\"}"), "\"configured\":false"));

  // Names never need escaping in JSON.
  const char* badNames[] = {"", "Desk", "9desk", "_desk", "desk board", "desk\\\"x", "desk\\\\x", "abcdefghijklmnopqrstuvwx"};
  for (unsigned i = 0; i < sizeof(badNames) / sizeof(badNames[0]); i++) {
    std::string line = std::string("{\"cmd\":\"node.set\",\"name\":\"") + badNames[i] + "\"}";
    CHECK(has(run(core, line.c_str()), "\"event\":\"error\""));
  }
  CHECK(has(run(core, "{\"cmd\":\"node.set\",\"name\":\"Desk\"}"), "name is lower case letters, digits, _ and -"));
  CHECK(strcmp(core.node(), "fresh") == 0);
  CHECK(has(run(core, "{\"cmd\":\"node.set\",\"name\":\"abcdefghijklmnopqrstuvw\"}"), "\"event\":\"ack\""));
  CHECK(has(run(core, "{\"cmd\":\"node.set\",\"name\":\"desk_board-2\"}"), "{\"node\":\"desk_board-2\",\"event\":\"ack\""));
  CHECK(strcmp(settings.node, "desk_board-2") == 0);

  // A stored name that is not valid is dropped, so the board makes a new one.
  Settings stored;
  memset(&stored, 'x', sizeof(stored));
  sanitizeSettings(stored, BOARD_HOST);
  CHECK(strlen(stored.node) == sizeof(stored.node) - 1);
  CHECK(stored.periph.irPin == -1 && stored.periph.rfPin == -1);  // 'x' is pin 120
  strcpy(stored.node, "Bad\"Name");
  sanitizeSettings(stored, BOARD_HOST);
  CHECK(stored.node[0] == 0);
  strcpy(stored.node, "good_name");
  sanitizeSettings(stored, BOARD_HOST);
  CHECK(strcmp(stored.node, "good_name") == 0);
  // Stored IR and RF pins must be outputs, and not the same pin.
  stored.periph.irPin = 4;
  stored.periph.rfPin = 4;
  sanitizeSettings(stored, BOARD_HOST);
  CHECK(stored.periph.irPin == 4 && stored.periph.rfPin == -1);
  stored.periph.irPin = 16;  // input only on the host profile
  stored.periph.rfPin = 5;
  sanitizeSettings(stored, BOARD_HOST);
  CHECK(stored.periph.irPin == -1 && stored.periph.rfPin == 5);
  stored.periph.rfPin = 1;  // the Uno's serial port
  sanitizeSettings(stored, BOARD_UNO);
  CHECK(stored.periph.rfPin == -1);

  // The IR pin is kept from pin commands, and only a free output pin can be it.
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":6,\"mode\":\"out\"}");
  CHECK(has(run(core, "{\"cmd\":\"ir.pin\",\"pin\":6}"), "set pin.mode none first"));
  CHECK(has(run(core, "{\"cmd\":\"ir.pin\",\"pin\":16}"), "pin must be an output pin"));
  CHECK(has(run(core, "{\"cmd\":\"ir.pin\",\"pin\":true}"), "pin must be an output pin"));
  CHECK(has(run(core, "{\"cmd\":\"ir.pin\",\"pin\":3}"), "\"cmd\":\"ir.pin\",\"pin\":3"));
  CHECK(settings.periph.irPin == 3);
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":3,\"mode\":\"in\"}"), "pin not available"));
  CHECK(has(run(core, "{\"cmd\":\"gpio_write\",\"pin\":3,\"value\":1}"), "pin not allowed"));
  CHECK(!has(run(core, "{\"cmd\":\"describe\"}"), "{\"pin\":3,"));
  CHECK(has(run(core, "{\"cmd\":\"ir.pin\",\"pin\":-1}"), "\"cmd\":\"ir.pin\""));
  CHECK(settings.periph.irPin == -1);
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":3,\"mode\":\"in\"}"), "\"event\":\"ack\""));

  // The RF pin works the same way, and never shares a pin with IR.
  CHECK(has(run(core, "{\"cmd\":\"rf.pin\",\"pin\":3}"), "set pin.mode none first"));
  CHECK(has(run(core, "{\"cmd\":\"rf.pin\",\"pin\":16}"), "pin must be an output pin"));
  CHECK(has(run(core, "{\"cmd\":\"rf.pin\",\"pin\":7,\"id\":20}"), "\"cmd\":\"rf.pin\",\"pin\":7,\"id\":20"));
  CHECK(settings.periph.rfPin == 7 && core.rfPin() == 7);
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":7,\"mode\":\"out\"}"), "pin not available"));
  CHECK(!has(run(core, "{\"cmd\":\"describe\"}"), "{\"pin\":7,"));
  CHECK(has(run(core, "{\"cmd\":\"ir.pin\",\"pin\":7}"), "that pin is the RF pin"));
  CHECK(has(run(core, "{\"cmd\":\"ir.pin\",\"pin\":8}"), "\"cmd\":\"ir.pin\",\"pin\":8"));
  CHECK(has(run(core, "{\"cmd\":\"rf.pin\",\"pin\":8}"), "that pin is the IR pin"));
  CHECK(settings.periph.rfPin == 7);
  setup.fromSerial = false;
  CHECK(has(run(core, "{\"cmd\":\"rf.pin\",\"pin\":-1}"), "setup commands are only taken over USB"));
  setup.fromSerial = true;
  CHECK(has(run(core, "{\"cmd\":\"rf.pin\",\"pin\":-1}"), "\"cmd\":\"rf.pin\""));
  CHECK(settings.periph.rfPin == -1 && core.rfPin() == -1);

  // A rename tells the board to restart mDNS; the same name does not.
  int renames = setupHal.renames;
  run(core, "{\"cmd\":\"node.set\",\"name\":\"desk_board-2\"}");
  CHECK(setupHal.renames == renames);
  run(core, "{\"cmd\":\"node.set\",\"name\":\"hall\"}");
  CHECK(setupHal.renames == renames + 1);
}

// An output can start at the level an active-low relay needs, so it never
// clicks on while the board is set up.
static void testStartLevel() {
  FakeHal hal;
  Core core("test_node", "fw", BOARD_HOST, hal);
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"out\",\"value\":1,\"id\":1}"),
            "\"cmd\":\"pin.mode\",\"pin\":4,\"value\":1,\"id\":1"));
  CHECK(hal.levels[4] == std::vector<int>({1}));
  CHECK(has(run(core, "{\"cmd\":\"pin.read\",\"pin\":4}"), "\"value\":1"));
  // Without a value an output starts low, and the ack carries no value.
  std::string r = run(core, "{\"cmd\":\"pin.mode\",\"pin\":5,\"mode\":\"out\"}");
  CHECK(has(r, "\"cmd\":\"pin.mode\",\"pin\":5}"));
  CHECK(hal.levels[5] == std::vector<int>({0}));
  // Until pin.write chooses a level, a resent mode with a value sets it...
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":5,\"mode\":\"out\",\"value\":true}"), "\"value\":1"));
  CHECK(hal.digital[5] == 1);
  // ...and resending the level it already has writes nothing.
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"out\",\"value\":1}");
  CHECK(hal.levels[4].size() == 1);
  // After pin.write, a resent setup keeps the level the host chose.
  run(core, "{\"cmd\":\"pin.write\",\"pin\":4,\"value\":0}");
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"out\",\"value\":1,\"id\":2}"),
            "\"pin\":4,\"value\":0,\"id\":2"));
  CHECK(hal.levels[4] == std::vector<int>({1, 0}));
  // A new mode forgets the choice: out again starts at the given level.
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"in\"}");
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"out\",\"value\":1}");
  CHECK(hal.levels[4] == std::vector<int>({1, 0, 1}));
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"out\",\"value\":0}");
  CHECK(hal.digital[4] == 0);

  const char* bad[] = {"2", "-1", "\"1\"", "null", "0.5x"};
  for (unsigned i = 0; i < sizeof(bad) / sizeof(bad[0]); i++) {
    std::string line = std::string("{\"cmd\":\"pin.mode\",\"pin\":6,\"mode\":\"out\",\"value\":") + bad[i] + "}";
    CHECK(has(run(core, line.c_str()), "\"event\":\"error\""));
  }
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":6,\"mode\":\"out\",\"value\":2}"), "value is 0 or 1"));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":6,\"mode\":\"pwm\",\"value\":1}"), "value is only taken with mode out"));
  CHECK(hal.modes[6] == MODE_NONE && hal.levels[6].empty());

  // v1 gpio_write starts the output at the level it writes.
  run(core, "{\"cmd\":\"gpio_write\",\"pin\":9,\"value\":1}");
  CHECK(hal.levels[9][0] == 1);
}

// NEC timing: 9 ms + 4.5 ms header, 562 us marks, 562 or 1687 us spaces.
static void testNecTiming() {
  uint32_t bits = necFrame(4, 8);
  uint16_t mark, space;
  necPulse(bits, 0, &mark, &space);
  CHECK(mark == 9000 && space == 4500);
  unsigned long total = 0;
  for (int i = 0; i < NEC_PULSES; i++) {
    necPulse(bits, i, &mark, &space);
    if (i > 0) CHECK(mark == 562);
    if (i >= 1 && i <= 32) CHECK(space == (((bits >> (i - 1)) & 1) ? 1687 : 562));
    total += mark + space;
  }
  necPulse(bits, NEC_PULSES - 1, &mark, &space);
  CHECK(space == 0);
  // Address 4 and command 8 have 16 one bits, as any NEC frame has.
  CHECK(total == 9000 + 4500 + 33UL * 562 + 16UL * 1687 + 16UL * 562);
}

// RCSwitch::send, written out independently: the code most significant bit
// first as one or zero pulses, then the sync, in units of the pulse length.
static std::vector<int> rcswitchUnits(const char* bitString, int one[2], int zero[2], int sync[2]) {
  std::vector<int> units;
  for (const char* p = bitString; *p; p++) {
    int* pair = *p == '1' ? one : zero;
    units.push_back(pair[0]);
    units.push_back(pair[1]);
  }
  units.push_back(sync[0]);
  units.push_back(sync[1]);
  return units;
}

// RCSwitch::sendTriState: 0 is 00, F is 01 and 1 is 11.
static uint32_t triState(const char* word) {
  uint32_t code = 0;
  for (const char* p = word; *p; p++) code = (code << 2) | (*p == '1' ? 3 : *p == 'F' ? 1 : 0);
  return code;
}

static void testRfEncoding() {
  // RCSwitch's SendDemo sends one code three ways, and its type A switchOn
  // for group 11111 and device 00010 builds the same word.
  CHECK(triState("00000FFF0F0F") == 5393);
  CHECK(triState("00000FFF0FF0") == 5396);

  RfProtocol p;
  CHECK(!rfProtocol(0, &p) && !rfProtocol(4, &p) && !rfProtocol(-1, &p));
  // RCSwitch.cpp proto[]: pulse, sync, zero, one.
  CHECK(rfProtocol(1, &p) && p.number == 1 && p.pulseUs == 350 && p.syncHigh == 1 && p.syncLow == 31 &&
        p.zeroHigh == 1 && p.zeroLow == 3 && p.oneHigh == 3 && p.oneLow == 1);
  CHECK(rfProtocol(2, &p) && p.pulseUs == 650 && p.syncHigh == 1 && p.syncLow == 10 && p.zeroHigh == 1 &&
        p.zeroLow == 2 && p.oneHigh == 2 && p.oneLow == 1);
  CHECK(rfProtocol(3, &p) && p.pulseUs == 100 && p.syncHigh == 30 && p.syncLow == 71 && p.zeroHigh == 4 &&
        p.zeroLow == 11 && p.oneHigh == 9 && p.oneLow == 6);

  struct Case {
    int protocol;
    uint32_t code;
    uint8_t bits;
    const char* bitString;
  } cases[] = {
      {1, 5393, 24, "000000000001010100010001"},
      {1, 5396, 24, "000000000001010100010100"},
      {2, 5393, 24, "000000000001010100010001"},
      {3, 0xA5, 8, "10100101"},
      {1, 1, 1, "1"},
      {1, 0xFFFFFFFFUL, 32, "11111111111111111111111111111111"},
      {2, 0x80000001UL, 32, "10000000000000000000000000000001"},
  };
  for (unsigned c = 0; c < sizeof(cases) / sizeof(cases[0]); c++) {
    CHECK(rfProtocol(cases[c].protocol, &p));
    int one[2] = {p.oneHigh, p.oneLow}, zero[2] = {p.zeroHigh, p.zeroLow}, sync[2] = {p.syncHigh, p.syncLow};
    std::vector<int> want = rcswitchUnits(cases[c].bitString, one, zero, sync);
    std::vector<int> got;
    for (int i = 0; i <= cases[c].bits; i++) {
      uint16_t high, low;
      rfPulse(p, cases[c].code, cases[c].bits, i, &high, &low);
      got.push_back(high / p.pulseUs);
      got.push_back(low / p.pulseUs);
      CHECK(high % p.pulseUs == 0 && low % p.pulseUs == 0);
    }
    CHECK(got == want);
  }
  // Protocol 1 for 5393: a zero is 350 us high and 1050 us low, the sync
  // 350 us high and 10850 us low.
  rfProtocol(1, &p);
  uint16_t high, low;
  rfPulse(p, 5393, 24, 0, &high, &low);
  CHECK(high == 350 && low == 1050);
  rfPulse(p, 5393, 24, 23, &high, &low);
  CHECK(high == 1050 && low == 350);
  rfPulse(p, 5393, 24, 24, &high, &low);
  CHECK(high == 350 && low == 10850);
}

static void testRfSend() {
  FakeHal hal;
  Core core("test_node", "fw", BOARD_HOST, hal);
  CHECK(has(run(core, "{\"cmd\":\"rf.send\",\"code\":5393,\"bits\":24,\"id\":3}"), "\"cmd\":\"rf.send\",\"id\":3"));
  CHECK(hal.rf.size() == 1 && hal.rf[0].code == 5393 && hal.rf[0].bits == 24 && hal.rf[0].repeat == 10 &&
        hal.rf[0].protocol.number == 1 && hal.rf[0].protocol.pulseUs == 350);
  run(core, "{\"cmd\":\"rf.send\",\"code\":4294967295,\"bits\":32,\"protocol\":3,\"repeat\":20}");
  CHECK(hal.rf.size() == 2 && hal.rf[1].code == 0xFFFFFFFFUL && hal.rf[1].protocol.number == 3 && hal.rf[1].repeat == 20);
  run(core, "{\"cmd\":\"rf.send\",\"code\":0,\"bits\":1,\"protocol\":2,\"repeat\":1}");
  CHECK(hal.rf.size() == 3 && hal.rf[2].protocol.pulseUs == 650 && hal.rf[2].repeat == 1);

  struct Bad {
    const char* args;
    const char* error;
  } bad[] = {
      {"\"bits\":24", "needs code"},
      {"\"code\":5393", "needs code"},
      {"\"code\":-1,\"bits\":24", "needs code"},
      {"\"code\":4294967296,\"bits\":32", "needs code"},
      {"\"code\":12.5,\"bits\":24", "needs code"},
      {"\"code\":\"5393\",\"bits\":24", "needs code"},
      {"\"code\":5393,\"bits\":0", "bits is 1 to 32"},
      {"\"code\":5393,\"bits\":33", "bits is 1 to 32"},
      {"\"code\":256,\"bits\":8", "code has more bits than bits"},
      {"\"code\":1,\"bits\":8,\"protocol\":4", "protocol is 1 to 3"},
      {"\"code\":1,\"bits\":8,\"protocol\":0", "protocol is 1 to 3"},
      {"\"code\":1,\"bits\":8,\"repeat\":0", "repeat is 1 to 20"},
      {"\"code\":1,\"bits\":8,\"repeat\":21", "repeat is 1 to 20"},
  };
  for (unsigned i = 0; i < sizeof(bad) / sizeof(bad[0]); i++) {
    std::string line = std::string("{\"cmd\":\"rf.send\",") + bad[i].args + ",\"id\":5}";
    std::string r = run(core, line.c_str());
    if (!has(r, bad[i].error) || !has(r, "\"id\":5}")) printf("rf.send %s -> %s", bad[i].args, r.c_str());
    CHECK(has(r, bad[i].error) && has(r, "\"id\":5}"));
  }
  CHECK(hal.rf.size() == 3);

  CHECK(has(run(core, "{\"cmd\":\"describe\"}"), "\"ir\":true,\"rf\":true,\"watches\":"));
  hal.rfPresent = false;
  CHECK(has(run(core, "{\"cmd\":\"describe\"}"), "\"rf\":false"));
  CHECK(has(run(core, "{\"cmd\":\"rf.send\",\"code\":1,\"bits\":8}"), "this board has no RF output"));
}

static void testU32() {
  Args a;
  uint32_t v = 7;
  CHECK(parseArgs("{\"a\":4294967295,\"b\":0,\"c\":-3,\"d\":1.5}", a) == 0);
  CHECK(a.u32("a", &v) && v == 0xFFFFFFFFUL);
  CHECK(a.u32("b", &v) && v == 0);
  CHECK(!a.u32("c", &v) && !a.u32("d", &v) && !a.u32("missing", &v));
  CHECK(parseArgs("{\"e\":true,\"f\":\"9\",\"g\":4294967296}", a) == 0);
  CHECK(!a.u32("e", &v) && !a.u32("f", &v) && !a.u32("g", &v));
}

// A hello goes out on every join and rejoin, and on a rename.
static void testLink() {
  Link link(30000);
  CHECK(link.update(false, 0) == 0);
  CHECK(link.update(true, 100) == (Link::START_UDP | Link::START_MDNS | Link::HELLO));
  CHECK(link.update(true, 200) == 0);
  CHECK(link.update(true, 30099) == 0);
  CHECK(link.update(true, 30100) == Link::HELLO);
  // A drop and a rejoin start everything again at once, not 30 s later.
  CHECK(link.update(false, 31000) == 0);
  CHECK(link.update(true, 32000) == (Link::START_UDP | Link::START_MDNS | Link::HELLO));
  CHECK(link.update(true, 33000) == 0);
  link.renamed();
  CHECK(link.update(true, 34000) == (Link::START_MDNS | Link::HELLO));
  CHECK(link.update(true, 35000) == 0);
  CHECK(link.update(true, 64000) == Link::HELLO);
  // wifi.set or wifi.clear: the next join is a fresh start, even if the
  // radio never reported a drop.
  link.reset();
  CHECK(link.update(true, 65000) == (Link::START_UDP | Link::START_MDNS | Link::HELLO));
  // A rename while down is covered by the start on the next join.
  link.renamed();
  CHECK(link.update(false, 66000) == 0);
  CHECK(link.update(true, 67000) == (Link::START_UDP | Link::START_MDNS | Link::HELLO));
  CHECK(link.update(true, 68000) == 0);
  // millis() wraps (after 49 days on a board); the period still holds.
  Link wrap(30000);
  unsigned long nearEnd = (unsigned long)-1 - 0xFFF;
  wrap.update(true, nearEnd);
  CHECK(wrap.update(true, nearEnd + 0x2000) == 0);
  CHECK(wrap.update(true, nearEnd + 30000) == Link::HELLO);
}

#ifndef OMNI_SMALL
// The full v2 walk-through on a Pico W profile, whose pins go past the Uno's 20.
static void testPicoCore() {
  FakeHal hal;
  Core core("test_node", "omniflow-node/2 test", BOARD_PICO_W, hal);
  Capture out;

  core.handleLine("{\"cmd\":\"describe\",\"id\":1}", out);
  std::string d = out.take();
  CHECK(has(d, "\"event\":\"describe\""));
  CHECK(has(d, "\"proto\":2"));
  CHECK(has(d, "\"board\":\"pico_w\""));
  CHECK(has(d, "{\"pin\":26,\"caps\":[\"in\",\"pullup\",\"out\",\"pwm\",\"servo\",\"adc\"]}"));
  CHECK(!has(d, "{\"pin\":25,"));
  CHECK(has(d, "\"set\":[]"));
  CHECK(has(d, "\"id\":1}"));

  // Writing before choosing a mode is refused; a radio pin is refused outright.
  core.handleLine("{\"cmd\":\"pin.write\",\"pin\":16,\"value\":1,\"id\":2}", out);
  CHECK(has(out.take(), "set pin.mode out first"));
  core.handleLine("{\"cmd\":\"pin.mode\",\"pin\":25,\"mode\":\"out\",\"id\":3}", out);
  CHECK(has(out.take(), "pin not available"));
  core.handleLine("{\"cmd\":\"pin.mode\",\"pin\":16,\"mode\":\"adc\",\"id\":4}", out);
  CHECK(has(out.take(), "cannot do that mode"));

  core.handleLine("{\"cmd\":\"pin.mode\",\"pin\":16,\"mode\":\"out\",\"id\":5}", out);
  CHECK(has(out.take(), "\"cmd\":\"pin.mode\",\"pin\":16,\"id\":5"));
  CHECK(hal.modes[16] == MODE_OUT);
  core.handleLine("{\"cmd\":\"pin.write\",\"pin\":16,\"value\":true,\"id\":6}", out);
  CHECK(has(out.take(), "\"value\":1,\"id\":6"));
  CHECK(hal.digital[16] == 1);
  core.handleLine("{\"cmd\":\"pin.read\",\"pin\":16,\"id\":7}", out);
  CHECK(has(out.take(), "\"value\":1"));
  // Re-sending the same mode keeps the output as it is.
  core.handleLine("{\"cmd\":\"pin.mode\",\"pin\":16,\"mode\":\"out\"}", out);
  CHECK(has(out.take(), "\"event\":\"ack\""));
  CHECK(hal.digital[16] == 1);
  core.handleLine("{\"cmd\":\"pin.read\",\"pin\":16}", out);
  CHECK(has(out.take(), "\"value\":1"));

  core.handleLine("{\"cmd\":\"pin.mode\",\"pin\":15,\"mode\":\"pwm\"}", out);
  out.take();
  core.handleLine("{\"cmd\":\"pwm.write\",\"pin\":15,\"value\":150}", out);
  CHECK(has(out.take(), "0 to 100"));
  core.handleLine("{\"cmd\":\"pwm.write\",\"pin\":15,\"value\":40}", out);
  out.take();
  CHECK(hal.pwm[15] == 40);

  core.handleLine("{\"cmd\":\"pin.mode\",\"pin\":13,\"mode\":\"servo\"}", out);
  core.handleLine("{\"cmd\":\"servo.write\",\"pin\":13,\"value\":90.6}", out);
  out.take();
  CHECK(hal.servo[13] == 90);

  // Watching an input reports changes after the interval, and only real ones.
  core.handleLine("{\"cmd\":\"pin.mode\",\"pin\":14,\"mode\":\"in_pullup\"}", out);
  hal.digital[14] = 1;
  core.handleLine("{\"cmd\":\"pin.watch\",\"pin\":14,\"ms\":50,\"id\":9}", out);
  CHECK(has(out.take(), "\"value\":1,\"id\":9"));
  hal.digital[14] = 0;
  hal.now += 20;
  core.poll(out);
  CHECK(out.take().empty());
  hal.now += 40;
  core.poll(out);
  CHECK(has(out.take(), "{\"node\":\"test_node\",\"event\":\"pin.changed\",\"pin\":14,\"value\":0}"));
  hal.now += 60;
  core.poll(out);
  CHECK(out.take().empty());

  // An analog watch with a delta ignores small drift.
  core.handleLine("{\"cmd\":\"pin.mode\",\"pin\":26,\"mode\":\"adc\"}", out);
  hal.analog[26] = 50;
  core.handleLine("{\"cmd\":\"pin.watch\",\"pin\":26,\"ms\":100,\"delta\":3}", out);
  out.take();
  hal.analog[26] = 52;
  hal.now += 100;
  core.poll(out);
  CHECK(out.take().empty());
  hal.analog[26] = 60;
  hal.now += 100;
  core.poll(out);
  CHECK(has(out.take(), "\"pin\":26,\"value\":60"));
  core.handleLine("{\"cmd\":\"pin.watch\",\"pin\":26,\"off\":true}", out);
  out.take();
  hal.analog[26] = 90;
  hal.now += 100;
  core.poll(out);
  CHECK(out.take().empty());

  // Watching an output is refused.
  core.handleLine("{\"cmd\":\"pin.watch\",\"pin\":16}", out);
  CHECK(has(out.take(), "only input pins"));

  // IR both ways, and the v1 names.
  core.handleLine("{\"cmd\":\"ir.send\",\"address\":4,\"command\":8,\"id\":10}", out);
  CHECK(has(out.take(), "\"cmd\":\"ir.send\",\"id\":10"));
  core.handleLine("{\"cmd\":\"ir_send\",\"protocol\":\"NEC\",\"hex\":\"0x20DF10EF\"}", out);
  out.take();
  CHECK(hal.ir.size() == 2 && hal.ir[0] == hal.ir[1]);
  core.handleLine("{\"cmd\":\"ir.send\",\"protocol\":\"RC5\",\"hex\":\"0x1\"}", out);
  CHECK(has(out.take(), OMNI_HAS_RX ? "RC5 needs address and command" : "sends NEC only"));
  core.handleLine("{\"cmd\":\"gpio_write\",\"pin\":17,\"value\":1}", out);
  CHECK(has(out.take(), "\"cmd\":\"pin.write\",\"pin\":17,\"value\":1"));
  core.handleLine("{\"cmd\":\"gpio_write\",\"pin\":25,\"value\":1}", out);
  CHECK(has(out.take(), "pin not allowed"));

  hal.now = 125000;
  core.hello(out, 38950);
  CHECK(out.take() ==
        "{\"node\":\"test_node\",\"event\":\"hello\",\"proto\":2,\"board\":\"pico_w\",\"port\":38950,\"up\":125,\"set\":6}\n");

  // ESP32 34 to 39 have no pull-up.
  Core esp32("test_node", "fw", BOARD_ESP32, hal);
  CHECK(has(run(esp32, "{\"cmd\":\"pin.mode\",\"pin\":34,\"mode\":\"in_pullup\"}"), "cannot do that mode"));
  CHECK(has(run(esp32, "{\"cmd\":\"pin.mode\",\"pin\":34,\"mode\":\"in\"}"), "\"event\":\"ack\""));
  CHECK(has(run(esp32, "{\"cmd\":\"pin.mode\",\"pin\":1,\"mode\":\"out\"}"), "pin not available"));
}

// A reply goes out as one datagram from udpLine in omniflow_node.ino, so
// describe has to fit it with every pin set and the longest name.
static void testDescribeFits() {
  const BoardProfile* boards[] = {&BOARD_ESP32, &BOARD_ESP8266, &BOARD_PICO_W, &BOARD_UNO};
  for (unsigned b = 0; b < sizeof(boards) / sizeof(boards[0]); b++) {
    FakeHal hal;
    Core core("abcdefghijklmnopqrstuvw", "omniflow-node/2 esp8266", *boards[b], hal);
    for (int pin = 0; pin < MAX_PINS; pin++) {
      uint8_t caps = boards[b]->caps(pin);
      const char* mode = (caps & CAP_PULLUP) ? "in_pullup" : (caps & CAP_SERVO) ? "servo" : (caps & CAP_ADC) ? "adc" : "in";
      if (!caps) continue;
      char line[80];
      snprintf(line, sizeof(line), "{\"cmd\":\"pin.mode\",\"pin\":%d,\"mode\":\"%s\"}", pin, mode);
      CHECK(has(run(core, line), "\"event\":\"ack\""));
    }
    std::string d = run(core, "{\"cmd\":\"describe\",\"id\":2147483647}");
    if (d.size() > 3072) printf("describe for %s is %u bytes\n", boards[b]->name, (unsigned)d.size());
    CHECK(d.size() <= 3072);
  }
}
#endif

static void testNestedArgs() {
  Args a;
  CHECK(parseArgs("{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":10,\"rst\":-1},\"id\":3}", a) == 0);
  CHECK(a.count == 5);
  long v = 0;
  CHECK(a.num("pins.ss", &v) && v == 10);
  CHECK(a.num("pins.rst", &v) && v == -1);
  CHECK(a.num("id", &v) && v == 3);
  CHECK(!a.get("pins"));
  CHECK(parseArgs("{\"pins\":{},\"cmd\":\"x\"}", a) == 0 && a.count == 1 && strcmp(a.str("cmd"), "x") == 0);
  CHECK(parseArgs("{\"pins\" : { \"tx\" : 4 } }", a) == 0 && a.num("pins.tx", &v) && v == 4);
  // One level only, and still no arrays.
  CHECK(parseArgs("{\"a\":{\"b\":{\"c\":1}}}", a) != 0);
  CHECK(parseArgs("{\"a\":{\"b\":[1]}}", a) != 0);
  CHECK(parseArgs("{\"a\":{\"b\":1}", a) != 0);
  CHECK(parseArgs("{\"a\":{\"b\" 1}}", a) != 0);
  // The joined name has to fit a key.
  const char* error = parseArgs("{\"pins\":{\"abcdefg\":1}}", a);
  CHECK(error && strcmp(error, "value too long") == 0);
  CHECK(parseArgs("{\"pins\":{\"abcdef\":1}}", a) == 0);
}

static void testPeriphNames() {
  CHECK(periphFromName("ir") == PERIPH_IR && periphFromName("rf") == PERIPH_RF);
  CHECK(periphFromName("nfc_rc522") == PERIPH_NFC_RC522 && periphFromName("nfc_pn532") == PERIPH_NFC_PN532);
  CHECK(periphFromName("nfc") == PERIPH_NONE && periphFromName("") == PERIPH_NONE && periphFromName("IR") == PERIPH_NONE);
  CHECK(strcmp(periphName(PERIPH_NFC_RC522), "nfc_rc522") == 0 && periphName(PERIPH_NONE) == 0);
  CHECK(periphBuiltIn(PERIPH_IR) && periphBuiltIn(PERIPH_NFC_RC522) && !periphBuiltIn(PERIPH_NONE));
  CHECK(periphBuiltIn(PERIPH_NFC_PN532) == (OMNI_HAS_PN532 != 0));

  // An RC522 takes its own pins and the SPI bus; the Uno's also keeps 10.
  Periphs p = periphs(-1, -1, PERIPH_NFC_RC522, 8, 9);
  int8_t pins[6];
  CHECK(periphPins(p, BOARD_UNO, PERIPH_NFC_RC522, pins) == 6);
  CHECK(pins[0] == 8 && pins[1] == 9 && pins[2] == 13 && pins[3] == 12 && pins[4] == 11 && pins[5] == 10);
  p.nfcSs = 10;
  p.nfcRst = -1;
  CHECK(periphPins(p, BOARD_UNO, PERIPH_NFC_RC522, pins) == 4 && pins[0] == 10);
  CHECK(periphPins(p, BOARD_ESP32, PERIPH_NFC_RC522, pins) == 4 && pins[1] == 18 && pins[2] == 19 && pins[3] == 23);
  CHECK(periphPins(p, BOARD_UNO, PERIPH_IR, pins) == 0);
  Periphs i2c = periphs(-1, -1, PERIPH_NFC_PN532, -1, -1);
  CHECK(periphPins(i2c, BOARD_PICO_W, PERIPH_NFC_PN532, pins) == 2 && pins[0] == 4 && pins[1] == 5);
  CHECK(periphPins(i2c, BOARD_PICO_W, PERIPH_NFC_RC522, pins) == 0);

  CHECK(checkPeriphs(p, BOARD_UNO, PERIPH_NFC_RC522) == PERIPH_OK);
  p.nfcSs = 13;  // the SPI clock
  CHECK(checkPeriphs(p, BOARD_UNO, PERIPH_NFC_RC522) == PERIPH_SAME_PIN);
  p.nfcSs = 8;
  p.nfcRst = 8;
  CHECK(checkPeriphs(p, BOARD_UNO, PERIPH_NFC_RC522) == PERIPH_SAME_PIN);
  p.nfcRst = 1;  // the Uno's serial port
  CHECK(checkPeriphs(p, BOARD_UNO, PERIPH_NFC_RC522) == PERIPH_NOT_OUTPUT);
  p.nfcRst = -1;
  p.irPin = 12;
  CHECK(checkPeriphs(p, BOARD_UNO, PERIPH_NFC_RC522) == PERIPH_IS_IR);
  CHECK(checkPeriphs(p, BOARD_UNO, PERIPH_IR) == PERIPH_IS_NFC);
  p.irPin = 3;
  p.rfPin = 8;
  CHECK(checkPeriphs(p, BOARD_UNO, PERIPH_NFC_RC522) == PERIPH_IS_RF);
  CHECK(checkPeriphs(p, BOARD_UNO, PERIPH_IR) == PERIPH_OK);
  i2c.irPin = 21;
  CHECK(checkPeriphs(i2c, BOARD_ESP32, PERIPH_NFC_PN532) == PERIPH_IS_IR);
}

// periph.set and periph.clear on the host profile: SPI 13, 12, 11, I2C 14, 15.
static void testPeriphCommands() {
  FakeHal hal;
  Settings settings;
  memset(&settings, 0, sizeof(settings));
  settings.periph = periphs(-1, -1, PERIPH_NONE, -1, -1);
  strcpy(settings.node, "bench");
  Core core(settings.node, "fw", BOARD_HOST, hal);
  FakeSetupHal setupHal;
  Setup setup(core, settings, setupHal, 38950);
  core.setExtension(&setup);

  const char* setLines[] = {"{\"cmd\":\"periph.set\",\"type\":\"ir\",\"pins\":{\"tx\":4}}",
                            "{\"cmd\":\"periph.clear\",\"type\":\"ir\"}"};
  for (unsigned i = 0; i < sizeof(setLines) / sizeof(setLines[0]); i++) {
    CHECK(has(run(core, setLines[i]), "setup commands are only taken over USB"));
  }
  CHECK(setupHal.saves == 0 && core.irPin() == -1);
  setup.fromSerial = true;

  // IR and RF through periph.set are the same as ir.pin and rf.pin.
  CHECK(run(core, "{\"cmd\":\"periph.set\",\"type\":\"ir\",\"pins\":{\"tx\":4},\"id\":1}") ==
        "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"periph.set\",\"type\":\"ir\",\"id\":1}\n");
  CHECK(settings.periph.irPin == 4 && core.irPin() == 4 && setupHal.saves == 1);
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"rf\",\"pins\":{\"tx\":4}}"), "that pin is the IR pin"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"rf\",\"pins\":{\"tx\":5}}"), "\"type\":\"rf\""));
  CHECK(core.rfPin() == 5);
  CHECK(has(run(core, "{\"cmd\":\"ir.pin\",\"pin\":5}"), "that pin is the RF pin"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"ir\",\"pins\":{\"tx\":16}}"), "pins must be output pins"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"ir\",\"pins\":{\"tx\":-1}}"), "pins must be output pins"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"ir\",\"pins\":{\"tx\":\"4\"}}"), "pins must be output pins"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"ir\",\"pins\":{\"tx\":300}}"), "pins must be output pins"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"ir\"}"), "needs pins.tx"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"ir\",\"pins\":4}"), "pins is an object"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"ir\",\"pins\":{\"ss\":4}}"), "pins has a name"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc\",\"pins\":{}}"), "type is ir, rf, nfc_rc522, "));
  CHECK(has(run(core, "{\"cmd\":\"periph.clear\"}"), "type is ir, rf"));
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":6,\"mode\":\"out\"}");
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"ir\",\"pins\":{\"tx\":6}}"), "set pin.mode none first"));
  CHECK(core.irPin() == 4);
  // Moving IR frees its old pin.
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"ir\",\"pins\":{\"tx\":7}}"), "\"event\":\"ack\""));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"in\"}"), "\"event\":\"ack\""));
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"none\"}");

  // An RC522 takes ss, rst and the SPI bus, all free and none an IR or RF pin.
  CHECK(hal.nfcStarts == 0);
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":12,\"mode\":\"in\"}");
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":8,\"rst\":9}}"),
            "a pin the reader needs has a mode"));
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":12,\"mode\":\"none\"}");
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":7}}"), "is the IR pin"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":11}}"), "neither on the SPI bus"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":8,\"rst\":8}}"), "two pins"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"rst\":9}}"), "pins.ss for nfc_rc522"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":8,\"rst\":99}}"), "pins must be output"));
  CHECK(hal.nfcStarts == 0 && settings.periph.nfc == PERIPH_NONE);
  CHECK(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":8,\"rst\":9},\"id\":7}") ==
        "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"id\":7}\n");
  CHECK(hal.nfcStarts == 1 && hal.nfcType == PERIPH_NFC_RC522 && hal.nfcSs == 8 && hal.nfcRst == 9);
  CHECK(settings.periph.nfc == PERIPH_NFC_RC522 && settings.periph.nfcSs == 8 && settings.periph.nfcRst == 9);
  const int taken[] = {8, 9, 11, 12, 13};
  std::string d = run(core, "{\"cmd\":\"describe\"}");
  for (unsigned i = 0; i < sizeof(taken) / sizeof(taken[0]); i++) {
    char pin[16];
    snprintf(pin, sizeof(pin), "{\"pin\":%d,", taken[i]);
    CHECK(!has(d, pin));
    char line[64];
    snprintf(line, sizeof(line), "{\"cmd\":\"pin.mode\",\"pin\":%d,\"mode\":\"out\"}", taken[i]);
    CHECK(has(run(core, line), "pin not available"));
  }
  CHECK(has(d, "\"periph\":[{\"type\":\"ir\",\"pins\":{\"tx\":7}},{\"type\":\"rf\",\"pins\":{\"tx\":5}},"
               "{\"type\":\"nfc_rc522\",\"pins\":{\"ss\":8,\"rst\":9,\"sck\":13,\"miso\":12,\"mosi\":11}}]"));
  CHECK(has(d, OMNI_HAS_PN532 ? "\"periphTypes\":[\"ir\",\"rf\",\"nfc_rc522\",\"nfc_pn532\",\"dht22\",\"ds18b20\","
                                "\"bme280\",\"sht3x\",\"aht20\",\"bh1750\",\"ws2812\",\"ir_rx\",\"rf_rx\",\"lcd_i2c\"]"
                              : "\"periphTypes\":[\"ir\",\"rf\",\"nfc_rc522\",\"dht22\",\"ds18b20\"]"));
  CHECK(has(d, "\"ir\":true,\"rf\":true"));
  CHECK(has(run(core, "{\"cmd\":\"ir.pin\",\"pin\":13}"), "that pin is used by the NFC reader"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"rf\",\"pins\":{\"tx\":9}}"), "used by the NFC reader"));
  // Setting the same reader again with the same pins does not restart it.
  run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":8,\"rst\":9}}");
  CHECK(hal.nfcStarts == 1);
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":10}}"), "\"event\":\"ack\""));
  CHECK(hal.nfcStarts == 2 && hal.nfcSs == 10 && hal.nfcRst == -1);
  CHECK(has(run(core, "{\"cmd\":\"describe\"}"), "{\"type\":\"nfc_rc522\",\"pins\":{\"ss\":10,\"sck\":13,"));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":8,\"mode\":\"in\"}"), "\"event\":\"ack\""));
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":8,\"mode\":\"none\"}");

#if OMNI_HAS_PN532
  // One reader at a time; the PN532 takes no pins of its own.
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_pn532\"}"), "periph.clear it first"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_pn532\",\"pins\":{\"ss\":3}}"), "pins has a name"));
#else
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_pn532\"}"), "has no driver for that type"));
#endif
  CHECK(run(core, "{\"cmd\":\"periph.clear\",\"type\":\"nfc_rc522\",\"id\":8}") ==
        "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"periph.clear\",\"type\":\"nfc_rc522\",\"id\":8}\n");
  CHECK(hal.nfcStarts == 3 && hal.nfcType == PERIPH_NONE && settings.periph.nfc == PERIPH_NONE);
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":13,\"mode\":\"out\"}"), "\"event\":\"ack\""));
  // Clearing what is not set is still an ack, and starts nothing.
  CHECK(has(run(core, "{\"cmd\":\"periph.clear\",\"type\":\"nfc_rc522\"}"), "\"event\":\"ack\""));
  CHECK(hal.nfcStarts == 3);
#if OMNI_HAS_PN532
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":14,\"mode\":\"in\"}");
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_pn532\",\"pins\":{}}"), "a pin the reader needs has a mode"));
  run(core, "{\"cmd\":\"pin.mode\",\"pin\":14,\"mode\":\"none\"}");
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_pn532\",\"pins\":{}}"), "\"type\":\"nfc_pn532\""));
  CHECK(hal.nfcType == PERIPH_NFC_PN532 && hal.nfcSs == -1 && hal.nfcRst == -1);
  CHECK(has(run(core, "{\"cmd\":\"describe\"}"), "{\"type\":\"nfc_pn532\",\"pins\":{\"sda\":14,\"scl\":15}}]"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":8}}"), "periph.clear it first"));
  run(core, "{\"cmd\":\"periph.clear\",\"type\":\"nfc_pn532\"}");
#endif
  CHECK(has(run(core, "{\"cmd\":\"periph.clear\",\"type\":\"ir\"}"), "\"type\":\"ir\""));
  CHECK(has(run(core, "{\"cmd\":\"periph.clear\",\"type\":\"rf\"}"), "\"type\":\"rf\""));
  CHECK(core.irPin() == -1 && core.rfPin() == -1 && settings.periph.irPin == -1 && settings.periph.rfPin == -1);
  CHECK(has(run(core, "{\"cmd\":\"describe\"}"), "\"periph\":[],"));
}

// The Uno's SPI master keeps 10 as an output, so 10 is taken unless it is ss.
static void testUnoReader() {
  FakeHal hal;
  Settings settings;
  memset(&settings, 0, sizeof(settings));
  settings.periph = periphs(-1, -1, PERIPH_NONE, -1, -1);
  Core core("uno", "fw", BOARD_UNO, hal);
  FakeSetupHal setupHal;
  Setup setup(core, settings, setupHal, 0);
  core.setExtension(&setup);
  setup.fromSerial = true;
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":8,\"rst\":9}}"), "\"event\":\"ack\""));
  CHECK(has(run(core, "{\"cmd\":\"describe\"}"), "\"pins\":{\"ss\":8,\"rst\":9,\"sck\":13,\"miso\":12,\"mosi\":11,\"hw_ss\":10}}"));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":10,\"mode\":\"in\"}"), "pin not available"));
  CHECK(has(run(core, "{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":10,\"rst\":9}}"), "\"event\":\"ack\""));
  CHECK(has(run(core, "{\"cmd\":\"describe\"}"), "\"pins\":{\"ss\":10,\"rst\":9,\"sck\":13,\"miso\":12,\"mosi\":11}}"));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":8,\"mode\":\"in\"}"), "\"event\":\"ack\""));
  // The longest periph.set fits the Uno's 96-byte line.
  CHECK(strlen("{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":10,\"rst\":9},\"id\":2147483647}") < 96);
}

static void testPeriphSettings() {
  Settings s;
  memset(&s, 0, sizeof(s));
  strcpy(s.node, "good");
  s.periph = periphs(3, 7, PERIPH_NFC_RC522, 8, 9);
  sanitizeSettings(s, BOARD_HOST);
  CHECK(s.periph.irPin == 3 && s.periph.rfPin == 7 && s.periph.nfc == PERIPH_NFC_RC522);
  CHECK(s.periph.nfcSs == 8 && s.periph.nfcRst == 9);
  // A reader on the IR pin or its bus goes; IR and RF were there first.
  s.periph = periphs(3, 7, PERIPH_NFC_RC522, 3, -1);
  sanitizeSettings(s, BOARD_HOST);
  CHECK(s.periph.irPin == 3 && s.periph.nfc == PERIPH_NONE && s.periph.nfcSs == -1);
  s.periph = periphs(13, -1, PERIPH_NFC_RC522, 8, -1);
  sanitizeSettings(s, BOARD_HOST);
  CHECK(s.periph.irPin == 13 && s.periph.nfc == PERIPH_NONE);
  // Unwritten flash: no type, and a reset pin below -1 is none.
  s.periph = periphs(-1, -1, 0xFF, 8, -1);
  sanitizeSettings(s, BOARD_HOST);
  CHECK(s.periph.nfc == PERIPH_NONE && s.periph.nfcSs == -1);
  s.periph = periphs(-7, -9, PERIPH_NFC_RC522, 8, -100);
  sanitizeSettings(s, BOARD_HOST);
  CHECK(s.periph.irPin == -1 && s.periph.rfPin == -1 && s.periph.nfc == PERIPH_NFC_RC522 && s.periph.nfcRst == -1);
  s.periph = periphs(-1, -1, PERIPH_NFC_PN532, 8, 9);
  sanitizeSettings(s, BOARD_ESP32);
  CHECK(s.periph.nfc == (OMNI_HAS_PN532 ? PERIPH_NFC_PN532 : PERIPH_NONE) && s.periph.nfcSs == -1 && s.periph.nfcRst == -1);
}

static void testNfcDebounce() {
  NfcDebounce d(1000);
  const uint8_t a[] = {0x04, 0xa1, 0xb2, 0xc3, 0xd4, 0xe5, 0xf6};
  const uint8_t b[] = {0xde, 0xad, 0xbe, 0xef};
  CHECK(d.seen(a, 7, 5000));
  // Held on the reader: read again and again, reported once.
  for (unsigned long t = 5100; t < 9000; t += 100) CHECK(!d.seen(a, 7, t));
  // A missed read or two while held is not a new presentation.
  CHECK(!d.seen(a, 7, 9800));
  // Gone for a second, then back: a new presentation.
  CHECK(d.seen(a, 7, 10800));
  CHECK(!d.seen(a, 7, 10950));
  // Another tag is reported at once, and so is the first again after it.
  CHECK(d.seen(b, 4, 11000));
  CHECK(d.seen(a, 7, 11100));
  // The same first bytes with another length is another tag.
  CHECK(d.seen(a, 4, 11200));
  CHECK(!d.seen(a, 0, 20000) && !d.seen(a, 11, 20000));
  // millis() wrapping does not stop a held tag from being held.
  NfcDebounce w(1000);
  CHECK(w.seen(b, 4, (unsigned long)0 - 256));
  CHECK(!w.seen(b, 4, 0x50));
  CHECK(w.seen(b, 4, 0x50 + 1000));
}

// The core reads every NFC_POLL_MS and reports each presentation once.
static void testNfcPolling() {
  FakeHal hal;
  Core core("door", "fw", BOARD_HOST, hal);
  Capture out;
  hal.nfcUid = {0x04, 0xa1, 0xb2, 0xc3, 0xd4, 0xe5, 0xf6};
  core.poll(out);
  CHECK(hal.nfcReads == 0);  // no reader set
  core.setPeriphs(periphs(-1, -1, PERIPH_NFC_RC522, 8, -1));
  core.poll(out);
  CHECK(out.take() == "{\"node\":\"door\",\"event\":\"nfc.scanned\",\"uid\":\"04a1b2c3d4e5f6\"}\n");
  CHECK(hal.nfcReads == 1);
  hal.now += 50;
  core.poll(out);
  CHECK(hal.nfcReads == 1);
  for (int i = 0; i < 30; i++) {
    hal.now += NFC_POLL_MS;
    core.poll(out);
  }
  CHECK(out.take().empty() && hal.nfcReads == 31);
  hal.nfcUid.clear();
  for (int i = 0; i < 10; i++) {
    hal.now += NFC_POLL_MS;
    core.poll(out);
  }
  CHECK(out.take().empty());
  hal.nfcUid = {0x04, 0xa1, 0xb2, 0xc3, 0xd4, 0xe5, 0xf6};
  hal.now += NFC_POLL_MS;
  core.poll(out);
  CHECK(has(out.take(), "\"uid\":\"04a1b2c3d4e5f6\""));
  // A read still going is carried on at once on every poll.
  hal.nfcUid = {0xde, 0xad, 0xbe, 0xef};
  hal.busyReads = 2;
  hal.now += NFC_POLL_MS;
  int reads = hal.nfcReads;
  core.poll(out);
  core.poll(out);
  CHECK(out.take().empty());
  core.poll(out);
  CHECK(hal.nfcReads == reads + 3);
  CHECK(out.take() == "{\"node\":\"door\",\"event\":\"nfc.scanned\",\"uid\":\"deadbeef\"}\n");
  // Clearing the reader stops the reads.
  core.setPeriphs(periphs(-1, -1, PERIPH_NONE, -1, -1));
  reads = hal.nfcReads;
  hal.now += 10 * NFC_POLL_MS;
  core.poll(out);
  CHECK(hal.nfcReads == reads && hal.nfcType == PERIPH_NONE);
}

static void testCrcA() {
  // ISO 14443-3 annex B examples.
  uint8_t crc[2];
  const uint8_t zero[] = {0x00, 0x00};
  crcA(zero, 2, crc);
  CHECK(crc[0] == 0xA0 && crc[1] == 0x1E);
  const uint8_t data[] = {0x12, 0x34};
  crcA(data, 2, crc);
  CHECK(crc[0] == 0x26 && crc[1] == 0xCF);
  // HLTA, as every reader library sends it.
  const uint8_t halt[] = {0x50, 0x00};
  crcA(halt, 2, crc);
  CHECK(crc[0] == 0x57 && crc[1] == 0xCD);
}

// A type A tag behind a reader, answering the way ISO 14443-3 says.
class FakeTag : public NfcTransceiver {
 public:
  std::vector<uint8_t> uid;
  bool present = true, badBcc = false, badCrc = false, halted = false;
  int halts = 0;
  int transceive(const uint8_t* tx, int txLen, uint8_t txLastBits, uint8_t* rx, int rxMax) override {
    if (!present) return -1;
    if (txLen == 1 && txLastBits == 7 && tx[0] == 0x52) {
      halted = false;
      rx[0] = 0x44;
      rx[1] = 0x00;
      return 2;
    }
    if (txLastBits || halted) return -1;
    uint8_t crc[2];
    if (txLen == 4 && tx[0] == 0x50 && tx[1] == 0x00) {
      crcA(tx, 2, crc);
      if (crc[0] == tx[2] && crc[1] == tx[3]) {
        halted = true;
        halts++;
      }
      return -1;
    }
    int level = (tx[0] - 0x93) / 2;
    if (tx[0] < 0x93 || tx[0] > 0x97 || (tx[0] & 1) == 0) return -1;
    int levels = uid.size() == 4 ? 1 : uid.size() == 7 ? 2 : 3;
    if (level >= levels) return -1;
    uint8_t part[5];
    bool more = level < levels - 1;
    int from = level * 3;
    if (more) {
      part[0] = 0x88;
      memcpy(part + 1, &uid[from], 3);
    } else {
      memcpy(part, &uid[from], 4);
    }
    part[4] = part[0] ^ part[1] ^ part[2] ^ part[3];
    if (txLen == 2 && tx[1] == 0x20) {
      if (rxMax < 5) return -1;
      memcpy(rx, part, 5);
      if (badBcc) rx[4] ^= 1;
      return 5;
    }
    if (txLen == 9 && tx[1] == 0x70 && memcmp(tx + 2, part, 5) == 0) {
      crcA(tx, 7, crc);
      if (crc[0] != tx[7] || crc[1] != tx[8] || rxMax < 3) return -1;
      rx[0] = more ? 0x04 : 0x08;
      crcA(rx, 1, rx + 1);
      if (badCrc) rx[2] ^= 1;
      return 3;
    }
    return -1;
  }
};

static void testTypeA() {
  FakeTag tag;
  uint8_t uid[NFC_UID_MAX];
  const uint8_t four[] = {0xde, 0xad, 0xbe, 0xef};
  tag.uid.assign(four, four + 4);
  CHECK(readTypeAUid(tag, uid) == 4 && memcmp(uid, four, 4) == 0);
  CHECK(tag.halts == 1);
  // A halted tag is woken again, so it reads while it stays.
  CHECK(readTypeAUid(tag, uid) == 4 && tag.halts == 2);
  const uint8_t seven[] = {0x04, 0xa1, 0xb2, 0xc3, 0xd4, 0xe5, 0xf6};
  tag.uid.assign(seven, seven + 7);
  CHECK(readTypeAUid(tag, uid) == 7 && memcmp(uid, seven, 7) == 0);
  const uint8_t ten[] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10};
  tag.uid.assign(ten, ten + 10);
  CHECK(readTypeAUid(tag, uid) == 10 && memcmp(uid, ten, 10) == 0);
  tag.badBcc = true;
  CHECK(readTypeAUid(tag, uid) == 0);
  tag.badBcc = false;
  tag.badCrc = true;
  CHECK(readTypeAUid(tag, uid) == 0);
  tag.badCrc = false;
  tag.present = false;
  CHECK(readTypeAUid(tag, uid) == 0);
}

#if OMNI_HAS_PN532
static void testPn532Frames() {
  uint8_t frame[16];
  // The frames every PN532 driver sends: GetFirmwareVersion, SAMConfiguration
  // normal mode, InListPassiveTarget for one 106 kbps type A target.
  const uint8_t version[] = {0x02};
  CHECK(pn532Frame(version, 1, frame) == 9);
  const uint8_t versionFrame[] = {0x00, 0x00, 0xFF, 0x02, 0xFE, 0xD4, 0x02, 0x2A, 0x00};
  CHECK(memcmp(frame, versionFrame, 9) == 0);
  const uint8_t sam[] = {0x14, 0x01, 0x14, 0x01};
  const uint8_t samFrame[] = {0x00, 0x00, 0xFF, 0x05, 0xFB, 0xD4, 0x14, 0x01, 0x14, 0x01, 0x02, 0x00};
  CHECK(pn532Frame(sam, 4, frame) == 12 && memcmp(frame, samFrame, 12) == 0);
  const uint8_t list[] = {0x4A, 0x01, 0x00};
  const uint8_t listFrame[] = {0x00, 0x00, 0xFF, 0x04, 0xFC, 0xD4, 0x4A, 0x01, 0x00, 0xE1, 0x00};
  CHECK(pn532Frame(list, 3, frame) == 11 && memcmp(frame, listFrame, 11) == 0);

  // A reply listing one tag with a 7-byte UID.
  uint8_t reply[] = {0x00, 0x00, 0xFF, 0x0F, 0xF1, 0xD5, 0x4B, 0x01, 0x01, 0x00, 0x44, 0x00,
                     0x07, 0x04, 0xa1, 0xb2, 0xc3, 0xd4, 0xe5, 0xf6, 0x00, 0x00};
  uint8_t sum = 0;
  for (int i = 5; i < 20; i++) sum = (uint8_t)(sum + reply[i]);
  reply[20] = (uint8_t)(0x100 - sum);
  const uint8_t* payload = 0;
  int n = pn532Payload(reply, sizeof(reply), &payload);
  CHECK(n == 14 && payload == reply + 6);
  uint8_t uid[NFC_UID_MAX];
  CHECK(pn532ListedUid(payload, n, uid) == 7 && uid[0] == 0x04 && uid[6] == 0xf6);
  // No tag in the field.
  const uint8_t none[] = {0x00, 0x00, 0xFF, 0x03, 0xFD, 0xD5, 0x4B, 0x00, 0xE0, 0x00};
  n = pn532Payload(none, sizeof(none), &payload);
  CHECK(n == 2 && pn532ListedUid(payload, n, uid) == 0);
  // Bad checksums, the ACK frame, truncation and a frame from the host are not replies.
  reply[20] ^= 1;
  CHECK(pn532Payload(reply, sizeof(reply), &payload) == -1);
  reply[20] ^= 1;
  reply[4] ^= 1;
  CHECK(pn532Payload(reply, sizeof(reply), &payload) == -1);
  reply[4] ^= 1;
  CHECK(pn532Payload(reply, 15, &payload) == -1);
  const uint8_t ack[] = {0x00, 0x00, 0xFF, 0x00, 0xFF, 0x00};
  CHECK(pn532Payload(ack, sizeof(ack), &payload) == -1);
  CHECK(pn532Payload(listFrame, sizeof(listFrame), &payload) == -1);
  // A UID length a type A tag cannot have.
  const uint8_t odd[] = {0x4B, 0x01, 0x01, 0x00, 0x44, 0x00, 0x05, 1, 2, 3, 4, 5};
  CHECK(pn532ListedUid(odd, sizeof(odd), uid) == 0);
  const uint8_t shortUid[] = {0x4B, 0x01, 0x01, 0x00, 0x44, 0x00, 0x07, 1, 2, 3};
  CHECK(pn532ListedUid(shortUid, sizeof(shortUid), uid) == 0);
}
#endif

// A board with its setup commands, taken over USB, for the part tests.
struct Bench {
  FakeHal hal;
  Settings settings;
  Core core;
  FakeSetupHal setupHal;
  Setup setup;
  explicit Bench(const BoardProfile& board = BOARD_HOST)
      : settings(blank()), core(settings.node, "fw", board, hal), setup(core, settings, setupHal, 38950) {
    core.setExtension(&setup);
    setup.fromSerial = true;
  }
  static Settings blank() {
    Settings s;
    memset(&s, 0, sizeof(s));
    s.periph = noPeriphs();
    strcpy(s.node, "bench");
#if OMNI_HAS_SLEEP
    s.sleep.awakeS = 15;
#endif
    return s;
  }
  std::string run(const char* line) { return ::run(core, line); }
  std::string poll() {
    Capture out;
    core.poll(out);
    return out.take();
  }
  // Moves the clock on in steps, polling at each, and returns every line.
  std::string after(unsigned long ms, unsigned long step = 10) {
    std::string lines;
    for (unsigned long t = 0; t < ms; t += step) {
      hal.now += step;
      lines += poll();
    }
    return lines;
  }
};

static void testSensorMaths() {
  // DHT22 datasheet example: 65.2 %, -10.1 C, and a checksum that fails.
  uint8_t dht[5] = {0x02, 0x8C, 0x80, 0x65, 0x73};
  Reading t = 0, h = 0;
  CHECK(dhtDecode(dht, &t, &h) && h == 6520 && t == -1010);
  dht[4] = 0;
  CHECK(!dhtDecode(dht, &t, &h));
  // The 1-Wire CRC application note's ROM example, and the SHT3x datasheet's CRC example.
  const uint8_t rom[] = {0x02, 0x1C, 0xB8, 0x01, 0x00, 0x00, 0x00};
  CHECK(crc8OneWire(rom, 7) == 0xA2);
  const uint8_t beef[] = {0xBE, 0xEF};
  CHECK(crc8Poly31(beef, 2) == 0x92);
  // DS18B20: +25.0625 C is 0x0191.
  uint8_t scratch[9] = {0x91, 0x01, 0x4B, 0x46, 0x7F, 0xFF, 0x0F, 0x10, 0};
  scratch[8] = crc8OneWire(scratch, 8);
  CHECK(ds18b20Decode(scratch, &t) && t == 2506);
  scratch[0] = 0x5E;  // -10.125 C is 0xFF5E
  scratch[1] = 0xFF;
  scratch[8] = crc8OneWire(scratch, 8);
  CHECK(ds18b20Decode(scratch, &t) && t == -1012);
  scratch[8] ^= 1;
  CHECK(!ds18b20Decode(scratch, &t));
  uint8_t empty[9];
  memset(empty, 0xFF, sizeof(empty));
  CHECK(!ds18b20Decode(empty, &t));
#if OMNI_HAS_I2C
  // The BMP280 datasheet's worked example (3.12): 25.08 C and 100653.27 Pa.
  Bme280Calib c;
  memset(&c, 0, sizeof(c));
  c.t1 = 27504, c.t2 = 26435, c.t3 = -1000;
  c.p1 = 36477, c.p2 = -10685, c.p3 = 3024, c.p4 = 2855, c.p5 = 140, c.p6 = -7, c.p7 = 15500, c.p8 = -14600, c.p9 = 6000;
  int32_t fine;
  CHECK(bme280Temperature(c, 519888, &fine) == 2508 && fine == 128422);
  CHECK(bme280PressureQ24(c, 415148, fine) / 256 == 100653);
  // The calibration registers, little endian, H4 and H5 sharing 0xE5.
  uint8_t low[26], high[7] = {0x6A, 0x01, 0x00, 0x13, 0x29, 0x03, 0x1E};
  for (int i = 0; i < 26; i++) low[i] = (uint8_t)i;
  low[25] = 75;
  Bme280Calib read;
  bme280Calib(low, high, &read);
  CHECK(read.t1 == 0x0100 && read.p9 == (int16_t)0x1716 && read.h1 == 75 && read.h2 == 362);
  CHECK(read.h4 == 0x139 && read.h5 == 0x32 && read.h6 == 30);
  read.t1 = 27504, read.t2 = 26435, read.t3 = -1000;
  bme280Temperature(read, 519888, &fine);
  uint32_t rh = bme280HumidityQ10(read, 30000, fine);
  CHECK(rh > 0 && rh <= 102400);
  // SHT3x and AHT20 replies built from 21.5 C and 40 %.
  uint8_t sht[6] = {0x61, 0x47, 0, 0x66, 0x66, 0};
  sht[2] = crc8Poly31(sht, 2);
  sht[5] = crc8Poly31(sht + 3, 2);
  CHECK(sht3xDecode(sht, &t, &h) && t == 2150 && h == 4000);
  sht[5] ^= 1;
  CHECK(!sht3xDecode(sht, &t, &h));
  uint32_t ah = (uint32_t)((4000ULL << 20) / 10000), at = (uint32_t)((7150ULL << 20) / 20000);
  uint8_t aht[7] = {0x18, (uint8_t)(ah >> 12), (uint8_t)(ah >> 4), (uint8_t)(((ah & 15) << 4) | (at >> 16)),
                    (uint8_t)(at >> 8), (uint8_t)at, 0};
  aht[6] = crc8Poly31(aht, 6);
  CHECK(aht20Decode(aht, &t, &h) && t == 2150 && h == 4000);
  aht[0] |= 0x80;  // busy
  aht[6] = crc8Poly31(aht, 6);
  CHECK(!aht20Decode(aht, &t, &h));
  CHECK(bh1750Lux(1000) == 83333);
  CHECK(strcmp(i2cPartName(0x76), "bme280") == 0 && strcmp(i2cPartName(0x3C), "ssd1306") == 0 && !i2cPartName(0x11));
#endif
}

// A DHT22 reads 2 s after it is attached, then on its period; a sensor that
// stops answering says so once.
static void testSensorSchedule() {
  Bench b;
  b.hal.dht[0] = 0x01, b.hal.dht[1] = 0x90, b.hal.dht[2] = 0x00, b.hal.dht[3] = 0xD7;  // 40.0 %, 21.5 C
  b.hal.dht[4] = (uint8_t)(0x01 + 0x90 + 0xD7);
  CHECK(has(b.run("{\"cmd\":\"sensor.read\",\"type\":\"dht22\"}"), "no sensor of that type is set"));
  CHECK(b.run("{\"cmd\":\"periph.set\",\"type\":\"dht22\",\"pins\":{\"data\":4},\"id\":1}") ==
        "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"periph.set\",\"type\":\"dht22\",\"id\":1}\n");
  CHECK(has(b.run("{\"cmd\":\"describe\"}"), "\"periph\":[{\"type\":\"dht22\",\"pins\":{\"data\":4}}]"));
  CHECK(has(b.run("{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"in\"}"), "pin not available"));
  CHECK(has(b.run("{\"cmd\":\"sensor.read\",\"type\":\"dht22\"}"), "no reading yet"));
  CHECK(b.after(1990).empty() && b.hal.dhtReads == 0);
  CHECK(b.after(10) == "{\"node\":\"bench\",\"event\":\"sensor\",\"type\":\"dht22\",\"temperature\":21.50,\"humidity\":40.00}\n");
  CHECK(b.run("{\"cmd\":\"sensor.read\",\"type\":\"dht22\",\"id\":5}") ==
        "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"sensor.read\",\"type\":\"dht22\",\"temperature\":21.50,"
        "\"humidity\":40.00,\"id\":5}\n");
  // Every 60 s by default; sensor.every changes it, and 1 s is too often for a DHT22.
  CHECK(b.after(59000, 1000).empty());
  CHECK(has(b.after(1000, 1000), "\"event\":\"sensor\""));
  CHECK(has(b.run("{\"cmd\":\"sensor.every\",\"type\":\"dht22\",\"s\":1}"), "2 or more for the DHT22"));
  CHECK(has(b.run("{\"cmd\":\"sensor.every\",\"type\":\"dht22\",\"s\":5}"), "\"cmd\":\"sensor.every\",\"type\":\"dht22\",\"s\":5"));
  CHECK(has(b.poll(), "\"event\":\"sensor\""));  // a shorter period reads at once
  b.hal.dhtOk = false;
  std::string lines = b.after(20000, 1000);
  CHECK(lines == "{\"node\":\"bench\",\"event\":\"sensor\",\"type\":\"dht22\",\"error\":\"no reading: check the wiring\"}\n");
  CHECK(has(b.run("{\"cmd\":\"sensor.read\",\"type\":\"dht22\"}"), "no reading: check the wiring"));
  b.hal.dhtOk = true;
  CHECK(has(b.after(5000, 1000), "\"temperature\":21.50"));
  // A negative temperature keeps its sign below one degree.
  b.hal.dht[2] = 0x80, b.hal.dht[3] = 0x05;  // -0.5 C
  b.hal.dht[4] = (uint8_t)(0x01 + 0x90 + 0x80 + 0x05);
  CHECK(has(b.after(5000, 1000), "\"temperature\":-0.50"));
  // The report before sleeping repeats the last reading.
  Capture out;
  b.core.reportReadings(out);
  CHECK(out.take() == "{\"node\":\"bench\",\"event\":\"sensor\",\"type\":\"dht22\",\"temperature\":-0.50,\"humidity\":40.00}\n");
  CHECK(has(b.run("{\"cmd\":\"periph.clear\",\"type\":\"dht22\"}"), "\"event\":\"ack\""));
  CHECK(b.after(10000, 1000).empty());
}

// A DS18B20 converts for 750 ms between the two halves of a read.
static void testOneWire() {
  Bench b;
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"ds18b20\",\"pins\":{\"data\":5}}"), "\"event\":\"ack\""));
  uint8_t scratch[9] = {0x91, 0x01, 0x4B, 0x46, 0x7F, 0xFF, 0x0F, 0x10, 0};
  scratch[8] = crc8OneWire(scratch, 8);
  b.hal.wire.assign(scratch, scratch + 9);
  CHECK(b.after(2000).empty());
  CHECK(b.hal.wireWrites.size() == 2 && b.hal.wireWrites[0] == 0xCC && b.hal.wireWrites[1] == 0x44);
  CHECK(b.after(740).empty());
  CHECK(has(b.after(20), "\"type\":\"ds18b20\",\"temperature\":25.06}"));
  CHECK(b.hal.wireWrites.size() == 4 && b.hal.wireWrites[3] == 0xBE);
  b.hal.wirePresent = false;
  CHECK(has(b.after(61000, 1000), "\"error\""));
}

static void testPartPins() {
  Bench b;
  // A part's data pin must be an output and an input, and free.
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"dht22\"}"), "needs pins.data"));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"dht22\",\"pins\":{\"tx\":4}}"), "pins has a name"));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"dht22\",\"pins\":{\"data\":16}}"), "pins must be output pins"));
  run(b.core, "{\"cmd\":\"periph.set\",\"type\":\"ir\",\"pins\":{\"tx\":4}}");
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"dht22\",\"pins\":{\"data\":4}}"), "that pin is the IR pin"));
  run(b.core, "{\"cmd\":\"pin.mode\",\"pin\":6,\"mode\":\"out\"}");
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"dht22\",\"pins\":{\"data\":6}}"), "a pin the part needs has a mode"));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"dht22\",\"pins\":{\"data\":5}}"), "\"event\":\"ack\""));
  CHECK(has(b.run("{\"cmd\":\"ir.pin\",\"pin\":5}"), "used by another part"));
  CHECK(b.settings.periph.parts[0].type == PERIPH_DHT22 && b.settings.periph.parts[0].pin == 5);
#if OMNI_SMALL_BOARD
  // The Uno holds one part, and has no I2C parts, LED strip or receivers.
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"ds18b20\",\"pins\":{\"data\":7}}"), "one part at a time"));
  const char* missing[] = {"bme280", "sht3x", "aht20", "bh1750", "ws2812", "ir_rx", "rf_rx"};
  for (unsigned i = 0; i < sizeof(missing) / sizeof(missing[0]); i++) {
    std::string line = std::string("{\"cmd\":\"periph.set\",\"type\":\"") + missing[i] + "\"}";
    CHECK(has(b.run(line.c_str()), "has no driver for that type"));
  }
  CHECK(has(b.run("{\"cmd\":\"i2c.scan\"}"), "unknown command"));
#else
  // Setting a type again moves it.
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"dht22\",\"pins\":{\"data\":7}}"), "\"event\":\"ack\""));
  CHECK(b.settings.periph.parts[0].pin == 7 && !findPart(b.settings.periph, PERIPH_DS18B20));
  CHECK(has(b.run("{\"cmd\":\"pin.mode\",\"pin\":5,\"mode\":\"in\"}"), "\"event\":\"ack\""));
  run(b.core, "{\"cmd\":\"pin.mode\",\"pin\":5,\"mode\":\"none\"}");
  // I2C parts share the bus with each other and the PN532, not with a pin part.
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"bme280\",\"pins\":{\"data\":3}}"), "pins has a name"));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"bme280\",\"address\":119}"), "\"event\":\"ack\""));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"sht3x\",\"address\":70}"), "not one this part answers at"));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"aht20\",\"address\":57}"), "not one this part answers at"));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"sht3x\"}"), "\"event\":\"ack\""));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"nfc_pn532\"}"), "\"event\":\"ack\""));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"ds18b20\",\"pins\":{\"data\":14}}"), "that pin is used by"));
  std::string d = b.run("{\"cmd\":\"describe\"}");
  CHECK(has(d, "{\"type\":\"nfc_pn532\",\"pins\":{\"sda\":14,\"scl\":15}},{\"type\":\"dht22\",\"pins\":{\"data\":7}},"
               "{\"type\":\"bme280\",\"pins\":{\"sda\":14,\"scl\":15},\"address\":119},"
               "{\"type\":\"sht3x\",\"pins\":{\"sda\":14,\"scl\":15},\"address\":68}"));
  CHECK(b.hal.applied >= 4);
  // Receivers take input pins, LED strips output pins and a count.
  Bench e(BOARD_ESP32);
  CHECK(has(e.run("{\"cmd\":\"periph.set\",\"type\":\"ir_rx\",\"pins\":{\"rx\":34}}"), "\"event\":\"ack\""));
  CHECK(has(e.run("{\"cmd\":\"periph.set\",\"type\":\"ws2812\",\"pins\":{\"data\":35},\"count\":8}"), "output pins"));
  CHECK(has(e.run("{\"cmd\":\"periph.set\",\"type\":\"ws2812\",\"pins\":{\"data\":5}}"), "count is the number of LEDs"));
  CHECK(has(e.run("{\"cmd\":\"periph.set\",\"type\":\"ws2812\",\"pins\":{\"data\":5},\"count\":301}"), "count is"));
  CHECK(has(e.run("{\"cmd\":\"periph.set\",\"type\":\"ws2812\",\"pins\":{\"data\":5},\"count\":30}"), "\"event\":\"ack\""));
  CHECK(has(e.run("{\"cmd\":\"periph.set\",\"type\":\"rf_rx\",\"pins\":{\"rx\":1}}"), "input pin"));
  CHECK(has(e.run("{\"cmd\":\"describe\"}"), "{\"type\":\"ws2812\",\"pins\":{\"data\":5},\"count\":30}"));
  // Stored parts are checked again at boot.
  Settings s = Bench::blank();
  s.periph.parts[0] = {PERIPH_WS2812, 5, 30, -1};
  s.periph.parts[1] = {PERIPH_WS2812, 6, 30, -1};  // a second strip goes
  s.periph.parts[2] = {PERIPH_BME280, 9, 0x55, -1};  // not an address it answers at
  s.periph.parts[3] = {PERIPH_IR_RX, 5, 0, -1};  // the strip's pin
  s.periph.parts[4] = {200, 1, 0, -1};
  s.periph.parts[5] = {PERIPH_SHT3X, 9, 0x45, -1};
  sanitizeSettings(s, BOARD_ESP32);
  CHECK(s.periph.parts[0].type == PERIPH_WS2812 && s.periph.parts[1].type == PERIPH_SHT3X);
  CHECK(s.periph.parts[1].pin == -1 && s.periph.parts[1].arg == 0x45 && s.periph.parts[2].type == PERIPH_NONE);
#endif
}

#if OMNI_HAS_I2C
static void testI2cSensors() {
  Bench b;
  b.hal.i2c = {0x44, 0x23, 0x38, 0x3C};
  uint8_t sht[6] = {0x61, 0x47, 0, 0x66, 0x66, 0};
  sht[2] = crc8Poly31(sht, 2);
  sht[5] = crc8Poly31(sht + 3, 2);
  b.hal.replies[0x44].assign(sht, sht + 6);
  b.hal.replies[0x23] = {0x03, 0xE8};  // 1000 counts
  // An AHT20 that is not calibrated yet is asked to, then measures.
  b.hal.replies[0x38] = {0x10};
  run(b.core, "{\"cmd\":\"periph.set\",\"type\":\"sht3x\"}");
  run(b.core, "{\"cmd\":\"periph.set\",\"type\":\"bh1750\"}");
  run(b.core, "{\"cmd\":\"periph.set\",\"type\":\"aht20\"}");
  std::string lines = b.after(2300);
  CHECK(has(lines, "{\"node\":\"bench\",\"event\":\"sensor\",\"type\":\"sht3x\",\"temperature\":21.50,\"humidity\":40.00}"));
  CHECK(has(lines, "\"type\":\"bh1750\",\"lux\":833.33}"));
  CHECK(b.hal.writes[0x44][0] == std::vector<uint8_t>({0x24, 0x00}));
  CHECK(b.hal.writes[0x38].size() == 1 && b.hal.writes[0x38][0] == std::vector<uint8_t>({0xBE, 0x08, 0x00}));
  // Still not calibrated after being asked is a failed read.
  CHECK(has(lines, "\"type\":\"aht20\",\"error\""));
  // The scan lists what answers.
  std::string scan = b.run("{\"cmd\":\"i2c.scan\",\"id\":4}");
  CHECK(scan == "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"i2c.scan\",\"sda\":14,\"scl\":15,\"found\":[{\"address\":35,"
                "\"part\":\"bh1750\"},{\"address\":56,\"part\":\"aht20\"},{\"address\":60,\"part\":\"ssd1306\"},"
                "{\"address\":68,\"part\":\"sht3x\"}],\"id\":4}\n");
  // With no I2C part the scan starts the bus and stops it again, unless its
  // pins are in use.
  Bench idle;
  idle.hal.i2c = {0x77};
  idle.hal.replies[0x77] = {0x58};  // a BMP280's chip id
  CHECK(has(idle.run("{\"cmd\":\"i2c.scan\"}"), "\"found\":[{\"address\":119,\"part\":\"bmp280\"}]"));
  CHECK(!idle.hal.busOn);
  run(idle.core, "{\"cmd\":\"pin.mode\",\"pin\":14,\"mode\":\"in\"}");
  CHECK(has(idle.run("{\"cmd\":\"i2c.scan\"}"), "the I2C pins have a mode"));
}
#endif

#if OMNI_HAS_LEDS
static void testLeds() {
  Bench b;
  CHECK(has(b.run("{\"cmd\":\"led.fill\",\"r\":1,\"g\":2,\"b\":3}"), "no LED strip is set"));
  run(b.core, "{\"cmd\":\"periph.set\",\"type\":\"ws2812\",\"pins\":{\"data\":5},\"count\":10}");
  b.poll();
  CHECK(b.run("{\"cmd\":\"led.fill\",\"r\":255,\"g\":128,\"b\":0,\"id\":3}") ==
        "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"led.fill\",\"id\":3}\n");
  CHECK(b.hal.pixels[9][0] == 255 && b.hal.pixels[9][1] == 128 && b.hal.shows.back() == 255);
  CHECK(has(b.run("{\"cmd\":\"led.fill\",\"r\":256,\"g\":0,\"b\":0}"), "each 0 to 255"));
  CHECK(has(b.run("{\"cmd\":\"led.brightness\",\"value\":50}"), "\"value\":50"));
  CHECK(b.hal.shows.back() == 127);
  // A still strip is shown once, not every poll.
  size_t shows = b.hal.shows.size();
  b.after(1000);
  CHECK(b.hal.shows.size() == shows);
  CHECK(has(b.run("{\"cmd\":\"led.power\",\"value\":false}"), "\"value\":0"));
  CHECK(b.hal.shows.back() == 0);
  CHECK(has(b.run("{\"cmd\":\"led.pixel\",\"index\":10,\"r\":1,\"g\":1,\"b\":1}"), "index is 0 to"));
  CHECK(has(b.run("{\"cmd\":\"led.pixel\",\"index\":2,\"r\":0,\"g\":0,\"b\":9}"), "\"event\":\"ack\""));
  CHECK(b.hal.pixels[2][2] == 9 && b.hal.pixels[3][0] == 255 && b.hal.shows.back() == 127);
  // Effects move with time.
  CHECK(has(b.run("{\"cmd\":\"led.effect\",\"name\":\"sparkle\"}"), "solid, rainbow, breathe or chase"));
  CHECK(has(b.run("{\"cmd\":\"led.effect\",\"name\":\"rainbow\",\"speed\":0}"), "speed is 1 to 100"));
  CHECK(has(b.run("{\"cmd\":\"led.effect\",\"name\":\"rainbow\",\"speed\":50}"), "\"event\":\"ack\""));
  uint8_t before = b.hal.pixels[0][0], beforeG = b.hal.pixels[0][1];
  b.after(1000);
  CHECK(b.hal.shows.size() > shows + 40);
  CHECK(b.hal.pixels[0][0] != before || b.hal.pixels[0][1] != beforeG);
  b.run("{\"cmd\":\"led.effect\",\"name\":\"breathe\"}");
  std::vector<int> levels;
  for (int i = 0; i < 100; i++) {
    b.after(30);
    levels.push_back(b.hal.shows.back());
  }
  CHECK(*std::max_element(levels.begin(), levels.end()) > *std::min_element(levels.begin(), levels.end()) + 50);
  b.run("{\"cmd\":\"led.effect\",\"name\":\"chase\"}");
  int lit = 0;
  for (int i = 0; i < 10; i++) lit += b.hal.pixels[i][0] != 0;
  CHECK(lit >= 3 && lit <= 4);
}
#endif

#if OMNI_HAS_RX
static std::vector<uint16_t> timings(int (*encode)(uint16_t*)) {
  uint16_t us[IR_RAW_MAX];
  int n = encode(us);
  return std::vector<uint16_t>(us, us + n);
}

static void testIrCodes() {
  // Each protocol's frame decodes back to what made it.
  std::vector<uint16_t> nec = timings([](uint16_t* us) { return necTimings(necFrame(4, 8), us); });
  CHECK(nec.size() == 67);
  IrCode c = decodeIr(nec.data(), (int)nec.size());
  CHECK(c.protocol == IrCode::NEC && c.address == 4 && c.command == 8);
  nec = timings([](uint16_t* us) { return necTimings(necFrame(0x1234, 0x56), us); });
  c = decodeIr(nec.data(), (int)nec.size());
  CHECK(c.protocol == IrCode::NEC && c.address == 0x1234 && c.command == 0x56);
  // Receivers stretch marks and shorten spaces.
  for (size_t i = 0; i < nec.size(); i++) nec[i] = (uint16_t)(i % 2 ? nec[i] - 90 : nec[i] + 90);
  CHECK(decodeIr(nec.data(), (int)nec.size()).protocol == IrCode::NEC);
  const uint16_t repeat[] = {9000, 2250, 560};
  CHECK(decodeIr(repeat, 3).protocol == IrCode::NONE);
  std::vector<uint16_t> sony = timings([](uint16_t* us) { return sonyTimings(0x95, 12, us); });
  CHECK(sony.size() == 25);
  c = decodeIr(sony.data(), (int)sony.size());
  CHECK(c.protocol == IrCode::SONY && c.code == 0x95 && c.bits == 12);
  sony = timings([](uint16_t* us) { return sonyTimings(0xABCDE, 20, us); });
  c = decodeIr(sony.data(), (int)sony.size());
  CHECK(c.protocol == IrCode::SONY && c.code == 0xABCDE && c.bits == 20);
  for (int address = 0; address < 32; address += 7) {
    for (int command = 0; command < 128; command += 13) {
      for (int toggle = 0; toggle < 2; toggle++) {
        uint16_t us[IR_RAW_MAX];
        int n = rc5Timings((uint8_t)address, (uint8_t)command, (uint8_t)toggle, us);
        c = decodeIr(us, n);
        CHECK(c.protocol == IrCode::RC5 && c.address == address && c.command == command && c.toggle == toggle);
      }
    }
  }
  // Anything else long enough is raw; a short burst is noise.
  const uint16_t odd[] = {3000, 1000, 500, 500, 500, 1500, 500, 500, 500, 1500, 500, 500, 500};
  CHECK(decodeIr(odd, 13).protocol == IrCode::RAW && decodeIr(odd, 5).protocol == IrCode::NONE);

  // RF: a frame as RCSwitch sends it decodes in every protocol.
  for (int number = 1; number <= 3; number++) {
    RfProtocol p;
    rfProtocol(number, &p);
    uint16_t us[66];
    for (int i = 0; i <= 24; i++) rfPulse(p, 5393, 24, i, &us[2 * i], &us[2 * i + 1]);
    RfCode rf = decodeRf(us, 50);
    CHECK(rf.code == 5393 && rf.bits == 24 && rf.protocol == number && rf.pulseUs == p.pulseUs);
    us[10] = (uint16_t)(us[10] * 3);  // a pulse no protocol has
    CHECK(decodeRf(us, 50).bits == 0);
  }
  uint16_t shortFrame[6] = {350, 1050, 350, 1050, 350, 10850};
  CHECK(decodeRf(shortFrame, 6).bits == 0);
}

static void testIrSendProtocols() {
  FakeHal hal;
  Core core("tv", "fw", BOARD_HOST, hal);
  CHECK(has(run(core, "{\"cmd\":\"ir.send\",\"protocol\":\"SONY\",\"code\":149,\"bits\":12,\"id\":2}"),
            "\"cmd\":\"ir.send\",\"id\":2"));
  CHECK(hal.raw.size() == 1 && hal.raw[0].khz == 40 && hal.raw[0].us.size() == 77);
  // Three frames, each starting 45 ms after the last.
  uint32_t frame = 0;
  for (int i = 0; i < 26; i++) frame += hal.raw[0].us[i];
  CHECK(frame == 45000);
  CHECK(has(run(core, "{\"cmd\":\"ir.send\",\"protocol\":\"SONY\",\"code\":4096,\"bits\":12}"), "more bits than bits"));
  CHECK(has(run(core, "{\"cmd\":\"ir.send\",\"protocol\":\"SONY\",\"code\":1,\"bits\":13}"), "12, 15 or 20"));
  CHECK(has(run(core, "{\"cmd\":\"ir.send\",\"protocol\":\"RC5\",\"address\":5,\"command\":12,\"toggle\":1}"), "ack"));
  CHECK(hal.raw.back().khz == 36);
  IrCode c = decodeIr(hal.raw.back().us.data(), (int)hal.raw.back().us.size());
  CHECK(c.protocol == IrCode::RC5 && c.address == 5 && c.command == 12 && c.toggle == 1);
  CHECK(has(run(core, "{\"cmd\":\"ir.send\",\"protocol\":\"RC5\",\"address\":32,\"command\":1}"), "0 to 31"));
  // A raw code as long as a line allows, and its errors.
  std::string raw;
  for (int i = 0; i < 200; i++) raw += (i ? "," : "") + std::to_string(500 + i);
  std::string line = "{\"cmd\":\"ir.send\",\"protocol\":\"raw\",\"khz\":38,\"raw\":\"" + raw + "\",\"id\":9}";
  CHECK((int)line.size() < LINE_LIMIT);
  CHECK(has(run(core, line.c_str()), "\"id\":9"));
  CHECK(hal.raw.back().us.size() == 200 && hal.raw.back().us[199] == 699 && hal.raw.back().khz == 38);
  CHECK(has(run(core, ("{\"cmd\":\"ir.send\",\"protocol\":\"raw\",\"raw\":\"" + raw + ",1\"}").c_str()), "up to 200"));
  CHECK(has(run(core, "{\"cmd\":\"ir.send\",\"protocol\":\"raw\",\"raw\":\"9000,x\"}"), "up to 200"));
  CHECK(has(run(core, "{\"cmd\":\"ir.send\",\"protocol\":\"raw\",\"raw\":\"9000,0\"}"), "up to 200"));
  CHECK(has(run(core, "{\"cmd\":\"ir.send\",\"protocol\":\"raw\",\"raw\":\"9000,4500\",\"khz\":20}"), "khz is 30 to 60"));
  CHECK(has(run(core, "{\"cmd\":\"ir.send\",\"protocol\":\"JVC\"}"), "NEC, SONY, RC5 or raw"));
  // Only raw and data may be longer than a field.
  std::string longName(100, 'x');
  CHECK(has(run(core, ("{\"cmd\":\"node.set\",\"name\":\"" + longName + "\"}").c_str()), "value too long"));
}

static void testReceivers() {
  Bench b;
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"ir_rx\",\"pins\":{\"rx\":3}}"), "\"event\":\"ack\""));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"rf_rx\",\"pins\":{\"rx\":2}}"), "\"event\":\"ack\""));
  uint16_t us[IR_RAW_MAX];
  int n = necTimings(necFrame(4, 8), us);
  b.hal.burst[RX_IR].assign(us, us + n);
  CHECK(b.poll() == "{\"node\":\"bench\",\"event\":\"ir.received\",\"protocol\":\"NEC\",\"address\":4,\"command\":8}\n");
  // The same code again at once is a held key; later it is a new press.
  b.hal.burst[RX_IR].assign(us, us + n);
  b.hal.now += 100;
  CHECK(b.poll().empty());
  b.hal.burst[RX_IR].assign(us, us + n);
  b.hal.now += 400;
  CHECK(has(b.poll(), "\"command\":8"));
  n = sonyTimings(0x95, 12, us);
  b.hal.burst[RX_IR].assign(us, us + n);
  CHECK(has(b.poll(), "\"protocol\":\"SONY\",\"code\":149,\"bits\":12}"));
  n = rc5Timings(5, 70, 1, us);
  b.hal.burst[RX_IR].assign(us, us + n);
  CHECK(has(b.poll(), "\"protocol\":\"RC5\",\"address\":5,\"command\":70,\"toggle\":1}"));
  const uint16_t odd[] = {3000, 1000, 500, 500, 500, 1500, 500, 500, 500, 1500, 500, 500, 500};
  b.hal.burst[RX_IR].assign(odd, odd + 13);
  CHECK(has(b.poll(), "\"protocol\":\"raw\",\"raw\":\"3000,1000,500,500,500,1500,500,500,500,1500,500,500,500\"}"));
  RfProtocol p;
  rfProtocol(2, &p);
  for (int i = 0; i <= 24; i++) rfPulse(p, 5393, 24, i, &us[2 * i], &us[2 * i + 1]);
  b.hal.burst[RX_RF].assign(us, us + 50);
  CHECK(b.poll() == "{\"node\":\"bench\",\"event\":\"rf.received\",\"code\":5393,\"bits\":24,\"protocol\":2,\"pulse\":650}\n");
  b.hal.burst[RX_RF].assign(us, us + 50);
  b.hal.now += 200;
  CHECK(b.poll().empty());
}
#endif

// The Uno's limits with Wi-Fi are no real board, and its 24-byte values
// cannot carry a key, so the update tests run on the Wi-Fi boards' limits.
#if OMNI_HAS_UPDATE && !OMNI_SMALL_BOARD
static std::string hexOf(const uint8_t* d, int n) {
  char buf[129];
  toHex(d, n, buf);
  return buf;
}

static std::string base64(const uint8_t* d, size_t n) {
  static const char* table = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  std::string out;
  for (size_t i = 0; i < n; i += 3) {
    uint32_t v = (uint32_t)d[i] << 16 | (i + 1 < n ? (uint32_t)d[i + 1] << 8 : 0) | (i + 2 < n ? d[i + 2] : 0);
    out += table[(v >> 18) & 63];
    out += table[(v >> 12) & 63];
    out += i + 1 < n ? table[(v >> 6) & 63] : '=';
    out += i + 2 < n ? table[v & 63] : '=';
  }
  return out;
}

static void testHashes() {
  uint8_t out[32];
  Sha256 sha;
  sha.finish(out);
  CHECK(hexOf(out, 32) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
  sha.add((const uint8_t*)"abc", 3);
  sha.finish(out);
  CHECK(hexOf(out, 32) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
  const char* two = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq";
  for (size_t i = 0; i < strlen(two); i++) sha.add((const uint8_t*)two + i, 1);
  sha.finish(out);
  CHECK(hexOf(out, 32) == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
  std::string million(1000000, 'a');
  sha.add((const uint8_t*)million.data(), (uint32_t)million.size());
  sha.finish(out);
  CHECK(hexOf(out, 32) == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0");
  // RFC 4231 test cases 1 and 6 (a key longer than a block).
  uint8_t key[131];
  memset(key, 0x0b, 20);
  hmacSha256(key, 20, (const uint8_t*)"Hi There", 8, out);
  CHECK(hexOf(out, 32) == "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7");
  memset(key, 0xaa, sizeof(key));
  const char* big = "Test Using Larger Than Block-Size Key - Hash Key First";
  hmacSha256(key, 131, (const uint8_t*)big, (int)strlen(big), out);
  CHECK(hexOf(out, 32) == "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54");
  uint8_t bytes[8];
  CHECK(base64Decode("aGVsbG8=", 8, bytes, 8) == 5 && memcmp(bytes, "hello", 5) == 0);
  CHECK(base64Decode("aGk=", 4, bytes, 8) == 2 && base64Decode("aGVsbG8hIQ==", 12, bytes, 8) == 7);
  CHECK(base64Decode("aGVsbG8", 7, bytes, 8) == -1 && base64Decode("a=Vs", 4, bytes, 8) == -1);
  CHECK(base64Decode("aGVsbG8hISE=", 12, bytes, 7) == -1);
  CHECK(fromHex("0aFF", bytes, 2) && bytes[0] == 0x0a && bytes[1] == 0xff && !fromHex("0aF", bytes, 2));
}

// The engine's side of an update: sign the begin with the board's key.
static std::string beginLine(Bench& b, const uint8_t* key, const std::vector<uint8_t>& image, const uint8_t* claimed = 0) {
  std::string reply = b.run("{\"cmd\":\"ota.nonce\"}");
  size_t at = reply.find("\"nonce\":\"");
  std::string nonce = at == std::string::npos ? "" : reply.substr(at + 9, 32);
  uint8_t sha[32];
  Sha256 h;
  h.add(image.data(), (uint32_t)image.size());
  h.finish(sha);
  if (claimed) memcpy(sha, claimed, 32);
  std::string message = "ota.begin:" + nonce + ":" + std::to_string(image.size()) + ":" + hexOf(sha, 32);
  uint8_t mac[32];
  hmacSha256(key, 32, (const uint8_t*)message.data(), (int)message.size(), mac);
  return "{\"cmd\":\"ota.begin\",\"size\":" + std::to_string(image.size()) + ",\"sha256\":\"" + hexOf(sha, 32) +
         "\",\"sig\":\"" + hexOf(mac, 32) + "\"}";
}

static std::string dataLine(const std::vector<uint8_t>& image, size_t at, size_t n) {
  return "{\"cmd\":\"ota.data\",\"at\":" + std::to_string(at) + ",\"data\":\"" + base64(image.data() + at, n) + "\"}";
}


// The engine's side of a signed command: the line before its closing brace,
// then the HMAC of the whole line as a mac field.
static std::string signLine(const uint8_t* key, const std::string& body) {
  uint8_t mac[32];
  hmacSha256(key, 32, (const uint8_t*)body.data(), (int)body.size(), mac);
  return body.substr(0, body.size() - 1) + ",\"mac\":\"" + hexOf(mac, 32) + "\"}";
}

// What a Wi-Fi line does: accepted and handled, or the refusal.
static std::string overWifi(Bench& b, const std::string& line) {
  std::vector<char> buf(line.begin(), line.end());
  buf.push_back(0);
  Capture out;
  if (b.setup.acceptWifi(buf.data(), out)) b.core.handleLine(buf.data(), out);
  return out.take();
}

static void testSignedWifi() {
  Bench b;
  // With no key every line is taken, as before.
  CHECK(has(overWifi(b, "{\"cmd\":\"pin.read\",\"pin\":4}"), "set pin.mode first"));
  uint8_t key[32];
  for (int i = 0; i < 32; i++) key[i] = (uint8_t)(200 - i);
  run(b.core, ("{\"cmd\":\"key.set\",\"key\":\"" + hexOf(key, 32) + "\"}").c_str());
  CHECK(b.settings.counter == 0);
  // Unsigned, signed with another key, tampered with: refused, with the id.
  CHECK(overWifi(b, "{\"cmd\":\"describe\",\"id\":4}") ==
        "{\"node\":\"bench\",\"event\":\"error\",\"message\":\"this board takes only signed commands over Wi-Fi\","
        "\"id\":4}\n");
  uint8_t other[32];
  memset(other, 3, 32);
  CHECK(has(overWifi(b, signLine(other, "{\"cmd\":\"describe\",\"ctr\":5}")), "not signed with this board's key"));
  std::string good = signLine(key, "{\"cmd\":\"pin.mode\",\"pin\":4,\"mode\":\"out\",\"ctr\":5,\"id\":8}");
  std::string tampered = good;
  tampered[tampered.find("\"pin\":4") + 6] = '5';
  CHECK(has(overWifi(b, tampered), "not signed with this board's key") && b.core.modeOf(5) == MODE_NONE);
  CHECK(has(overWifi(b, good.substr(0, good.size() - 3) + "x\"}"), "only signed commands"));
  CHECK(has(overWifi(b, signLine(key, "{\"cmd\":\"describe\"}")), "needs ctr"));
  // Signed: taken, and the floor goes ahead of it once, in flash.
  int saves = b.setupHal.saves;
  CHECK(overWifi(b, good) == "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"pin.mode\",\"pin\":4,\"id\":8}\n");
  CHECK(b.core.modeOf(4) == MODE_OUT && b.settings.counter == 5 + COUNTER_RESERVE && b.setupHal.saves == saves + 1);
  // The same command again, or an older counter, is refused with the counter to pass.
  CHECK(overWifi(b, good) ==
        "{\"node\":\"bench\",\"event\":\"error\",\"message\":\"that command is old or was sent before\",\"counter\":5,"
        "\"id\":8}\n");
  CHECK(has(overWifi(b, signLine(key, "{\"cmd\":\"describe\",\"ctr\":3}")), "\"counter\":5"));
  CHECK(has(overWifi(b, signLine(key, "{\"cmd\":\"pin.write\",\"pin\":4,\"value\":1,\"ctr\":6}")), "\"value\":1"));
  CHECK(has(overWifi(b, signLine(key, "{\"cmd\":\"describe\",\"ctr\":900}")), "\"event\":\"describe\""));
  CHECK(b.setupHal.saves == saves + 1);  // still below the floor
  // A 64-bit counter, as an engine seeded from the clock sends.
  CHECK(has(overWifi(b, signLine(key, "{\"cmd\":\"describe\",\"ctr\":1733140000000123}")), "\"event\":\"describe\""));
  CHECK(b.settings.counter == 1733140000000123ULL + COUNTER_RESERVE && b.setupHal.saves == saves + 2);
  // After a restart the floor from flash still refuses everything taken before.
  Bench again;
  again.settings = b.settings;
  CHECK(has(overWifi(again, good), "\"counter\":1733140000001123"));
  CHECK(has(overWifi(again, signLine(key, "{\"cmd\":\"describe\",\"ctr\":1733140000000124}")), "old or was sent before"));
  CHECK(has(overWifi(again, signLine(key, "{\"cmd\":\"describe\",\"ctr\":1733140000001124}")), "\"event\":\"describe\""));
  // Over USB nothing is signed, and a new key starts the counter again.
  CHECK(has(run(again.core, "{\"cmd\":\"pin.read\",\"pin\":4}"), "set pin.mode first"));
  run(again.core, ("{\"cmd\":\"key.set\",\"key\":\"" + hexOf(other, 32) + "\"}").c_str());
  CHECK(again.settings.counter == 0);
  CHECK(has(overWifi(again, signLine(other, "{\"cmd\":\"describe\",\"ctr\":1}")), "\"event\":\"describe\""));
  // Describe and hello say a key is set, never what it is.
  std::string d = run(again.core, "{\"cmd\":\"describe\"}");
  CHECK(has(d, "\"key\":true") && !has(d, hexOf(other, 32).c_str()));
  Capture hello;
  again.core.hello(hello, 38950);
  CHECK(!has(hello.take(), hexOf(other, 32).c_str()));
}

static void testUpdate() {
  Bench b;
  uint8_t key[32];
  for (int i = 0; i < 32; i++) key[i] = (uint8_t)(i * 7 + 1);
  std::vector<uint8_t> image(1300);
  for (size_t i = 0; i < image.size(); i++) image[i] = (uint8_t)(i * 31 + 5);
  CHECK(has(b.run("{\"cmd\":\"describe\"}"), "\"key\":false"));
  CHECK(has(b.run("{\"cmd\":\"ota.nonce\"}"), "no update key"));
  // The key is set over USB only.
  b.setup.fromSerial = false;
  std::string keyLine = "{\"cmd\":\"key.set\",\"key\":\"" + hexOf(key, 32) + "\"}";
  CHECK(has(b.run(keyLine.c_str()), "only taken over USB"));
  b.setup.fromSerial = true;
  CHECK(has(b.run("{\"cmd\":\"key.set\",\"key\":\"abc\"}"), "64 hex digits"));
  CHECK(b.run(keyLine.c_str()) == "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"key.set\"}\n");
  CHECK(b.settings.hasKey == 1 && has(b.run("{\"cmd\":\"describe\"}"), "\"key\":true"));
  b.setup.fromSerial = false;  // the update itself comes over Wi-Fi

  // A begin signed with another key, or replayed with a used nonce, is refused.
  uint8_t other[32];
  memset(other, 9, 32);
  CHECK(has(b.run(beginLine(b, other, image).c_str()), "not signed with this board's key"));
  std::string line = beginLine(b, key, image);
  CHECK(has(b.run("{\"cmd\":\"ota.begin\",\"size\":5}"), "needs size, sha256 and sig"));
  CHECK(has(b.run(line.c_str()), "\"cmd\":\"ota.begin\",\"size\":1300"));
  CHECK(has(b.run(line.c_str()), "ask for ota.nonce first"));
  CHECK(b.setupHal.begins == 1);
  // Chunks go in order; one sent again is acked again and not written twice.
  CHECK(has(b.run(dataLine(image, 0, 512).c_str()), "\"cmd\":\"ota.data\",\"next\":512"));
  CHECK(has(b.run(dataLine(image, 0, 512).c_str()), "\"next\":512"));
  CHECK(has(b.run(dataLine(image, 1024, 276).c_str()), "\"message\":\"that chunk is not the next one\",\"next\":512"));
  CHECK(has(b.run("{\"cmd\":\"ota.end\"}"), "the image is not complete"));
  CHECK(has(b.run(dataLine(image, 512, 512).c_str()), "\"next\":1024"));
  CHECK(has(b.run(dataLine(image, 1024, 276).c_str()), "\"next\":1300"));
  CHECK(b.setupHal.written == image);
  uint8_t sha[32];
  Sha256 h;
  h.add(image.data(), (uint32_t)image.size());
  h.finish(sha);
  CHECK(b.run("{\"cmd\":\"ota.end\",\"id\":7}") ==
        "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"ota.end\",\"sha256\":\"" + hexOf(sha, 32) + "\",\"id\":7}\n");
  CHECK(b.setupHal.finishes == 1 && b.settings.imageSize == 1300 && b.setupHal.restarts == 0);
  b.after(290);
  CHECK(b.setupHal.restarts == 0);
  b.after(20);
  CHECK(b.setupHal.restarts == 1);
  b.setup.setImage(sha);
  CHECK(has(b.run("{\"cmd\":\"describe\"}"), ("\"image\":\"" + hexOf(sha, 32) + "\"").c_str()));

  // An image that does not match the signed SHA-256 never gets its last chunk.
  Bench c;
  c.setup.fromSerial = true;
  run(c.core, keyLine.c_str());
  uint8_t wrong[32];
  memset(wrong, 1, 32);
  CHECK(has(c.run(beginLine(c, key, image, wrong).c_str()), "\"cmd\":\"ota.begin\""));
  c.run(dataLine(image, 0, 512).c_str());
  c.run(dataLine(image, 512, 512).c_str());
  CHECK(has(c.run(dataLine(image, 1024, 276).c_str()), "does not match, nothing was changed"));
  CHECK(c.setupHal.written.size() == 1024 && c.setupHal.aborts == 1 && c.setupHal.finishes == 0);
  CHECK(has(c.run(dataLine(image, 1024, 276).c_str()), "no update is running"));
  // More than the size, too big a chunk, and a session left idle are dropped.
  CHECK(has(c.run(beginLine(c, key, std::vector<uint8_t>(image.begin(), image.begin() + 100)).c_str()), "\"size\":100"));
  CHECK(has(c.run(dataLine(image, 0, 300).c_str()), "more data than the size"));
  CHECK(has(c.run(beginLine(c, key, image).c_str()), "\"size\":1300"));
  std::vector<uint8_t> big(600, 7);
  CHECK(has(c.run(dataLine(big, 0, 600).c_str()), "up to 512 bytes"));
  c.after(UPDATE_IDLE_MS + 100, 1000);
  CHECK(has(c.run(dataLine(image, 0, 512).c_str()), "no update is running"));
  CHECK(has(c.run(beginLine(c, key, std::vector<uint8_t>(2000000, 1)).c_str()), "no room for an image that size"));
  CHECK(has(c.run("{\"cmd\":\"ota.abort\"}"), "\"cmd\":\"ota.abort\""));
}
#endif

#if OMNI_HAS_SLEEP
static void testSleep() {
  Bench b;
  b.setup.fromSerial = false;
  CHECK(has(b.run("{\"cmd\":\"sleep.set\",\"minutes\":10}"), "only taken over USB"));
  b.setup.fromSerial = true;
  CHECK(has(b.run("{\"cmd\":\"sleep.set\",\"minutes\":1441}"), "minutes is 1 to 1440"));
  CHECK(has(b.run("{\"cmd\":\"sleep.set\",\"minutes\":10,\"pin\":5}"), "cannot wake on that pin"));
  CHECK(has(b.run("{\"cmd\":\"sleep.set\",\"minutes\":10,\"awake\":2}"), "awake is 5 to 120"));
  CHECK(has(b.run("{\"cmd\":\"sleep.set\",\"minutes\":10,\"pin\":4,\"level\":1,\"id\":3}"),
            "\"cmd\":\"sleep.set\",\"minutes\":10,\"id\":3"));
  CHECK(has(b.run("{\"cmd\":\"describe\"}"), "\"sleep\":{\"minutes\":10,\"pin\":4,\"level\":1,\"awake\":15}"));
  Capture hello;
  b.core.hello(hello, 38950);
  CHECK(has(hello.take(), ",\"sleep\":600}"));
  run(b.core, "{\"cmd\":\"periph.set\",\"type\":\"dht22\",\"pins\":{\"data\":5}}");
  b.hal.dht[0] = 0x01, b.hal.dht[1] = 0x90, b.hal.dht[3] = 0xD7;
  b.hal.dht[4] = (uint8_t)(0x01 + 0x90 + 0xD7);
  // On Wi-Fi it stays up 15 s, then reports its readings and sleeps.
  std::string lines = b.after(14900, 100);
  CHECK(b.setupHal.slept == 0 && has(lines, "\"event\":\"sensor\""));
  lines = b.after(200, 100);
  CHECK(lines == "{\"node\":\"bench\",\"event\":\"sensor\",\"type\":\"dht22\",\"temperature\":21.50,\"humidity\":40.00}\n"
                 "{\"node\":\"bench\",\"event\":\"sleep\",\"s\":600}\n");
  CHECK(b.setupHal.slept == 600 && b.setupHal.sleptPin == 4);
  // A command keeps it up 3 s more, and sleep.hold longer; 0 lets go.
  b.setupHal.slept = 0;
  b.setup.started(b.hal.now);
  b.setup.joined(b.hal.now);
  b.after(14000, 1000);
  b.run("{\"cmd\":\"describe\"}");
  b.after(2000, 1000);
  CHECK(b.setupHal.slept == 0);
  CHECK(has(b.run("{\"cmd\":\"sleep.hold\",\"s\":3601}"), "0 to 3600"));
  CHECK(has(b.run("{\"cmd\":\"sleep.hold\",\"s\":60}"), "\"cmd\":\"sleep.hold\",\"s\":60"));
  b.after(59000, 1000);
  CHECK(b.setupHal.slept == 0);
  b.after(2000, 1000);
  CHECK(b.setupHal.slept == 600);
  // Off: it never sleeps.
  CHECK(has(b.run("{\"cmd\":\"sleep.set\",\"minutes\":0}"), "\"minutes\":0"));
  b.setupHal.slept = 0;
  b.after(60000, 1000);
  CHECK(b.setupHal.slept == 0 && !has(b.run("{\"cmd\":\"describe\"}"), "\"sleep\""));
}
#endif

// The ESP32-S3 and ESP-01 profiles, and the strapping pins every board flags.
static void testNewProfiles() {
  // The S3 never offers its USB, flash, PSRAM or UART0 pins, nor GPIO45,
  // and GPIO 22 to 25 do not exist.
  const int never[] = {19, 20, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 43, 44, 45, 49, -1};
  for (unsigned i = 0; i < sizeof(never) / sizeof(never[0]); i++) CHECK(esp32s3Caps(never[i]) == 0);
  int offered = 0;
  for (int pin = 0; pin <= 48; pin++) {
    uint8_t c = esp32s3Caps(pin);
    if (!c) continue;
    offered++;
    // ADC1 is 1 to 10; 0, 3 and 46 are strapping pins.
    CHECK((c & CAP_ADC) == ((pin >= 1 && pin <= 10) ? CAP_ADC : 0));
    CHECK((c & CAP_STRAP) == ((pin == 0 || pin == 3 || pin == 46) ? CAP_STRAP : 0));
    CHECK((c & (CAP_IN | CAP_PULLUP | CAP_OUT | CAP_PWM | CAP_SERVO)) == (CAP_IN | CAP_PULLUP | CAP_OUT | CAP_PWM | CAP_SERVO));
  }
  // 0 to 18, 21, 38 to 42, and 46 to 48. 38 or 48 is the RGB LED.
  CHECK(offered == 28);
  CHECK(esp32s3Caps(38) && esp32s3Caps(48) && esp32s3Caps(21) && esp32s3Caps(47));
  // The S3's bus pins are pins it offers.
  for (int i = 0; i < 3; i++) CHECK(esp32s3Caps(BOARD_ESP32S3.spi[i]) != 0);
  CHECK(BOARD_ESP32S3.spi[3] == -1 && esp32s3Caps(BOARD_ESP32S3.i2c[0]) && esp32s3Caps(BOARD_ESP32S3.i2c[1]));

  // The classic ESP32 and the ESP8266 flag theirs too.
  const int esp32Strap[] = {0, 2, 5, 12, 15};
  for (unsigned i = 0; i < 5; i++) CHECK(esp32Caps(esp32Strap[i]) & CAP_STRAP);
  CHECK(!(esp32Caps(4) & CAP_STRAP) && !(esp32Caps(13) & CAP_STRAP) && !(esp32Caps(34) & CAP_STRAP));
  CHECK((esp8266Caps(0) & CAP_STRAP) && (esp8266Caps(2) & CAP_STRAP) && (esp8266Caps(15) & CAP_STRAP));
  CHECK(!(esp8266Caps(4) & CAP_STRAP) && !(esp8266Caps(16) & CAP_STRAP));
  for (int pin = 0; pin < 20; pin++) CHECK(!(unoCaps(pin) & CAP_STRAP) && !(picoWCaps(pin) & CAP_STRAP));

  // The ESP-01 offers GPIO0 and GPIO2 only, both strapping pins; 1 and 3
  // stay its serial port.
  for (int pin = -1; pin <= 48; pin++) {
    uint8_t c = esp01Caps(pin);
    if (pin == 0 || pin == 2) {
      CHECK(c == (CAP_IN | CAP_PULLUP | CAP_OUT | CAP_PWM | CAP_SERVO | CAP_STRAP));
    } else {
      CHECK(c == 0);
    }
  }

#if !OMNI_SMALL_BOARD
  FakeHal hal;
  Core s3("s3", "fw", BOARD_ESP32S3, hal);
  std::string d = run(s3, "{\"cmd\":\"describe\"}");
  CHECK(has(d, "\"board\":\"esp32s3\""));
  CHECK(has(d, "{\"pin\":0,\"caps\":[\"in\",\"pullup\",\"out\",\"pwm\",\"servo\",\"strap\"]}"));
  CHECK(has(d, "{\"pin\":3,\"caps\":[\"in\",\"pullup\",\"out\",\"pwm\",\"servo\",\"adc\",\"strap\"]}"));
  CHECK(has(d, "{\"pin\":11,\"caps\":[\"in\",\"pullup\",\"out\",\"pwm\",\"servo\"]}"));
  CHECK(has(d, "{\"pin\":48,") && !has(d, "{\"pin\":45,") && !has(d, "{\"pin\":43,") && !has(d, "{\"pin\":35,"));
  CHECK(has(run(s3, "{\"cmd\":\"pin.mode\",\"pin\":48,\"mode\":\"out\"}"), "\"event\":\"ack\""));
  CHECK(has(run(s3, "{\"cmd\":\"pin.mode\",\"pin\":45,\"mode\":\"in\"}"), "pin not available"));
  CHECK(has(run(s3, "{\"cmd\":\"pin.mode\",\"pin\":20,\"mode\":\"in\"}"), "pin not available"));
  CHECK(has(run(s3, "{\"cmd\":\"pin.mode\",\"pin\":11,\"mode\":\"adc\"}"), "cannot do that mode"));
  CHECK(has(run(s3, "{\"cmd\":\"pin.mode\",\"pin\":10,\"mode\":\"adc\"}"), "\"event\":\"ack\""));
  // The S3's SPI and I2C defaults.
  Bench b(BOARD_ESP32S3);
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":10,\"rst\":7}}"), "\"event\":\"ack\""));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"bme280\"}"), "\"event\":\"ack\""));
  d = b.run("{\"cmd\":\"describe\"}");
  CHECK(has(d, "{\"type\":\"nfc_rc522\",\"pins\":{\"ss\":10,\"rst\":7,\"sck\":12,\"miso\":13,\"mosi\":11}}"));
  CHECK(has(d, "{\"type\":\"bme280\",\"pins\":{\"sda\":8,\"scl\":9},\"address\":118}"));
#endif

  // The ESP-01 has no SPI bus, so no RC522, and its I2C is on 0 and 2. (It
  // is a Wi-Fi board, so the Uno's limits leave out the bus check.)
  Bench e(BOARD_ESP01);
  std::string ed = e.run("{\"cmd\":\"describe\"}");
#if !OMNI_SMALL_BOARD
  CHECK(has(e.run("{\"cmd\":\"periph.set\",\"type\":\"nfc_rc522\",\"pins\":{\"ss\":0}}"), "no pins for that part's bus"));
  CHECK(has(ed, "\"board\":\"esp01\"") && !has(ed, "\"nfc_rc522\"") && has(ed, "\"periphTypes\":[\"ir\",\"rf\","));
#endif
  CHECK(has(ed, "\"pins\":[{\"pin\":0,\"caps\":[\"in\",\"pullup\",\"out\",\"pwm\",\"servo\",\"strap\"]},{\"pin\":2,"));
  Settings stored = Bench::blank();
  stored.periph.nfc = PERIPH_NFC_RC522;
  stored.periph.nfcSs = 0;
  sanitizeSettings(stored, BOARD_ESP01);
  CHECK(stored.periph.nfc == PERIPH_NONE);
#if OMNI_HAS_I2C
  CHECK(has(e.run("{\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\"}"), "\"event\":\"ack\""));
  CHECK(has(e.run("{\"cmd\":\"describe\"}"), "{\"type\":\"lcd_i2c\",\"pins\":{\"sda\":0,\"scl\":2},\"address\":39}"));
  CHECK(has(e.run("{\"cmd\":\"pin.mode\",\"pin\":0,\"mode\":\"out\"}"), "pin not available"));
#endif
}

// Settings version 6 reads every older layout.
static void testSettingsUpgrade() {
  SettingsV5 v5;
  memset(&v5, 0, sizeof(v5));
  v5.magic = SETTINGS_MAGIC_V5;
  strcpy(v5.node, "porch");
#if OMNI_HAS_WIFI
  strcpy(v5.ssid, "net");
  strcpy(v5.password, "longenough");
#endif
  // Pins every board in the test can take.
  v5.periph.irPin = 4;
  v5.periph.rfPin = 2;
  v5.periph.nfc = PERIPH_NFC_RC522;
  v5.periph.nfcSs = 5;
  v5.periph.nfcRst = 14;
  v5.periph.parts[0] = {PERIPH_DHT22, 15, 0};
#if !OMNI_SMALL_BOARD
  v5.periph.parts[1] = {PERIPH_WS2812, 16, 30};
  v5.periph.parts[2] = {PERIPH_BH1750, -1, 0x5C};
#endif
#if OMNI_HAS_UPDATE
  for (int i = 0; i < 32; i++) v5.key[i] = (uint8_t)i;
  v5.hasKey = 1;
  v5.imageSize = 123456;
  v5.counter = 1764666001123ULL;
#endif
#if OMNI_HAS_SLEEP
  v5.sleep = {10, 4, 1, 20};
#endif
  // Flash holds the version 5 bytes; the room the new layout adds was never
  // written, which reads as 0xFF.
  Settings s;
  memset(&s, 0xFF, sizeof(s));
  memcpy(&s, &v5, sizeof(v5));
  CHECK(upgradeSettings(s));
  CHECK(s.magic == SETTINGS_MAGIC && strcmp(s.node, "porch") == 0);
#if OMNI_HAS_WIFI
  CHECK(strcmp(s.ssid, "net") == 0 && strcmp(s.password, "longenough") == 0);
#endif
  CHECK(s.periph.irPin == 4 && s.periph.rfPin == 2 && s.periph.nfc == PERIPH_NFC_RC522);
  CHECK(s.periph.nfcSs == 5 && s.periph.nfcRst == 14);
  const Part& dht = s.periph.parts[0];
  CHECK(dht.type == PERIPH_DHT22 && dht.pin == 15 && dht.arg == 0 && dht.pin2 == -1);
#if !OMNI_SMALL_BOARD
  CHECK(s.periph.parts[1].type == PERIPH_WS2812 && s.periph.parts[1].pin == 16 && s.periph.parts[1].arg == 30);
  CHECK(s.periph.parts[2].type == PERIPH_BH1750 && s.periph.parts[2].arg == 0x5C && s.periph.parts[2].pin2 == -1);
  for (int i = 3; i < MAX_PARTS; i++) CHECK(s.periph.parts[i].type == PERIPH_NONE);
#endif
#if OMNI_HAS_UPDATE
  CHECK(s.hasKey == 1 && s.key[0] == 0 && s.key[31] == 31 && s.imageSize == 123456 && s.counter == 1764666001123ULL);
#endif
#if OMNI_HAS_SLEEP
  CHECK(s.sleep.minutes == 10 && s.sleep.pin == 4 && s.sleep.level == 1 && s.sleep.awakeS == 20);
#endif
  // The parts are still valid on the board, and the layout is not read again.
  Settings again = s;
  CHECK(!upgradeSettings(again) && memcmp(&again, &s, sizeof(s)) == 0);
  sanitizeSettings(again, OMNI_SMALL_BOARD ? BOARD_UNO : BOARD_ESP32);
  CHECK(again.periph.parts[0].type == PERIPH_DHT22 && again.periph.parts[0].pin == 15);
  CHECK(again.periph.irPin == 4 && again.periph.rfPin == 2 && again.periph.nfc == PERIPH_NFC_RC522);
#if !OMNI_SMALL_BOARD
  CHECK(again.periph.parts[1].type == PERIPH_WS2812 && again.periph.parts[2].type == PERIPH_BH1750);
#endif

  // Version 4 had the NFC reader and nothing after it: what flash holds
  // past it was never written by that firmware, so it is dropped.
  SettingsV5 v4 = v5;
  v4.magic = SETTINGS_MAGIC_V4;
  memset(&s, 0xFF, sizeof(s));
  memcpy(&s, &v4, sizeof(v4));
  CHECK(upgradeSettings(s));
  CHECK(s.magic == SETTINGS_MAGIC && s.periph.irPin == 4 && s.periph.rfPin == 2 && s.periph.nfc == PERIPH_NFC_RC522);
  for (int i = 0; i < MAX_PARTS; i++) CHECK(s.periph.parts[i].type == PERIPH_NONE);
#if OMNI_HAS_UPDATE
  CHECK(s.hasKey == 0 && s.imageSize == 0 && s.counter == 0);
#endif
#if OMNI_HAS_SLEEP
  CHECK(s.sleep.minutes == 0);
#endif
  // Version 3 added the RF pin to version 2's IR pin.
  SettingsV5 v3 = v5;
  v3.magic = SETTINGS_MAGIC_V3;
  memcpy(&s, &v3, sizeof(v3));
  CHECK(upgradeSettings(s) && s.periph.irPin == 4 && s.periph.rfPin == 2 && s.periph.nfc == PERIPH_NONE);
  SettingsV5 v2 = v5;
  v2.magic = SETTINGS_MAGIC_V2;
  memcpy(&s, &v2, sizeof(v2));
  CHECK(upgradeSettings(s) && s.periph.irPin == 4 && s.periph.rfPin == -1 && s.periph.nfcSs == -1);
  CHECK(strcmp(s.node, "porch") == 0);
  // Flash never written starts empty, and is written once something is set.
  memset(&s, 0xFF, sizeof(s));
  CHECK(!upgradeSettings(s));
  CHECK(s.magic == SETTINGS_MAGIC && s.node[0] == 0 && s.periph.irPin == -1 && s.periph.parts[0].type == PERIPH_NONE);
}

// A part's second pin is held like its first.
static void testSecondPin() {
  Periphs p = noPeriphs();
  p.parts[0] = {PERIPH_DHT22, 5, 0, 6};
  int8_t pins[PERIPH_PINS_MAX];
  CHECK(periphPins(p, BOARD_HOST, PERIPH_DHT22, pins) == 2 && pins[0] == 5 && pins[1] == 6);
  CHECK(checkPeriphs(p, BOARD_HOST, PERIPH_DHT22) == PERIPH_OK);
  p.irPin = 6;
  CHECK(checkPeriphs(p, BOARD_HOST, PERIPH_IR) == PERIPH_IS_PART);
  CHECK(checkPeriphs(p, BOARD_HOST, PERIPH_DHT22) == PERIPH_IS_IR);
  p.irPin = -1;
  p.parts[0].pin2 = 5;
  CHECK(checkPeriphs(p, BOARD_HOST, PERIPH_DHT22) == PERIPH_SAME_PIN);
  p.parts[0].pin2 = 17;  // in only on the host board
  CHECK(checkPeriphs(p, BOARD_HOST, PERIPH_DHT22) == PERIPH_NOT_OUTPUT);
  p.parts[0].pin2 = 6;
  FakeHal hal;
  Core core("node", "fw", BOARD_HOST, hal);
  core.setPeriphs(p);
  CHECK(core.capsOf(6) == 0 && core.capsOf(7) != 0);
  CHECK(has(run(core, "{\"cmd\":\"describe\"}"), "{\"type\":\"dht22\",\"pins\":{\"data\":5,\"pin2\":6}}"));
  CHECK(has(run(core, "{\"cmd\":\"pin.mode\",\"pin\":6,\"mode\":\"in\"}"), "pin not available"));
  // No type this firmware drives takes a second pin yet, so periph.set
  // gives none and stored ones are dropped at boot.
  Settings s = Bench::blank();
  s.periph = p;
  sanitizeSettings(s, BOARD_HOST);
  CHECK(s.periph.parts[0].type == PERIPH_DHT22 && s.periph.parts[0].pin == 5 && s.periph.parts[0].pin2 == -1);
  Bench b;
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"dht22\",\"pins\":{\"data\":5}}"), "\"event\":\"ack\""));
  CHECK(b.settings.periph.parts[0].pin2 == -1);
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"dht22\",\"pins\":{\"data\":5,\"pin2\":6}}"), "pins has a name"));
}

#if OMNI_HAS_I2C
// Two I2C parts never share an address.
static void testI2cAddresses() {
  CHECK(i2cAddressValid(PERIPH_LCD_I2C, 0x27) && i2cAddressValid(PERIPH_LCD_I2C, 0x20));
  CHECK(i2cAddressValid(PERIPH_LCD_I2C, 0x38) && i2cAddressValid(PERIPH_LCD_I2C, 0x3F));
  CHECK(!i2cAddressValid(PERIPH_LCD_I2C, 0x1F) && !i2cAddressValid(PERIPH_LCD_I2C, 0x28));
  CHECK(!i2cAddressValid(PERIPH_LCD_I2C, 0x37) && !i2cAddressValid(PERIPH_LCD_I2C, 0x40));
  CHECK(i2cAddressValid(PERIPH_BME280, 0x77) && !i2cAddressValid(PERIPH_AHT20, 0x39));
  CHECK(!i2cAddressValid(PERIPH_DHT22, 0) && !i2cAddressValid(PERIPH_NFC_PN532, 0x25));
  Bench b;
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\",\"address\":48}"), "not one this part answers at"));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\",\"pins\":{\"data\":3}}"), "pins has a name"));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\"}"), "\"event\":\"ack\""));
  CHECK(has(b.run("{\"cmd\":\"describe\"}"), "{\"type\":\"lcd_i2c\",\"pins\":{\"sda\":14,\"scl\":15},\"address\":39}"));
  // An AHT20 answers only at 0x38, where a PCF8574A backpack can sit too.
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"aht20\"}"), "\"event\":\"ack\""));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\",\"address\":56}"), "another I2C part answers at that address"));
  CHECK(findPart(b.settings.periph, PERIPH_LCD_I2C)->arg == 0);
  // The PN532 is 0x24 and a BH1750 0x23, both in a PCF8574's range.
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"nfc_pn532\"}"), "\"event\":\"ack\""));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\",\"address\":36}"), "another I2C part"));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"bh1750\"}"), "\"event\":\"ack\""));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\",\"address\":35}"), "another I2C part"));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\",\"address\":63}"), "\"event\":\"ack\""));
  CHECK(has(b.run("{\"cmd\":\"describe\"}"), "\"address\":63}"));
  // The LCD at 0x23 first: a BH1750 at its default is refused, at 0x5C taken.
  Bench c;
  CHECK(has(c.run("{\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\",\"address\":35}"), "\"event\":\"ack\""));
  CHECK(has(c.run("{\"cmd\":\"periph.set\",\"type\":\"bh1750\"}"), "another I2C part"));
  CHECK(has(c.run("{\"cmd\":\"periph.set\",\"type\":\"bh1750\",\"address\":92}"), "\"event\":\"ack\""));
  // Two parts at one address in flash: the later one goes at boot.
  Settings s = Bench::blank();
  s.periph.parts[0] = {PERIPH_AHT20, -1, 0, -1};
  s.periph.parts[1] = {PERIPH_LCD_I2C, -1, 0x38, -1};
  s.periph.parts[2] = {PERIPH_SHT3X, -1, 0, -1};
  sanitizeSettings(s, BOARD_ESP32);
  CHECK(s.periph.parts[0].type == PERIPH_AHT20 && s.periph.parts[1].type == PERIPH_SHT3X);
  CHECK(s.periph.parts[2].type == PERIPH_NONE);
  s = Bench::blank();
  s.periph.nfc = PERIPH_NFC_PN532;
  s.periph.parts[0] = {PERIPH_LCD_I2C, -1, 0x24, -1};
  sanitizeSettings(s, BOARD_ESP32);
  CHECK(s.periph.nfc == PERIPH_NFC_PN532 && s.periph.parts[0].type == PERIPH_NONE);
  // The scan names the backpack across both ranges.
  CHECK(strcmp(i2cPartName(0x20), "pcf8574 (lcd backpack)") == 0 && strcmp(i2cPartName(0x3F), "pcf8574 (lcd backpack)") == 0);
  CHECK(strcmp(i2cPartName(0x24), "nfc_pn532") == 0 && strcmp(i2cPartName(0x38), "aht20") == 0);
}

static std::string lcdText(const char* text) {
  uint8_t line[LCD_COLS];
  lcdLine(text, line);
  return std::string((const char*)line, LCD_COLS);
}

static void testLcdText() {
  CHECK(lcdText("Hello") == "Hello           ");
  CHECK(lcdText("") == std::string(16, ' '));
  CHECK(lcdText("0123456789abcdefXYZ") == "0123456789abcdef");
  CHECK(lcdText("21.5\xC2\xB0" "C") == "21.5\xDF" "C          ");
  CHECK(lcdText("caf\xC3\xA9!") == "caf?!           ");
  CHECK(lcdText("a\tb\x7F") == "a?b?            ");
  // A 4-byte character is one '?', a stray continuation byte one, and a
  // character cut off at the end one.
  CHECK(lcdText("\xF0\x9F\x92\xA1 on") == "? on            ");
  CHECK(lcdText("\xB0x") == "?x              ");
  CHECK(lcdText("ab\xE2\x82") == "ab?             ");
  // The cut counts characters, not bytes.
  std::string degrees;
  for (int i = 0; i < 20; i++) degrees += "\xC2\xB0";
  CHECK(lcdText(degrees.c_str()) == std::string(16, '\xDF'));
}

static void testLcd() {
  Bench b;
  b.hal.lcdAt = 0x27;
  CHECK(has(b.run("{\"cmd\":\"lcd.text\",\"l1\":\"x\"}"), "no LCD is set, periph.set lcd_i2c first"));
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\",\"id\":1}"), "\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\",\"id\":1"));
  // Text sent before the LCD is set up is kept, and shown once it is.
  CHECK(has(b.run("{\"cmd\":\"lcd.text\",\"l1\":\"Temp 21.5\xC2\xB0" "C\",\"l2\":\"Door open\",\"id\":2}"),
            "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"lcd.text\",\"id\":2}"));
  // Nothing goes to it in its first 40 ms after power.
  b.after(49, 1);
  CHECK(b.hal.lcdWrites == 0);
  // Each poll does one set up step and returns, so the loop never waits.
  int before = b.hal.lcdWrites;
  b.after(1, 1);
  CHECK(b.hal.lcdWrites - before == 2);  // the backlight, then the first 3
  b.after(4, 1);
  CHECK(b.hal.lcdWrites - before == 2);  // 4.1 ms before the second
  b.after(60, 1);
  CHECK(b.hal.lcd.ready() && b.hal.lcd.tooSoon == 0 && b.hal.lcd.light);
  CHECK(b.hal.lcd.line(0) == "Temp 21.5\xDF" "C     ");
  CHECK(b.hal.lcd.line(1) == "Door open       ");
  // Only a line that changed is written again: its address and 16 characters.
  before = b.hal.lcdWrites;
  b.run("{\"cmd\":\"lcd.text\",\"l2\":\"Door shut\"}");
  b.after(10, 1);
  CHECK(b.hal.lcd.line(1) == "Door shut       " && b.hal.lcd.line(0) == "Temp 21.5\xDF" "C     ");
  CHECK(b.hal.lcdWrites - before == 17);
  CHECK(has(b.run("{\"cmd\":\"lcd.backlight\",\"value\":false,\"id\":3}"), "\"cmd\":\"lcd.backlight\",\"value\":0,\"id\":3"));
  b.after(10, 1);
  CHECK(!b.hal.lcd.light);
  CHECK(has(b.run("{\"cmd\":\"lcd.clear\",\"id\":4}"), "\"cmd\":\"lcd.clear\",\"id\":4"));
  b.after(10, 1);
  CHECK(b.hal.lcd.line(0) == std::string(16, ' ') && b.hal.lcd.line(1) == std::string(16, ' ') && !b.hal.lcd.light);
  CHECK(has(b.run("{\"cmd\":\"lcd.backlight\",\"value\":true}"), "\"value\":1"));
  b.after(10, 1);
  CHECK(b.hal.lcd.light);
  CHECK(has(b.run("{\"cmd\":\"lcd.text\"}"), "needs l1, l2 or both"));
  CHECK(has(b.run("{\"cmd\":\"lcd.text\",\"l1\":5}"), "l1 and l2 are text"));
  CHECK(has(b.run("{\"cmd\":\"lcd.backlight\"}"), "needs value"));
  CHECK(has(b.run("{\"cmd\":\"lcd.blink\"}"), "unknown command"));
  // An LCD that stops answering is set up again 2 s later, and shows its
  // text again.
  b.hal.lcdAt = 0;
  b.run("{\"cmd\":\"lcd.text\",\"l1\":\"back\"}");
  b.after(10, 1);
  b.hal.lcd.reset();
  b.hal.lcdAt = 0x27;
  int quiet = b.hal.lcdWrites;
  b.after(1980, 10);
  CHECK(b.hal.lcdWrites == quiet && !b.hal.lcd.ready());
  b.after(100, 1);
  CHECK(b.hal.lcd.ready() && b.hal.lcd.line(0) == "back            " && b.hal.lcd.tooSoon == 0);
  // Moved to another address, it is set up from the start, blank.
  CHECK(has(b.run("{\"cmd\":\"periph.set\",\"type\":\"lcd_i2c\",\"address\":63}"), "\"event\":\"ack\""));
  b.hal.lcd.reset();
  b.hal.lcdAt = 0x3F;
  b.after(100, 1);
  CHECK(b.hal.lcd.ready() && b.hal.lcd.line(0) == std::string(16, ' '));
  // A line longer than a field is refused, never cut in the middle.
  std::string tooLong(OMNI_TEXT_MAX, 'x');
  CHECK(has(b.run(("{\"cmd\":\"lcd.text\",\"l1\":\"" + tooLong + "\"}").c_str()), "value too long"));
}
#endif

static void testTones() {
  Bench b;
  CHECK(has(b.run("{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":440,\"ms\":100}"), "set pin.mode pwm first"));
  run(b.core, "{\"cmd\":\"pin.mode\",\"pin\":5,\"mode\":\"pwm\"}");
  run(b.core, "{\"cmd\":\"pin.mode\",\"pin\":6,\"mode\":\"pwm\"}");
  const char* badHz[] = {"{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":30,\"ms\":100}",
                         "{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":20001,\"ms\":100}",
                         "{\"cmd\":\"pin.tone\",\"pin\":5,\"ms\":100}", "{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":-1,\"ms\":100}"};
  for (unsigned i = 0; i < sizeof(badHz) / sizeof(badHz[0]); i++) CHECK(has(b.run(badHz[i]), "hz is 0 to stop, or 31 to 20000"));
  const char* badMs[] = {"{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":440}", "{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":440,\"ms\":0}",
                         "{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":440,\"ms\":60001}"};
  for (unsigned i = 0; i < sizeof(badMs) / sizeof(badMs[0]); i++) CHECK(has(b.run(badMs[i]), "ms is 1 to 60000"));
  CHECK(has(b.run("{\"cmd\":\"pin.tone\",\"pin\":99,\"hz\":440,\"ms\":100}"), "pin not available"));
  CHECK(b.hal.tones.empty());

  // A tone plays for ms, then the pin goes quiet and reads 0.
  run(b.core, "{\"cmd\":\"pwm.write\",\"pin\":5,\"value\":40}");
  unsigned long start = b.hal.now;
  CHECK(has(b.run("{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":440,\"ms\":200,\"id\":4}"),
            "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"pin.tone\",\"pin\":5,\"id\":4}"));
  CHECK(b.hal.tones.size() == 1 && b.hal.tones[0].pin == 5 && b.hal.tones[0].hz == 440);
  b.after(190, 10);
  CHECK(b.hal.tones.size() == 1);
  b.after(10, 10);
  CHECK(b.hal.tones.size() == 2 && b.hal.tones[1].hz == 0 && b.hal.tones[1].at == start + 200);
  CHECK(has(b.run("{\"cmd\":\"pin.read\",\"pin\":5}"), "\"value\":0"));
  b.after(500, 50);
  CHECK(b.hal.tones.size() == 2);
  // hz 0 stops it at once.
  b.run("{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":1000,\"ms\":5000}");
  CHECK(has(b.run("{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":0,\"id\":6}"), "\"cmd\":\"pin.tone\",\"pin\":5,\"id\":6"));
  CHECK(b.hal.tones.size() == 4 && b.hal.tones[3].hz == 0);
  b.after(6000, 100);
  CHECK(b.hal.tones.size() == 4);
  // A board with no timer free for it says so, and plays nothing.
  b.hal.toneOk = false;
  CHECK(has(b.run("{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":440,\"ms\":100}"),
            OMNI_SMALL_BOARD ? "a tone takes the PWM of pins 3 and 11" : "no timer is free for a tone"));
  b.hal.toneOk = true;
  size_t calls = b.hal.tones.size();
  b.after(200, 10);
  CHECK(b.hal.tones.size() == calls);
  // A new mode or a pwm.write on the pin stops it first.
  b.run("{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":440,\"ms\":1000}");
  run(b.core, "{\"cmd\":\"pin.mode\",\"pin\":5,\"mode\":\"out\"}");
  CHECK(b.hal.tones.back().hz == 0 && b.hal.tones.size() == calls + 2);
  run(b.core, "{\"cmd\":\"pin.mode\",\"pin\":5,\"mode\":\"pwm\"}");
  b.run("{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":440,\"ms\":1000}");
  run(b.core, "{\"cmd\":\"pwm.write\",\"pin\":5,\"value\":50}");
  CHECK(b.hal.tones.back().hz == 0 && b.hal.pwm[5] == 50);
  // Re-sending the pin's mode changes nothing, so a tone keeps playing.
  b.run("{\"cmd\":\"pin.tone\",\"pin\":5,\"hz\":440,\"ms\":1000}");
  calls = b.hal.tones.size();
  run(b.core, "{\"cmd\":\"pin.mode\",\"pin\":5,\"mode\":\"pwm\"}");
  CHECK(b.hal.tones.size() == calls);
  // One plays at a time: a tone on another pin stops the first.
  b.run("{\"cmd\":\"pin.tone\",\"pin\":6,\"hz\":880,\"ms\":1000}");
  CHECK(b.hal.tones.size() == calls + 2 && b.hal.tones[calls].pin == 5 && b.hal.tones[calls].hz == 0);
  CHECK(b.hal.tones[calls + 1].pin == 6 && b.hal.tones[calls + 1].hz == 880);
  b.after(1000, 100);
  CHECK(b.hal.tones.back().pin == 6 && b.hal.tones.back().hz == 0);
  b.hal.tones.clear();
#if OMNI_SMALL_BOARD
  CHECK(has(b.run("{\"cmd\":\"pin.melody\",\"pin\":5,\"notes\":\"440:100\"}"), "plays single tones only"));
  CHECK(b.hal.tones.empty());
#else
  // A melody plays each note for its time on one timeline, a rest as hz 0,
  // then stops.
  start = b.hal.now;
  CHECK(has(b.run("{\"cmd\":\"pin.melody\",\"pin\":5,\"notes\":\"440:100,0:50,880:100\",\"id\":7}"),
            "{\"node\":\"bench\",\"event\":\"ack\",\"cmd\":\"pin.melody\",\"pin\":5,\"id\":7}"));
  b.after(400, 5);
  const int want[][2] = {{440, 0}, {0, 100}, {880, 150}, {0, 250}};
  CHECK(b.hal.tones.size() == 4);
  for (unsigned i = 0; i < 4 && i < b.hal.tones.size(); i++) {
    CHECK(b.hal.tones[i].pin == 5 && b.hal.tones[i].hz == want[i][0] && b.hal.tones[i].at == start + want[i][1]);
  }
  // 64 notes do not fit a field, so they come as one long string.
  std::string notes;
  for (int i = 0; i < 64; i++) notes += (i ? "," : "") + std::to_string(400 + i) + ":10";
  b.hal.tones.clear();
  CHECK(has(b.run(("{\"cmd\":\"pin.melody\",\"pin\":5,\"notes\":\"" + notes + "\"}").c_str()), "\"event\":\"ack\""));
  b.after(700, 5);
  CHECK(b.hal.tones.size() == 65 && b.hal.tones[63].hz == 463 && b.hal.tones[64].hz == 0);
  const char* badNotes[] = {"440", "440:", "440:0", "20:100", "440:10001", "440:100,", ",440:100", "440:100;880:100",
                            "abc", "", "440:100,,880:100", "4400000:1", "440 :100"};
  for (unsigned i = 0; i < sizeof(badNotes) / sizeof(badNotes[0]); i++) {
    std::string line = std::string("{\"cmd\":\"pin.melody\",\"pin\":5,\"notes\":\"") + badNotes[i] + "\"}";
    CHECK(has(b.run(line.c_str()), "notes is up to 64 hz:ms pairs"));
  }
  CHECK(has(b.run(("{\"cmd\":\"pin.melody\",\"pin\":5,\"notes\":\"" + notes + ",500:10\"}").c_str()), "notes is up to 64"));
  CHECK(has(b.run("{\"cmd\":\"pin.melody\",\"pin\":5}"), "notes is up to 64"));
  // A bad melody leaves the one playing alone.
  b.run("{\"cmd\":\"pin.melody\",\"pin\":5,\"notes\":\"440:1000\"}");
  calls = b.hal.tones.size();
  b.run("{\"cmd\":\"pin.melody\",\"pin\":5,\"notes\":\"x\"}");
  CHECK(b.hal.tones.size() == calls);
  // A note the board cannot play mid-melody ends it.
  b.run("{\"cmd\":\"pin.melody\",\"pin\":5,\"notes\":\"440:100,500:100,600:100\"}");
  b.hal.toneOk = false;
  calls = b.hal.tones.size();
  b.after(300, 10);
  CHECK(b.hal.tones.size() == calls + 2 && b.hal.tones.back().hz == 0);
  b.hal.toneOk = true;

  Note parsed[4];
  CHECK(parseNotes("31:1,20000:10000", 16, parsed, 4) == 2 && parsed[0].hz == 31 && parsed[1].ms == 10000);
  CHECK(parseNotes("440:100,440:100", 15, parsed, 1) == -1);
  // Only len characters are read, as the long string is not terminated.
  CHECK(parseNotes("440:100,junk", 7, parsed, 4) == 1);
#endif
}

// describe fits one datagram on the boards this firmware adds too.
static void testNewDescribeFits() {
#if !OMNI_SMALL_BOARD
  const BoardProfile* boards[] = {&BOARD_ESP32S3, &BOARD_ESP01};
  for (unsigned b = 0; b < sizeof(boards) / sizeof(boards[0]); b++) {
    FakeHal hal;
    Core core("abcdefghijklmnopqrstuvw", "omniflow-node/2 esp32s3", *boards[b], hal);
    for (int pin = 0; pin < MAX_PINS; pin++) {
      uint8_t caps = boards[b]->caps(pin);
      if (!caps) continue;
      char line[80];
      snprintf(line, sizeof(line), "{\"cmd\":\"pin.mode\",\"pin\":%d,\"mode\":\"in_pullup\"}", pin);
      CHECK(has(run(core, line), "\"event\":\"ack\""));
    }
    std::string d = run(core, "{\"cmd\":\"describe\",\"id\":2147483647}");
    if (d.size() > 3072) printf("describe for %s is %u bytes\n", boards[b]->name, (unsigned)d.size());
    CHECK(d.size() <= 3072);
  }
#endif
}

int main() {
  // NEC: LG power, the classic MSB-first 0x20DF10EF, is address 4, command 8.
  CHECK(necFrame(4, 8) == necFromMsbCode(0x20DF10EF));
  CHECK(necFrame(4, 8) == (0x04u | (0xFBu << 8) | (0x08u << 16) | (0xF7u << 24)));
  CHECK(necFrame(0x1234, 0x56) == (0x34u | (0x12u << 8) | (0x56u << 16) | (0xA9u << 24)));

  testProfiles();
  testParser();
  testPinModes();
  testSetup();
  testStartLevel();
  testNecTiming();
  testRfEncoding();
  testRfSend();
  testU32();
  testLink();
  testNestedArgs();
  testPeriphNames();
  testPeriphCommands();
  testUnoReader();
  testPeriphSettings();
  testNfcDebounce();
  testNfcPolling();
  testCrcA();
  testTypeA();
#if OMNI_HAS_PN532
  testPn532Frames();
#endif
  testSensorMaths();
  testSensorSchedule();
  testOneWire();
  testPartPins();
#if OMNI_HAS_I2C
  testI2cSensors();
#endif
#if OMNI_HAS_LEDS
  testLeds();
#endif
#if OMNI_HAS_RX
  testIrCodes();
  testIrSendProtocols();
  testReceivers();
#endif
#if OMNI_HAS_UPDATE && !OMNI_SMALL_BOARD
  testHashes();
  testUpdate();
  testSignedWifi();
#endif
#if OMNI_HAS_SLEEP
  testSleep();
#endif
  testNewProfiles();
  testSettingsUpgrade();
  testSecondPin();
#if OMNI_HAS_I2C
  testI2cAddresses();
  testLcdText();
  testLcd();
#endif
  testTones();
#ifndef OMNI_SMALL
  testPicoCore();
  testDescribeFits();
#endif
  testNewDescribeFits();

  // Bad input never crashes and always answers.
  FakeHal hal;
  Core core("test_node", "fw", BOARD_HOST, hal);
  const char* junk[] = {"", "not json", "{", "{\"cmd\":}", "{\"cmd\":\"x\",\"a\":{\"b\":1}}", "[1,2]",
                        "{\"cmd\":\"teleport\"}", "{\"id\":3}"};
  for (unsigned i = 0; i < sizeof(junk) / sizeof(junk[0]); i++) {
    CHECK(has(run(core, junk[i]), "\"event\":\"error\""));
  }

  if (failures) {
    printf("%d check(s) failed\n", failures);
    return 1;
  }
  printf("all core checks passed\n");
  return 0;
}
