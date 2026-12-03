import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import EditorKit
@testable import HexViewKit
@testable import TextEditKit

/// Names each fuzz step on stderr, which isn't buffered, so a run that hangs shows the
/// step it stopped in. Temporary: docs/PLAN.md §9.
func traceFuzzStep(_ step: String) {
    FileHandle.standardError.write(Data("fuzz: \(step)\n".utf8))
}

/// A small seeded generator, so a failing run replays from its seed.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// What a run starts from: a file in one encoding and how long the run is.
struct FuzzFile: CustomTestStringConvertible, Sendable {
    enum Kind: Sendable { case utf8, utf8WithInvalidBytes, utf8WithMark, utf16, cp1252 }
    let kind: Kind
    let isBigEndian: Bool
    let characterCount: Int
    let operationCount: Int
    var testDescription: String { "\(kind)\(kind == .utf16 ? (isBigEndian ? " BE" : " LE") : "")" }

    static let smallCharacterCount = 120
    static let smallOperationCount = 60
    /// Past `TextByteMap.checkpointStride`, so edits move checkpoints.
    static let bigCharacterCount = 5_000
    static let bigOperationCount = 20
    static let all: [FuzzFile] = [
        FuzzFile(kind: .utf8, isBigEndian: false),
        FuzzFile(kind: .utf8WithMark, isBigEndian: false),
        FuzzFile(kind: .utf8WithInvalidBytes, isBigEndian: false),
        FuzzFile(kind: .utf16, isBigEndian: false), FuzzFile(kind: .utf16, isBigEndian: true),
        FuzzFile(kind: .cp1252, isBigEndian: false),
        FuzzFile(
            kind: .utf8, isBigEndian: false, characterCount: bigCharacterCount,
            operationCount: bigOperationCount),
    ]

    init(
        kind: Kind, isBigEndian: Bool, characterCount: Int = smallCharacterCount,
        operationCount: Int = smallOperationCount
    ) {
        self.kind = kind
        self.isBigEndian = isBigEndian
        self.characterCount = characterCount
        self.operationCount = operationCount
    }

    private static let characters = [
        "a", "b", "c", " ", "x", "\u{E9}", "\u{FC}", "\u{4F60}", "\u{1F600}", "\n", "\n", "\r\n",
        "\r",
    ]
    private static let cp1252Bytes: [UInt8] =
        Array(0x20...0x7E) + [0x0A, 0x0A, 0x0D, 0xE9, 0xFC, 0x80, 0x81, 0x8D, 0x9D, 0xFF]
    private static let invalidUTF8: [[UInt8]] = [
        [0xFF], [0xC3], [0xE2, 0x82], [0x80], [0xF0, 0x9F],
    ]
    private static let invalidChance = 12

    func bytes(using rng: inout SplitMix64) -> Data {
        if kind == .cp1252 {
            return Data(
                (0..<characterCount).map { _ in Self.cp1252Bytes.randomElement(using: &rng)! })
        }
        var data = Data(kind == .utf8WithMark ? [0xEF, 0xBB, 0xBF] : [])
        if kind == .utf16 { data += isBigEndian ? [0xFE, 0xFF] : [0xFF, 0xFE] }
        for _ in 0..<characterCount {
            let character = Self.characters.randomElement(using: &rng)!
            if kind == .utf16 {
                for unit in character.utf16 { data += unitBytes(unit) }
            } else {
                data += Data(character.utf8)
            }
            guard Int.random(in: 0..<Self.invalidChance, using: &rng) == 0 else { continue }
            if kind == .utf8WithInvalidBytes {
                data += Self.invalidUTF8.randomElement(using: &rng)!
            } else if kind == .utf16 {
                data += unitBytes(0xD800)  // a lone surrogate
            }
        }
        return data
    }

    private func unitBytes(_ unit: UInt16) -> [UInt8] {
        let (high, low) = (UInt8(unit >> 8), UInt8(unit & 0xFF))
        return isBigEndian ? [high, low] : [low, high]
    }
}

enum FuzzOperation {
    case type(String, NSRange)
    case deleteBackward(NSRange)
    case deleteForward(NSRange)
    case returnKey(NSRange)
    case commitComposition(marked: String, committed: String, at: Int)
    case cancelComposition(marked: String, at: Int)
    case hexType(String, column: HexLayout.Column, selecting: Range<UInt64>)
    case hexDeleteBackward(Range<UInt64>)
    case hexDeleteForward(Range<UInt64>)
    case toggleInsertMode
    case sessionReplace(Range<UInt64>, Data)
    case undo, redo, switchMode, save, revert
    case reloadFile(Data)
}

/// A file and seed that once failed.
struct FuzzRegression: CustomTestStringConvertible, Sendable {
    static let longRunOperationCount = 150

    /// Seeds that failed before the fixes of docs/reviews/M9a-text-sync.md; each stays so
    /// the fix is kept. Finding A: a text deletion joining invalid bytes left them as
    /// placeholders. Finding B: typing after a UTF-16 odd trailing byte decoded the wrong units. They
    /// failed in runs of 150 operations, hence the longer runs.
    static let all: [FuzzRegression] =
        [52, 54, 57].map {
            FuzzRegression(
                file: FuzzFile(
                    kind: .utf8WithInvalidBytes, isBigEndian: false,
                    operationCount: FuzzRegression.longRunOperationCount),
                seed: $0)
        }
        + [false, true].flatMap { isBigEndian in
            [10, 17, 18, 21, 25].map {
                FuzzRegression(
                    file: FuzzFile(
                        kind: .utf16, isBigEndian: isBigEndian,
                        operationCount: FuzzRegression.longRunOperationCount),
                    seed: $0)
            }
        }

    let file: FuzzFile
    let seed: UInt64
    var testDescription: String { "\(file.testDescription), seed \(seed)" }
}
