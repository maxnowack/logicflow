import Foundation

/// Names the chips behind bus traffic: common I2C devices by their 7-bit address, SPI flash
/// by its JEDEC ID. The table is LogicFlow's own, written from the parts' datasheets; an
/// address several parts share lists all of them, and an unknown one gets no name.
nonisolated enum DeviceCatalog {
    struct Device: Equatable, Sendable {
        let name: String
        let kind: String
        /// Register names by register address, the first byte a write sends.
        var registers: [UInt8: String] = [:]
    }

    // MARK: I2C

    /// The parts that can sit at an address. Parts whose default address it is come alone;
    /// a part only strapped there (a PCA9685 can take any of 64 addresses) is named only
    /// when no part has the address as its default.
    static func i2cDevices(at address: Int) -> [Device] {
        let candidates = i2cTable.filter { $0.addresses.contains(address) }
        let typical = candidates.filter { $0.defaultAddress == address }
        return (typical.isEmpty ? candidates : typical).map(\.device)
    }

    /// A short label for an address: one part, or the candidates with a question mark.
    static func i2cLabel(for address: Int) -> String? {
        let devices = i2cDevices(at: address)
        guard let first = devices.first else { return nil }
        if devices.count == 1 { return "\(first.name) \(first.kind)" }
        let names = devices.prefix(3).map(\.name).joined(separator: " / ")
        let more = devices.count > 3 ? " +\(devices.count - 3)" : ""
        let kinds = Set(devices.map(\.kind))
        return "\(names)\(more)\(kinds.count == 1 ? " \(first.kind)" : "")?"
    }

    /// The register a write selects, when every candidate part names it the same.
    static func i2cRegister(address: Int, register: UInt8) -> String? {
        let names = i2cDevices(at: address).map { $0.registers[register] }
        guard let name = names.first ?? nil, names.allSatisfy({ $0 == name }) else { return nil }
        return name
    }

    private struct Entry {
        let addresses: ClosedRange<Int>
        /// The address the part has unless it is strapped otherwise.
        let defaultAddress: Int
        let device: Device
        init(_ addresses: ClosedRange<Int>, _ name: String, _ kind: String, _ registers: [UInt8: String] = [:], default defaultAddress: Int? = nil) {
            self.addresses = addresses
            self.defaultAddress = defaultAddress ?? addresses.lowerBound
            device = Device(name: name, kind: kind, registers: registers)
        }
        init(_ address: Int, _ name: String, _ kind: String, _ registers: [UInt8: String] = [:]) {
            self.init(address...address, name, kind, registers)
        }
    }

    private static let oledRegisters: [UInt8: String] = [0x00: "Command", 0x40: "Data", 0x80: "Command (single)", 0xC0: "Data (single)"]
    private static let rtcRegisters: [UInt8: String] = [
        0x00: "Seconds", 0x01: "Minutes", 0x02: "Hours", 0x03: "Day", 0x04: "Date", 0x05: "Month", 0x06: "Year"
    ]
    private static let tmp102Registers: [UInt8: String] = [0x00: "Temperature", 0x01: "Configuration", 0x02: "T low", 0x03: "T high"]
    private static let bmeRegisters: [UInt8: String] = [
        0xD0: "Chip ID", 0xE0: "Reset", 0xF2: "Humidity control", 0xF3: "Status", 0xF4: "Measurement control",
        0xF5: "Configuration", 0xF7: "Pressure data", 0xFA: "Temperature data", 0xFD: "Humidity data", 0x88: "Calibration"
    ]
    private static let mpuRegisters: [UInt8: String] = [
        0x19: "Sample rate divider", 0x1A: "Configuration", 0x1B: "Gyro configuration", 0x1C: "Accel configuration",
        0x3B: "Accel X high", 0x41: "Temperature high", 0x43: "Gyro X high", 0x6B: "Power management 1", 0x75: "WHO_AM_I"
    ]

    private static let i2cTable: [Entry] = [
        Entry(0x0C, "AK8963", "magnetometer"),
        Entry(0x0D, "QMC5883L", "magnetometer"),
        Entry(0x10, "VEML7700", "light sensor"),
        Entry(0x18...0x1F, "MCP9808", "temperature sensor"),
        Entry(0x18...0x19, "LIS3DH", "accelerometer"),
        Entry(0x1C...0x1D, "MMA8451", "accelerometer", default: 0x1D),
        Entry(0x1E, "HMC5883L", "magnetometer"),
        Entry(0x20...0x27, "MCP23017", "I/O expander"),
        Entry(0x20...0x27, "PCF8574", "I/O expander"),
        Entry(0x23, "BH1750", "light sensor"),
        Entry(0x28...0x29, "BNO055", "orientation sensor"),
        Entry(0x29, "VL53L0X", "distance sensor"),
        Entry(0x29, "TCS34725", "color sensor"),
        Entry(0x36, "MAX17048", "fuel gauge"),
        Entry(0x38, "AHT20", "humidity sensor"),
        Entry(0x38...0x3F, "PCF8574A", "I/O expander"),
        Entry(0x39, "APDS-9960", "gesture sensor"),
        Entry(0x3C...0x3D, "SSD1306", "OLED display", oledRegisters),
        Entry(0x3C...0x3D, "SH1106", "OLED display", oledRegisters),
        Entry(0x40, "Si7021", "humidity sensor"),
        Entry(0x40, "HDC1080", "humidity sensor"),
        Entry(0x40...0x4F, "INA219", "current sensor"),
        Entry(0x40...0x7F, "PCA9685", "PWM driver"),
        Entry(0x44...0x45, "SHT3x", "humidity sensor"),
        Entry(0x48...0x4B, "TMP102", "temperature sensor", tmp102Registers),
        Entry(0x48...0x4B, "ADS1115", "ADC"),
        Entry(0x48...0x4F, "LM75", "temperature sensor"),
        Entry(0x50...0x57, "24Cxx", "EEPROM"),
        Entry(0x51, "PCF8563", "real-time clock"),
        Entry(0x57, "MAX30102", "pulse oximeter"),
        Entry(0x5A, "MLX90614", "IR thermometer"),
        Entry(0x5A...0x5B, "CCS811", "air quality sensor"),
        Entry(0x5C, "AM2320", "humidity sensor"),
        Entry(0x60, "ATECC608", "crypto chip"),
        Entry(0x60...0x67, "MCP4725", "DAC"),
        Entry(0x61, "SCD30", "CO₂ sensor"),
        Entry(0x62, "SCD4x", "CO₂ sensor"),
        Entry(0x68, "DS3231", "real-time clock", rtcRegisters),
        Entry(0x68, "DS1307", "real-time clock", rtcRegisters),
        Entry(0x68...0x69, "MPU-6050", "motion sensor", mpuRegisters),
        Entry(0x6A...0x6B, "LSM6DS3", "motion sensor"),
        Entry(0x6F, "MCP7940N", "real-time clock"),
        Entry(0x70...0x77, "TCA9548A", "I2C multiplexer"),
        Entry(0x70...0x77, "HT16K33", "LED driver"),
        Entry(0x76...0x77, "BME280", "environment sensor", bmeRegisters),
        Entry(0x76...0x77, "BMP280", "pressure sensor", bmeRegisters),
        Entry(0x77, "BMP180", "pressure sensor")
    ]

    // MARK: SPI flash

    struct Flash: Equatable, Sendable {
        let manufacturer: String
        let name: String
    }

    /// The flash chip a JEDEC ID answer names: manufacturer, memory type, capacity.
    static func flash(jedecID bytes: [UInt8]) -> Flash? {
        guard bytes.count >= 3, let manufacturer = flashManufacturers[bytes[0]] else { return nil }
        let capacity = bytes[2]
        let megabits = (10...28).contains(Int(capacity)) ? (1 << Int(capacity)) * 8 / (1 << 20) : nil
        let size = megabits.map { "\($0) Mbit" }
        if bytes[0] == 0xEF, bytes[1] == 0x40 || bytes[1] == 0x70, let megabits {
            return Flash(manufacturer: manufacturer, name: "\(manufacturer) W25Q\(megabits)")
        }
        return Flash(manufacturer: manufacturer, name: "\(manufacturer) flash" + (size.map { ", \($0)" } ?? ""))
    }

    static let flashManufacturers: [UInt8: String] = [
        0xEF: "Winbond", 0xC2: "Macronix", 0xC8: "GigaDevice", 0x20: "Micron", 0x01: "Infineon",
        0x1F: "Adesto", 0xBF: "Microchip SST", 0x9D: "ISSI", 0x85: "Puya", 0x68: "Boya"
    ]

    /// Common SPI NOR flash commands, the first byte the host sends.
    static let flashCommands: [UInt8: String] = [
        0x01: "Write status", 0x02: "Page program", 0x03: "Read", 0x04: "Write disable",
        0x05: "Read status", 0x06: "Write enable", 0x0B: "Fast read", 0x20: "Sector erase (4 KB)",
        0x35: "Read status 2", 0x4B: "Read unique ID", 0x52: "Block erase (32 KB)", 0x60: "Chip erase",
        0x90: "Read manufacturer ID", 0x9F: "Read JEDEC ID", 0xAB: "Release power-down", 0xB9: "Power-down",
        0xC7: "Chip erase", 0xD8: "Block erase (64 KB)"
    ]

    // MARK: Naming transactions

    /// Adds device names to transactions. An SPI bus counts as flash once a "Read JEDEC ID"
    /// on it is answered with a known manufacturer; only then are its commands named.
    static func annotate(_ transactions: [DecodedTransaction]) -> [DecodedTransaction] {
        var flashByDecoder: [String: Flash] = [:]
        for transaction in transactions where transaction.direction == .exchange && transaction.bytes.first == 0x9F {
            if flashByDecoder[transaction.decoderID] == nil,
               let flash = flash(jedecID: Array(transaction.responseBytes.dropFirst())) {
                flashByDecoder[transaction.decoderID] = flash
            }
        }
        return transactions.map { transaction in
            var named = transaction
            named.device = device(for: transaction, flash: flashByDecoder[transaction.decoderID])
            return named
        }
    }

    private static func device(for transaction: DecodedTransaction, flash: Flash?) -> String? {
        if let address = transaction.address, let label = i2cLabel(for: address) {
            if transaction.direction == .write, let register = transaction.bytes.first,
               let name = i2cRegister(address: address, register: register) {
                return "\(label) · \(name)"
            }
            return label
        }
        if let flash, transaction.direction == .exchange, let command = transaction.bytes.first,
           let name = flashCommands[command] {
            if command == 0x9F, let found = self.flash(jedecID: Array(transaction.responseBytes.dropFirst())) {
                return "\(name) → \(found.name)"
            }
            return "\(flash.name) · \(name)"
        }
        return nil
    }
}
