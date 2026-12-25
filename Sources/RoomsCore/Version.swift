/// Compares version numbers like 0.9.0 part by part, so 0.10 comes after 0.9.
public enum Version {
    public static func isNewer(_ a: String, than b: String) -> Bool {
        let (x, y) = (parts(a), parts(b))
        for i in 0..<max(x.count, y.count) {
            let (m, n) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if m != n { return m > n }
        }
        return false
    }

    private static func parts(_ version: String) -> [Int] {
        version.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
    }
}
