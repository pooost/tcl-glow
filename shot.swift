// Silent screenshots to the clipboard. The glow layer is left out, so pictures have the original colours.
import AppKit
import ScreenCaptureKit

enum Shot {
  static var picker: PickWindow?, testFile: String?      // testFile: for --shot-test, so a test never touches the clipboard
  static func take(area: Bool, skip: CGWindowID, fail: @escaping () -> Void) {
    if picker != nil { picker?.end(nil); return }
    guard CGPreflightScreenCaptureAccess() else { CGRequestScreenCaptureAccess(); fail(); return }
    let m = NSEvent.mouseLocation; guard let s = NSScreen.screens.first(where: { NSMouseInRect(m, $0.frame, false) }) ?? NSScreen.main else { return }      // the screen the mouse is on
    Task { @MainActor in do { let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true); guard let d = c.displays.first(where: { $0.displayID == did(s) }) else { fail(); return }
        let f = SCStreamConfiguration(); f.width = Int(s.frame.width * s.backingScaleFactor); f.height = Int(s.frame.height * s.backingScaleFactor); f.showsCursor = false; f.captureResolution = .best
        let im = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingWindows: c.windows.filter { $0.windowID == skip }), configuration: f)
        if area { let w = PickWindow(s, im) { r in picker = nil; if let r, let x = im.cropping(to: r) { copy(x, s.backingScaleFactor) } }; picker = w; w.begin() } else { copy(im, s.backingScaleFactor) } } catch { fail() } } }
  static func copy(_ i: CGImage, _ k: CGFloat) { let r = NSBitmapImageRep(cgImage: i); r.size = NSSize(width: CGFloat(i.width) / k, height: CGFloat(i.height) / k); guard let d = r.representation(using: .png, properties: [:]) else { return }; if let f = testFile { try? d.write(to: URL(fileURLWithPath: f)); return }; let p = NSPasteboard.general; p.clearContents(); p.setData(d, forType: .png) }
}
final class PickWindow: NSWindow { private let done: (CGRect?) -> Void; private let v: PickView; private var over = false
  override var canBecomeKey: Bool { true }
  init(_ s: NSScreen, _ im: CGImage, _ done: @escaping (CGRect?) -> Void) { self.done = done; v = PickView(frame: NSRect(origin: .zero, size: s.frame.size)); super.init(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false); v.image = im; isReleasedWhenClosed = false; animationBehavior = .none; level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1); contentView = v; setFrame(s.frame, display: true)
    v.finish = { [weak self] r in guard let self else { return }; guard let r, r.width >= 3, r.height >= 3 else { self.end(nil); return }; let k = CGFloat(im.width) / s.frame.width; self.end(CGRect(x: r.minX * k, y: (s.frame.height - r.maxY) * k, width: r.width * k, height: r.height * k).integral) } }
  func begin() { NSApp.activate(ignoringOtherApps: true); makeKeyAndOrderFront(nil); makeFirstResponder(v) }
  func end(_ r: CGRect?) { guard !over else { return }; over = true; orderOut(nil); NSApp.hide(nil); done(r) } }
final class PickView: NSView { var image: CGImage?, a: NSPoint?, r = NSRect.zero, finish: (NSRect?) -> Void = { _ in }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
  override func draw(_ d: NSRect) { guard let c = NSGraphicsContext.current?.cgContext, let image else { return }; c.draw(image, in: bounds); c.setFillColor(CGColor(gray: 0, alpha: 0.28)); c.addRect(bounds); if r.width > 0 { c.addRect(r) }; c.fillPath(using: .evenOdd); if r.width > 0 { c.setStrokeColor(CGColor(red: 1, green: 0.18, blue: 0.53, alpha: 1)); c.setLineWidth(1.5); c.stroke(r.insetBy(dx: -1, dy: -1)) } }
  override func mouseDown(with e: NSEvent) { a = convert(e.locationInWindow, from: nil) }
  override func mouseDragged(with e: NSEvent) { guard let a else { return }; let p = convert(e.locationInWindow, from: nil); r = NSRect(x: min(a.x, p.x), y: min(a.y, p.y), width: abs(a.x - p.x), height: abs(a.y - p.y)).intersection(bounds); needsDisplay = true }
  override func mouseUp(with e: NSEvent) { finish(r) }
  override func rightMouseDown(with e: NSEvent) { finish(nil) }
  override func keyDown(with e: NSEvent) { if e.keyCode == 53 { finish(nil) } } }
