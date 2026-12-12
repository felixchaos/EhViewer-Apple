//
//  ReaderPageCell.swift
//  ehviewer apple
//
//  Android GalleryPageView: one page of the reader. While the image is missing it shows
//  the page number over a ring, or the number over a red error text that retries on tap
//  (docs/android-spec/reader.md B.2, E.2, E.3).
//

#if os(iOS)
import UIKit

/// What one page shows.
enum ReaderPageContent: Equatable {
    /// Waiting or downloading; `progress` is nil until the size is known.
    case waiting(progress: Double?)
    case image(UIImage)
    case failed(String)

    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.waiting(a), .waiting(b)): return a == b
        case let (.image(a), .image(b)): return a === b
        case let (.failed(a), .failed(b)): return a == b
        default: return false
        }
    }

    var image: UIImage? {
        if case let .image(image) = self { return image }
        return nil
    }
}

/// Reader colours (reader.md B.2).
enum ReaderPalette {
    /// grey_850 page background for the Light and Dark app themes.
    static let background = UIColor(red: 0x32 / 255, green: 0x32 / 255, blue: 0x32 / 255, alpha: 1)
    /// textColorSecondary of the dark reader theme.
    static let secondaryText = UIColor(white: 1, alpha: 0.7)
    /// colorPrimary teal_500.
    static let ring = UIColor(red: 0, green: 0x96 / 255, blue: 0x88 / 255, alpha: 1)
    /// red_500.
    static let error = UIColor(red: 0xF4 / 255, green: 0x43 / 255, blue: 0x36 / 255, alpha: 1)
}

final class ReaderPageCell: UIView {
    private(set) var index = -1
    private(set) var content: ReaderPageContent = .waiting(progress: nil)
    /// Set while an image is shown and the cell has a size.
    var geometry: ReaderPageGeometry?
    /// Scroll mode (从上至下) sizes the cell to the image, which then fills it.
    var fillsBounds = false

    let imageView = UIImageView()
    private let numberLabel = UILabel()
    private let ring = ReaderProgressRing()
    private let errorLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isOpaque = false

        imageView.contentMode = .scaleToFill
        imageView.layer.minificationFilter = .trilinear
        imageView.isAccessibilityElement = true
        addSubview(imageView)

        numberLabel.font = .systemFont(ofSize: 56)
        numberLabel.textColor = ReaderPalette.secondaryText
        numberLabel.textAlignment = .center
        addSubview(numberLabel)

        addSubview(ring)

        errorLabel.font = .systemFont(ofSize: 24)
        errorLabel.textColor = ReaderPalette.error
        errorLabel.textAlignment = .center
        errorLabel.numberOfLines = 0
        errorLabel.isAccessibilityElement = true
        errorLabel.accessibilityTraits = .button
        addSubview(errorLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Rebinds the cell to another page: zoom and position start over (PLM recycles pages).
    func bind(index: Int) {
        guard index != self.index else { return }
        self.index = index
        content = .waiting(progress: nil)
        geometry = nil
        imageView.image = nil
        imageView.alpha = 1
        numberLabel.text = "\(index + 1)"
        imageView.accessibilityIdentifier = "reader-image-\(index + 1)"
        imageView.accessibilityLabel = "第 \(index + 1) 页"
        errorLabel.accessibilityIdentifier = "reader-retry-page-\(index + 1)"
        errorLabel.accessibilityLabel = "重新加载第 \(index + 1) 页"
        accessibilityIdentifier = "reader-page-\(index + 1)"
        applyContent(animated: false)
    }

    /// Shows new content. Returns true when the image changed, so the pager can place it.
    @discardableResult
    func update(_ newContent: ReaderPageContent) -> Bool {
        guard newContent != content else { return false }
        let hadImage = content.image != nil
        let imageChanged = content.image !== newContent.image
        content = newContent
        if imageChanged { geometry = nil }
        applyContent(animated: !hadImage && newContent.image != nil)
        return imageChanged
    }

    private func applyContent(animated: Bool) {
        switch content {
        case let .image(image):
            imageView.image = image
            imageView.isHidden = false
            numberLabel.isHidden = true
            ring.isHidden = true
            ring.stop()
            errorLabel.isHidden = true
            imageView.accessibilityValue = "已加载"
            if animated {
                // ImageView fades a new texture in over 300 ms (IV:48, 216).
                imageView.alpha = 0
                UIView.animate(withDuration: 0.3) { self.imageView.alpha = 1 }
            }
        case let .waiting(progress):
            imageView.image = nil
            imageView.isHidden = true
            numberLabel.isHidden = false
            ring.isHidden = false
            ring.progress = progress
            ring.start()
            errorLabel.isHidden = true
        case let .failed(message):
            imageView.image = nil
            imageView.isHidden = true
            numberLabel.isHidden = false
            ring.isHidden = true
            ring.stop()
            errorLabel.isHidden = false
            errorLabel.text = message
        }
        setNeedsLayout()
    }

    /// The pixel size of the shown image, which is what 原始尺寸 maps to the screen.
    var imagePixels: CGSize? {
        guard let image = content.image else { return nil }
        if let cg = image.cgImage { return CGSize(width: cg.width, height: cg.height) }
        return CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    /// Whether a tap at a point in the cell hits the failed page's error text.
    func errorTextContains(_ point: CGPoint) -> Bool {
        guard case .failed = content else { return false }
        return errorLabel.frame.insetBy(dx: -12, dy: -12).contains(point)
    }

    /// Lays the image out from its geometry (pixels → points).
    func applyGeometry(pixelsPerPoint: CGFloat) {
        guard let geometry else { return }
        let r = geometry.dst
        imageView.frame = CGRect(x: r.minX / pixelsPerPoint, y: r.minY / pixelsPerPoint,
                                 width: r.width / pixelsPerPoint, height: r.height / pixelsPerPoint)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if fillsBounds { imageView.frame = bounds }
        // GalleryPageView centres its info block (GPV:47-90).
        let width = bounds.width - 32
        let number = numberLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        var blockHeight = number.height
        var errorSize = CGSize.zero
        // gallery_progress_size 56dp, gallery_page_info_interval 24dp.
        let ringSize: CGFloat = 56
        let spacing: CGFloat = 24
        switch content {
        case .waiting: blockHeight += spacing + ringSize
        case .failed:
            errorSize = errorLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            blockHeight += spacing + errorSize.height
        case .image: break
        }
        var y = (bounds.height - blockHeight) / 2
        numberLabel.frame = CGRect(x: 16, y: y, width: width, height: number.height)
        y += number.height + spacing
        ring.frame = CGRect(x: (bounds.width - ringSize) / 2, y: y, width: ringSize, height: ringSize)
        errorLabel.frame = CGRect(x: 16, y: y, width: width, height: errorSize.height)
    }
}

/// Android ProgressView in colorPrimary: indeterminate spin, or the known fraction.
final class ReaderProgressRing: UIView {
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private var spinning = false

    var progress: Double? {
        didSet { updateArc() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "reader-image-loading"
        accessibilityLabel = "正在加载图片"
        for layer in [track, arc] {
            layer.fillColor = UIColor.clear.cgColor
            layer.lineCap = .round
            self.layer.addSublayer(layer)
        }
        // GalleryView sets no progress background colour: only the arc shows.
        track.strokeColor = UIColor.clear.cgColor
        arc.strokeColor = ReaderPalette.ring.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // GLProgressView: a line min(width, height) / 12 wide.
        let lineWidth = min(bounds.width, bounds.height) / 12
        track.lineWidth = lineWidth
        arc.lineWidth = lineWidth
        let rect = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let path = UIBezierPath(arcCenter: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                                startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
        track.frame = bounds
        arc.frame = bounds
        track.path = path
        arc.path = path
    }

    func start() {
        updateArc()
    }

    func stop() {
        arc.removeAllAnimations()
        spinning = false
    }

    private func updateArc() {
        if let progress, progress.isFinite {
            arc.removeAllAnimations()
            spinning = false
            arc.strokeStart = 0
            arc.strokeEnd = max(0.02, min(1, progress))
            track.isHidden = false
            accessibilityValue = "\(min(99, Int(progress * 100)))%"
        } else {
            track.isHidden = true
            accessibilityValue = nil
            arc.strokeStart = 0
            arc.strokeEnd = 0.75
            guard !spinning, !isHidden else { return }
            spinning = true
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = 2 * Double.pi
            spin.duration = 1
            spin.repeatCount = .infinity
            arc.add(spin, forKey: "spin")
        }
    }

    override var isHidden: Bool {
        didSet {
            if isHidden { stop() } else if oldValue { updateArc() }
        }
    }
}
#endif
