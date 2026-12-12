import Cocoa
import SwiftUI

final class MainWindowController: NSWindowController, NSWindowDelegate, ObservableObject {
    static let shared = MainWindowController()
    @Published private(set) var image: NSImage?
    @Published private(set) var pinCount = 0
    @Published private(set) var granted = false
    @Published private(set) var shortcut = HotKeyManager.shared.currentPreset
    @Published private(set) var hotKeyActive = HotKeyManager.shared.isRegistered
    @Published private(set) var launchAtLogin = LaunchAtLoginManager.shared.isEnabled
    @Published var settingsOpen = false
    var settingsChanged: (() -> Void)?

    private init() {
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 474),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
        panel.title = "WeChatShot"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isReleasedWhenClosed = false
        super.init(window: panel)
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: CapturePanel(model: self))
        panel.contentMinSize = NSSize(width: 448, height: 434)
        panel.setContentSize(NSSize(width: 520, height: 474))
        panel.center()
        refreshPermissionStatus()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshPermissionStatus() }
    func refreshPermissionStatus() { granted = ScreenCaptureManager.shared.hasScreenRecordingPermission }
    func refreshLaunchAtLoginState() { launchAtLogin = LaunchAtLoginManager.shared.isEnabled }
    func refreshShortcutSelection() {
        shortcut = HotKeyManager.shared.currentPreset
        hotKeyActive = HotKeyManager.shared.isRegistered
    }
    func updatePinCount(_ count: Int) { pinCount = count }
    func updateWithCapturedImage(_ image: NSImage) { self.image = image }

    func capture(delay: Double) {
        window?.orderOut(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { ScreenshotCoordinator.shared.startScreenshot() }
    }

    func requestAccess() {
        let manager = ScreenCaptureManager.shared
        if !manager.hasScreenRecordingPermission && !manager.requestPermission() {
            manager.openScreenRecordingSettings()
        }
        refreshPermissionStatus()
    }

    func pin(_ image: NSImage) {
        let area = window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let scale = min(1, area.width * 0.7 / image.size.width, area.height * 0.7 / image.size.height)
        let w = image.size.width * scale, h = image.size.height * scale
        PinManager.shared.pin(image: image, screenRect: NSRect(x: area.midX - w/2, y: area.midY - h/2, width: w, height: h))
    }
}

private struct CapturePanel: View {
    @ObservedObject var model: MainWindowController
    @State private var copied = false
    @State private var resetCopy: Task<Void, Never>?
    private let accent = Color(red: 0.01, green: 0.60, blue: 0.36)

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "scissors").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 34, height: 34)
                    .background(accent.gradient, in: RoundedRectangle(cornerRadius: 10))
                Text("WeChatShot").font(.system(size: 21, weight: .bold, design: .rounded))
                Spacer()
                Button { model.settingsOpen = true } label: {
                    Image(systemName: "gearshape").font(.system(size: 17)).frame(width: 32, height: 32)
                }.buttonStyle(.plain).help("设置").accessibilityLabel("设置")
            }
            HStack(spacing: 12) {
                Button { model.capture(delay: 0.12) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "viewfinder").font(.system(size: 20))
                        Text("开始截图").font(.system(size: 15, weight: .semibold))
                        Spacer()
                        if model.hotKeyActive {
                            Text(model.shortcut.shortLabel).font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.white.opacity(0.17), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }.padding(.horizontal, 18).frame(height: 50)
                        .foregroundStyle(.white)
                        .background(LinearGradient(colors: [accent, Color(red: 0, green: 0.47, blue: 0.33)],
                                                   startPoint: .leading, endPoint: .trailing),
                                    in: RoundedRectangle(cornerRadius: 13))
                }.buttonStyle(.plain)
                Button { model.capture(delay: 3) } label: {
                    Label("延时 3 秒", systemImage: "timer")
                        .font(.system(size: 14, weight: .medium)).frame(width: 124, height: 50)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
                }.buttonStyle(.plain)
            }

            VStack(spacing: 10) {
                HStack {
                    Text("最近截图").font(.headline)
                    Spacer()
                    if let rep = model.image?.representations.first {
                        Text("\(String(rep.pixelsWide)) × \(String(rep.pixelsHigh)) px").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor))
                    if let image = model.image {
                        Image(nsImage: image).resizable().scaledToFit().padding(12)
                    } else {
                        VStack(spacing: 9) {
                            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 32, weight: .light))
                                .foregroundStyle(accent).padding(.bottom, 4)
                            Text("拖动框选，按回车复制").font(.headline)
                            Text("截图后可在这里保存、贴图或提取文字").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }.overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary))
                HStack(spacing: 6) {
                    action(copied ? "已复制" : "复制", copied ? "checkmark" : "doc.on.doc") { image in
                        copied = ScreenshotCoordinator.shared.copyImage(image)
                        resetCopy?.cancel()
                        resetCopy = Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            if !Task.isCancelled { copied = false }
                        }
                    }
                    action("保存", "square.and.arrow.down") { ScreenshotCoordinator.shared.canvasDidRequestSave($0) }
                    action("贴图", "pin") { model.pin($0) }
                    action("提取文字", "text.viewfinder") { OCRWindowController.shared.recognizeAndShow(image: $0) }
                    action("翻译", "character.bubble") { TranslationWindowController.shared.translate(image: $0) }
                }
                .disabled(model.image == nil)
                .opacity(model.image == nil ? 0.55 : 1)
            }
            Divider()
            HStack {
                Circle().fill(model.granted ? accent : .orange).frame(width: 7, height: 7)
                if model.granted {
                    Text("截图权限已就绪").foregroundStyle(.secondary)
                } else {
                    Button("授权屏幕录制", action: model.requestAccess).buttonStyle(.link)
                }
                Spacer()
                if model.pinCount > 0 {
                    Button("关闭全部贴图（\(model.pinCount)）") { PinManager.shared.closeAll() }.buttonStyle(.link)
                } else {
                    Label("暂无贴图", systemImage: "pin").foregroundStyle(.secondary)
                }
            }.font(.callout)
        }
        .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 20)
        .frame(minWidth: 448, minHeight: 434)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $model.settingsOpen) { CaptureSettings(model: model) }
    }

    private func action(_ title: String, _ symbol: String, perform: @escaping (NSImage) -> Void) -> some View {
        Button {
            if let image = model.image { perform(image) }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(height: 20)
                Text(title).font(.system(size: 12, weight: .medium))
            }.frame(maxWidth: .infinity).frame(height: 54).contentShape(Rectangle())
        }.buttonStyle(PanelActionStyle())
    }
}

private struct PanelActionStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.secondary.opacity(configuration.isPressed ? 0.2 : hovering ? 0.11 : 0),
                        in: RoundedRectangle(cornerRadius: 10))
            .onHover { hovering = $0 }
    }
}

struct CaptureSettings: View {
    @ObservedObject var model: MainWindowController
    @AppStorage("WindowSnappingEnabled") private var snapping = false
    @AppStorage("ScreenshotMaskAlpha") private var alpha = 0.45
    @AppStorage("EnableAutoTranslate") private var autoTranslate = false
    @AppStorage("TranslationPolicy") private var policy = TranslationPolicy.local

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("设置").font(.title2.bold())
                Spacer()
                Button("完成") { model.settingsOpen = false }.keyboardShortcut(.defaultAction)
            }.padding(18)
            Form {
                Section("截图") {
                    Picker("全局快捷键", selection: Binding(get: { model.shortcut }, set: { HotKeyManager.shared.setPreset($0) })) {
                        ForEach(ShortcutPreset.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    Toggle("自动吸附鼠标下的窗口", isOn: $snapping)
                    Picker("选区外蒙层", selection: $alpha) {
                        ForEach(AppSettings.maskLevels, id: \.alpha) { Text($0.name).tag($0.alpha) }
                    }
                    Toggle("登录时启动", isOn: Binding(get: { model.launchAtLogin }, set: { LaunchAtLoginManager.shared.setEnabled($0) }))
                }
                Section {
                    Toggle("复制截图后自动翻译", isOn: $autoTranslate)
                    Picker("翻译方式", selection: $policy) {
                        ForEach(TranslationPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text(policy == .local ? "仅在 Mac 上识别和翻译。缺少语言包时会提示，文字不会发送到在线服务。" :
                            "本机翻译不可用时，\(policy == .ask ? "经你逐次确认后" : "将自动")把识别文字发送给 MyMemory，失败时再发送给 Google。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } header: { Text("翻译与隐私") }
            }.formStyle(.grouped)
        }
        .frame(width: 432, height: 482)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: snapping) { model.settingsChanged?() }
        .onChange(of: autoTranslate) { model.settingsChanged?() }
    }
}
