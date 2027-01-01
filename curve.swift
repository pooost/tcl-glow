// Brightness without screen recording: nothing is filmed and nothing covers the picture, so protected video (Netflix, Apple TV) keeps working and no permission is needed.
// The screen's own transfer curve is raised instead, one curve each for red, green and blue. A tiny HDR dot makes macOS open up the extra brightness first.
// A curve only knows one pixel's own value, so highlights that look at their surroundings, sharpness, saturation and the AI still need recording.
import AppKit

final class Curve {
  private var id = CGDirectDisplayID(0), base = [[CGGammaValue]](), mine = [[CGGammaValue]](), dot: NSWindow?
  var on: Bool { id != 0 }
  // 256 steps on purpose: macOS keeps values above white in a 256-step curve, but cuts them off in a 1024-step one
  static func read(_ d: CGDirectDisplayID) -> [[CGGammaValue]] { let c = UInt32(256); var r = [CGGammaValue](repeating: 0, count: Int(c)), g = r, b = r, n = UInt32(0); guard CGGetDisplayTransferByTable(d, c, &r, &g, &b, &n) == .success, n > 1 else { return [] }; return [r, g, b].map { Array($0.prefix(Int(n))) } }
  func start(_ s: NSScreen) -> Bool { stop(); let d = did(s), t = Curve.read(d); guard t.count == 3 else { return false }; base = t; id = d
    if head(s).max > 1 { let w = overlay(NSRect(x: s.frame.minX, y: s.frame.minY, width: 1, height: 1), NSWindow.Level.screenSaver.rawValue), l = picture(w)
      if let o = IOSurface(properties: [.width: 2, .height: 2, .bytesPerElement: 8, .pixelFormat: kCVPixelFormatType_64RGBAHalf]) { o.lock(options: [], seed: nil); for y in 0..<2 { let p = o.baseAddress.advanced(by: y * o.bytesPerRow).assumingMemoryBound(to: Float16.self); for x in 0..<2 { for c in 0..<3 { p[x * 4 + c] = Float16(min(head(s).max, 8)) }; p[x * 4 + 3] = 1 } }; o.unlock(options: [], seed: nil); if let c = P3L.copyPropertyList() { IOSurfaceSetValue(unsafeBitCast(o, to: IOSurfaceRef.self), kIOSurfaceColorSpace, c) }; l.contents = o }
      w.orderFrontRegardless(); Pin.window(w); dot = w }
    return true }
  func stop() { dot?.orderOut(nil); dot = nil; if id != 0, base.count == 3 { put(base) }; id = 0; base = []; mine = [] }
  private func put(_ t: [[CGGammaValue]]) { CGSetDisplayTransferByTable(id, UInt32(t[0].count), t[0], t[1], t[2]) }
  // the same steps as the shader, worked out for every grey level
  static func table(_ u: U, _ base: [[CGGammaValue]]) -> [[CGGammaValue]] { let n = base[0].count; var out = base
    for i in 0..<n { let e = Float(i) / Float(n - 1), y: Float = e <= 0.04045 ? e / 12.92 : pow((e + 0.055) / 1.055, 2.4); var k = u.gain
      if u.boost > 0 { k = u.gain / (1 + (u.gain / u.room - 1) * y) }
      if u.contrast != 0 { k *= min(2, max(0.25, pow(max(y, 1e-4) / 0.18, u.contrast))) }
      if u.shadow > 0 { k *= 1 + u.shadow * 1.5 * exp(-y * 14) }
      if u.black > 0 { k *= y / (y + u.black * 0.012 * exp(-y * 25) + 1e-6) }
      let warm: [Float] = u.warm > 0 ? [1, 1 - 0.10 * u.warm, 1 - 0.32 * u.warm] : [1 + 0.18 * u.warm, 1 + 0.06 * u.warm, 1], g = [u.gr, u.gg, u.gb], p = [u.er, u.eg, u.eb]
      var c = (0..<3).map { j -> Float in let v = y * k * warm[j]; return v * g[j] * pow(min(1, max(1e-4, v)), p[j]) }
      let top = max(c[0], max(c[1], c[2])), knee = u.room * 0.85; var f: Float = 1
      if u.boost > 0 || u.room < 1.02 { if top > u.room { f = u.room / top } } else if top > knee { f = (knee + (u.room - knee) * (1 - exp(-(top - knee) / (u.room - knee)))) / top }
      for j in 0..<3 { c[j] *= f; let v: Float = c[j] <= 0.0031308 ? c[j] * 12.92 : 1.055 * pow(c[j], 1 / 2.4) - 0.055
        // the monitor's own calibration stays underneath
        if v >= 1 { out[j][i] = base[j][n - 1] * v } else { let q = v * Float(n - 1), a = min(n - 2, Int(q)), m = q - Float(a); out[j][i] = base[j][a] * (1 - m) + base[j][a + 1] * m } } }
    for j in 0..<3 { for i in 1..<n where out[j][i] < out[j][i - 1] { out[j][i] = out[j][i - 1] } }; return out }
  func apply(_ u: U) { guard id != 0 else { return }; mine = Curve.table(u, base); put(mine) }
  // macOS puts its own curve back after sleep or a colour profile change
  func hold() { guard id != 0, mine.count == 3 else { return }; let now = Curve.read(id); guard now.count == 3, now[0].count == mine[0].count else { return }; let n = mine[0].count; if [n / 4, n / 2, n - 1].contains(where: { i in (0..<3).contains { abs(now[$0][i] - mine[$0][i]) > 0.01 } }) { put(mine) } }
}
