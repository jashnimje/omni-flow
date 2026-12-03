#!/bin/bash
# Runs the native core tests, then compiles the sketch for every supported
# board. Needs a C++ compiler and arduino-cli with the four cores and the two
# libraries installed (see README.md). Build output goes to
# ~/.cache/omniflow/firmware.
set -euo pipefail
cd "$(dirname "$0")"
out="${HOME}/.cache/omniflow/firmware"
mkdir -p "$out"

flags=(-std=c++11 -Wall -Wextra -Werror)
c++ "${flags[@]}" -o "$out/core_test" host/core_test.cpp omni_core.cpp
"$out/core_test"
# The same tests with the Uno's limits, which are the tightest.
c++ "${flags[@]}" -DOMNI_SMALL -o "$out/core_test_small" host/core_test.cpp omni_core.cpp
"$out/core_test_small"
# -O1, as the engine tests build it.
c++ "${flags[@]}" -O1 -o "$out/host_board" host/host_board.cpp omni_core.cpp
# The virtual board keeps the firmware's line limit and records the password.
long_line="$(printf 'x%.0s' {1..1100})"
# It also reports RF sends, and an output can start high (an active-low relay).
printf '%s\n' "$long_line" '{"cmd":"sim.set"}' \
  '{"cmd":"wifi.set","ssid":"net","password":"password1","id":1}' '{"cmd":"wifi.status","id":2}' \
  '{"cmd":"pin.mode","pin":4,"mode":"out","value":1,"id":3}' '{"cmd":"rf.send","code":5393,"bits":24,"id":4}' |
  "$out/host_board" --node bench > "$out/host_board.out"
grep -q '"message":"line too long"' "$out/host_board.out"
grep -q '"event":"sim.ack"' "$out/host_board.out"
grep -q '"connected":true,"ip":"127.0.0.1".*"passwordLength":9,"id":2' "$out/host_board.out"
grep -q '"cmd":"pin.mode","pin":4,"value":1,"id":3' "$out/host_board.out"
grep -q '"event":"sim.rf","protocol":1,"code":5393,"bits":24,"repeat":10' "$out/host_board.out"
grep -q '"cmd":"rf.send","id":4' "$out/host_board.out"
# A simulated tag held for 600 ms is reported once, the same tag back within
# a second is not, and another tag is. The sleeps keep stdin open while the
# board polls its reader.
{
  printf '%s\n' '{"cmd":"periph.set","type":"nfc_rc522","pins":{"ss":8,"rst":9},"id":1}' \
    '{"cmd":"sim.nfc","uid":"04a1b2c3d4e5f6","ms":600,"id":2}' '{"cmd":"describe","id":3}'
  sleep 0.9
  printf '%s\n' '{"cmd":"sim.nfc","uid":"04:A1:B2:C3:D4:E5:F6","id":4}' '{"cmd":"sim.nfc","uid":"deadbeef","ms":300,"id":5}'
  sleep 0.6
} | "$out/host_board" --node door > "$out/host_nfc.out"
grep -q '"event":"ack","cmd":"periph.set","type":"nfc_rc522","id":1' "$out/host_nfc.out"
grep -q '"periph":\[{"type":"nfc_rc522","pins":{"ss":8,"rst":9,"sck":13,"miso":12,"mosi":11}}\]' "$out/host_nfc.out"
test "$(grep -c '"event":"nfc.scanned"' "$out/host_nfc.out")" = 2
grep -q '{"node":"door","event":"nfc.scanned","uid":"04a1b2c3d4e5f6"}' "$out/host_nfc.out"
grep -q '{"node":"door","event":"nfc.scanned","uid":"deadbeef"}' "$out/host_nfc.out"
# A sensor reads 2 s after it is attached, an IR burst on the receiver is
# decoded, and an LED strip takes a colour.
{
  printf '%s\n' '{"cmd":"periph.set","type":"sht3x","id":1}' '{"cmd":"sim.sensor","type":"sht3x","t":2150,"h":4000}' \
    '{"cmd":"periph.set","type":"ir_rx","pins":{"rx":3}}' \
    '{"cmd":"sim.rx","which":"ir","raw":"2400,600,1200,600,600,600,1200,600,600,600,1200,600,600,600,600,600,1200,600,600,600,600,600,600,600,600"}' \
    '{"cmd":"periph.set","type":"ws2812","pins":{"data":5},"count":8}' '{"cmd":"led.fill","r":255,"g":0,"b":16}' \
    '{"cmd":"sim.leds","id":9}'
  sleep 2.5
} | "$out/host_board" --node lab > "$out/host_parts.out"
grep -q '{"node":"lab","event":"sensor","type":"sht3x","temperature":21.50,"humidity":40.00}' "$out/host_parts.out"
grep -q '{"node":"lab","event":"ir.received","protocol":"SONY","code":149,"bits":12}' "$out/host_parts.out"
grep -q '"event":"sim.leds","level":255,"pixels":"ff0010,ff0010,' "$out/host_parts.out"
# An LCD behind a PCF8574 backpack is set up step by step, as the HD44780
# datasheet times it, and shows each line cut or padded to 16 characters,
# the degree sign as the LCD's 0xDF. A melody plays its notes in order, a
# rest as hz 0, and stops.
{
  printf '%s\n' '{"cmd":"periph.set","type":"lcd_i2c","id":1}' \
    '{"cmd":"lcd.text","l1":"Temp 21.5°C","l2":"a line far longer than sixteen","id":2}' \
    '{"cmd":"pin.mode","pin":5,"mode":"pwm"}' '{"cmd":"pin.melody","pin":5,"notes":"440:100,0:50,880:100","id":3}'
  sleep 1
  printf '%s\n' '{"cmd":"sim.lcd","id":4}' '{"cmd":"lcd.clear"}' '{"cmd":"lcd.text","l2":"Door open"}' \
    '{"cmd":"lcd.backlight","value":false}'
  sleep 0.5
  printf '%s\n' '{"cmd":"sim.lcd","id":5}'
  sleep 0.2
} | "$out/host_board" --node den > "$out/host_lcd.out"
grep -qF '"event":"sim.lcd","ready":true,"light":true,"l1":"Temp 21.5\u00dfC     ","l2":"a line far longe","tooSoon":0,"id":4' "$out/host_lcd.out"
grep -qF '"event":"sim.lcd","ready":true,"light":false,"l1":"                ","l2":"Door open       ","tooSoon":0,"id":5' "$out/host_lcd.out"
grep -qF '"event":"ack","cmd":"pin.melody","pin":5,"id":3' "$out/host_lcd.out"
test "$(grep -o '"event":"sim.tone","pin":5,"hz":[0-9]*' "$out/host_lcd.out" | cut -d: -f4 | tr '\n' ' ')" = "440 0 880 0 "
echo "host board checks passed"

# The Pico W build keeps 1 MB of flash for LittleFS, where a wireless update
# is staged before its loader copies it in. The ESP32-S3 (N16R8) build has
# USB CDC on boot, octal PSRAM, and 16 MB of flash with two 3 MB app slots.
# The ESP-01 is the Generic ESP8266 Module with 1 MB and no filesystem,
# which leaves about 500 KB for an update.
boards=(
  arduino:avr:uno
  esp8266:esp8266:nodemcuv2
  esp8266:esp8266:generic:eesz=1M
  rp2040:rp2040:rpipicow:flash=2097152_1048576
  esp32:esp32:esp32
  esp32:esp32:esp32s3:CDCOnBoot=cdc,PSRAM=opi,FlashSize=16M,FlashMode=qio,PartitionScheme=app3M_fat9M_16MB
)
for fqbn in "${boards[@]}"; do
  echo "== $fqbn"
  build="$out/${fqbn//[:,=]/_}"
  log="$build.log"
  mkdir -p "$build"
  /bin/rm -f "$build"/omniflow_node.ino.*
  arduino-cli compile --fqbn "$fqbn" --warnings all --build-path "$build" . > "$log" 2>&1 || {
    cat "$log"
    exit 1
  }
  grep -E "Sketch uses|Global variables|IRAM|Code in flash|Variables and constants" "$log" || true
  # A warning in the sketch's own files fails the check; the cores' do not.
  if grep -E "(omni_core|omniflow_node)[^ :]*:[0-9]+:[0-9]+: warning:" "$log"; then
    exit 1
  fi
  test -n "$(find "$build" -maxdepth 1 -name 'omniflow_node.ino.*')"
  # The Uno's globals stay under 1100 bytes, so its stack keeps room.
  if [ "$fqbn" = arduino:avr:uno ]; then
    ram="$(sed -n 's/^Global variables use \([0-9]*\) bytes.*/\1/p' "$log")"
    test "$ram" -lt 1100 || {
      echo "the Uno's globals are $ram bytes, 1100 or more"
      exit 1
    }
  fi
  # An ESP-01 update has to fit the room its 1 MB layout leaves.
  if [ "$fqbn" = esp8266:esp8266:generic:eesz=1M ]; then
    size="$(wc -c < "$build/omniflow_node.ino.bin")"
    test "$size" -lt 500000 || {
      echo "the ESP-01 image is $size bytes, too big for its update slot"
      exit 1
    }
  fi
done
echo "all firmware checks passed"
