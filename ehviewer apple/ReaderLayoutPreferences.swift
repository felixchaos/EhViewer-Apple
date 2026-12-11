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

/// Both settings surfaces and the renderer use the same persisted layout
/// preferences. Reselecting a legacy equivalent must not rewrite backups.
extension AppSettings {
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
