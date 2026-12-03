# OmniFlow node firmware

One Arduino sketch for ESP32, ESP8266, Raspberry Pi Pico W and Arduino Uno. It speaks protocol v2 (`docs/engine-design.md`, "Universal board runtime"): every usable pin is offered with its capabilities, and the app decides at runtime what each pin does. You never edit or reflash it to add a button, relay, servo or sensor.

## Flash

Install `arduino-cli` and the board cores once:

```sh
brew install arduino-cli
arduino-cli config init
arduino-cli config add board_manager.additional_urls https://espressif.github.io/arduino-esp32/package_esp32_index.json
arduino-cli config add board_manager.additional_urls https://arduino.esp8266.com/stable/package_esp8266com_index.json
arduino-cli config add board_manager.additional_urls https://github.com/earlephilhower/arduino-pico/releases/download/global/package_rp2040_index.json
arduino-cli core update-index
arduino-cli core install arduino:avr@1.8.8 esp8266:esp8266@3.1.2 rp2040:rp2040@6.3.2 esp32:esp32@3.3.12
arduino-cli lib install Servo@1.3.0 "Adafruit NeoPixel@1.15.6"
```

Both libraries are pinned, so every build of a release is the same firmware. The LED strip library drives WS2812 strips on the Wi-Fi boards (RMT on the ESP32, PIO on the Pico W, timed writes on the ESP8266). Everything else (the sensors, the receivers, updates) is in the sketch and `omni_core.cpp`, so the virtual board runs it too.

Then compile and upload for your board:

| Board | FQBN |
| --- | --- |
| Arduino Uno | `arduino:avr:uno` |
| Arduino Nano (ATmega328P) | `arduino:avr:nano` |
| ESP8266 (NodeMCU, Wemos D1 mini) | `esp8266:esp8266:nodemcuv2` |
| Raspberry Pi Pico W | `rp2040:rp2040:rpipicow:flash=2097152_1048576` |
| ESP32 dev board (classic ESP32, not S2, S3, C3 or C6) | `esp32:esp32:esp32` |

```sh
arduino-cli compile --fqbn <fqbn> --upload --port /dev/cu.usbmodem1101 firmware/omniflow_node
```

The Pico W build keeps 1 MB of its 2 MB flash for LittleFS, where a wireless update is staged before the core's loader copies it in. Its settings live in the last sector either way, so a Pico W flashed with the old layout keeps them.

The Android app flashes a board on the phone's USB itself. An ESP32, ESP8266 or Uno is written over its serial port. A Pico W is written as a file: hold BOOTSEL while plugging it in through a USB OTG adapter, pick its RPI-RP2 drive in the folder picker, and the app copies `pico_w.uf2` there after checking it against the SHA-256 in `firmware.json`, which `tool/firmware_assets.dart` writes beside the images.

## Set up

Plug the board in over USB and run `omni board setup <port>`. These commands set the board up, are kept in flash, and are taken only over USB:

- `{"cmd":"wifi.set","ssid":"...","password":"..."}` joins Wi-Fi (not on the Uno). The password is empty for an open network, 8 to 63 characters, or 64 hex digits.
- `{"cmd":"wifi.clear"}` forgets the network
- `{"cmd":"node.set","name":"desk_board"}` names the board: a lower case letter, then up to 22 lower case letters, digits, `_` or `-`
- `{"cmd":"periph.set","type":"ir","pins":{"tx":4}}` and `{"cmd":"periph.clear","type":"ir"}` attach and remove a peripheral (see Peripherals)
- `{"cmd":"ir.pin","pin":4}` and `{"cmd":"rf.pin","pin":5}` are the older form of `periph.set` for IR and RF, still taken for boards already set up: `-1` clears, and the ack is `{"event":"ack","cmd":"ir.pin","pin":4}`.
- `{"cmd":"key.set","key":"<64 hex digits>"}` sets the key a wireless update must be signed with (Wi-Fi boards). `omni board setup` makes one, keeps it in the engine's secret store and sends it, so only an engine that set the board up over USB can update it. The packet inspector shows it as `***`, and describe says only `"key":true`.
- `{"cmd":"sleep.set","minutes":10,"pin":-1,"level":0,"awake":15}` turns deep sleep on (see Deep sleep), and `"minutes":0` off.
- `{"cmd":"wifi.status"}` reports the IP once connected

After that the board announces itself on Wi-Fi with a hello broadcast to UDP 38951 as soon as it joins, again at once after every rejoin, and every 30 seconds, and registers `_omniflow._udp` over mDNS under its node name. `node.set` restarts mDNS under the new name and sends a hello at once. `wifi.set` and `wifi.clear` stop mDNS, and it starts again on the next join. A running `omni hub`, or the app while it is open, picks up the hello and offers the board as `board.found`. `omni device discover --driver omniflow_board` finds it at any time. It answers only hosts on its own subnet, and, once it has a key, only commands signed with it (see Signed commands over Wi-Fi). It sends events to up to three hosts that sent `describe` in the last 90 seconds.

## Pins

`describe` lists every pin the board offers with its capabilities (`in`, `pullup`, `out`, `pwm`, `servo`, `adc`), whether IR and RF pins are set (`"ir"`, `"rf"`), how many pins it can watch (`watches`), the peripherals attached (`periph`) and the types this firmware can take (`periphTypes`), and the pins that have a mode now (`set`). A peripheral's pins, its bus pins included, are left out of the list and refused by every pin command. `pin.mode` with mode `none` releases a pin to a plain input and stops its watch.

`pin.mode` with mode `out` takes an optional `"value"` of 0 or 1, the level the pin drives from the instant it becomes an output, so an active-low relay is given 1 and never clicks on during setup. The board sets the output latch while the pin is still an input, then switches it to output. Sending the same `out` mode again with a value changes the level only while no `pin.write` has set it since the mode was set, so a resent setup never undoes a level the host chose. The ack carries `"value"` (the level now) whenever a value was sent. A value with any other mode is refused.

## Peripherals

A peripheral is a part wired to fixed pins: an IR LED, a 433 MHz transmitter, an NFC reader, a sensor, an LED strip or a receiver. It is attached over USB and kept in flash:

```json
{"cmd":"periph.set","type":"nfc_rc522","pins":{"ss":8,"rst":9},"id":1}
{"node":"desk_board","event":"ack","cmd":"periph.set","type":"nfc_rc522","id":1}
{"cmd":"periph.clear","type":"nfc_rc522","id":2}
{"node":"desk_board","event":"ack","cmd":"periph.clear","type":"nfc_rc522","id":2}
```

| Type | `pins` | Also takes |
| --- | --- | --- |
| `ir` | `tx`, the IR LED | nothing |
| `rf` | `tx`, the 433 MHz transmitter's data pin | nothing |
| `nfc_rc522` | `ss` (chip select), and `rst` if wired; without it the board resets the chip in software | the SPI bus |
| `nfc_pn532` | none, so `"pins":{}` or no `pins` | the I2C bus |
| `dht22` | `data` | nothing |
| `ds18b20` | `data`, with a 4.7 kOhm pull-up to 3.3 V | nothing |
| `bme280`, `sht3x`, `aht20`, `bh1750` | none | the I2C bus, and an optional `"address"` |
| `ws2812` | `data` | `"count"`, the number of LEDs, 1 to 300 |
| `ir_rx` | `rx`, an IR receiver module's output (VS1838B, TSOP382) | nothing |
| `rf_rx` | `rx`, a 433 MHz receiver's data pin | nothing |

The I2C parts share the bus with each other and with the PN532. Their addresses are the default, or the other one their address pin picks: BME280 0x76 or 0x77, SHT3x 0x44 or 0x45, AHT20 0x38 only, BH1750 0x23 or 0x5C. A receiver's pin must be an input pin (the ESP32's input-only 34 to 39 are fine); every other part's pin must be an output pin. One of each type at a time: setting a type again moves it.

Every pin a peripheral takes must have no mode and must not belong to another peripheral. `periph.set` for a type already set moves it to the new pins. One NFC reader at a time: setting the other type is refused until `periph.clear` removes the first. `periph.clear` for a type that is not set still acks. Both commands are refused over Wi-Fi.

`describe` reports each one with every pin it holds, bus pins included:

```json
"periph":[{"type":"ir","pins":{"tx":4}},{"type":"nfc_rc522","pins":{"ss":8,"rst":9,"sck":13,"miso":12,"mosi":11,"hw_ss":10}}],
"periphTypes":["ir","rf","nfc_rc522"]
```

| Board | SPI (`sck`, `miso`, `mosi`) | I2C (`sda`, `scl`) | `periphTypes` | Parts at once |
| --- | --- | --- | --- | --- |
| ESP32 | 18, 19, 23 | 21, 22 | all 13 | 8 |
| ESP8266 | 14, 12, 13 | 4, 5 | all 13 | 8 |
| Pico W | 18, 16, 19 | 4, 5 | all 13 | 8 |
| Uno | 13, 12, 11, and 10 as `hw_ss` | not used | `ir`, `rf`, `nfc_rc522`, `dht22`, `ds18b20` | 1 |

"Parts" are the types after the NFC readers (sensors, the strip, the receivers); IR, RF and the NFC reader do not count.

An AVR SPI master leaves master mode when its SS pin goes low as an input, so the Uno keeps pin 10 as an output while the RC522 is on. It shows as `hw_ss` unless 10 is `ss` itself.

The Uno's RAM sets what it takes. The sketch's globals must stay under 1100 bytes so the stack has room, and they are 1087 bytes now (flash 31450 of 32256). The Wire library's buffers alone take 182 bytes, so the Uno has no PN532 and no I2C sensors. An LED strip needs 3 bytes per LED and a receiver a buffer of 400 bytes, so it has neither, and it sends NEC only. It holds one part, a DHT22 or a DS18B20, whose drivers need no buffer. A `periph.set` for a type it lacks answers `this board's firmware has no driver for that type`, and `periphTypes` leaves it out.

The settings layout is version 5 (`OMN5`). A board flashed with this firmware keeps its version 2, 3 or 4 settings and reads them with no parts, no key and no sleep.

## NFC readers

While a reader is attached the board looks for a tag every 100 ms and reports each presentation once:

```json
{"node":"desk_board","event":"nfc.scanned","uid":"04a1b2c3d4e5f6"}
```

The UID is 4, 7 or 10 bytes, in lower case hex. A tag held on the reader is reported when it arrives and not again. The same tag is reported again only after the reader has not seen it for 1 s, so a read missed while it is held never counts as a new tap. A different tag is reported at once. Only ISO 14443 type A tags are read (NTAG, MIFARE Classic and Ultralight), one at a time. With two tags in the field the RC522 reads none, and the PN532 reads one of them.

Neither reader needs a library beyond the SPI and Wire libraries every board core ships with:

- **RC522** over SPI at 4 MHz, driven register by register (MFRC522 datasheet). Each look sends WUPA, runs the anticollision and select cascade for up to three levels, checks the BCC and CRC_A, then halts the tag so the next WUPA finds it again while it stays. A look with no tag waits at most for the chip's 10 ms timer. A reader that does not answer (version register 00 or FF) is tried again every 2 s.
- **PN532** over I2C at 100 kHz, address 0x24, with its mode switches set to I2C. The board sends SAMConfiguration (normal mode) and limits passive activation to one try, then asks `InListPassiveTarget` for one 106 kbps type A target. It checks the reader's ready bit at most every 5 ms instead of waiting, so the loop and pin watches keep running while the PN532 answers. A reader that stops answering is set up again after 2 s.

Whether real readers and tags behave this way is unproven until they are tested on hardware. The protocol logic (CRC_A, the cascade, PN532 frames and replies, the debounce) is covered by the core tests with a simulated tag.

## Sensors

A sensor reads 2 s after it is attached or the board starts, then every 60 s, or as often as `{"cmd":"sensor.every","type":"bme280","s":300}` says (1 to 43200 s, 2 or more for the DHT22). The rate is not kept in flash: the engine sends it each time it sets the board up, from the device's `sensorEvery` setting. Each reading goes out as an event, the values in degrees C, percent, hectopascals and lux with two decimals:

```json
{"node":"porch","event":"sensor","type":"bme280","temperature":21.53,"humidity":45.20,"pressure":1013.25}
{"node":"porch","event":"sensor","type":"dht22","error":"no reading: check the wiring"}
```

A sensor that stops answering says so once, and reads again on its schedule. `{"cmd":"sensor.read","type":"sht3x"}` answers the last reading. `{"cmd":"i2c.scan"}` lists every address that answers on the I2C bus, with the part that usually sits there (a BME280 is told from a BMP280 by its chip id): `{"cmd":"i2c.scan","sda":21,"scl":22,"found":[{"address":118,"part":"bme280"},{"address":60,"part":"ssd1306"}]}`. With no I2C part set it starts the bus for the scan and stops it after, unless its pins have a mode.

No sensor needs a library. Each driver is small and follows its datasheet:

- **DHT22**: a 1.1 ms start pulse, then 40 bits told apart by comparing each bit's high time with its low time, with interrupts off for about 5 ms, and the checksum.
- **DS18B20**: 1-Wire with its standard timings, Skip ROM, so one sensor per pin, powered (three wires), not parasitic. Convert T, then the scratchpad 750 ms later, checked with its CRC-8.
- **BME280**: forced mode, one sample of each value, the trimming values read once, and the datasheet's integer compensation.
- **SHT3x**: a single high-repeatability measurement, and both CRCs.
- **AHT20**: asked to calibrate when its status says it is not, then a measurement 80 ms later, with its CRC.
- **BH1750**: one high-resolution reading, 180 ms.

The maths of each (checksums, CRCs, compensation) is in `omni_core.cpp` and covered by the core tests with the datasheets' examples. Whether the timings work with real parts is unproven until they are tested on hardware.

## LED strips

A WS2812 strip (`periph.set` `ws2812` with `data` and `count`) takes:

- `{"cmd":"led.fill","r":255,"g":128,"b":0}`: every LED one colour
- `{"cmd":"led.pixel","index":3,"r":0,"g":0,"b":255}`: one LED, the others as they were
- `{"cmd":"led.brightness","value":40}`: 0 to 100, which scales what is shown and never loses a colour
- `{"cmd":"led.power","value":false}`: off and back on as it was
- `{"cmd":"led.effect","name":"rainbow","speed":60}`: `solid`, `rainbow`, `breathe` or `chase`, speed 1 to 100, in the colour set last

None is kept in flash. Effects run in the loop at 50 frames a second.

## IR and RF

`{"cmd":"ir.send","address":4,"command":8}` (or `"hex":"0x20DF10EF"`) sends one NEC frame on the IR pin. The Wi-Fi boards also send `{"protocol":"SONY","code":149,"bits":12}` (12, 15 or 20 bits, three frames 45 ms apart, 40 kHz), `{"protocol":"RC5","address":5,"command":12,"toggle":1}` (36 kHz, RC5X commands up to 127) and `{"protocol":"raw","raw":"9000,4500,560,...","khz":38}`, up to 200 marks and spaces in microseconds, a mark first. A raw code is the one value longer than a field, so a Wi-Fi board takes lines of up to 1 KB. `{"cmd":"rf.send","code":5393,"bits":24,"protocol":1,"repeat":10}` sends an OOK code on the RF pin the way RCSwitch's `send()` does: the code most significant bit first, then the sync pulse, the whole frame `repeat` times. `code` is a whole number 0 to 4294967295 that fits in `bits` (1 to 32), `protocol` is 1 to 3 (default 1) and `repeat` 1 to 20 (default 10). Both acks come after the signal has gone out; ten repeats of a 24-bit code take about 0.45 s.

| Protocol | Pulse | Sync (high, low) | Zero | One |
| --- | --- | --- | --- | --- |
| 1 | 350 us | 1, 31 | 1, 3 | 3, 1 |
| 2 | 650 us | 1, 10 | 1, 2 | 2, 1 |
| 3 | 100 us | 30, 71 | 4, 11 | 9, 6 |

How each board makes the signals:

| Board | IR carrier | Marks, spaces and RF pulses |
| --- | --- | --- |
| ESP32 | RMT carrier, 38 kHz at 33% | RMT, 1 us ticks, so Wi-Fi and task switches cannot bend them |
| Uno, IR on pin 3 | Timer2 PWM on OC2B, 38.1 kHz at 33%, connected for each mark (the IRremote way) | busy-wait on `micros()` |
| Uno, any other pin | cycle-counted loop, 421 cycles = 38.0 kHz at 33% | busy-wait on `micros()` |
| ESP8266 | busy-wait on the CPU cycle counter with direct register writes, 38.0 kHz at 33% | the same |
| Pico W | busy-wait on the SysTick cycle counter with `gpio_put`, 38.0 kHz at 33% | the same |

The busy-wait boards keep one absolute timeline per frame, so the time a pin write or an interrupt takes never adds up. On the Uno, Timer2 also drives the PWM on pin 11, which pauses while an IR frame on pin 3 is sent, and the Timer0 interrupt stays on, so the cycle-counted carrier runs about 0.5% low. Whether real receivers accept each board's signals is unproven until they are tested on hardware. On the Uno, servos take Timer1, so pins 9 and 10 offer no servo, and PWM on them is refused while any servo is attached.

## IR and 433 MHz receive

With `ir_rx` set, every burst the receiver hears is decoded as NEC (an NEC repeat frame is ignored), SONY or RC5, or else reported raw when it has at least 12 marks and spaces. A held key repeats its frame, so the same code within 250 ms counts once:

```json
{"node":"tv_shelf","event":"ir.received","protocol":"NEC","address":4,"command":8}
{"node":"tv_shelf","event":"ir.received","protocol":"raw","raw":"3000,1000,500,500,500,1500"}
```

With `rf_rx` set, a 433 MHz burst is decoded in protocol 1, 2 or 3 of the table above, with 60% tolerance, and the same code within 500 ms counts once: `{"event":"rf.received","code":5393,"bits":24,"protocol":1,"pulse":350}`. A burst is timed by a pin interrupt, and ends at 10 ms of silence (IR) or at a low longer than 4 ms, the sync of every protocol (RF). The engine saves a received code as a button that sends it again (`omni board learn`). Decoding and encoding are covered by the core tests; real remotes and receivers are unproven until they are tested on hardware.

## Signed commands over Wi-Fi

Once a board has a key (`key.set`, which `omni board setup` sends), it takes a command over Wi-Fi only when it is signed with that key. The line carries `"ctr"`, a counter above the last one the board took, and ends with `,"mac":"<64 hex digits>"}`, the HMAC-SHA256 under the key of the line up to the mac, closed with its brace:

```json
{"cmd":"pin.write","pin":4,"value":1,"id":7,"ctr":1764666000123,"mac":"9f2c...e1"}
```

Anything else gets a plain error and is not read: `this board takes only signed commands over Wi-Fi`, `the command is not signed with this board's key`, or `that command is old or was sent before` with `"counter"`, the one to pass. A command seen on the network cannot be sent again, since its counter has been taken. The board keeps a floor in flash 1000 above the counter it last wrote, and writes it again only when a counter reaches it, so a restart never takes an old command and the flash is written about once per 1000 commands. A new `key.set` starts the counter again. Serial over USB is never signed. A board with no key takes every command, as before; the engine warns until it is set up over USB again. Hellos, describe and events are not signed and carry no key.

## Wireless updates

A Wi-Fi board takes a new firmware image over its own UDP port, the one it already listens on, as signed commands like any other. No other listener is opened.

1. `{"cmd":"ota.nonce"}` answers 16 random bytes in hex, which the next begin must use.
2. `{"cmd":"ota.begin","size":1043456,"sha256":"<hex>","sig":"<hex>"}`, where `sig` is HMAC-SHA256 under the board's key (`key.set`) of `ota.begin:<nonce>:<size>:<sha256>`. A begin under another key, or with a nonce already used, is refused, and nothing is written.
3. `{"cmd":"ota.data","at":0,"data":"<base64 of up to 512 bytes>"}`, in order. Each ack says `next`. A chunk sent again is acked and not written twice, and the board drops an update with no chunk for 30 s.
4. Before it writes the last chunk the board checks the whole image's SHA-256 against the signed one, so an image that does not match is never complete. `{"cmd":"ota.end"}` switches to it and the board restarts 300 ms after its ack.

After the restart, describe reports `"image"`: the SHA-256 of the image the board now runs, read back from its flash, which the engine compares with what it sent. ESP32 and ESP8266 write the update to their second app slot (the default partition layouts have one); the Pico W stages it in LittleFS for the core's loader, so it needs the 1 MB filesystem layout above. The image is the app alone: `esp32-ota.bin` (not the merged `esp32.bin`), `esp8266.bin`, and `pico_w-ota.bin`, all in the release's firmware zip with their SHA-256 in `firmware.json`. The Uno has no Wi-Fi and updates over USB only. The protocol and the checks are covered by the core and engine tests with the virtual board; writing a real board's flash and starting the new image are unproven until they are tested on hardware.

## Deep sleep

`sleep.set` (over USB, kept in flash) makes a battery board wake every `minutes` (1 to 1440), or when `pin` reaches `level`, join Wi-Fi, stay up `awake` seconds (5 to 120, 15 by default, and 3 s after the last command), send its last readings again, say `{"event":"sleep","s":600}` and sleep. A board that has not joined 20 s after waking sleeps again. Its hello carries `"sleep":600`, and describe `"sleep":{"minutes":10,"pin":-1,"level":0,"awake":15}`. `{"cmd":"sleep.hold","s":600}` keeps it up (0 to 3600 s, not kept), which `omni board wake` sends when the board next says hello. To change a sleeping board's setup, plug it in and run `omni board sleep PORT --minutes 0` while it is awake. Opening the port resets most ESP32 and ESP8266 boards, which starts their awake time; a Pico W has to be caught awake. Every command over USB keeps a board up 3 s more.

| Board | Sleep | Wake pin |
| --- | --- | --- |
| ESP32 | deep sleep, timer | an RTC GPIO (0, 2, 4, 12 to 15, 25 to 27, 32 to 39), `ext0` |
| ESP8266 | deep sleep, at most about 3.5 hours at a time; GPIO16 must be wired to RST | none, RST only |
| Pico W | the radio off and the board waiting, then a reset: its core has no timed deep sleep, so it saves less | any input pin |
| Uno | none: it has no Wi-Fi to report on | |

How long a battery lasts on each board is unproven until it is measured.

## Check

`./check.sh` runs the native core tests twice (once with the Uno's limits), builds and smoke-tests the virtual board (`host/host_board.cpp`, which the engine tests compile again from the same sources), and compiles the sketch for all four boards. A failed compile or a warning in the sketch's own files fails it. It needs the two pinned libraries above; SPI and Wire come with each core.

The virtual board takes every type. Its I2C bus has a BME280 (the datasheet's example, 25.08 C and 1006.53 hPa), an SHT3x, an AHT20 and a BH1750 at their default addresses, and a DHT22 and a DS18B20 on any pin. `{"cmd":"sim.sensor","type":"sht3x","t":2150,"h":4000}` sets what a sensor reads, in hundredths (`t`, `h`, `lux`), and `"missing":true` takes it off its bus. `{"cmd":"sim.rx","which":"ir","raw":"9000,4500,..."}` hands the core one burst from a receiver, `{"cmd":"sim.leds"}` answers the strip's level and first 8 LEDs, and IR sends other than NEC are reported as `sim.irraw`. An update is written to memory, and a restart (after `ota.end`, or after a deep sleep, which `--minute-ms` shortens) starts the board again from boot with its settings, reporting the updated image's SHA-256. `--key` sets its update key.

The virtual board takes either NFC type. `{"cmd":"sim.nfc","uid":"04a1b2c3d4e5f6","ms":500}` holds a tag on its reader for 500 ms, or for one read without `ms`, and the board reports it through the same debounce as a real reader. It answers an error when no reader is attached.
