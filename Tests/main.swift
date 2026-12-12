import Cocoa
import SwiftUI

// Independent, in-memory AppKit canvas. No real screen, pasteboard or network access.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
let ctx = CGContext(data: nil, width: 2400, height: 1600, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let colors = [NSColor.systemIndigo.cgColor, NSColor.systemTeal.cgColor] as CFArray
ctx.drawLinearGradient(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!,
                       start: .zero, end: CGPoint(x: 2400, y: 1600), options: [])
let image = ctx.makeImage()!
let ns = NSImage(cgImage: image, size: frame.size)
let canvas = ScreenshotCanvasView(frame: frame, screenImage: ns, screenCGImage: image, detectedWindows: [])
let win = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
win.contentView = canvas
win.makeFirstResponder(canvas)
let tb = canvas.subviews.compactMap { $0 as? WeChatToolbarContainerView }.first!
var count = 0
func check(_ condition: Bool, _ message: String) {
    guard condition else { print("FAILED \(message)"); exit(1) }
    count += 1
    print("✓ \(message)")
}

func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                       windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
}
func drag(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
    canvas.mouseDown(with: mouse(.leftMouseDown, x, y))
    canvas.mouseDragged(with: mouse(.leftMouseDragged, x2, y2))
    canvas.mouseUp(with: mouse(.leftMouseUp, x2, y2))
}
func clickToolbar(_ x: CGFloat) {
    tb.mouseDown(with: mouse(.leftMouseDown, tb.frame.minX + x, tb.frame.minY + 20))
}
func key(_ code: UInt16, _ text: String, _ modifiers: NSEvent.ModifierFlags = []) {
    canvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
        timestamp: 0, windowNumber: win.windowNumber, context: nil, characters: text,
        charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
}
func png() throws -> Data { try ScreenshotCoordinator.encodePNG(canvas.renderSelectedImage()!) }

drag(10, 10, 1190, 790)
check(canvas.isSelectionLocked, "框选锁定")
check(canvas.hitTest(NSPoint(x: tb.frame.midX, y: tb.frame.maxY-8)) === canvas, "空白区域不拦截画布")
check(canvas.hitTest(NSPoint(x: tb.frame.midX, y: tb.frame.minY+22)) === tb, "主工具栏可以点击")
let data = try png()
let rep = NSBitmapImageRep(data: data)!
let dims = canvas.exportDimensions(for: canvas.selectionRect)
check(rep.pixelsWide == dims.0 && rep.pixelsHigh == dims.1, "尺寸提示与 PNG 一致")
clickToolbar(58)
check(tb.selectedTool == .rectangle, "矩形工具")
drag(120, 200, 400, 450)
let marked = try png()
check(marked != data && canvas.annotations.count == 1, "标注写入 PNG")
key(9, "v")
drag(120, 300, 120, 300)
check(try png() == marked, "选中轮廓不进入导出图")
drag(120, 300, 160, 320)
check(canvas.annotations.first?.startPoint == NSPoint(x: 160, y: 220), "拖动已有标注")
key(6, "z", .command)
check(try png() == marked && tb.canRedo, "按手势撤销")
key(6, "Z", [.command, .shift])
check(canvas.annotations.first?.startPoint.x == 160, "快捷键重做")
drag(160, 300, 160, 300)
canvas.toolbarDidSelectSize(.large)
canvas.toolbarDidSelectColor(.purple)
check(canvas.annotations.first?.size == .large && canvas.annotations.first?.color == .purple, "调整标注大小和颜色")
key(51, "")
check(canvas.annotations.isEmpty && tb.canUndo, "Delete 删除选中标注")
clickToolbar(304)
check(canvas.annotations.count == 1 && tb.canRedo, "工具栏撤销删除")
clickToolbar(334)
check(canvas.annotations.isEmpty, "工具栏重做")
canvas.toolbarDidClickUndo()
clickToolbar(92)
drag(220, 180, 480, 380)
check(!tb.canRedo && canvas.annotations.last?.tool == .ellipse, "新操作清空重做历史")
for tool in [AnnotationTool.arrow, .brush, .mosaic] {
    tb.selectedTool = tool
    canvas.toolbarDidSelectTool(tool)
    drag(200, 250, 250, 300)
    key(9, "v")
    drag(225, 275, 255, 315)
    check(canvas.annotations.last?.startPoint == NSPoint(x: 230, y: 290), "\(tool.title)选中与拖动")
    _ = try png()
}
tb.selectedTool = .text
canvas.toolbarDidSelectTool(.text)
canvas.mouseDown(with: mouse(.leftMouseDown, 280, 530))
let field = canvas.subviews.compactMap { $0 as? NSTextField }.first!
field.stringValue = "文本"
_ = try png()
key(9, "v")
let pt = canvas.annotations.last!.startPoint
canvas.mouseDown(with: mouse(.leftMouseDown, pt.x + 4, pt.y + 4, clicks: 2))
let edit = canvas.subviews.compactMap { $0 as? NSTextField }.first!
check(edit.stringValue == "文本", "双击回填文字")
edit.stringValue = "新内容"
_ = try png()
check(canvas.annotations.last?.text == "新内容", "原位更新文字")
canvas.toolbarDidClickUndo()
check(canvas.annotations.last?.text == "文本", "文字编辑可撤销")
check(TranslationPolicy.current == .local, "独立测试进程默认仅本地翻译")

let beforeNumbers = try png()
clickToolbar(262)
check(tb.selectedTool == .number, "点击编号工具")
for x in [600, 740, 880] { drag(CGFloat(x), 480, CGFloat(x), 480) }
func numbers() -> [String] { canvas.annotations.filter { $0.tool == .number }.map(\.text) }
check(try numbers() == ["1","2","3"] && png() != beforeNumbers, "连续编号并导出")
key(9, "v")
drag(740, 480, 740, 480)
key(51, "")
check(numbers() == ["1","2"] && canvas.annotations.last!.startPoint.x == 880, "删除后自动重排")
canvas.toolbarDidClickUndo()
check(numbers() == ["1","2","3"], "撤销恢复编号")
canvas.toolbarDidClickRedo()
key(45, "n")
drag(1188, 489, 1188, 489)
check(numbers() == ["1","2","3"] && canvas.annotations.last!.editBounds.maxX <= 1190, "重做后继续编号，边缘不截断")
key(9, "v")
drag(600, 480, 660, 410)
check(canvas.annotations.filter { $0.tool == .number }.first?.startPoint.x == 660, "拖动编号")

let pageWidth = 320, pageHeight = 1800
func page(_ period: Int) -> CGImage {
    let c = CGContext(data: nil, width: pageWidth, height: pageHeight, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(gray: 1, alpha: 1)
    c.fill(CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight))
    for i in 0..<90 {
        let k = i % period
        c.setFillColor(gray: CGFloat(k * 13 % 31) / 50, alpha: 1)
        for j in 0..<6 {
            c.fill(CGRect(x: j * 49 + 8, y: i * 20 + 3, width: 6 + (k * (j + 7)) % 38, height: 12))
        }
    }
    return c.makeImage()!
}
let source = page(90)
func slice(_ y: Int, from img: CGImage = source) -> CGImage {
    img.cropping(to: CGRect(x: 0, y: y, width: pageWidth, height: 500))!
}
var stitch = ScrollStitcher()
check(stitch.append(slice(0)) == .accepted(500), "长截图首帧")
check(stitch.append(slice(0)) == .unchanged, "静止画面不重复拼接")
check(stitch.append(slice(147)) == .accepted(647), "非整行滚动")
check(stitch.append(slice(1100)) == .unmatched && stitch.height == 647, "过快滚动拒绝错拼")
check(stitch.append(slice(0)) == .unmatched, "逆向滚动不追加")
check(stitch.append(slice(355)) == .accepted(855), "滚回重叠区后恢复")
check(stitch.append(slice(356)) == .accepted(856), "单像素位移")
func pixels(_ img: CGImage) -> Data {
    let w = img.width, h = img.height
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4*w,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return Data(bytes: c.data!, count: w*h*4)
}
let joined = stitch.output()!
check(pixels(joined) == pixels(source.cropping(to: CGRect(x: 0, y: 0, width: pageWidth, height: 856))!), "长图与原图逐像素一致")
var ambiguous = ScrollStitcher()
let repetitive = page(3)
_ = ambiguous.append(slice(0, from: repetitive))
check(ambiguous.append(slice(30, from: repetitive)) == .unmatched, "重复段落无法唯一对齐时拒绝拼接")

let lineView = OCRSelectionView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
win.contentView?.addSubview(lineView)
lineView.image = ns
lineView.lines = OCRLine.readingOrder([
    OCRLine(text: "下行", rect: CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.1)),
    OCRLine(text: "右", rect: CGRect(x: 0.6, y: 0.71, width: 0.2, height: 0.1)),
    OCRLine(text: "左", rect: CGRect(x: 0.1, y: 0.7, width: 0.2, height: 0.1))
])
var copied = ""
lineView.onSelection = { copied = $0 }
lineView.mouseDown(with: mouse(.leftMouseDown, 120, 405))
lineView.mouseUp(with: mouse(.leftMouseUp, 120, 405))
check(copied == "左", "图上单击按行选字，正确处理上下留白")
lineView.mouseDown(with: mouse(.leftMouseDown, 495, 425))
lineView.mouseDragged(with: mouse(.leftMouseDragged, 120, 190))
lineView.mouseUp(with: mouse(.leftMouseUp, 120, 190))
check(copied == "左\n右\n下行", "反向框选多行按阅读顺序输出")
lineView.mouseDown(with: mouse(.leftMouseDown, 50, 570))
lineView.mouseUp(with: mouse(.leftMouseUp, 50, 570))
check(copied.isEmpty, "留白区域不产生文本")
lineView.removeFromSuperview()

let textSample = NSImage(size: CGSize(width: 720, height: 420))
textSample.lockFocus()
NSColor.white.setFill()
NSRect(origin: .zero, size: textSample.size).fill()
for (i, text) in ["WeChatShot 12345", "Select this line", "中文识别测试"].enumerated() {
    (text as NSString).draw(at: NSPoint(x: 54, y: 300 - 104*i), withAttributes: [
        .font: NSFont.systemFont(ofSize: 42, weight: .medium), .foregroundColor: NSColor.black
    ])
}
textSample.unlockFocus()
let ocr = OCRWindowController.shared
let ocrContent = ocr.window!.contentView!
ocr.recognize(image: textSample)
let resultView = ocrContent.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? OCRSelectionView }.first!
let until = Date().addingTimeInterval(120)
Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
    if !resultView.lines.isEmpty || Date() > until {
        timer.invalidate()
        app.stop(nil)
        app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
    }
}
app.run()
check(resultView.lines.count >= 3 && resultView.lines.first?.text.contains("12345") == true, "Vision 实际识别中英文样图并保留行位置")
check(resultView.imageRect.height > 300 && resultView.visibleRect.contains(resultView.imageRect), "OCR 横图适配预览窗口")

let sampleLines = resultView.lines
var selectedText = ""
resultView.onSelection = { selectedText = $0 }
func selectSample(_ fraction: CGFloat) {
    let imageRect = resultView.imageRect
    let pt = resultView.convert(NSPoint(x: imageRect.minX + imageRect.width * 0.2,
                                         y: imageRect.minY + imageRect.height * fraction), to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [], timestamp: 0,
            windowNumber: ocr.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        if type == .leftMouseDown { resultView.mouseDown(with: event) } else { resultView.mouseUp(with: event) }
    }
}
selectSample(0.22)
check(selectedText.contains("12345"), "实际预览中点按第一行英文")
selectSample(0.71)
check(selectedText.contains("中文"), "实际预览中点按最后一行中文")
let ocrPage = NSImage(cgImage: source, size: NSSize(width: pageWidth, height: pageHeight))
let scrollPreview = resultView.enclosingScrollView!
resultView.image = ocrPage
scrollPreview.tile()
check(resultView.frame.height > 3000 && resultView.visibleRect.minY < 1, "OCR 长图按宽度显示，从顶部开始")
resultView.image = textSample
scrollPreview.tile()
resultView.lines = sampleLines
if CommandLine.arguments.count > 1 {
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    func preview(_ v: NSView, _ name: String) throws {
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        v.layoutSubtreeIfNeeded()
        let bitmap = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name + ".png"))
    }
    clickToolbar(58)
    try preview(ocrContent, "ocr")
    try preview(tb, "tools")
    try png().write(to: dir.appendingPathComponent("numbers.png"))
    let panel = MainWindowController.shared
    let view = panel.window!.contentView!
    panel.window?.appearance = NSAppearance(named: .aqua)
    try preview(view, "empty")
    panel.updateWithCapturedImage(canvas.renderSelectedImage()!)
    panel.window?.setContentSize(NSSize(width: 448, height: 434))
    try preview(view, "panel")
    panel.window?.appearance = NSAppearance(named: .darkAqua)
    try preview(view, "dark")
    let settings = NSHostingView(rootView: CaptureSettings(model: panel))
    let prefs = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 432, height: 482), styleMask: [.titled], backing: .buffered, defer: false)
    prefs.contentView = settings
    try preview(settings, "settings")
}
print("\(count) checks passed")
