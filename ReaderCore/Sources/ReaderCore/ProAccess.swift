/// What the free tier allows. The app's store decides `isPro`; this holds the rules.
public enum ProAccess {
    public static let productIDs = [
        "com.fattystack.huareader.pro.monthly",
        "com.fattystack.huareader.pro.yearly",
        "com.fattystack.huareader.pro.lifetime",
    ]
    public static let freeServerLimit = 1

    public static func canAddServer(currentCount: Int, isPro: Bool) -> Bool {
        isPro || currentCount < freeServerLimit
    }
}
