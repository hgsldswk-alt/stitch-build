import Foundation

enum Launch {
    static let freePeriod = false
    static var appStoreID: String {
        Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String ?? "__APP_STORE_ID__"
    }

    #if DEBUG
    static let seed = ProcessInfo.processInfo.arguments.contains("-seed")
    static let screenshots = ProcessInfo.processInfo.arguments.contains("-store-shots")
    static let reset = seed && ProcessInfo.processInfo.arguments.contains("-reset")
    static let skipFirstPaywall = ProcessInfo.processInfo.arguments.contains("-skip-first-paywall")
    #else
    static let seed = false
    static let screenshots = false
    static let reset = false
    static let skipFirstPaywall = false
    #endif

    static var storeURL: URL? {
        guard !appStoreID.isEmpty, appStoreID.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return URL(string: "https://apps.apple.com/app/id\(appStoreID)")
    }
}

enum L {
    static func t(_ key: String) -> String { NSLocalizedString(key, comment: "") }
    static func f(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: t(key), locale: .current, arguments: arguments)
    }
}
