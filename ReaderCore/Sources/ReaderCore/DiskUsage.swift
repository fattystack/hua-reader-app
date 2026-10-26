import Foundation

public enum DiskUsage {
    /// Total size in bytes of the regular files under `url`, or of `url` itself if it is a file.
    public static func bytes(at url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        func size(_ file: URL) -> Int64 {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else {
            return size(url)
        }
        return walker.reduce(into: size(url)) { total, item in
            if let file = item as? URL { total += size(file) }
        }
    }
}
