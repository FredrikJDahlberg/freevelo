import Foundation

/// The standard Bluetooth Heart Rate Measurement (0x2A37).
public enum HeartRate {
    /// Beats per minute, or `nil` if the packet holds no usable reading.
    public static func parse(_ data: Data) -> Int? {
        let bytes = [UInt8](data)
        guard let flags = bytes.first else { return nil }
        // Bit 2: the sensor reports skin contact. Bit 1: it has contact.
        if flags & 0x04 != 0 && flags & 0x02 == 0 { return nil }

        // Bit 0: the value takes two bytes instead of one.
        let size = flags & 0x01 != 0 ? 2 : 1
        guard bytes.count >= 1 + size else { return nil }
        let value = bytes[1..<(1 + size)].reversed().reduce(0) { $0 << 8 | Int($1) }
        return value > 0 ? value : nil
    }
}
