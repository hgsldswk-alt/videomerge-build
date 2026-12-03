import Foundation

enum Launch {
    static let seeded = ProcessInfo.processInfo.arguments.contains("-seed")
    static let storeID = Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String ?? "__APP_STORE_ID__"

    static var storeURL: URL? {
        guard !storeID.isEmpty, storeID.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return URL(string: "https://apps.apple.com/app/id" + storeID)
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}
