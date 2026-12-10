# Decoding

Covers `docs/SPEC.md` §"Decoding". The demo signal carries real traffic:
UART on D0 (115200 baud, "Hello from LogicFlow!"), I2C on D1/D2 (write
0x3C, read 0x48, EEPROM write "LF" at 0x10 to 0x50), SPI mode 0 on D3–D6 (CLK, MOSI, MISO, CS#), PWM on D7.

## Setup

Demo build, one completed capture, channels still named D0–D7.

## Steps

1. Decode… (⇧⌘D). **Expect:** a searchable protocol list with many protocols; the selected one shows signals, options and lanes.
2. Search "uart", select UART. **Expect:** RX = D0, TX = Not used, Baud rate 115200.
3. Press Decode. **Expect:** D0 renamed to RX, a lane "UART RX", status "UART: <n> events decoded"; the decoded data panel lists the lines "Hello from LogicFlow!\r\n".
4. Decode I2C with SCL = D1, SDA = D2. **Expect:** Start, address write 3C, ACK, data 00 AF; address read 48.
5. Decode SPI with CLK = D3, MOSI = D4, MISO = D5, CS# = D6. **Expect:** MOSI transfer 9F 00 00 00, MISO transfer FF EF 40 18.
6. Decoded data panel: select a row. **Expect:** the waveform shows it with the decoder lanes in view.
7. ⌘Z. **Expect:** the last decode and its renames are undone.
8. Select a protocol with a required signal, set it to a channel that carries nothing it can decode, press Decode. **Expect:** no events or an alert that explains the fix; Capture stays available.

## Detection and timing

1. Capture in the demo. **Expect:** the bar under the capture strip offers "UART 115,200 baud on D0", "I²C 100 kHz on D1/D2", "SPI 1 MHz mode 0 on D3–D6" and "PWM 10 kHz, 30 % on D7" (number separators follow the system locale).
2. Click the I²C suggestion. **Expect:** I2C decodes on D1/D2 (renamed SCL/SDA), the suggestion disappears, the others stay.
3. Click the SPI suggestion. **Expect:** SPI decodes with CS#; its "Timing" lane shows "SCK 1 MHz"; no timing warning (the demo is on spec), and "SCK 1 MHz" is not a row in the decoded data.
4. × on the bar. **Expect:** the bar hides for this capture.
5. Decode…, I²C with SCL = D1, SDA = D2, *On Top* "24xx I²C EEPROM" (chip generic). **Expect:** 24xx EEPROM lanes under the I²C lanes; searching `write (addr=10` finds "Page write (addr=10, 2 bytes): 4C 46".

## Stopping on decoded data

1. Capture, decode UART on D0 (the suggestion). *Ends…*: **Expect:** "For the duration" selected; "Stop early on decoded data" enabled.
2. Choose "Until stopped", turn on "Stop early on decoded data", Protocol UART, When "Data matches", Data `Hello`. Capture. **Expect:** the capture ends by itself within seconds; the status says "Stopped on the match at …"; the waveform is centered on the selected "Hello…" bytes in the UART lane; the decoded data lists the line.
3. Turn the option off, keep "Until stopped", capture, then Stop (⌘.). **Expect:** the capture runs until stopped and keeps the samples.
