/// What the free tier allows. The app's store decides `isPro`; this holds the rules.
public enum ProAccess {
    public static let productIDs = [
        "com.fattystack.mangoreader.pro.monthly",
        "com.fattystack.mangoreader.pro.yearly",
        "com.fattystack.mangoreader.pro.lifetime",
    ]
    public static let freeServerLimit = 1

    public static func canAddServer(currentCount: Int, isPro: Bool) -> Bool {
        isPro || currentCount < freeServerLimit
    }
}
