import Foundation

public enum DiskUsage {
    /// Total size in bytes of the regular files under `url`, or of `url` itself if it is a file.
    /// Stops walking once the total passes `limit`, so a huge folder is not fully traversed.
    public static func bytes(at url: URL, stoppingAbove limit: Int64 = .max) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        func size(_ file: URL) -> Int64 {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else {
            return size(url)
        }
        var total = size(url)
        for case let file as URL in walker {
            total += size(file)
            if total > limit { break }
        }
        return total
    }
}
