import CryptoKit
import Foundation

public struct CRXUnpackResult: Sendable, Equatable {
    public let extensionID: String
    public let version: UInt32
    public let zipData: Data
    public let publicKeyDER: Data?

    public init(extensionID: String, version: UInt32, zipData: Data, publicKeyDER: Data? = nil) {
        self.extensionID = extensionID
        self.version = version
        self.zipData = zipData
        self.publicKeyDER = publicKeyDER
    }
}

public enum CRXUnpacker: Sendable {
    private static let crxMagic: [UInt8] = [0x43, 0x72, 0x32, 0x34] // "Cr24"
    private static let zipMagic: [UInt8] = [0x50, 0x4B, 0x03, 0x04] // "PK\x03\x04"

    public static func unpack(data: Data) throws -> CRXUnpackResult {
        guard data.count >= 12 else {
            throw ExtensionEngineError.corruptCRXHeader("File is smaller than 12 bytes.")
        }
        guard Array(data.prefix(4)) == crxMagic else {
            throw ExtensionEngineError.invalidCRXMagic
        }

        let version = readUInt32LE(data, at: 4)
        switch version {
        case 2:
            return try unpackCRX2(data: data)
        case 3:
            return try unpackCRX3(data: data)
        default:
            throw ExtensionEngineError.unsupportedCRXVersion(version)
        }
    }

    /// Derives Chrome's canonical 32-character `[a-p]` extension ID from raw public key DER bytes
    /// (first 16 bytes of SHA-256, each nibble mapped 0...15 -> 'a'...'p').
    public static func deriveExtensionID(fromPublicKeyDER keyData: Data) -> String {
        let digest = SHA256.hash(data: keyData)
        return encodeExtensionID(from16ByteDigest: Data(digest.prefix(16)))
    }

    public static func encodeExtensionID(from16ByteDigest bytes: Data) -> String {
        let alphabet: [Character] = Array("abcdefghijklmnop")
        var result = String()
        result.reserveCapacity(32)
        for byte in bytes.prefix(16) {
            let high = Int((byte >> 4) & 0x0F)
            let low = Int(byte & 0x0F)
            result.append(alphabet[high])
            result.append(alphabet[low])
        }
        return result
    }

    private static func unpackCRX2(data: Data) throws -> CRXUnpackResult {
        guard data.count >= 16 else {
            throw ExtensionEngineError.corruptCRXHeader("CRX2 header truncated.")
        }
        let pubKeyLength = Int(readUInt32LE(data, at: 8))
        let signatureLength = Int(readUInt32LE(data, at: 12))
        let headerEnd = 16 + pubKeyLength + signatureLength
        guard pubKeyLength >= 0, signatureLength >= 0, headerEnd <= data.count else {
            throw ExtensionEngineError.corruptCRXHeader("CRX2 key/signature lengths exceed file size.")
        }

        let pubKeyData = data.subdata(in: 16..<(16 + pubKeyLength))
        let zipData = data.subdata(in: headerEnd..<data.count)
        try verifyZIPHeader(zipData)

        let idSource = pubKeyData.isEmpty ? zipData : pubKeyData
        let extensionID = deriveExtensionID(fromPublicKeyDER: idSource)
        return CRXUnpackResult(
            extensionID: extensionID,
            version: 2,
            zipData: zipData,
            publicKeyDER: pubKeyData.isEmpty ? nil : pubKeyData
        )
    }

    private static func unpackCRX3(data: Data) throws -> CRXUnpackResult {
        guard data.count >= 12 else {
            throw ExtensionEngineError.corruptCRXHeader("CRX3 header truncated.")
        }
        let headerSize = Int(readUInt32LE(data, at: 8))
        let headerEnd = 12 + headerSize
        guard headerSize >= 0, headerEnd <= data.count else {
            throw ExtensionEngineError.corruptCRXHeader("CRX3 header size exceeds file size.")
        }

        let headerData = data.subdata(in: 12..<headerEnd)
        let zipData = data.subdata(in: headerEnd..<data.count)
        try verifyZIPHeader(zipData)

        let parsedHeader = parseCRX3HeaderProtobuf(headerData)
        let extensionID: String
        if let crxID = parsedHeader.crxID, crxID.count == 16 {
            extensionID = encodeExtensionID(from16ByteDigest: crxID)
        } else if let pubKey = parsedHeader.publicKeyDER, !pubKey.isEmpty {
            extensionID = deriveExtensionID(fromPublicKeyDER: pubKey)
        } else {
            extensionID = deriveExtensionID(fromPublicKeyDER: headerData.isEmpty ? zipData : headerData)
        }

        return CRXUnpackResult(
            extensionID: extensionID,
            version: 3,
            zipData: zipData,
            publicKeyDER: parsedHeader.publicKeyDER
        )
    }

    private static func verifyZIPHeader(_ zipData: Data) throws {
        guard zipData.count >= 4, Array(zipData.prefix(4)) == zipMagic else {
            throw ExtensionEngineError.missingZIPPayload
        }
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    private struct CRX3HeaderFields {
        var publicKeyDER: Data?
        var crxID: Data?
    }

    /// Minimal wire-format parser for Chrome `CrxFileHeader`:
    /// - field 2 / 3 (`sha256_with_rsa` / `sha256_with_ecdsa`, wireType 2): `AsymmetricKeyProof` -> field 1 `public_key`
    /// - field 10000 (`signed_header_data`, wireType 2): `SignedData` -> field 1 `crx_id` (16 bytes)
    private static func parseCRX3HeaderProtobuf(_ data: Data) -> CRX3HeaderFields {
        var result = CRX3HeaderFields()
        var index = 0
        while index < data.count {
            guard let (tag, nextIdx) = readVarint(data, from: index) else { break }
            index = nextIdx
            let fieldNumber = tag >> 3
            let wireType = tag & 0x07

            switch wireType {
            case 0: // Varint
                guard let (_, afterVarint) = readVarint(data, from: index) else { return result }
                index = afterVarint
            case 1: // 64-bit
                index += 8
            case 2: // Length-delimited
                guard let (length, payloadStart) = readVarint(data, from: index) else { return result }
                let len = Int(length)
                guard len >= 0, payloadStart + len <= data.count else { return result }
                let payload = data.subdata(in: payloadStart..<(payloadStart + len))
                index = payloadStart + len

                if (fieldNumber == 2 || fieldNumber == 3), result.publicKeyDER == nil {
                    result.publicKeyDER = extractFirstLengthDelimitedField(payload, targetField: 1)
                } else if fieldNumber == 10_000, result.crxID == nil {
                    result.crxID = extractFirstLengthDelimitedField(payload, targetField: 1)
                }
            case 5: // 32-bit
                index += 4
            default:
                return result
            }
        }
        return result
    }

    private static func extractFirstLengthDelimitedField(_ data: Data, targetField: UInt64) -> Data? {
        var index = 0
        while index < data.count {
            guard let (tag, nextIdx) = readVarint(data, from: index) else { break }
            index = nextIdx
            let fieldNumber = tag >> 3
            let wireType = tag & 0x07

            switch wireType {
            case 0:
                guard let (_, afterVarint) = readVarint(data, from: index) else { return nil }
                index = afterVarint
            case 1:
                index += 8
            case 2:
                guard let (length, payloadStart) = readVarint(data, from: index) else { return nil }
                let len = Int(length)
                guard len >= 0, payloadStart + len <= data.count else { return nil }
                if fieldNumber == targetField {
                    return data.subdata(in: payloadStart..<(payloadStart + len))
                }
                index = payloadStart + len
            case 5:
                index += 4
            default:
                return nil
            }
        }
        return nil
    }

    private static func readVarint(_ data: Data, from start: Int) -> (UInt64, Int)? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        var index = start
        while index < data.count && shift < 64 {
            let byte = data[index]
            index += 1
            value |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return (value, index)
            }
            shift += 7
        }
        return nil
    }
}
