//
//  SharedDataStore.swift
//  runboard
//
//  Created by Paul Goldschmidt on 06.04.26.
//

import Foundation

/// This device found it is no longer on a board it had joined.
nonisolated struct RemovalNotice: Codable, Equatable, Sendable {
    enum Reason: String, Codable, Sendable {
        /// The board no longer lists this member: its creator removed them.
        case removedByCreator
        /// The board record itself is gone.
        case boardDeleted
    }

    let boardCode: String
    let reason: Reason
    let date: Date
}

enum SharedDataStore {
    nonisolated static let suiteName = "group.p3g3.runboard"
    nonisolated static let cloudKitContainerID = "iCloud.p3g3.runboard"

    static var defaults: UserDefaults = UserDefaults(suiteName: suiteName) ?? .standard

    private enum Keys {
        static let boardCode = "boardCode"
        static let myRecordName = "myRecordName"
        static let displayName = "displayName"
        static let cachedMembers = "cachedMembers"
        static let hkAnchorPrefix = "hkAnchor."
        static let removalNotice = "removalNotice"
    }

    static var boardCode: String? {
        get { defaults.string(forKey: Keys.boardCode) }
        set { defaults.set(newValue, forKey: Keys.boardCode) }
    }

    static var myRecordName: String? {
        get { defaults.string(forKey: Keys.myRecordName) }
        set { defaults.set(newValue, forKey: Keys.myRecordName) }
    }

    static var displayName: String? {
        get { defaults.string(forKey: Keys.displayName) }
        set { defaults.set(newValue, forKey: Keys.displayName) }
    }

    /// Set when this device was dropped from its board; cleared once seen
    /// or when the user creates, joins or leaves a board.
    static var removalNotice: RemovalNotice? {
        get { decoded(RemovalNotice.self, forKey: Keys.removalNotice) }
        set { store(newValue, forKey: Keys.removalNotice) }
    }

    static func cacheMembers(_ members: [BoardMember]) {
        store(members, forKey: Keys.cachedMembers)
    }

    static func loadCachedMembers() -> [BoardMember] {
        (decoded([BoardMember].self, forKey: Keys.cachedMembers) ?? []).deduplicatedByNameAndStats()
    }

    /// JSON in the shared defaults; nil removes the key.
    private static func store<Value: Encodable>(_ value: Value?, forKey key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        } else if value == nil {
            defaults.removeObject(forKey: key)
        }
    }

    private static func decoded<Value: Decodable>(_ type: Value.Type, forKey key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    static func clearCache() {
        defaults.removeObject(forKey: Keys.cachedMembers)
    }

    static func hkAnchorData(for typeIdentifier: String) -> Data? {
        defaults.data(forKey: Keys.hkAnchorPrefix + typeIdentifier)
    }

    static func setHkAnchorData(_ data: Data?, for typeIdentifier: String) {
        let key = Keys.hkAnchorPrefix + typeIdentifier
        if let data {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
