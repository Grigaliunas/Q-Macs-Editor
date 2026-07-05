import Foundation

struct CryptoManifest: Codable, Equatable {
    var coreVersion: String
    var symmetric: String
    var kdf: String
    var kem: String
    var signatures: String
    var storage: String
    var passwords: String
    var lispCore: String
    var rqmod: String
    var enforcement: String
    var productionReady: Bool

    static let unavailable = CryptoManifest(
        coreVersion: "Unavailable",
        symmetric: "Unavailable",
        kdf: "Unavailable",
        kem: "Unavailable",
        signatures: "Unavailable",
        storage: "Unavailable",
        passwords: "Unavailable",
        lispCore: "Unavailable",
        rqmod: "Unavailable",
        enforcement: "Unavailable",
        productionReady: false
    )
}
