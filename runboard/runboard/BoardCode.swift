//
//  BoardCode.swift
//  runboard
//

import Foundation

/// Text built from a board's 6-character code.
enum BoardCode {
    /// Spelled out for VoiceOver ("Board code R U N 4 2 X"), which would
    /// otherwise try to read the code as a word.
    static func spokenLabel(_ code: String) -> String {
        "Board code \(code.map(String.init).joined(separator: " "))"
    }

    static func shareText(_ code: String) -> String {
        "Join my Runboard! Code: \(code)"
    }
}
