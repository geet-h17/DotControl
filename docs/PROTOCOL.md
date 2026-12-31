# Cheerdots 2 Bluetooth protocol

Worked out by observation and tried on one Recording-model unit (CHP04). It isn't official and may be incomplete.

Service `00010203-0405-0607-0809-0a0b0c0d1910`. Channel IDs end as below.

| Channel | Direction | Use |
|---|---|---|
| `2b10` | notify | Buttons and status |
| `2b14` | notify | Microphone audio |
| `2b11` | write | Commands |
| `2b12` | write | **Firmware update. Never write to it.** |

Some units may also have audio service `…1911`, channel `2b18`. Messages are told apart by length, not channel.

## Buttons and status (16 bytes, first byte `0a`)

Byte 5: `21` hold down, `22` hold up, `41` single press, `42` double press, `51` laser double press, `00` status.

In a status message:

| Byte | Meaning |
|---|---|
| 1 | Flags: bit 0 air mode, bit 2 zoom, bit 3 edge scroll |
| 3 | Battery (coarse) |
| 4 | Pointer speed: 27, 40, 53, 67, 80 for 800 to 2400 DPI |
| 7 | Model: 1 Basic, 2 Recording, 5 AI |
| 8 | Firmware |

For battery, prefer the standard Battery Service (`180F`, `2A19`), which moves in 1% steps.

## Audio (20 bytes per packet)

Each packet is one SBC frame without its `9c 11 0c` header: 16 kHz, mono, 8 subbands, 10 blocks, bitpool 12, loudness allocation, 80 samples.

## Commands (5 bytes, written to `2b11`)

`0a 04 a0 00 00` asks for status and starts messages. Settings are `0a 03 <id> <value> 00`:

| ID | Setting |
|---|---|
| `22` | Pointer speed |
| `c0`, `c1` | Swipe left, right: 0 none, 1 scroll, 2 multitask, 5 forward, 6 back |
| `c2` | Zoom |
| `c3` | Inertia |
| `c4` | Edge scroll |
| `c5` | Host type (1 = Mac) |
