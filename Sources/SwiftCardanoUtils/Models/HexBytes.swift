import Foundation
import SwiftCardanoCore

/// The bytes of a hash that a tool wrote as hex.
///
/// - Throws: ``SwiftCardanoUtilsError/valueError(_:)`` if `hex` is not exactly `length` bytes of hex
func hashBytes(_ hex: String, length: Int, _ name: String) throws -> Data {
    guard hex.utf8.count == length * 2,
          hex.unicodeScalars.allSatisfy({ $0.isASCII && $0.properties.isHexDigit }),
          let data = Data(hexString: hex)
    else {
        throw SwiftCardanoUtilsError.valueError("The \(name) is not \(length) bytes of hex: \(hex)")
    }
    return data
}
