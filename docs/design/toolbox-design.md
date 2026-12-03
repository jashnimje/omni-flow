# One App for the Whole Home: Maker Tools, Automation, TV and Network Utilities

> Status: approved, 2026-12-02. Build plan in six batches, with the four decisions settled at the end.

## Problem

A household that runs OmniFlow still reaches for other tools for a large share of everyday jobs. It needs a serial terminal to see what a board prints, a BLE scanner to find a beacon, a network scanner to find a device's address, a vendor app to learn a TV remote's IR codes, a separate TV remote that pairs with the code on screen, and a calculator to pick an LED resistor. The automation side lacks presence that works off the home Wi-Fi, home screen controls, voice, and an MQTT trigger. Each one is small. Together they mean OmniFlow is one tool among many rather than the only one needed.

## Requirements

1. A maker can wire, flash, watch and debug a board from OmniFlow alone, on Android and desktop: firmware, serial output, sensors, LEDs, IR and RF learning, wireless updates and ready-made sample programs.
2. Every device the home uses is controlled from OmniFlow at the depth its own app gives: TVs, speakers, lights, ESP-based firmware, and media servers.
3. Automations can start from where people are (Wi-Fi, BLE or GPS), from messages (MQTT), and from voice, and can be run from outside the app (widgets, tiles, the notification shade).
4. A user can see and fix the home network from OmniFlow: what is on it, whether a device answers, and how fast the connection is.
5. Each feature runs on every platform that permits it, says plainly where it cannot and why, and never adds a network listener without its own authentication.

Out of scope: a cloud account for OmniFlow, and a hosted relay. Access from outside the home stays on the user's own hub.

## Where each feature can run

| Feature | Android | iOS | macOS | Windows | Linux | Why a platform cannot |
| --- | --- | --- | --- | --- | --- | --- |
| USB serial terminal and flashing | yes | no | yes | yes | yes | iOS has no USB serial API |
| Classic Bluetooth serial (HC-05) | yes | no | yes | yes | yes | iOS allows it only for licensed accessories |
| BLE scanner and BLE board control | yes | yes | yes | yes | yes | |
| BLE presence in the background | yes | foreground only | hub | hub | hub | iOS limits background BLE scans |
| GPS geofence presence | yes | yes | no | no | no | Desktops have no GPS |
| Phone IR blaster | yes, where the phone has one | no | no | no | no | Only some Android phones have IR hardware |
| Wi-Fi network scan | yes | no | yes | yes | yes | iOS has no scan API |
| MAC address and vendor of other devices | hub | no | yes | yes | yes | Android 10+ and iOS block the ARP table |
| Broadcast discovery and Wake-on-LAN | yes | needs the multicast entitlement | yes | yes | yes | The unsigned iOS build lacks it |
| Widgets, tiles, notification remote | yes | widgets and controls | menu bar | tray | tray | |
| Volume buttons as a TV remote | yes | no | n/a | n/a | n/a | iOS gives no volume-key events |
| Voice shortcuts | Assistant actions | Siri intents | no | no | no | |

## Batches

Each batch is one builder's work, with files that do not overlap the batch running beside it. Every batch ends with the gates, a commit per concern and an update published to Check for updates.

### Batch 1: board firmware

- Sensors on I2C and 1-Wire: DHT22, BME280, SHT3x and AHT20, DS18B20 and BH1750, plus an I2C bus scan that names what it finds.
- WS2812 LED strips: colours, brightness and a small set of effects.
- IR receive and learn, with NEC, RC5, Sony and raw capture. 433 MHz receive and learn.
- Wireless firmware updates for boards already on Wi-Fi, checked against the release checksum.
- A deep-sleep mode for battery boards that wake, report and sleep.

### Batch 2: maker tools in the app

- A serial terminal for any USB or classic-Bluetooth board, with baud, line endings, hex view, saved commands, a plotter for numbers, and a log to share.
- A BLE scanner with signal strength and advertisement details, and a BLE terminal for boards that speak over BLE UART.
- A sample library of 30 programs (blink, button, motion, temperature, relay, IR, 433 MHz, displays, LED strips, servo, distance, light, soil, gas, encoder, MQTT, web server, deep sleep, NFC, SMS, buzzer), each with parts, wiring for the chosen board, and Flash.
- Electronics calculators: resistor colour and SMD codes, Ohm's law, LED resistor, voltage divider, capacitor codes, battery life.
- Pinouts for more boards: ESP32-S3, ESP32-C3, D1 mini, Nano, Pico 2 W.
- Flashing for S2, S3, C3 and C6 chips, erase, and multi-file images. Desktop flashing gets the reset lines it needs.

### Batch 3: network tools

- A network scanner: every device with its name, address, maker where the platform allows, open ports, and an alert when a new device joins.
- Ping, port check and Wake-on-LAN for any device, with a widget for wake.
- A speed test with history, and a Wi-Fi channel view where the platform allows.

### Batch 4: automation depth

- GPS geofence presence, and presence for several people at once.
- A sun condition ("only after sunset") that moves with the seasons.
- MQTT: a message trigger, a publish step, and a topic browser that can publish and clear retained messages.
- Import and export of one automation, and templates a user can save and share.
- A security mode: arm, disarm, entry delay and siren, built on presence and sensors.
- A home logbook timeline, long-term history with charts, and an energy view with cost over time.
- Scheduled backups from the phone to a place the user picks.
- The editor offers what the engine already runs: any of, not, compare a trigger's message, run mode and cooldown.

### Batch 5: TVs, media and devices

- Android TV pairing with the code on screen, with no developer mode, alongside the existing ADB control.
- Typing any text on the TV, including non-English, for every TV kind.
- Fuller LG and Samsung remotes: inputs, app lists, media keys, state, and power on by Wake-on-LAN.
- Casting a photo, video or link to a TV or speaker, and now playing with artwork and seek across TVs and speakers.
- Live TV mirroring at video frame rates over ADB.
- Sonos groups, favourites and announcements that resume what was playing.
- Plex, Jellyfin and Kodi remote control.
- WLED and ESPHome devices, Matter devices through the hub, and Tuya and Wipro set up inside the app.
- Music sync and custom moving scenes for colour lights, and fades as one step.
- The phone's IR blaster with a code library for TVs and air conditioners, where the phone has one.

### Batch 6: using OmniFlow from anywhere on the phone

- Home screen widgets for scenes and devices, Quick Settings tiles, a TV remote in the notification shade, and the volume buttons as a TV remote while the remote is open.
- Voice shortcuts for scenes and automations on Android and iOS.
- The hub on Windows and Linux, with their own secret stores, so a home can run on any always-on computer.

## Decisions

1. **Control from outside the home** [Approved]: only through the user's own hub, reached over the hub's SSH or a private network the user runs. A hosted relay [Rejected]: it puts a service between the home and the phone that someone has to run and secure.
2. **Using OmniFlow devices from other home apps and voice assistants** [Approved, hub only]: a bridge on the hub that listens on the home network behind that standard's own pairing and encryption. The phone app never listens. Keeping OmniFlow closed [Rejected]: the user wants those apps and speakers to see the devices.
3. **Cloud sign-in for a few devices** [Approved, opt-in per device]: the user signs in with their own account only for the step that needs it, such as fetching a Tuya or Wipro device's local key or choosing where streaming music plays. The sign-in stays in the secret store. No cloud at all [Rejected]: it leaves Tuya keys to be pasted by hand.
4. **A webhook trigger** [Approved, hub only]: a listener on the hub with a secret token per webhook, reached over the user's private network. No inbound triggers [Rejected]: the user wants other services to start automations.
