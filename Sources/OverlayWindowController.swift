import Cocoa

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class ScreenshotCoordinator: ScreenshotCanvasDelegate {
    static let shared = ScreenshotCoordinator()

    private var scrolling: ScrollCapture?
    private var activeWindow: OverlayPanel?
    private(set) var isCapturing: Bool = false

    var onScreenshotCompleted: ((NSImage) -> Void)?

    private init() {}

    func startScreenshot() {
        guard !isCapturing else { return }
        isCapturing = true

        // Determine the screen where the mouse cursor is currently located
        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let screen = targetScreen else {
            isCapturing = false
            return
        }

        // Detect all visible system windows BEFORE showing our overlay window
        let detectedWindows = AppSettings.windowSnappingEnabled ? ScreenCaptureManager.shared.detectOnScreenWindows(for: screen) : []

        // Capture full screen image
        ScreenCaptureManager.shared.captureScreen(screen) { [weak self] nsImage, cgImage in
            guard let self = self, let nsImage = nsImage else {
                self?.isCapturing = false
                let alert = NSAlert()
                alert.messageText = "未能捕获屏幕"
                alert.informativeText = "请检查屏幕录制权限，然后重试。"
                alert.addButton(withTitle: "打开系统设置")
                alert.addButton(withTitle: "取消")
                if alert.runModal() == .alertFirstButtonReturn {
                    ScreenCaptureManager.shared.openScreenRecordingSettings()
                }
                return
            }

            self.presentOverlayWindow(
                on: screen,
                screenImage: nsImage,
                screenCGImage: cgImage,
                detectedWindows: detectedWindows
            )
        }
    }

    private func presentOverlayWindow(
        on screen: NSScreen,
        screenImage: NSImage,
        screenCGImage: CGImage?,
        detectedWindows: [DetectedWindow]
    ) {
        let panel = OverlayPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        // 透明背景 + 非不透明：首帧未渲染时窗口不可见，避免出现黑帧闪屏
        panel.isOpaque = false
        panel.hasShadow = false
        panel.backgroundColor = .clear
        // 不加 canJoinAllSpaces：一次性短命窗口天然显示在当前 Space，
        // 加入所有 Spaces 会触发 Window Server 全 Space 重新合成（闪屏元凶）
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.acceptsMouseMovedEvents = true

        let canvasFrame = NSRect(origin: .zero, size: screen.frame.size)

        let canvasView = ScreenshotCanvasView(
            frame: canvasFrame,
            screenImage: screenImage,
            screenCGImage: screenCGImage,
            detectedWindows: detectedWindows
        )
        canvasView.delegate = self
        panel.contentView = canvasView

        self.activeWindow = panel
        // 不抢 App 焦点（避免其他窗口标题栏闪烁 => 屏幕抖动感）：
        // 非激活 Panel 仍可成为 key window 接收键盘/鼠标事件
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(canvasView)

        NSCursor.crosshair.set()
    }

    func closeOverlay() {
        NSCursor.arrow.set()
        activeWindow?.orderOut(nil)
        activeWindow?.close()
        activeWindow = nil
        isCapturing = false
    }

    // MARK: - ScreenshotCanvasDelegate
    func canvasDidRequestScroll(_ rect: NSRect, on screen: NSScreen) {
        closeOverlay()
        isCapturing = true
        let panel = MainWindowController.shared
        let wasVisible = panel.window?.isVisible == true
        panel.window?.orderOut(nil)
        scrolling = ScrollCapture(rect: rect, screen: screen) { [weak self] image in
            self?.scrolling = nil
            self?.isCapturing = false
            if let image { self?.onScreenshotCompleted?(image) }
            if image != nil || wasVisible {
                panel.showWindow(nil)
                NSApp.activate(ignoringOtherApps: true)
                panel.window?.makeKeyAndOrderFront(nil)
            }
        }
    }

    func canvasDidCancel() {
        closeOverlay()
    }

    func canvasDidFinishWithImage(_ image: NSImage, selectionRectInScreen: NSRect) {
        closeOverlay()
        guard copyImage(image) else { onScreenshotCompleted?(image); return }
        NSSound(named: "Tink")?.play()

        // 截图翻译模式：开启后完成截图自动弹出识别+翻译窗口（图片仍已复制到剪贴板）
        if AppSettings.autoTranslateEnabled {
            TranslationWindowController.shared.translate(image: image)
        }
        onScreenshotCompleted?(image)
    }

    @discardableResult
    func copyImage(_ image: NSImage) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        if pb.writeObjects([image]) { return true }
        let alert = NSAlert()
        alert.messageText = "复制失败，请重试"
        alert.runModal()
        return false
    }

    func canvasDidRequestSave(_ image: NSImage) {
        closeOverlay()
        onScreenshotCompleted?(image)
        savePNG(image)
    }

    static func encodePNG(_ image: NSImage) throws -> Data {
        let bitmap = (image.representations.first as? NSBitmapImageRep)
            ?? image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }
        guard let data = bitmap?.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }

    func savePNG(_ image: NSImage, prefix: String = "WeChatShot") {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(prefix)_\(formatter.string(from: Date())).png"
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        while panel.runModal() == .OK, let url = panel.url {
            do {
                try Self.encodePNG(image).write(to: url, options: .atomic)
                return
            } catch {
                let alert = NSAlert()
                alert.messageText = "截图保存失败"
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "重新选择位置")
                alert.addButton(withTitle: "取消")
                if alert.runModal() != .alertFirstButtonReturn { return }
            }
        }
    }

    func canvasDidRequestPin(_ image: NSImage, selectionRectInScreen: NSRect) {
        closeOverlay()
        PinManager.shared.pin(image: image, screenRect: selectionRectInScreen)
        onScreenshotCompleted?(image)
    }

    func canvasDidRequestOCR(_ image: NSImage) {
        closeOverlay()
        OCRWindowController.shared.recognizeAndShow(image: image)
        onScreenshotCompleted?(image)
    }

    func canvasDidRequestTranslate(_ image: NSImage) {
        closeOverlay()
        TranslationWindowController.shared.translate(image: image)
        onScreenshotCompleted?(image)
    }
}
