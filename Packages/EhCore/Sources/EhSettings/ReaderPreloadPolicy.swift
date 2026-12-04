// Shared by Settings and the reader. The preference is portable; the device's
// budget is not. Never overwrite a preference merely because this device caps it.
public enum ReaderPreloadPolicy {
    public static let referenceChoices = [3, 5, 7, 11, 13, 17]

    public static func choices(requested: Int, deviceLimit: Int) -> [Int] {
        Array(Set(referenceChoices.filter { $0 <= deviceLimit }
            + [max(1, deviceLimit), requested])).sorted()
    }

    public static func effectiveCount(requested: Int, deviceLimit: Int) -> Int {
        max(1, min(requested, deviceLimit))
    }

    public static func window(
        page: Int, totalPages: Int, forward: Bool, count: Int
    ) -> ClosedRange<Int>? {
        guard (0..<max(0, totalPages)).contains(page), count > 0 else { return nil }
        let ahead = forward ? count : max(1, count / 3)
        let behind = forward ? max(1, count / 4) : count
        let lower = page - min(page, behind)
        let upper = page + min(totalPages - 1 - page, ahead)
        return lower...upper
    }
}
