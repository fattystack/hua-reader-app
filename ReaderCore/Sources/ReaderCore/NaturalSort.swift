import Foundation

/// Natural ("human") ordering for file names, so `page2.jpg` comes before
/// `page10.jpg` and `Vol 1/Ch 9` comes before `Vol 1/Ch 10`.
///
/// Digit runs are compared as integers of any length. When two runs have the
/// same value, the one with less zero-padding comes first. Comparison is
/// case-insensitive, then falls back to the original strings so equal folds
/// stay stable.
public func naturalCompare(_ lhs: String, _ rhs: String) -> Int {
    compareChunks(splitChunks(lhs.lowercased()), splitChunks(rhs.lowercased()), lhs, rhs)
}

private func compareChunks(_ left: [String], _ right: [String], _ lhs: String, _ rhs: String) -> Int {
    let count = min(left.count, right.count)
    for index in 0..<count {
        let x = left[index]
        let y = right[index]
        if x == y { continue }
        let xDigits = isASCIIDigits(x)
        let yDigits = isASCIIDigits(y)
        if xDigits && yDigits {
            let numeric = compareNumericStrings(x, y)
            if numeric != 0 { return numeric }
            if x.count != y.count { return x.count < y.count ? -1 : 1 }
            continue
        }
        if xDigits != yDigits { return xDigits ? -1 : 1 }
        if x < y { return -1 }
        if x > y { return 1 }
    }
    if left.count != right.count { return left.count < right.count ? -1 : 1 }
    if lhs == rhs { return 0 }
    return lhs < rhs ? -1 : 1
}

/// Same order as comparing with `naturalCompare`, but each key is lowercased and split once rather than on every
/// comparison (thousands of chapter titles sort with tens of thousands of comparisons).
public func naturalSort<T>(_ items: [T], by key: (T) -> String) -> [T] {
    let decorated = items.map { item -> (item: T, key: String, chunks: [String]) in
        let text = key(item)
        return (item, text, splitChunks(text.lowercased()))
    }
    return decorated
        .sorted { compareChunks($0.chunks, $1.chunks, $0.key, $1.key) < 0 }
        .map(\.item)
}

/// A string split once for `naturalCompare` order, for sorts that compare each one many times.
struct NaturalSortKey: Sendable {
    let text: String
    let chunks: [String]

    init(_ text: String) {
        self.text = text
        chunks = splitChunks(text.lowercased())
    }

    /// The same answer as `naturalCompare(lhs.text, rhs.text)`.
    static func compare(_ lhs: NaturalSortKey, _ rhs: NaturalSortKey) -> Int {
        compareChunks(lhs.chunks, rhs.chunks, lhs.text, rhs.text)
    }
}

private func splitChunks(_ value: String) -> [String] {
    var chunks: [String] = []
    var current = ""
    var currentIsDigit: Bool?
    for character in value {
        let digit = isASCIIDigit(character)
        if currentIsDigit == nil || currentIsDigit == digit {
            current.append(character)
            currentIsDigit = digit
        } else {
            chunks.append(current)
            current = String(character)
            currentIsDigit = digit
        }
    }
    if !current.isEmpty { chunks.append(current) }
    return chunks
}

private func isASCIIDigit(_ character: Character) -> Bool {
    guard let value = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return false }
    return value.value >= 48 && value.value <= 57
}

private func isASCIIDigits(_ value: String) -> Bool {
    guard let first = value.utf8.first else { return false }
    return first >= 48 && first <= 57
}

private func compareNumericStrings(_ lhs: String, _ rhs: String) -> Int {
    let left = stripLeadingZeros(lhs)
    let right = stripLeadingZeros(rhs)
    if left.count != right.count { return left.count < right.count ? -1 : 1 }
    if left == right { return 0 }
    return left < right ? -1 : 1
}

private func stripLeadingZeros(_ value: String) -> String {
    var result = value
    while result.count > 1, result.first == "0" {
        result.removeFirst()
    }
    return result
}
