/// Shared non-wrapping navigation; callers still own selection and keyboard events.
public enum PickerSelection {
    public static func move(_ current: Int?, by delta: Int, count: Int, allowsEmpty: Bool = false) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return delta > 0 || !allowsEmpty ? 0 : nil }
        // Clamp inputs before addition and avoid integer overflow for arbitrary callers.
        let base = min(max(current, allowsEmpty ? -1 : 0), count - 1)
        if delta < 0 {
            if delta < -base { return allowsEmpty ? nil : 0 }
        } else if delta > count - 1 - base { return count - 1 }
        let result = base + delta
        return result < 0 ? nil : result
    }
}
