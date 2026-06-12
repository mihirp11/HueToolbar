import Foundation

// MARK: - CLIP v2 response envelopes

/// Every v2 GET wraps its payload in `{ "errors": [...], "data": [...] }`.
struct V2List<T: Codable & Sendable>: Codable, Sendable {
    let data: [T]
}

struct V2Ref: Codable, Sendable {
    let rid: String
    let rtype: String
}

struct V2Meta: Codable, Sendable {
    let name: String
}

/// A room or zone resource.
struct V2Group: Codable, Sendable {
    let id: String
    let metadata: V2Meta
    let services: [V2Ref]
}

/// The grouped_light that controls a room/zone (or the whole home).
struct V2GroupedLight: Codable, Sendable {
    struct OnState: Codable, Sendable { let on: Bool }
    struct Dimming: Codable, Sendable { let brightness: Double } // 0...100
    let id: String
    let owner: V2Ref
    let on: OnState?
    let dimming: Dimming?
}

/// A scene, including its per-light target actions and active status.
struct V2Scene: Codable, Sendable {
    struct Status: Codable, Sendable { let active: String? } // "inactive" | "static" | "dynamic_palette"
    struct Action: Codable, Sendable {
        struct Inner: Codable, Sendable {
            struct OnState: Codable, Sendable { let on: Bool }
            struct Dimming: Codable, Sendable { let brightness: Double }
            struct Color: Codable, Sendable {
                struct XY: Codable, Sendable { let x: Double; let y: Double }
                let xy: XY
            }
            struct ColorTemperature: Codable, Sendable { let mirek: Int? }
            let on: OnState?
            let dimming: Dimming?
            let color: Color?
            let color_temperature: ColorTemperature?
        }
        let action: Inner
    }
    let id: String
    let metadata: V2Meta
    let group: V2Ref
    let actions: [Action]
    let status: Status?
}

// MARK: - Event stream (SSE)

/// One `data:` payload from /eventstream/clip/v2 is an array of these.
struct V2Event: Codable, Sendable {
    let data: [V2Update]
}

/// A partial resource update pushed by the bridge. Fields are present only when changed.
struct V2Update: Codable, Sendable {
    let id: String
    let type: String                       // "grouped_light" | "scene" | "light" | ...
    let on: V2GroupedLight.OnState?
    let dimming: V2GroupedLight.Dimming?
    let status: V2Scene.Status?
    let group: V2Ref?
}

// MARK: - TLS

/// The Hue bridge serves the CLIP v2 API over HTTPS with a self-signed certificate.
/// We only ever talk to the bridge on the local network, so we accept its server trust.
final class BridgeTrustDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

enum BridgeSession {
    /// A session that trusts the bridge's self-signed cert, for v2 HTTPS calls.
    static let shared: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        return URLSession(configuration: config, delegate: BridgeTrustDelegate(), delegateQueue: nil)
    }()
}
