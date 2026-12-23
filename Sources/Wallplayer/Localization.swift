import Foundation
import Observation
import os

enum AppLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case english = "en"
    case korean = "ko"

    static let key = "studio.language"
    static let initial = AppLanguage.english
    var id: String { rawValue }
    var title: String { self == .english ? "English" : "한국어" }
    var locale: Locale { Locale(identifier: rawValue) }

    static func read(_ store: UserDefaults) -> Self {
        store.string(forKey: key).flatMap(Self.init(rawValue:)) ?? initial
    }

    private static let selection = LanguageSelection(read(.standard))
    static var current: Self { selection.value }

    @MainActor func activate() {
        UserDefaults.standard.set(rawValue, forKey: Self.key)
        Self.selection.set(self)
    }
}

// SwiftUI tracks reads of L() without rebuilding the window or losing selection.
// Background file operations also need a consistent, synchronous language lookup.
final class LanguageSelection: Observable, Sendable {
    private let changes = ObservationRegistrar()
    private let storage: OSAllocatedUnfairLock<AppLanguage>

    init(_ initial: AppLanguage) {
        storage = OSAllocatedUnfairLock(initialState: initial)
    }

    var value: AppLanguage {
        changes.access(self, keyPath: \.value)
        return storage.withLock { $0 }
    }

    @MainActor func set(_ new: AppLanguage) {
        guard storage.withLock({ $0 != new }) else { return }
        changes.withMutation(of: self, keyPath: \.value) {
            storage.withLock { $0 = new }
        }
    }
}

func L(_ korean: String, _ english: String) -> String {
    AppLanguage.current == .korean ? korean : english
}
