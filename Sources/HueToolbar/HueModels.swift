import Foundation

// MARK: - Bridge discovery

/// One entry returned by https://discovery.meethue.com
struct DiscoveredBridge: Codable, Sendable {
    let id: String
    let internalipaddress: String
    let port: Int?
}

// MARK: - Pairing

/// Response from POST /api when creating an application key.
/// Each element is either a success or an error. The key works for both v1 and v2.
struct PairingResponse: Codable, Sendable {
    struct Success: Codable, Sendable { let username: String }
    struct APIError: Codable, Sendable { let type: Int; let description: String }
    let success: Success?
    let error: APIError?
}

// MARK: - View models

/// A room/zone the user can control, with its applicable scenes.
struct Room: Identifiable, Sendable {
    let id: String              // v2 room/zone id
    let name: String
    var isOn: Bool
    var brightness: Double      // 0...1 for the UI slider
    var scenes: [HueScene]
    let groupedLightID: String? // v2 grouped_light resource used to control this room
}

struct HueScene: Identifiable, Sendable {
    let id: String              // v2 scene id
    let name: String
    var colors: [SwatchColor] = []   // preview colors built from the scene's actions
    var brightness: Double? = nil    // scene's representative brightness, 0...1
}

/// A full read of the bridge: rooms, the all-lights group, and which scene is active per room.
struct HueSnapshot: Sendable {
    let rooms: [Room]
    let allLightsGroupID: String?
    let activeScenes: [String: String]   // roomID -> active sceneID
}
