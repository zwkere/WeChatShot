import Cocoa
import ScreenCaptureKit

private actor ScrollProcessor {
    private var stitcher = ScrollStitcher()
    func add(_ image: CGImage) -> ScrollStitcher.Result { stitcher.append(image) }
    func result() -> CGImage? { stitcher.output() }
}

/// A user-driven session. The transparent border passes wheel and mouse events
/// through to the page. Only the selected display region is sampled.
final class ScrollCapture: NSObject {
    private let border: NSPanel
    private let controls: NSPanel
    private let status = NSTextField(labelWithString: "正在准备长截图…")
    private let done = NSButton(title: "完成", target: nil, action: nil)
    private let processor = ScrollProcessor()
    private var worker: Task<Void, Never>?
    private var finishing = false
    private var stopped = false
    private let scale: CGFloat
    private let completion: (NSImage?) -> Void

    init(rect: NSRect, screen: NSScreen, completion: @escaping (NSImage?) -> Void) {
        self.completion = completion
        scale = screen.backingScaleFactor
        let area = rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        let visible = screen.visibleFrame
        let x = max(visible.minX, min(area.maxX - 448, visible.maxX - 448))
        let y = area.minY > visible.minY + 54 ? area.minY - 54 : min(area.maxY + 8, visible.maxY - 46)
        func panel(_ frame: NSRect) -> NSPanel {
            let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isFloatingPanel = true
            panel.level = .screenSaver
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.fullScreenAuxiliary]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.isReleasedWhenClosed = false
            return panel
        }
        border = panel(area.insetBy(dx: -2, dy: -2))
        controls = panel(NSRect(x: x, y: y, width: 448, height: 46))
        super.init()
        border.ignoresMouseEvents = true
        border.hasShadow = false
        border.contentView?.wantsLayer = true
        border.contentView?.layer?.borderWidth = 2
        border.contentView?.layer?.borderColor = WeChatTheme.green.cgColor
        controls.appearance = NSAppearance(named: .darkAqua)
        let bar = controls.contentView!
        bar.wantsLayer = true
        bar.layer?.backgroundColor = WeChatTheme.toolbarBg.cgColor
        bar.layer?.cornerRadius = 10
        status.frame = NSRect(x: 14, y: 13, width: 288, height: 20)
        status.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        status.textColor = .white
        bar.addSubview(status)
        let cancel = NSButton(title: "取消", target: self, action: #selector(discard))
        cancel.frame = NSRect(x: 300, y: 8, width: 70, height: 30)
        bar.addSubview(cancel)
        done.target = self
        done.action = #selector(finish)
        done.isEnabled = false
        done.frame = NSRect(x: 370, y: 8, width: 70, height: 30)
        done.contentTintColor = WeChatTheme.green
        bar.addSubview(done)
        border.orderFrontRegardless()
        controls.orderFrontRegardless()
        worker = Task { @MainActor [weak self] in await self?.capture(rect, screen: screen) }
    }

    @MainActor private func capture(_ rect: NSRect, screen: NSScreen) async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            guard let display = content.displays.first(where: { $0.displayID == id }) else {
                throw CocoaError(.fileReadUnknown)
            }
            let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            guard !own.isEmpty else { throw CocoaError(.fileReadUnknown) }
            let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: rect.minX, y: screen.frame.height - rect.maxY,
                                       width: rect.width, height: rect.height)
            config.width = Int(rect.width * scale)
            config.height = Int(rect.height * scale)
            config.showsCursor = false
            config.capturesAudio = false
            let deadline = ProcessInfo.processInfo.systemUptime + 120
            var sourceApp = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let ownPID = ProcessInfo.processInfo.processIdentifier
            var height = 0
            while !Task.isCancelled {
                guard ProcessInfo.processInfo.systemUptime < deadline, NSScreen.screens.contains(screen),
                      controls.isOnActiveSpace else {
                    status.stringValue = "已停止采集，可完成或取消"
                    break
                }
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                if sourceApp == ownPID { sourceApp = front }
                guard sourceApp == front else {
                    status.stringValue = "前台应用已切换，已停止采集"
                    break
                }
                let frame = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                try Task.checkCancellation()
                guard front == NSWorkspace.shared.frontmostApplication?.processIdentifier else {
                    status.stringValue = "前台应用已切换，已停止采集"
                    break
                }
                let result = await processor.add(frame)
                try Task.checkCancellation()
                switch result {
                case .accepted(let pixels):
                    height = pixels
                    done.isEnabled = true
                    status.stringValue = "\(height) px  ·  请在框内缓慢向下滚动"
                case .unchanged:
                    status.stringValue = "\(height) px  ·  继续下滚或点完成"
                case .unmatched:
                    status.stringValue = "\(height) px  ·  未拼接，请稍微滚回再慢移"
                case .limit:
                    status.stringValue = height > 0 ? "已达上限，点完成保留已拼部分" : "范围太大，请取消后缩小选区"
                    if !finishing { return }
                }
                if finishing { break }
                try await Task.sleep(nanoseconds: 220_000_000)
            }
        } catch {
            guard !Task.isCancelled else { return }
            status.stringValue = done.isEnabled || finishing ? "采集已停止，可保留已拼部分" : "无法采集，请取消并检查录屏权限"
        }
    }

    @objc private func discard() { close(nil) }

    @objc private func finish() {
        guard !finishing else { return }
        finishing = true
        done.isEnabled = false
        status.stringValue = "正在合成长图…"
        // If the loop is still active, take one last sample before rendering.
        let running = worker
        Task { @MainActor [weak self] in
            await running?.value
            if let self, !self.stopped && self.finishing { await self.render() }
        }
    }

    @MainActor private func render() async {
        guard !stopped else { return }
        guard let cg = await processor.result() else {
            status.stringValue = "合成失败，请重试或取消"
            finishing = false
            done.isEnabled = true
            return
        }
        close(NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale)))
    }

    private func close(_ image: NSImage?) {
        guard !stopped else { return }
        stopped = true
        worker?.cancel()
        border.orderOut(nil)
        controls.orderOut(nil)
        completion(image)
    }
}
