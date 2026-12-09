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
        case .origin: return "原始大小"
        case .fitWidth: return "适应宽度"
        case .fitHeight: return "适应高度"
        case .fit: return "适应屏幕"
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
        case .topLeft: return "左上"
        case .topRight: return "右上"
        case .bottomLeft: return "左下"
        case .bottomRight: return "右下"
        case .center: return "居中"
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
