import Cocoa

final class OCRSelectionView: NSView {
    var image: NSImage? { didSet { lines = []; anchor = nil; marquee = nil } }
    var lines: [OCRLine] = [] { didSet { selected = []; needsDisplay = true } }
    var onSelection: ((String) -> Void)?
    private var anchor: CGPoint?
    private var marquee: CGRect?
    private var selected = Set<Int>()

    override var isFlipped: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var imageRect: CGRect {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return .zero }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        return CGRect(x: (bounds.width - size.width * scale) / 2, y: (bounds.height - size.height * scale) / 2,
                      width: size.width * scale, height: size.height * scale)
    }

    private func box(_ index: Int) -> CGRect {
        let r = lines[index].rect, area = imageRect
        return CGRect(x: area.minX + r.minX * area.width, y: area.minY + (1 - r.maxY) * area.height,
                      width: r.width * area.width, height: r.height * area.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        image?.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        for i in lines.indices {
            let r = box(i)
            guard r.intersects(dirtyRect) else { continue }
            WeChatTheme.green.withAlphaComponent(selected.contains(i) ? 0.33 : 0.09).setFill()
            r.fill()
            if selected.contains(i) {
                WeChatTheme.green.setStroke()
                NSBezierPath(rect: r).stroke()
            }
        }
        if let marquee {
            NSColor.controlAccentColor.setStroke()
            NSBezierPath(rect: marquee).stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        anchor = convert(event.locationInWindow, from: nil)
        update(event)
    }

    override func mouseDragged(with event: NSEvent) {
        autoscroll(with: event)
        update(event)
    }

    private func update(_ event: NSEvent) {
        guard let anchor else { return }
        let p = convert(event.locationInWindow, from: nil)
        selected.removeAll()
        if hypot(p.x - anchor.x, p.y - anchor.y) < 4 {
            marquee = nil
            if let i = lines.indices.first(where: { box($0).contains(p) }) { selected.insert(i) }
        } else {
            let r = CGRect(x: min(p.x, anchor.x), y: min(p.y, anchor.y),
                           width: max(1, abs(p.x - anchor.x)), height: max(1, abs(p.y - anchor.y)))
            marquee = r
            selected = Set(lines.indices.filter { box($0).intersects(r) })
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard anchor != nil else { return }
        update(event)
        anchor = nil
        marquee = nil
        if !lines.isEmpty {
            onSelection?(selected.sorted().map { lines[$0].text }.joined(separator: "\n"))
        }
    }
}

// Keep the page readable even for a very tall screenshot.
private final class OCRPreview: NSScrollView {
    override func layout() {
        super.layout()
        resizePage()
    }

    override func tile() {
        super.tile()
        resizePage()
    }

    private func resizePage() {
        guard let view = documentView as? OCRSelectionView, let size = view.image?.size,
              size.width > 0, contentView.frame.width > 0 else { return }
        let width = contentView.frame.width
        let height = contentView.frame.height
        let pageHeight = size.height > size.width ? max(height, ceil(size.height * width / size.width)) : height
        let target = CGSize(width: width, height: pageHeight)
        if view.frame.size != target { view.setFrameSize(target) }
    }
}


final class OCRWindowController: NSWindowController {
    static let shared = OCRWindowController()

    private let imageView = OCRSelectionView()
    private let preview = OCRPreview()
    private var textView: NSTextView!
    private var statusLabel: NSTextField!
    private var copyButton: NSButton!

    private init() {
        let winRect = NSRect(x: 0, y: 0, width: 780, height: 620)
        let window = NSWindow(
            contentRect: winRect,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "WeChatShot - 提取图中文字 (OCR)"
        window.level = .floating
        window.minSize = NSSize(width: 500, height: 430)
        window.center()

        super.init(window: window)
        setupUI(in: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI(in window: NSWindow) {
        let contentView = NSView(frame: window.contentView?.bounds ?? .zero)
        contentView.autoresizingMask = [.width, .height]
        window.contentView = contentView

        let tip = NSTextField(labelWithString: "单击一行或框选多行，松开即复制   ·   双指捏合缩放")
        tip.frame = NSRect(x: 18, y: 588, width: 744, height: 20)
        tip.autoresizingMask = [.width, .minYMargin]
        tip.textColor = .secondaryLabelColor
        contentView.addSubview(tip)

        preview.frame = NSRect(x: 16, y: 238, width: 748, height: 342)
        preview.autoresizingMask = [.width, .height]
        preview.autohidesScrollers = true
        preview.scrollerStyle = .overlay
        preview.hasVerticalScroller = true
        preview.hasHorizontalScroller = true
        preview.borderType = .bezelBorder
        preview.allowsMagnification = true
        preview.maxMagnification = 6
        preview.minMagnification = 1
        preview.documentView = imageView
        imageView.onSelection = { [weak self] text in
            if text.isEmpty {
                self?.statusLabel.stringValue = "未选中文字，试试点击绿色区域"
            } else {
                self?.copy(text)
            }
        }
        contentView.addSubview(preview)

        // Scrollable text view for OCR output
        let scrollView = NSScrollView(frame: NSRect(x: 16, y: 56, width: 748, height: 170))
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.autoresizingMask = [.width, .maxYMargin]

        textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 730, height: 170))
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.font = NSFont.systemFont(ofSize: 14.0)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.autoresizingMask = [.width]
        scrollView.documentView = textView
        contentView.addSubview(scrollView)

        // Bottom bar: status label + copy button
        statusLabel = NSTextField(labelWithString: "正在识别文字...")
        statusLabel.font = NSFont.systemFont(ofSize: 12.5)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.frame = NSRect(x: 18, y: 18, width: 620, height: 22)
        statusLabel.autoresizingMask = [.width, .maxYMargin]
        contentView.addSubview(statusLabel)

        copyButton = NSButton(title: "复制全文", target: self, action: #selector(copyAllText))
        copyButton.bezelStyle = .rounded
        copyButton.keyEquivalent = "\r"
        copyButton.frame = NSRect(x: 664, y: 14, width: 100, height: 30)
        copyButton.autoresizingMask = [.minXMargin, .maxYMargin]
        contentView.addSubview(copyButton)
    }

    private var pending: Task<Void, Never>?

    func recognizeAndShow(image: NSImage) {
        window?.center()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        recognize(image: image)
    }

    func recognize(image: NSImage) {
        pending?.cancel()
        copyButton.isEnabled = false
        preview.magnification = 1
        imageView.image = image
        preview.needsLayout = true
        preview.layoutSubtreeIfNeeded()
        imageView.scroll(.zero)
        textView.string = ""
        statusLabel.stringValue = "正在使用 macOS Vision 引擎识别中英文..."

        guard let cgImage = OCREngine.cgImage(from: image) else {
            statusLabel.stringValue = "无法读取图像数据"
            return
        }

        pending = Task { @MainActor in
            do {
                let lines = try await OCREngine.lines(in: cgImage)
                try Task.checkCancellation()
                imageView.lines = lines
                let text = lines.map(\.text).joined(separator: "\n")
                textView.string = text
                copyButton.isEnabled = !text.isEmpty
                statusLabel.stringValue = text.isEmpty ? "未检测到文字" : "识别完成，共 \(text.count) 个字符"
            } catch {
                if !Task.isCancelled { statusLabel.stringValue = "识别失败：\(error.localizedDescription)" }
            }
        }
    }

    @objc private func copyAllText() {
        copy(textView.string)
    }

    private func copy(_ text: String) {
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        statusLabel.stringValue = pb.setString(text, forType: .string) ? "已复制 \(text.count) 个字符" : "复制失败，请重试"
    }
}
