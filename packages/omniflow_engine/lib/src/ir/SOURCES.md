# Where the IR codes and protocols come from

Every number in `ir_protocols.dart`, `ac_protocols.dart` and `ir_library.dart` is a protocol fact (a timing, a frame layout, a device address or a command number) taken from the source named here. No codes database file was copied: no LIRC remote files, no Flipper IRDB, no IRDB. The code is written here from the descriptions.

A codeset marked `checked: true` was read against its source when it was written. One marked `checked: false` holds the numbers commonly published for that brand, not yet read against a manufacturer document. The add flow tests a key before a remote is saved, so a wrong codeset shows at once.

## Protocols

- NEC and extended NEC: sbprojects.net, "NEC Protocol" (`knowledge/ir/nec.php`). 38 kHz, 9 ms leader, 4.5 ms space, 560 us bursts, LSB first, repeat code every 110 ms. The 562 and 1687 us values are the OmniFlow firmware's (`firmware/omniflow_node/omni_core.cpp`, `necPulse`), so the phone and a board send the same frame.
- Samsung32: Arduino-IRremote `src/ir_Samsung.hpp` (MIT). Unit 560 us, 8-unit header mark and space, the 8-bit address sent twice.
- Sony SIRC 12, 15 and 20 bit: sbprojects.net, "Sony SIRC Protocol" (`knowledge/ir/sirc.php`). 40 kHz, 2.4 ms start, 1.2 or 0.6 ms marks, 0.6 ms spaces, LSB first, a frame every 45 ms. Sent three times, as the OmniFlow firmware does. The encoded values match IRremoteESP8266 `test/ir_Sony_test.cpp` (`encodeSony`).
- RC5: sbprojects.net, "Philips RC-5 Protocol" (`knowledge/ir/rc5.php`). 36 kHz, 1.778 ms bits, bi-phase, toggle bit, repeat every 114 ms. Matches the firmware's `rc5Timings`.
- RC6 mode 0: sbprojects.net, "Philips RC-6 Protocol" (`knowledge/ir/rc6.php`). 36 kHz, t = 444 us, 6t leader, double-width trailer bit as the toggle, 8-bit address and command.
- Panasonic and Kaseikyo: Arduino-IRremote `src/ir_Kaseikyo.hpp` (MIT). Unit 432 us, 48 bits with the vendor id 0x2002, 4-bit vendor parity, 12-bit address, command, XOR parity, 37 kHz. Checked against IRremoteESP8266 `test/ir_Panasonic_test.cpp` (`encodePanasonic`).
- JVC: Arduino-IRremote `src/ir_JVC.hpp` (MIT). Unit 526 us, the header on the first frame only.
- Pronto hex: the learned format (`0000`, carrier word, once and repeat pair counts), with the Pronto clock of 0.241246 us.
- Codes an OmniFlow board learned: the board's own shapes (`boardCodeOf` in `lib/src/devices/board.dart`, documented in `docs/engine-design.md`, "Sensors, LED strips and receivers on a board").

## TV and set-top box codesets

- `tv.sony` (checked): Sony's IRCC code list for BRAVIA displays, `pro-bravia.sony.net/remote-display-control/ircc-ip/`. An IRCC code of type 1 is SIRC 12-bit on device 1, type 2 is SIRC 15-bit on the device it names: Back is device 0x97, command 0x23, which is the 15-bit code 0x62E9. Power off is command 47, "Standby" in the sbprojects.net SIRC command table.
- `tv.philips_rc5` (checked): the RC5 command tables in the Wikipedia article "RC-5" (tables 2 and 4a, from Philips): system 0, digits 0 to 9, 12 standby, 13 mute, 16 and 17 volume, 32 and 33 channel, 56 external input, 80 to 87 cursor and OK, 82 menu, 15 info. The sbprojects.net RC5 table lists these one row off, so it was not used for commands.
- `tv.philips` (not checked): RC6 mode 0, address 0, with the RC5 command numbers for power, mute, volume, channel and digits. The d-pad is left out.
- `tv.toshiba` (checked): Linux kernel `drivers/media/rc/keymaps/rc-ct-90405.c` (scancodes only), NEC address 0x40.
- `stb.android_box` (checked): Linux kernel `drivers/media/rc/keymaps/rc-beelink-gs1.c`, NEC address 0x80, the remote many Android TV boxes ship with.
- `stb.dreambox` (checked): Linux kernel `drivers/media/rc/keymaps/rc-dreambox.c`, the RC10 block, NEC address 0x32.
- `tv.samsung` (not checked, apart from Power on): Samsung32, device 7 (`0x0707`), the command numbers published for Samsung TVs (Power 0x02, Power off 0x98, Volume 0x07 and 0x0B, the digits 0x04 to 0x11). Power on, `E0E09966`, is checked against IRremoteESP8266 `test/ir_Samsung_test.cpp`, where it is a Samsung TV capture.
- `tv.lg` (not checked): NEC address 4, the command numbers in the IR code tables of LG's display manuals (Power 0x08, Power on 0xC4, Power off 0xC5, digits 0x10 to 0x19). The power code encodes to LG's `20DF10EF`.
- `tv.panasonic` (not checked): Kaseikyo vendor 0x2002, address 8. The power code encodes to `0x40040100BCBD`, the form older libraries print.

TCL, Hisense, Mi, OnePlus and Vu have no codeset: no source that could be stated was found for their codes. They are listed so the add flow can say to learn the remote with a board that has an IR receiver, after which the phone sends the learned codes (`learned.<board>`).

## Air conditioners

All three come from IRremoteESP8266 (LGPL-2.1): the frame layouts in `src/ir_LG.h`, `src/ir_Samsung.h` and `src/ir_Voltas.h`, the timings and checksums in the matching `.cpp` files. No code was copied. The tests check the encoder against that library's test vectors, which are real remotes' captures:

- `ac.lg`: 28 bits, signature 0x88, temperature less 15, nibble-sum checksum, the fixed off frame 0x88C0051 and the swing toggle 0x8810001. Vectors from `test/ir_LG_test.cpp` (0x8800A4E, 0x8808721, 0x88C0051 and the 8500/4250 us timing string).
- `ac.samsung`: 14 bytes in two sections with per-section checksums, the 21-byte off message. Vectors from `test/ir_Samsung_test.cpp` (the default state, the 24 C swing on and off captures, the timing string of `sendSamsungAC`).
- `ac.voltas`: 10 bytes, no header, an inverted byte sum. Vectors from `test/ir_Voltas_test.cpp` (`kReset` and the dry 24 C capture).
