import EhSettings

// MARK: - Scale Mode

enum ScaleMode: Int, CaseIterable {
    case origin = 0
    case fitWidth = 1
    case fitHeight = 2
    case fit = 3
    case fixed = 4

    init(persistedRawValue value: Int) {
        self = Self(rawValue: value) ?? .fit
    }

    var label: String {
        switch self {
        case .origin: return "原始尺寸"
        case .fitWidth: return "匹配宽度"
        case .fitHeight: return "匹配长度"
        case .fit: return "匹配屏幕"
        case .fixed: return "固定缩放"
        }
    }
}

// MARK: - Start Position

enum StartPosition: Int, CaseIterable {
    case topLeft = 0
    case topRight = 1
    case bottomLeft = 2
    case bottomRight = 3
    case center = 4

    init(persistedRawValue value: Int) {
        // Older Settings wrote 5 for Center; all actual reader enum
        // values keep their existing meaning without a settings rewrite.
        self = value == 5 ? .center : (Self(rawValue: value) ?? .topRight)
    }

    var label: String {
        switch self {
        case .topLeft: return "左上角"
        case .topRight: return "右上角"
        case .bottomLeft: return "左下角"
        case .bottomRight: return "右下角"
        case .center: return "中心"
        }
    }
}

// MARK: - Screen Rotation

/// 屏幕方向 (screen_rotation_entries), for the reader only (ScreenRotationSceneBridge).
/// Android's fourth entry, 自动旋转 (SCREEN_ORIENTATION_SENSOR), turns with the sensor even
/// under the system rotation lock, which iOS does not let an app do; a stored 3 reads as
/// 系统默认, which follows the sensor whenever the lock is off.
enum ReaderScreenRotation: Int, CaseIterable {
    case system = 0, portrait = 1, landscape = 2

    init(persistedRawValue value: Int) {
        self = Self(rawValue: value) ?? .system
    }

    var label: String {
        switch self {
        case .system: "系统默认"
        case .portrait: "竖屏"
        case .landscape: "横屏"
        }
    }
}

/// Both settings surfaces and the renderer use the same persisted layout
/// preferences. Reselecting a legacy equivalent must not rewrite backups.
extension AppSettings {
    var readerScreenRotation: ReaderScreenRotation {
        get { .init(persistedRawValue: screenRotation) }
        set {
            guard newValue != readerScreenRotation else { return }
            screenRotation = newValue.rawValue
        }
    }

    var readerScaleMode: ScaleMode {
        get { .init(persistedRawValue: pageScaling) }
        set {
            guard newValue != readerScaleMode else { return }
            pageScaling = newValue.rawValue
        }
    }

    var readerStartPosition: StartPosition {
        get { .init(persistedRawValue: startPosition) }
        set {
            guard newValue != readerStartPosition else { return }
            startPosition = newValue.rawValue
        }
    }
}
