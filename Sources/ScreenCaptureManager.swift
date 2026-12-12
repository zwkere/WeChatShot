import Cocoa
import CoreImage
import ScreenCaptureKit

final class ScreenCaptureManager {
    static let shared = ScreenCaptureManager()
    private lazy var ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private init() {}

    /// Check if Screen Recording permission is currently granted
    var hasScreenRecordingPermission: Bool {
        return CGPreflightScreenCaptureAccess()
    }

    /// Request Screen Recording permission from macOS
    @discardableResult
    func requestPermission() -> Bool {
        return CGRequestScreenCaptureAccess()
    }

    /// Open macOS System Settings -> Privacy & Security -> Screen Recording
    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Enumerate all visible on-screen windows (excluding desktop elements & our own app)
    /// Converted to target screen local coordinates (bottom-left origin relative to screen.frame)
    func detectOnScreenWindows(for screen: NSScreen) -> [DetectedWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let infoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        // Primary screen height is used by Quartz (CGWindow) for top-left coordinate origin
        let primaryScreenHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let myPID = ProcessInfo.processInfo.processIdentifier
        var results: [DetectedWindow] = []

        for info in infoList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != myPID else { continue }

            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            // Normal application windows are on layer 0
            if layer != 0 { continue }

            let alpha = info[kCGWindowAlpha as String] as? CGFloat ?? 1.0
            if alpha < 0.05 { continue }

            guard let boundsDict = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let qX = boundsDict["X"],
                  let qY = boundsDict["Y"],
                  let qW = boundsDict["Width"],
                  let qH = boundsDict["Height"],
                  qW >= 24, qH >= 24 else {
                continue
            }

            // Convert from Quartz global coordinates (top-left of primary screen)
            // to AppKit global coordinates (bottom-left of primary screen)
            let appKitGlobalY = primaryScreenHeight - qY - qH
            let globalRect = NSRect(x: qX, y: appKitGlobalY, width: qW, height: qH)

            // Intersect with target screen frame
            let clippedGlobal = globalRect.intersection(screen.frame)
            guard !clippedGlobal.isNull && clippedGlobal.width >= 20 && clippedGlobal.height >= 20 else {
                continue
            }

            // Convert to local coordinates of the overlay window on `screen`
            let localRect = NSRect(
                x: clippedGlobal.origin.x - screen.frame.origin.x,
                y: clippedGlobal.origin.y - screen.frame.origin.y,
                width: clippedGlobal.width,
                height: clippedGlobal.height
            )

            let windowID = info[kCGWindowNumber as String] as? CGWindowID ?? 0
            let ownerName = info[kCGWindowOwnerName as String] as? String ?? ""
            let title = info[kCGWindowName as String] as? String ?? ""

            results.append(DetectedWindow(
                windowID: windowID,
                ownerName: ownerName,
                title: title,
                frame: localRect
            ))
        }

        // Also add the full screen itself as the last fallback window
        let fullScreenLocal = NSRect(origin: .zero, size: screen.frame.size)
        results.append(DetectedWindow(
            windowID: 0,
            ownerName: "Screen",
            title: "全屏",
            frame: fullScreenLocal
        ))

        return results
    }

    /// Capture full screen image for the specified NSScreen
    func captureScreen(_ screen: NSScreen, completion: @escaping (NSImage?, CGImage?) -> Void) {
        guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
            completion(nil, nil)
            return
        }

        let frame = screen.frame
        let scaleFactor = screen.backingScaleFactor
        let primaryHeight = NSScreen.screens.first?.frame.height ?? frame.height
        // Use ScreenCaptureKit first for high-performance Retina capture
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            guard let self = self else { return }

            if let content = content,
               let scDisplay = content.displays.first(where: { $0.displayID == displayID }) {
                let currentPID = ProcessInfo.processInfo.processIdentifier
                let excludedApps = content.applications.filter { $0.processID == currentPID }
                let filter = SCContentFilter(display: scDisplay, excludingApplications: excludedApps, exceptingWindows: [])

                let config = SCStreamConfiguration()
                config.width = Int(frame.width * scaleFactor)
                config.height = Int(frame.height * scaleFactor)
                config.showsCursor = false
                config.capturesAudio = false

                SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { cgImage, scError in
                    if let cgImage = cgImage {
                        let nsImage = NSImage(cgImage: cgImage, size: frame.size)
                        DispatchQueue.main.async {
                            completion(nsImage, cgImage)
                        }
                    } else {
                        self.captureViaScreencaptureCLI(frame: frame, primaryHeight: primaryHeight, completion: completion)
                    }
                }
            } else {
                self.captureViaScreencaptureCLI(frame: frame, primaryHeight: primaryHeight, completion: completion)
            }
        }
    }

    /// Fallback capture using /usr/sbin/screencapture -x (silent)
    private func captureViaScreencaptureCLI(frame: NSRect, primaryHeight: CGFloat, completion: @escaping (NSImage?, CGImage?) -> Void) {
        DispatchQueue.global(qos: .userInteractive).async {
            let tempPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("wechatshot_temp_\(UUID().uuidString).png")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            // -x: no sound, -R: rect
            let qX = Int(frame.origin.x)
            let qY = Int(primaryHeight - frame.origin.y - frame.height)
            let qW = Int(frame.width)
            let qH = Int(frame.height)
            process.arguments = ["-x", "-R\(qX),\(qY),\(qW),\(qH)", tempPath]

            do {
                try process.run()
                process.waitUntilExit()
                if FileManager.default.fileExists(atPath: tempPath),
                   let data = try? Data(contentsOf: URL(fileURLWithPath: tempPath)),
                   let bitmap = NSBitmapImageRep(data: data),
                   let cgImage = bitmap.cgImage {
                    try? FileManager.default.removeItem(atPath: tempPath)
                    let nsImage = NSImage(cgImage: cgImage, size: frame.size)
                    DispatchQueue.main.async {
                        completion(nsImage, cgImage)
                    }
                    return
                }
            } catch {
                // Report failure to the coordinator below.
            }
            try? FileManager.default.removeItem(atPath: tempPath)

            DispatchQueue.main.async { completion(nil, nil) }
        }
    }

    /// Generate a pixelated mosaic image from the source CGImage for the Mosaic brush tool
    func createMosaicImage(from cgImage: CGImage, screenSize: NSSize, pixelScale: CGFloat = 18.0) -> NSImage? {
        let ciImage = CIImage(cgImage: cgImage)
        guard let filter = CIFilter(name: "CIPixellate") else { return nil }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(pixelScale, forKey: kCIInputScaleKey)
        filter.setValue(CIVector(x: ciImage.extent.midX, y: ciImage.extent.midY), forKey: kCIInputCenterKey)

        guard let output = filter.outputImage?.cropped(to: ciImage.extent),
              let outCG = ciContext.createCGImage(output, from: ciImage.extent) else {
            return nil
        }
        return NSImage(cgImage: outCG, size: screenSize)
    }
}
