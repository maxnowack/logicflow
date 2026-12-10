# Decoded data

Covers `docs/SPEC.md` §"Decoded data".

## Setup

Demo build, one completed capture; UART decoded on D0, I2C on D1/D2, SPI
on D3–D6 (CLK, MOSI, MISO, CS#), as in `e2e/decoding.md`.

## Steps

1. After the first decode. **Expect:** the panel opens under the waveform with "Transactions" selected.
2. After all three decodes. **Expect:** rows in time order; UART lines "Hello from LogicFlow!\r\n" (operation RX), I2C "Write 0x3C 00 AF" and "Read 0x48 19 80", SPI "Transfer 9F 00 00 00 → FF EF 40 18"; no NACK status.
3. Select an I2C row. **Expect:** the waveform selects its span and shows the decoder lanes.
4. ⌘F, type `addr:0x48`. **Expect:** the read rows are marked, the field says "<n> matches"; ⌘G selects the first ("1 of <n>"), outlined in the decoder lanes.
5. Search `Hello`, then `9F 00`. **Expect:** UART lines, then SPI transfers match.
6. Switch to Terminal; toggle Hex. **Expect:** RX lines as text, then as `48 65 6C …`.
7. Device column. **Expect:** 0x3C "SSD1306 / SH1106 OLED display? · Command", 0x48 "TMP102 / ADS1115 / LM75?", the SPI 9F transfer "Read JEDEC ID → Winbond W25Q128"; searching `W25Q` finds the SPI transfers.
8. Export transactions. **Expect:** a CSV with one row per transaction and a header line.
9. ⌥⌘D. **Expect:** the panel hides; again shows it.
