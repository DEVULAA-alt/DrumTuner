import Foundation
import Observation

/// Manages local JSON persistence of user-created custom drum kits via UserDefaults.
@MainActor
@Observable
public final class KitStore {
    public private(set) var customKits: [DrumKit] = []
    public let builtInKits: [DrumKit] = DrumPresets.builtInKits

    private let storageKey = "com.drumtuner.customKits.v1"
    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        loadCustomKits()
    }

    public var allKits: [DrumKit] {
        customKits + builtInKits
    }

    public func addKit(_ kit: DrumKit) {
        var newKit = kit
        newKit.isBuiltIn = false
        customKits.insert(newKit, at: 0)
        saveCustomKits()
    }

    public func updateKit(_ kit: DrumKit) {
        guard let index = customKits.firstIndex(where: { $0.id == kit.id }) else { return }
        var updated = kit
        updated.isBuiltIn = false
        customKits[index] = updated
        saveCustomKits()
    }

    public func deleteKit(id: UUID) {
        customKits.removeAll { $0.id == id }
        saveCustomKits()
    }

    public func duplicateAsCustom(_ kit: DrumKit) -> DrumKit {
        let copy = DrumKit(
            id: UUID(),
            name: "\(kit.name) (Custom)",
            styleDescription: kit.styleDescription,
            drums: kit.drums.map { drum in
                DrumSpec(
                    id: UUID(),
                    name: drum.name,
                    category: drum.category,
                    diameterInches: drum.diameterInches,
                    lugCount: drum.lugCount,
                    fundamentalHz: drum.fundamentalHz,
                    batterLugHz: drum.batterLugHz,
                    resonantLugHz: drum.resonantLugHz
                )
            },
            isBuiltIn: false
        )
        addKit(copy)
        return copy
    }

    private func loadCustomKits() {
        guard let data = userDefaults.data(forKey: storageKey) else {
            customKits = []
            return
        }
        do {
            customKits = try JSONDecoder().decode([DrumKit].self, from: data)
        } catch {
            customKits = []
        }
    }

    private func saveCustomKits() {
        do {
            let data = try JSONEncoder().encode(customKits)
            userDefaults.set(data, forKey: storageKey)
        } catch {
            // Silently ignore encoding failures in production; all fields are primitive Codable types.
        }
    }
}
