# Known Limitations

- The acquisition layer is currently a mock service behind the intended helper contract. A real bundled XPC service backed by `libsigrok` is not yet implemented in this milestone.
- The waveform renderer is interactive and performant for canned captures, but it does not yet have snapshot or golden-image regression coverage.
- Decoder overlays for I2C, SPI, and UART are intentionally deferred.
- Session persistence currently uses a JSON file instead of a documented package format.
- The app includes a placeholder firmware asset to validate bundling and path lookup, not a production firmware payload.
- Helper crash recovery is not yet exercised against a real out-of-process helper.
- Export supports RAW and CSV only.
- Accessibility work is started at the control level, but a full VoiceOver and high-contrast audit remains future work.
