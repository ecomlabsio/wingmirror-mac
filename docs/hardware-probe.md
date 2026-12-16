# Hardware probe

Recorded 16 Nov 2026 on a Mac Studio (Mac15,14, M3 Ultra), macOS 27.2 (26B123).

Phase 0 record for the Corsair Xeneon Edge: what enumerates, what the devices
say about themselves, and what happened when they were driven. Verdicts are
at the end.

The descriptor sections were read from the IO registry (`ioreg`,
`hidutil list`, `system_profiler`). The results sections come from
`tools/hid-probe.swift` and `tools/ddc-probe.swift`, which open the touch
controller and the Corsair control device and talk DDC/CI to the panel. The
Prolific device was never opened.

Serial numbers are redacted. Nothing in the build depends on them: devices
are matched on vendor and product ID.

## Topology

```
Mac USB bus 0x04000000
  USB 2.0 Hub            0x1a40:0x0801   location 0x04100000   480 Mb/s
    XENEON EDGE          0x1b1c:0x1d0d   location 0x04130000   12 Mb/s
    TouchScreen          0x27c0:0x0859   location 0x04140000   12 Mb/s

Mac USB bus 0x02000000
  USB2.1 Hub             0x05e3:0x0610   location 0x02100000   480 Mb/s   (GenesysLogic)
    USB-I2C Controller   0x067b:0x2360   location 0x02160000   12 Mb/s    (non-removable)
```

The Corsair control device and the touch controller are two separate USB
devices behind a USB 2.0 hub (0x1a40:0x0801, no vendor string, no serial),
not two interfaces of one device. The hub is inside the Edge: the panel is
on a single USB-C cable straight to the Mac, and unplugging that cable removed
the hub and both devices together.

## Device summary

| | XENEON EDGE | TouchScreen | USB-I2C Controller |
| --- | --- | --- | --- |
| Vendor string | CORSAIR | wch.cn | Prolific Technology Inc. |
| Vendor ID | 0x1b1c (6940) | 0x27c0 (10176) | 0x067b (1659) |
| Product ID | 0x1d0d (7437) | 0x0859 (2137) | 0x2360 (9056) |
| bcdDevice | 0x0200 | 0x0150 | 0x0205 |
| bcdUSB | 0x0200 | 0x0110 | 0x0200 |
| Speed | Full (12 Mb/s) | Full (12 Mb/s) | Full (12 Mb/s) |
| Serial | redacted | redacted | redacted |
| Location ID | 0x04130000 | 0x04140000 | 0x02160000 |
| Parent | Edge internal hub | Edge internal hub | GenesysLogic hub, non-removable port |
| Device class | 0 (per interface) | 0 (per interface) | 0 (per interface) |
| Configurations | 1 | 1 | 1 |
| Interfaces | 1, HID | 3, all HID | 1, HID |
| Allocated bus current | 200 mA | 200 mA | not reported |
| Part of the Edge | Yes | Yes | No (stayed when the Edge was unplugged) |

The panel's EDID alphanumeric serial is identical to the Corsair USB device's
serial, so the Corsair USB
device and the display named XENEON EDGE (2560 x 720 @ 60 Hz, manufacturer ID
CRX) are the same unit.

## HID interfaces

| Device | Interface | Endpoints | Usage page / usage | Reports (payload bytes, excluding the ID byte) | macOS binding |
| --- | --- | --- | --- | --- | --- |
| XENEON EDGE | 0 | 2 | 0xFF1B / 0x91 (vendor) | ID 0x01: input 63, output 63 | AppleUserHIDDevice only |
| TouchScreen | 0 | 1 | 0x0D / 0x04 Touch Screen; also 0x0D / 0x0E Device Configuration | ID 0x0D: input 53. ID 0x0A: feature 1. ID 0x21: feature 2 | AppleUserHIDEventDriver attached, `DisplayIntegrated = Yes` |
| TouchScreen | 1 | 2 | 0xFF0A / 0xFF (vendor) | ID 0x50: input 63. ID 0x51: output 63 | AppleUserHIDDevice only |
| TouchScreen | 2 | 1 | 0x01 / 0x02 Mouse | ID 0x07: input 6 | AppleUserHIDEventDriver attached |
| USB-I2C Controller | 0 | 2 | 0xFF00 / 0x01 (vendor) | IDs 0x80, 0x82, 0x84, 0x86: feature 2. IDs 0x81, 0x83, 0x85: feature 1. ID 0xA2: output 63. ID 0xA3: input 63, output 63 | AppleUserHIDDevice only |

All five interfaces are class 3 (HID), subclass 0, protocol 0. No interface on
any of the three devices uses the Sensors usage page (0x20), so the
accelerometer is not exposed as a standard HID sensor; if it is reachable at
all it is through one of the vendor channels.

## Report descriptors

Raw bytes are the record; the item listings under them are a decode of the
same bytes.

### XENEON EDGE, interface 0 (32 bytes)

```
06 1b ff 09 91 a1 01 85 01 19 00 2a ff 00 15 00 26 ff 00 75 08 95 3f 81 02 19 00 29 ff 91 02 c0
```

```
06 1b ff        Usage Page (0xFF1B)
09 91           Usage (0x91)
a1 01           Collection (Application)
  85 01           Report ID (0x01)
  19 00           Usage Minimum (0x00)
  2a ff 00        Usage Maximum (0xFF)
  15 00           Logical Minimum (0)
  26 ff 00        Logical Maximum (255)
  75 08           Report Size (8)
  95 3f           Report Count (63)
  81 02           Input (Data,Var,Abs)
  19 00           Usage Minimum (0x00)
  29 ff           Usage Maximum (0xFF)
  91 02           Output (Data,Var,Abs)
c0              End Collection
```

One vendor-defined collection, report ID 0x01, 63 opaque bytes in and 63 out.
No feature reports. The descriptor says nothing about what the bytes mean.

### TouchScreen, interface 0, digitiser (704 bytes)

```
05 0d 09 04 a1 01 85 0d 05 0d 09 22 a1 02 09 42 15 00 25 01 75 01 95 01 81 02 95 03 81 01 09 51
75 04 25 0f 95 01 81 02 05 01 26 ff 3f 75 10 55 0e 65 11 09 30 35 00 46 79 08 81 02 26 7f 25 46
8a 03 09 31 81 02 05 0d c0 09 22 a1 02 09 42 15 00 25 01 75 01 95 01 81 02 95 03 81 01 09 51 75
04 25 0f 95 01 81 02 05 01 26 ff 3f 75 10 55 0e 65 11 09 30 35 00 46 79 08 81 02 26 7f 25 46 8a
03 09 31 81 02 05 0d c0 09 22 a1 02 09 42 15 00 25 01 75 01 95 01 81 02 95 03 81 01 09 51 75 04
25 0f 95 01 81 02 05 01 26 ff 3f 75 10 55 0e 65 11 09 30 35 00 46 79 08 81 02 26 7f 25 46 8a 03
09 31 81 02 05 0d c0 09 22 a1 02 09 42 15 00 25 01 75 01 95 01 81 02 95 03 81 01 09 51 75 04 25
0f 95 01 81 02 05 01 26 ff 3f 75 10 55 0e 65 11 09 30 35 00 46 79 08 81 02 26 7f 25 46 8a 03 09
31 81 02 05 0d c0 09 22 a1 02 09 42 15 00 25 01 75 01 95 01 81 02 95 03 81 01 09 51 75 04 25 0f
95 01 81 02 05 01 26 ff 3f 75 10 55 0e 65 11 09 30 35 00 46 79 08 81 02 26 7f 25 46 8a 03 09 31
81 02 05 0d c0 09 22 a1 02 09 42 15 00 25 01 75 01 95 01 81 02 95 03 81 01 09 51 75 04 25 0f 95
01 81 02 05 01 26 ff 3f 75 10 55 0e 65 11 09 30 35 00 46 79 08 81 02 26 7f 25 46 8a 03 09 31 81
02 05 0d c0 09 22 a1 02 09 42 15 00 25 01 75 01 95 01 81 02 95 03 81 01 09 51 75 04 25 0f 95 01
81 02 05 01 26 ff 3f 75 10 55 0e 65 11 09 30 35 00 46 79 08 81 02 26 7f 25 46 8a 03 09 31 81 02
05 0d c0 09 22 a1 02 09 42 15 00 25 01 75 01 95 01 81 02 95 03 81 01 09 51 75 04 25 0f 95 01 81
02 05 01 26 ff 3f 75 10 55 0e 65 11 09 30 35 00 46 79 08 81 02 26 7f 25 46 8a 03 09 31 81 02 05
0d c0 09 22 a1 02 09 42 15 00 25 01 75 01 95 01 81 02 95 03 81 01 09 51 75 04 25 0f 95 01 81 02
05 01 26 ff 3f 75 10 55 0e 65 11 09 30 35 00 46 79 08 81 02 26 7f 25 46 8a 03 09 31 81 02 05 0d
c0 09 22 a1 02 09 42 15 00 25 01 75 01 95 01 81 02 95 03 81 01 09 51 75 04 25 0f 95 01 81 02 05
01 26 ff 3f 75 10 55 0e 65 11 09 30 35 00 46 79 08 81 02 26 7f 25 46 8a 03 09 31 81 02 05 0d c0
27 ff ff 00 00 75 10 95 01 09 56 81 02 09 54 15 00 25 7f 95 01 75 08 81 02 85 0a 09 55 95 01 25
0f b1 02 c0 05 0d 09 0e a1 01 85 21 09 22 a1 00 09 52 09 53 15 00 25 0a 75 08 95 02 b1 02 c0 c0
```

```
05 0d           Usage Page (0x0D)
09 04           Usage (0x04)
a1 01           Collection (Application)
  85 0d           Report ID (0x0D)
  05 0d           Usage Page (0x0D)
  09 22           Usage (0x22)
  a1 02           Collection (Logical)
    09 42           Usage (0x42)
    15 00           Logical Minimum (0)
    25 01           Logical Maximum (1)
    75 01           Report Size (1)
    95 01           Report Count (1)
    81 02           Input (Data,Var,Abs)
    95 03           Report Count (3)
    81 01           Input (Const,Array,Abs)
    09 51           Usage (0x51)
    75 04           Report Size (4)
    25 0f           Logical Maximum (15)
    95 01           Report Count (1)
    81 02           Input (Data,Var,Abs)
    05 01           Usage Page (0x01)
    26 ff 3f        Logical Maximum (16383)
    75 10           Report Size (16)
    55 0e           Unit Exponent (-2)
    65 11           Unit (0x11)
    09 30           Usage (0x30)
    35 00           Physical Minimum (0)
    46 79 08        Physical Maximum (2169)
    81 02           Input (Data,Var,Abs)
    26 7f 25        Logical Maximum (9599)
    46 8a 03        Physical Maximum (906)
    09 31           Usage (0x31)
    81 02           Input (Data,Var,Abs)
    05 0d           Usage Page (0x0D)
  c0              End Collection
  [the Finger collection above appears 10 times back to back, byte-identical]
  27 ff ff 00 00  Logical Maximum (65535)
  75 10           Report Size (16)
  95 01           Report Count (1)
  09 56           Usage (0x56)
  81 02           Input (Data,Var,Abs)
  09 54           Usage (0x54)
  15 00           Logical Minimum (0)
  25 7f           Logical Maximum (127)
  95 01           Report Count (1)
  75 08           Report Size (8)
  81 02           Input (Data,Var,Abs)
  85 0a           Report ID (0x0A)
  09 55           Usage (0x55)
  95 01           Report Count (1)
  25 0f           Logical Maximum (15)
  b1 02           Feature (Data,Var,Abs)
c0              End Collection
05 0d           Usage Page (0x0D)
09 0e           Usage (0x0E)
a1 01           Collection (Application)
  85 21           Report ID (0x21)
  09 22           Usage (0x22)
  a1 00           Collection (Physical)
    09 52           Usage (0x52)
    09 53           Usage (0x53)
    15 00           Logical Minimum (0)
    25 0a           Logical Maximum (10)
    75 08           Report Size (8)
    95 02           Report Count (2)
    b1 02           Feature (Data,Var,Abs)
  c0              End Collection
c0              End Collection
```

- Input report 0x0D is 54 bytes with the ID: ten 5-byte contact slots, a
  16-bit Scan Time (0x56) and an 8-bit Contact Count (0x54).
- Each slot: Tip Switch (0x42) 1 bit, 3 bits padding, Contact Identifier
  (0x51) 4 bits, X 16 bits, Y 16 bits, little-endian.
- X logical range 0 to 16383, Y logical range 0 to 9599. The two axes have
  different ranges and the ratio (1.71:1) is not the panel's 32:9, so each
  axis has to be normalised against its own maximum.
- Declared physical size is 21.69 x 9.06 cm (unit 0x11, exponent -2). The
  active area of a 14.5 inch 2560 x 720 panel is about 35.4 x 10.0 cm, so the
  physical extents in the descriptor are not trustworthy.
- Feature 0x0A carries Contact Count Maximum (0x55), logical maximum 15. The
  descriptor lays out ten slots; the device returns 15 (`0a 0f`).
- Feature 0x21 sits in a Device Configuration collection (0x0E) and carries
  Device Mode (0x52) and Device Identifier (0x53), one byte each, range 0 to
  10. See Touch results for what reading and writing it does.

### TouchScreen, interface 1, vendor (38 bytes)

```
06 0a ff 09 ff a1 01 85 50 09 ff 15 00 26 00 ff 75 08 95 3f 81 06 85 51 09 ff 15 00 26 00 ff 75
08 95 3f 91 06 c0
```

```
06 0a ff        Usage Page (0xFF0A)
09 ff           Usage (0xFF)
a1 01           Collection (Application)
  85 50           Report ID (0x50)
  09 ff           Usage (0xFF)
  15 00           Logical Minimum (0)
  26 00 ff        Logical Maximum (-256)
  75 08           Report Size (8)
  95 3f           Report Count (63)
  81 06           Input (Data,Var,Rel)
  85 51           Report ID (0x51)
  09 ff           Usage (0xFF)
  15 00           Logical Minimum (0)
  26 00 ff        Logical Maximum (-256)
  75 08           Report Size (8)
  95 3f           Report Count (63)
  91 06           Output (Data,Var,Rel)
c0              End Collection
```

63 bytes in on ID 0x50, 63 bytes out on ID 0x51. The Logical Maximum item is
`26 00 ff`, which is -256 as a signed 16-bit value and so is below the Logical
Minimum of 0; the descriptor is malformed on that point (most likely meant
`26 ff 00`, 255).

### TouchScreen, interface 2, absolute mouse (80 bytes)

```
05 01 09 02 a1 01 85 07 09 01 a1 00 05 09 19 01 29 03 15 00 25 01 75 01 95 03 81 02 75 01 95 05
81 03 05 01 09 30 75 10 95 01 55 0e 65 11 35 00 46 79 08 26 ff 3f 81 02 09 31 46 8a 03 26 7f 25
81 02 09 38 15 81 25 7f 75 08 95 01 81 06 c0 c0
```

```
05 01           Usage Page (0x01)
09 02           Usage (0x02)
a1 01           Collection (Application)
  85 07           Report ID (0x07)
  09 01           Usage (0x01)
  a1 00           Collection (Physical)
    05 09           Usage Page (0x09)
    19 01           Usage Minimum (0x01)
    29 03           Usage Maximum (0x03)
    15 00           Logical Minimum (0)
    25 01           Logical Maximum (1)
    75 01           Report Size (1)
    95 03           Report Count (3)
    81 02           Input (Data,Var,Abs)
    75 01           Report Size (1)
    95 05           Report Count (5)
    81 03           Input (Const,Var,Abs)
    05 01           Usage Page (0x01)
    09 30           Usage (0x30)
    75 10           Report Size (16)
    95 01           Report Count (1)
    55 0e           Unit Exponent (-2)
    65 11           Unit (0x11)
    35 00           Physical Minimum (0)
    46 79 08        Physical Maximum (2169)
    26 ff 3f        Logical Maximum (16383)
    81 02           Input (Data,Var,Abs)
    09 31           Usage (0x31)
    46 8a 03        Physical Maximum (906)
    26 7f 25        Logical Maximum (9599)
    81 02           Input (Data,Var,Abs)
    09 38           Usage (0x38)
    15 81           Logical Minimum (-127)
    25 7f           Logical Maximum (127)
    75 08           Report Size (8)
    95 01           Report Count (1)
    81 06           Input (Data,Var,Rel)
  c0              End Collection
c0              End Collection
```

Report 0x07 is 7 bytes with the ID: 3 buttons, 5 bits padding, absolute X
(0 to 16383), absolute Y (0 to 9599), relative wheel. Same coordinate ranges
as the digitiser.

### USB-I2C Controller, interface 0 (93 bytes)

```
06 00 ff 09 01 a1 01 09 01 75 08 26 ff 00 15 00 85 80 95 02 09 01 b1 02 85 81 95 01 09 01 b1 02
85 82 95 02 09 01 b1 02 85 83 95 01 09 01 b1 02 85 84 95 02 09 01 b1 02 85 85 95 01 09 01 b1 02
85 86 95 02 09 01 b1 02 85 a2 95 3f 09 01 91 02 85 a3 95 3f 09 01 81 02 09 01 91 02 c0
```

```
06 00 ff        Usage Page (0xFF00)
09 01           Usage (0x01)
a1 01           Collection (Application)
  09 01           Usage (0x01)
  75 08           Report Size (8)
  26 ff 00        Logical Maximum (255)
  15 00           Logical Minimum (0)
  85 80           Report ID (0x80)
  95 02           Report Count (2)
  09 01           Usage (0x01)
  b1 02           Feature (Data,Var,Abs)
  85 81           Report ID (0x81)
  95 01           Report Count (1)
  09 01           Usage (0x01)
  b1 02           Feature (Data,Var,Abs)
  85 82           Report ID (0x82)
  95 02           Report Count (2)
  09 01           Usage (0x01)
  b1 02           Feature (Data,Var,Abs)
  85 83           Report ID (0x83)
  95 01           Report Count (1)
  09 01           Usage (0x01)
  b1 02           Feature (Data,Var,Abs)
  85 84           Report ID (0x84)
  95 02           Report Count (2)
  09 01           Usage (0x01)
  b1 02           Feature (Data,Var,Abs)
  85 85           Report ID (0x85)
  95 01           Report Count (1)
  09 01           Usage (0x01)
  b1 02           Feature (Data,Var,Abs)
  85 86           Report ID (0x86)
  95 02           Report Count (2)
  09 01           Usage (0x01)
  b1 02           Feature (Data,Var,Abs)
  85 a2           Report ID (0xA2)
  95 3f           Report Count (63)
  09 01           Usage (0x01)
  91 02           Output (Data,Var,Abs)
  85 a3           Report ID (0xA3)
  95 3f           Report Count (63)
  09 01           Usage (0x01)
  81 02           Input (Data,Var,Abs)
  09 01           Usage (0x01)
  91 02           Output (Data,Var,Abs)
c0              End Collection
```

Seven small feature reports (0x80 to 0x86), a 63-byte output report (0xA2)
and a 63-byte report in both directions (0xA3). Vendor-defined throughout.

## Unplug test

With the Edge's cable out, `system_profiler SPUSBHostDataType` and
`hidutil list` showed:

- gone: the hub 0x1a40:0x0801, XENEON EDGE 0x1b1c:0x1d0d, TouchScreen
  0x27c0:0x0859, and the XENEON EDGE display;
- still present: the GenesysLogic hub 0x05e3:0x0610 and the Prolific
  USB-I2C Controller 0x067b:0x2360.

The Prolific device belongs to another monitor on the desk, not to the Edge.
It is out of scope and was never opened.

After replugging, everything re-enumerated with the same IDs, the VCP
capabilities string was byte-identical, and picture settings were unchanged.
The first command on the Corsair channel after a replug got no reply within
1 s; the retry and every later one answered.

## Touch results

Tool: `hid-probe info`, `hid-probe listen`, `hid-probe setmode`. Input
Monitoring was already granted to the terminal; all three interfaces opened
without error.

- Out of the box the controller is in mouse emulation. Touching the panel
  produced reports only on interface 2 (report 0x07, one contact, button 1
  held while touching). The digitiser interface (report 0x0D) and the vendor
  interface sent nothing in five recordings totalling about eight minutes.
- Report rate on interface 2 is one report per 8 ms while touched.
- Observed coordinate range across corner taps and drags: X 115 to 16038,
  Y 267 to 9586, so the panel uses the full logical range on both axes.
- macOS already turns these reports into pointer movement and a held left
  button: a tap is a click and a slide is a drag, with no software of ours
  running. Scaling the report's X and Y onto the Edge's frame reproduces the
  pointer position macOS chose to within a few points.
- macOS does not always pick the Edge. Four displays were attached. In the
  first recording the first two taps landed on a rotated monitor to the left
  (with the axes swapped to match its rotation), the next 28 seconds of
  touches landed on the main display, and only after that did touches land
  on the Edge. A later recording again opened with 1.3 seconds of
  button-held touch on the main display before switching to the Edge. Each
  time the touch was mapped proportionally onto the whole of the wrong
  screen, with the left button down, so real clicks and drags were delivered
  there. What decides the target display was later established in use: macOS aims the controller at whichever display currently holds the pointer.
- Opening interface 2 with `kIOHIDOptionsTypeSeizeDevice` succeeded
  (`kIOReturnSuccess`, no elevated privileges). While it was held, 312 reports
  from eight touches arrived at the probe and the pointer did not move at
  all, on any display. Seizing is enough to take touch away from the system.
- Feature 0x21 cannot be read: a GET returns `a1 01 21`, which is the start
  of the control request itself rather than a report (asking for 64 bytes
  returns the whole request followed by stale buffer contents). The current
  mode and identifier are therefore unknown.
- Writing feature 0x21 to interface 0 as `21 02 00`, `21 02 21`, `21 02 01`,
  `21 02 0a` and `21 02 02` (mode 2, five identifier values) was accepted
  each time (`kIOReturnSuccess`) and changed nothing: the digitiser stayed
  silent and interface 2 kept reporting. Multi-touch has not been unlocked on
  macOS. EdgeLine's notes say the same write unlocks it on Linux.

Capture, with the raw bytes of every report: `Tests/fixtures/touch-mouse-capture.txt`.

## Corsair control channel results

Tool: `hid-probe corsair`. Only the screen commands documented in EdgeLine's
`PROTOCOL.md` section 6 were sent. Frame is `01 <cmd> 00 00 00 00 <payload>`;
the reply echoes the command, carries a length at offset 5 and data from
offset 6.

| Command | Sent | Result |
| --- | --- | --- |
| 0x09 screen version | no payload | `20250714V1` |
| 0x0E screen parameters | no payload | brightness 50, backlight 95, contrast 50, red 151, green 127, blue 139 |
| 0x11 screen angle | no payload | length 2, data `00 00` (panel horizontal on its stand) |
| 0x0F set brightness | `02 02 v` | acknowledged `01 0f 0f 00 00 02 02 01 v`; read-back changed; no VCP code changed |
| 0x0F set backlight | `02 00 v` | acknowledged; VCP 0x10 read back the new value |

- The channel exposes two different controls. "Backlight" is the same
  control as VCP 0x10: writing either side shows up on the other. "Brightness"
  exists only here: moving it from 50 to 30 and back changed none of VCP
  0x10, 0x12, 0x14, 0x16, 0x18, 0x1A or 0x87.
- Red, green and blue read back equal to VCP 0x16, 0x18 and 0x1A on this
  unit.
- Whether command 0x11 follows the accelerometer was not tested; the panel
  was not rotated.

Capture: `Tests/fixtures/corsair-hid-exchanges.txt`.

## DDC/CI results

Tool: `ddc-probe`, over IOAVService. Four external AV services were present;
the Edge was picked by the EDID product name read from the same service
handle, and every read and write went only to that one.

Capabilities string, identical on three reads and after a replug
(`Tests/fixtures/ddc-capabilities.txt`):

```
(prot(monitor)type(LCD)model(RTK)cmds(01 02 03 07 0C E3 F3)vcp(02 04 05 06 08 0B 0C 10 12 14(01 02 04 05 06 08 0B) 16 18 1A 52 60(01 03 04 0F 10 11 12) 87 AC AE B2 B6 C6 C8 CA CC(01 02 03 04 06 0A 0D) D6(01 04 05) DF FD FF)mswhql(1)asset_eep(40)mccs_ver(2.2))
```

| VCP | Meaning | Current | Maximum |
| --- | --- | --- | --- |
| 0x10 | Backlight | 95 | 100 |
| 0x12 | Contrast | 50 | 100 |
| 0x14 | Colour preset | 11 (0x0B) | seven values listed: 01 02 04 05 06 08 0B |
| 0x16 / 0x18 / 0x1A | Red / green / blue gain | 151 / 127 / 139 | 255 |
| 0x87 | Sharpness | 2 | 4 |
| 0xD6 | Power mode | 1 | values listed: 01 04 05 |
| 0x60 | Input source | 15 (0x0F) | read only here, never written |

All values read: `Tests/fixtures/ddc-vcp-values.txt`.

- Write test: 0x10 set to 50 and read back as 50, then restored to 95.
- The capabilities read needs a pause between fragments; back-to-back
  requests were dropped until a 40 ms gap was added.
- Standby test: writing 0xD6 = 4 turned the panel dark. It was left there for
  8 seconds only; longer periods, and whether macOS eventually drops the
  display, are untested. For those 8 seconds the panel kept answering DDC (0xD6 read back as 2, not 4)
  and the Corsair channel, macOS kept the display online, and no windows
  moved. Writing 0xD6 = 1 woke it with all settings intact.
- `m1ddc` was not installed for a cross-check. The Corsair channel is an
  independent one: its backlight and contrast read-backs agree with VCP 0x10
  and 0x12, including after writes from either side.

## Cabling and power

One USB-C to USB-C cable, straight into a Mac Studio USB-C port, carries
video, touch and power. DDC/CI works on this link. No second cable and no
external hub.

## Verdicts

**Touch: verdict (d). macOS already acts on touch, single contact only, and
it cannot be trusted to hit the right display.** The touch controller
enumerates, opens under IOHIDManager and reports one contact on its
absolute-mouse interface. macOS converts that into pointer movement and
clicks by itself, but in two of the recordings it delivered them to a
different monitor. Seizing the interface stops the system's events and still
delivers the reports to us, so the Touch module is viable: read interface 2,
seize it, and place taps on the Edge itself. Multi-touch was not unlocked by
the mode writes tried; v1 needs single taps only.

**Display: DDC/CI read and write confirmed over USB-C.** Backlight, contrast,
preset, sharpness and power mode all read; backlight and power mode were
written and restored. DDC standby looks usable for blanking: over an
8-second test the panel stayed on the link, kept answering and woke on
command. A standby of hours has not been tried. The Corsair channel
is a working second path for backlight and the only path for the separate
brightness control.

**Power: one cable is enough.**

## Commands used

```
sw_vers
sysctl -n hw.model
system_profiler SPDisplaysDataType
system_profiler SPUSBHostDataType
ioreg -p IOUSB -l -w0
ioreg -p IOService -l -w0 -r -n "XENEON EDGE"
ioreg -p IOService -l -w0 -r -n "TouchScreen"
ioreg -p IOService -l -w0 -r -n "USB-I2C Controller"
ioreg -l -w0 | grep '"DisplayAttributes"'     (EDID serial and manufacturer ID)
hidutil list

swiftc -O tools/hid-probe.swift -o hid-probe
hid-probe info
hid-probe listen <seconds> [seize]
hid-probe setmode 2 [identifier]
hid-probe corsair version | params | angle | brightness <v> | backlight <v>

swiftc -O tools/ddc-probe.swift -o ddc-probe
ddc-probe list
ddc-probe caps
ddc-probe get <code>
ddc-probe set 10 50        (then set 10 95)
ddc-probe set D6 4         (then set D6 1)
```
