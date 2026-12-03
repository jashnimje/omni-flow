# One app for living in the home, making things, and running it

> Status: draft for review, 2026-12-03.

## Problem

OmniFlow now does three jobs, and the app treats them as one:

- **Living in the home:** lights, scenes, automations, the TV, security.
- **Making:** boards, wiring parts, the serial and Bluetooth tools, sample programs, pinouts, calculators, and soon a hardware learning series.
- **Running it:** the hub, backups, updates, agent access, message brokers, webhooks, developer pages.

The app has four tabs (Home, Automations, Devices, Settings). Everything that is not daily home use sits in Settings, inside a collapsed "More settings", with "For developers" collapsed again inside that.

A first-time user on the emulator found these problems:
- The serial terminal is 5 taps and 3 scrolls deep. They "would never have looked under Settings".
- Search returns nothing for "motion", "sensor", "update", "learn" or "tutorial".
- Add, Sensors offers only Home Assistant and MQTT sensors, a dead end for a sensor wired to a board.
- An offline light shows no switch, so a newcomer cannot learn where control lives.
- Beginner-facing words are jargon: GPIO, Flash it, firmware, "No release published yet", Packets, Message brokers.
- The hub has three names: "Home runs on", "Hubs" and "Connect to a hub".
- There is nowhere to start learning electronics.

Some features also break the rule that everything the app does is a CLI command: the terminal, calculators, samples, the BLE scanner and the update check. And most screens have no deep link, so a notification or the CLI cannot open them.

## Requirements

1. A person who only lives in the home never sees maker or admin tools unless they look for them.
2. A maker reaches any maker tool in at most 2 taps from launch, and every lesson in at most 3.
3. Every app action has a CLI command, and the app calls that same command.
4. Every screen has a deep link, so a notification, a search result or `omni --phone open` lands on it.
5. Search finds every screen, every sample, every lesson and every part by plain words and common synonyms.
6. Each part in the owner's kit (Uno, ESP32, ESP32-S3, Pico W, ESP-01, PIR, PN532, 16x2 LCD, relay, PC817, LM2596, SIM800A, HC-05, buzzer) works as an OmniFlow device on the boards that can host it, and the app says plainly where it cannot.
7. Beginner-facing text uses plain words, explains each technical word once, and links a pinout wherever a pin number appears.
8. One visual identity across the app, the store listing, the README, the release page and the CLI.

## Target structure

```mermaid
flowchart LR
  Home["Home: today, rooms, scenes, security"] --- Auto["Automations: rules, scenes, helpers"]
  Auto --- Dev["Devices: everything by room or type"]
  Dev --- Make["Make: boards, learn, tools"]
  Make --- Set["Settings: your home, this phone, running it"]
```

| Decision | Option | Verdict |
| --- | --- | --- |
| Where maker tools live | A fifth tab, Make | [Approved]: one place for boards, lessons and tools, 1 tap away |
| | A card on Devices | [Rejected]: splits electronics across two tabs again |
| | Keep them in Settings | [Rejected]: the new-user test could not find them |
| When Make shows | Always | [Approved] 2026-12-03 |
| | Once a board is added or a lesson started, with a switch to show it | [Rejected]: the owner builds with boards, so it stays one tap away |
| Developer pages | One collapsed "For developers" in Settings, one level deep | [Approved] |

### Home

- In front: the greeting and house picker, mode, presence, a new Security chip (arm and disarm in 1 tap), notices, favourites, scenes, rooms.
- Collapsed: Activity (the logbook and "Your week"), Energy.
- An offline light shows its switch greyed out with the reason, never an empty page.

### Automations

- In front: All, Rules and Scenes, cards with switches, New, and the waiting-for-approval banner.
- Collapsed: Home helpers (Follow the sun, Away lighting, both moved from Settings), Saved values (moved from Settings), Ideas for you, Recently removed.
- Ideas for you appears here only, no longer on Home as well.

### Devices

- In front: By room, By type, Needs a look. NFC tags become a device type here.
- Add offers "A sensor or button on your board", which opens the board's Add a part flow. It replaces the Home Assistant and MQTT dead end as the first sensor choice.

### Make (new)

- In front:
  - **Continue:** the next lesson, or the board you were last working on.
  - **Your boards:** each board, what it is running, and its parts.
  - **Learn electronics:** the lesson series, by stage, with progress.
  - **Talk to a board:** the serial terminal with the plotter, and the Bluetooth scanner.
  - **Programs:** the sample programs, and "Put OmniFlow on a board".
- Collapsed: Look things up (calculators, board pinouts).
- The + button is "Plug in a board".
- A board page links its pinout, the terminal on its port, and the samples for the part being added.

### Settings

- **Your home:** Houses (new row), Rooms, Places and people, Home location, Security setup, Alerts and mode in one row.
- **This phone:** Appearance, Phone setup, Shake to run a scene, NFC.
- **Running it:** Home runs on (one name everywhere for the hub), Backup and restore, Updates and about, Agents (the access level and the waiting count).
  - Collapsed: Connections (message brokers, webhooks).
- **For developers** (collapsed, one level): the developer page.

## Learn electronics

### Where lessons live

| Option | Verdict |
| --- | --- |
| In the engine, in a top-level `lessons/` folder embedded the way drivers are | [Approved]: the CLI, agents and backups see them, and lessons point at samples, parts and checks the engine already owns |
| As app assets, like the samples today | [Rejected]: the CLI cannot see them, and checking output would put logic in the app |

The samples move into the engine first, for the same reason.

### A lesson

Each lesson is a markdown file with a small header and its sketch: `lessons/05_serial_led/lesson.md` and `05_serial_led.ino`. The header carries:
- the stage, goal, boards and parts
- the wiring per board, drawn with the existing wiring picture
- the check
- the exercises
- the datasheet sections to read
- the OmniFlow part it becomes
- the next lesson

The check is one of these:
- serial lines expected in order
- a plotted value in a range
- a multimeter reading typed in
- a Bluetooth beacon seen
- a live pin event from an OmniFlow board
- a manual tick

### The steps

```mermaid
flowchart LR
  L[Learn] --> W[Wire] --> F[Flash] --> C[Check] --> T[Try it] --> D[Done]
  D --> A["Add this to your home"]
```

1. **Learn:**
   - In front: the goal, the parts (marked have or missing), a safety banner where it matters (5 V into a 3.3 V board, anything near mains) and the first idea.
   - Collapsed: the deeper ideas, the datasheet section and the code.
2. **Wire:** the board picture with every wire lit, plain lines such as "PIR OUT -> pin 20 (GP15)", and a note on why that pin was picked.
3. **Flash:** one button. On Android it writes a ready-built program over USB. On a computer it can also build the lesson's own code with arduino-cli. On iOS the lesson is read-only, with copy and share.
4. **Check:** the serial monitor inline, with an "expected" list that ticks off each line as it appears, and hints when nothing arrives (the wrong baud rate, a loose wire).
5. **Try it:** an exercise with its own check, a hint and an answer.
6. **Done:** what was learned, then Next. When the lesson's part is an OmniFlow device, "Add this to your home" puts OmniFlow back on the board, opens Add a part with the same pin already chosen, and offers the matching automation.

A board running a lesson shows "Running lesson 22" on its page and in Make, never "Not answering", with "Put OmniFlow back" as the main action.

### Progress and the CLI

- Progress is stored in the engine database for the whole home, and included in backups.
- `omni learn list | show | wiring | flash | verify | done | next | export | import | doctor`.
- `omni learn import` reads the sketches already in `projects/hardware/arduino` and marks those lessons done.
- `omni learn export 05` writes a new numbered sketch folder and never overwrites an existing one.

### The lessons

About 62 lessons follow `projects/hardware/learning-plan.md`. 14 reuse existing samples, and about 30 need a new sketch. Each lesson is tested:
- its code compiles for every board it names
- every pin exists on that board's map
- a 5 V signal into a 3.3 V board needs a level shift
- each expected serial line matches something the sketch prints

## Every part as a device

| Part | Today | Work |
| --- | --- | --- |
| ESP32 WROOM | supported | none |
| ESP32-S3 N16R8 | the firmware refuses to build for it; the engine caps pins at 39 | [Approved] 2026-12-03: an S3 profile and pin map (no USB, flash, PSRAM or UART0 pins offered), pins up to 48, the build and the release image |
| Pico W | supported | none |
| Uno | supported, 13 bytes of RAM left | no room for I2C parts or a modem: the app says so and suggests a 3.3 V board |
| ESP-01 | runs the ESP8266 build but offers pins it lacks | its own profile with GPIO0 and GPIO2 only, and a note that flashing needs an adapter |
| PIR | Motion sensor part | wiring advice: 5 V supply, about a minute to warm up, the retrigger jumper |
| PN532 | supported on ESP32, ESP8266 and Pico W | on the Uno, shown greyed with the reason |
| 16x2 LCD | found by the I2C scan only | a display part: show text on two lines (with templates for values), clear, backlight. A level-shift note, since the backpack pulls up to 5 V |
| Relay | Relay part | default to active low, and the JD-VCC wiring that makes a 5 V module switch off from a 3.3 V pin |
| PC817 | works as a plain pin | "Isolated input" and "Isolated output" parts |
| LM2596 | power only | a lesson and a wiring note: set 5.0 V with the meter before connecting |
| SIM800A | none | a modem part for SMS and calls, below |
| HC-05 | none | stays a learning tool through the Bluetooth terminal; the ESP32's own Bluetooth covers home use |
| Buzzer | on and off only | tones and short melodies on a PWM pin, with active or passive chosen when adding it |

### The SIM800A modem

It sends a text or rings a phone from an automation, which makes it the one part that can cost money and reach other people. So:

- **Never an agent:** sending a text and calling are high risk. An agent can never trigger them, and any automation an agent writes that uses them waits for the owner's approval.
- **No raw numbers:** an automation names a contact, never a number. Numbers are stored privately and kept out of logs, packet captures, exports to agents and the board's replies.
- **Limits in two places:** the board caps 1 text per 30 seconds, 10 an hour and 30 a day, and keeps the count across restarts. The engine also drops the same text to the same contact within 5 minutes.
- **No duplicate sends on retry:** the board acknowledges a send at once and reports the result later, so a slow network cannot make a retry send the text twice.
- **Incoming texts are out of scope** for the first version, because a sender can be faked.
- **Power and network:** the module draws 2 A bursts and must not take power from a board pin. SIM800A is 2G only, so check that a nearby carrier still runs 2G before relying on it.

## CLI parity and deep links

1. **A guard test:**
   - Every command the app sends must map to a CLI verb or sit on a short exempt list (appearance, terminal layout).
   - `omni call COMMAND JSON` is the backstop for anything without a named verb.
2. **New verbs:**
   - `omni serial monitor PORT [--plot]`
   - `omni rule try`
   - the missing `omni phone` verbs
   - `omni calc`, `omni sample`, `omni ble scan` and `omni update check`
3. **Calculators, samples and the update check move into the engine,** with the app calling them.
4. **Every screen gets a link** named by purpose: `/home/...`, `/automations/...`, `/devices/...`, `/make/...`, `/settings/...`. The old `/settings/...` links still work for one release. `omni --phone open PATH` opens any screen on the phone.
5. **Search** indexes screens, samples, lessons, parts and help topics, with synonyms: update, sensor, motion, learn, tutorial and hub.

## Brand

The review used the impeccable skill (critique, audit, typeset and colorize, with its native Android guidance) and Anthropic's frontend-design skill. Every contrast figure below was computed, not estimated.

### The name

[Approved] 2026-12-03: **Omni Den**. A den is the room you live in and the room you tinker in, so one name covers home control, automations, boards, lessons and the hub, all in your own space on your own network.
- **Checks:** omniden.app, omniden.dev and omniden.io are unregistered and omniden.com is for sale. No app on either store and no live trademark uses the name. On the Mac, "Omni" also belongs to the Omni Group's apps.
- **Always two words** in display text. "Omniden" as one word reads as the OMNI DENT dental marks. `omniden` appears only in domains and ids, and `OmniDen` only in bundle and folder names.
- **The CLI is `omni`.**

| Name | What the checks found | Verdict |
| --- | --- | --- |
| Omni Den | Free .app, .dev and .io; no store apps; no mark | [Approved] |
| Omni House | OmniHome, a smart-home app, is on both stores; only .dev is free; too generic to trademark | [Rejected] |
| OmniStead | No apps, no repos, .app and .dev free; "stead" is uncommon and gets misspelled | [Rejected] |
| Maker Home | Domains free, but a descriptive phrase cannot be trademarked | [Rejected] |
| OmniHome, OmniNest, OmniSwitch, OmniHearth | A smart-home app, Google's Nest mark, Alcatel switches and the Hearth display mark | [Rejected] |
| Housemade, Pinhouse, Bothy, Hob, Hearthpin, Bellpull, Pullcord, Bellwire, Tripcord | Either taken or they do not say "the whole home" | [Rejected] |

### Positioning, values and voice

- **Positioning:** runs your home from inside it, on your phone or a hub on your shelf, with no cloud in between.
- **Values:** stays in the house (local and private by construction), built to be opened (MIT, every action is a command, boards you can learn on), says what happened (plain words, and docs that say what is proven).
- **Personality:** a well-made household appliance and the neighbour who fixes things. Calm, exact, a little dry, never cute.
- **Voice:** "Turned off by Good night." "Not answering. It may be off at the wall." "Pin 4 is now the doorbell button." Never "Your smart home, supercharged!", "Oops!" or raw ids such as `rule_7`.

### Colour

One colour means "on". The grounds are calm appliance tones, and copper appears only in Make, for wires and pins.

| Name | Light | Dark | Meaning | Contrast |
| --- | --- | --- | --- | --- |
| Lit teal | #006A60 | #4FE0C9 | on, the primary action | 5.89 on the light ground, 10.44 on the dark one; white on it 6.50 |
| Plate / Charcoal | #F3F4F1, cards #E5E7E3 | #1A1C1F, cards #25282C | ground | |
| Graphite / Paper | #1C1F22, muted #4A5056 | #ECEDEA, muted #A0A6AD | text | 15.00 and 7.39 light, 14.53 and 6.95 dark |
| Copper | #9A4A1C | #E39A66 | wires and pins, Make only | 5.64 light, 7.38 dark |
| Alarm | #BA1A1A | #FF8A7A | not answering, errors | 5.85 light, 7.46 dark |

- **Keep:** the teal hue, the light accent #006A60, the soft container, every step and status colour, the seven automation card colours, and all spacing, shape and depth tokens.
- **Change:**
  - The neon #00F5D4 becomes #4FE0C9.
  - The blue-black ground becomes Charcoal; pure black stays as the OLED option.
  - The teal-tinted light ground becomes Plate.
  - The hero gradient becomes flat.

### Type

**Atkinson Hyperlegible Next**, with **Atkinson Hyperlegible Mono** for pins, code and logs.
- Both are OFL licensed and variable, and bundled so Android and desktop match.
- They have tabular figures.
- They are drawn so l, I and 1, and 0 and O, never look alike, which matters for pin names such as GPIO0 and for text at 200%.

The current Material 3 size scale stays as it is. "WHEN", "ONLY IF" and "THEN" become sentence case.

### The mark

[Approved] 2026-12-03: **den door**, a house drawn in one line with an arched door lit teal, as if the light is on inside. Teal is the only colour, so it keeps the rule that teal means "on". The door is centred and stands on the inner edge of an unbroken floor line. It holds at 24 px and as Android's one-colour icon, where the door is filled in the theme colour.

![The den door mark](../brand/omniden-mark.svg)

The other options, shown below, were [Rejected]:
- **Lit O window, square door:** close variants that read less clearly as a door at 24 px.
- **Roof and door:** too light without walls.
- **Solid house:** bold, but heavier than the line icons used through the app.
- **Round den:** reads as an arch more than a home.

![The house options at full size, 48 px and 24 px, on light, dark and themed](../brand/marks-sheet.png)

Earlier rounds (four keys on a plate, a rising edge, and the letters O in D) were [Rejected]: the first two say nothing about the name, and O in D reads as a letter rather than a home.

### Home, Make and Run in one look

There is one palette, one typeface and one icon set, and teal always means "on", so no area gets its own accent. The areas differ by what they show:
- **Home** shows tiles.
- **Make** shows top-down board drawings with copper wires.
- **Run** shows monospace log rows and the CLI.

Motion stays short (100 to 150 ms, instant under reduced motion). The store and the first launch get one authored moment: the switch wire draws itself and the lamp lights.

### Where it shows

- **App icon:** the den door, with the adaptive and monochrome layers.
- **Splash:** Charcoal, with the door lighting once.
- **Store listing:** screenshots of real screens on Plate, with one-line captions, and the switch-leg plan as the feature graphic.
- **README header:** the mark and wordmark, then "Runs your home from inside it".
- **Release page:** a one-line summary and the existing "Which file do I need?" table.
- **CLI banner:** one line, `omni 1.x - local, no cloud`.

## Build plan

Each step builds and passes every test on its own, and lands as one commit.

| Step | Work | Owner role |
| --- | --- | --- |
| 1 | Parity guard test and `omni call` | engine |
| 2 | Per-board pin ranges and the S3 strapping pins in the engine | engine |
| 3 | The S3 firmware profile, build and release image | firmware |
| 4 | Firmware settings v6 (a second pin per part) with its migration | firmware |
| 5 | The LCD display part: firmware, engine, app | firmware, then app |
| 6 | Buzzer tones and melodies, relay and PC817 parts, ESP-01 profile, the Uno and PN532 messages | firmware, then app |
| 7 | Samples and calculators move into the engine; the app switches over | engine, then app |
| 8 | The missing serial, rule, phone and update verbs | engine |
| 9 | Lessons: the engine data, progress table, backup section and CLI | engine |
| 10 | Lesson content, stage by stage | learning |
| 11 | Navigation: the Make tab, the Settings regroup, moves, links, search synonyms, plain words | app |
| 12 | The lesson screens | app |
| 13 | The brand: one app-name constant set to "Omni Den", the colour and type tokens, the bundled fonts, the den door icon and splash | app, brand |
| 14 | The SIM800 modem part, after its security choices are confirmed | firmware, engine, app |
| 15 | A second new-user test on the emulator, then an impeccable critique and audit of every screen | ux |

Every UI step runs impeccable's critique and audit on the screens it touched before it is committed.

## Open decisions

1. **SIM800 contacts and limits:** confirm the caps (1 per 30 s, 10 an hour, 30 a day), whether numbers go in backups, and whether the board keeps its own allowlist of up to 4 numbers.
2. **Parts to buy for lessons:** a flyback diode, a 12 V supply, a reed switch, a USB-serial adapter for the ESP-01, a BSS138 level shifter for the LCD on 3.3 V boards. Or skip those lessons' variants.

