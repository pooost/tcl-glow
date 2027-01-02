// TCL Glow: brighter normal content + HDR highlights for the TCL 27C3A Pro, on Apple Silicon.
// Capture -> Metal shader -> overlay. One gain for all three channels, so hue and saturation are kept. Light = brightness only, Enhanced = everything.
// With recording switched off the screen's own curve does the work instead (curve.swift).
// (A multiplying layer would be cheaper, but macOS shows it as solid white while switching desktops. Don't bring it back.)
import AppKit
import Carbon.HIToolbox
import Metal
import QuartzCore
import ScreenCaptureKit
import SwiftUI
import Vision

let SHADER = """
#include <metal_stdlib>
using namespace metal;
struct U { float gain, high, room, sharp, from, size, black, contrast, shadow, sat, warm, split, gr, gg, gb, er, eg, eb, boost; };
struct V { float4 p [[position]]; float2 uv; };
vertex V vs(uint i [[vertex_id]]) { float2 q = float2((i << 1) & 2, i & 2); V o; o.p = float4(q * 2 - 1, 0, 1); o.uv = float2(q.x, 1 - q.y); return o; }
// the capture arrives PQ-coded, the only format that keeps values above normal white. 1.0 here = normal white (100 in PQ terms)
static float3 lin(float3 e) { float3 p = pow(clamp(e, 0.0, 1.0), 1 / 78.84375); return pow(max(p - .8359375, 0.0) / (18.8515625 - 18.6875 * p), 1 / .1593017578125) * 100; }
static float lum(float3 c) { return dot(c, float3(0.2290, 0.6917, 0.0793)); }   // Display P3 luminance
fragment float4 fs(V in [[stage_in]], texture2d<float> t [[texture(0)]], texture2d<float> m [[texture(1)]], constant U &u [[buffer(0)]]) {
  constexpr sampler s(filter::nearest, address::clamp_to_edge), l(filter::linear, mip_filter::linear, address::clamp_to_edge);
  float3 c = lin(t.sample(s, in.uv).rgb);
  if (in.uv.x < u.split) return float4(u.split - in.uv.x < .0006 ? float3(1, .25, .6) : min(c, u.room), 1);   // before / after: the left side is untouched
  float k = u.gain;
  // super bright: dark and middle tones get the full boost, white lands exactly on the panel limit, and everything in between stays in order instead of clipping
  if (u.boost > 0) { float m0 = max(c.r, max(c.g, c.b)); k = m0 > 1 ? u.room / m0 : u.gain / (1 + (u.gain / u.room - 1) * m0); }
  if (u.sharp > 0) {                                   // contrast-limited sharpening on brightness only: one factor for r, g and b
    float a = lum(lin(t.sample(s, in.uv, int2(0, -1)).rgb)), b = lum(lin(t.sample(s, in.uv, int2(0, 1)).rgb)), d = lum(lin(t.sample(s, in.uv, int2(-1, 0)).rgb)), e = lum(lin(t.sample(s, in.uv, int2(1, 0)).rgb)), y = lum(c);
    float lo = min(y, min(min(a, b), min(d, e))), hi = max(y, max(max(a, b), max(d, e)));
    float n = clamp(y + (y - (a + b + d + e) * .25) * u.sharp, lo, hi); k *= y > 1e-4 ? n / y : 1;
  }
  // tone: every step is one factor for r, g and b, so it changes light but never hue
  { float y = lum(c);
    if (u.contrast != 0) k *= clamp(pow(max(min(y, 1.0), 1e-4) / .18, u.contrast), .25, 2.0);
    if (u.shadow > 0) k *= 1 + u.shadow * 1.5 * exp(-y * 14);
    if (u.black > 0) { float b = u.black * .012; k *= y / (y + b * exp(-y * 25)+ 1e-6); } }      // near-blacks go towards true black, which lets the monitor's own zones dim
  if (u.high > 0) {                                    // small bright things glow; big white areas (pages, windows) stay at the base brightness
    float2 r = 48.0 * u.size / float2(t.get_width(), t.get_height()); float around = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) around += min(lum(m.sample(l, in.uv + r * float2(x, y), level(4 + u.size)).rgb), 1.0);
    around /= 9; float top = max(c.r, max(c.g, c.b)), w = smoothstep(u.from, 1.0, min(top, 1.0)) * (1 - smoothstep(.15, .6, around));
    k *= mix(1.0, max(1.0, u.room / u.gain), w * u.high);
  }
  c *= k;
  if (u.sat != 1) c = max(mix(float3(lum(c)), c, u.sat), 0.0);
  if (u.warm != 0) { float3 w = u.warm > 0 ? float3(1, 1 - .10 * u.warm, 1 - .32 * u.warm) : float3(1 + .18 * u.warm, 1 + .06 * u.warm, 1); c *= w; }
  { float3 x = clamp(c, 1e-4, 1.0); c *= float3(u.gr, u.gg, u.gb) * pow(x, float3(u.er, u.eg, u.eb)); }        // phone match: evens out the monitor's own tint
  float top = max(c.r, max(c.g, c.b)), knee = u.room * .85;    // near the panel limit: ease down all channels together, never clip one colour
  if (u.boost > 0 || u.room < 1.02) { if (top > u.room) c *= u.room / top; }      // no headroom: leave white alone
  else if (top > knee) { float o = knee + (u.room - knee) * (1 - exp(-(top - knee) / (u.room - knee))); c *= o / top; }
  return float4(c, 1);
}
"""
struct U { var gain: Float, high: Float, room: Float, sharp: Float, from: Float = 0.55, size: Float = 1, black: Float = 0, contrast: Float = 0, shadow: Float = 0, sat: Float = 1, warm: Float = 0, split: Float = 0, gr: Float = 1, gg: Float = 1, gb: Float = 1, er: Float = 0, eg: Float = 0, eb: Float = 0, boost: Float = 0 }
extension U: Equatable {}
struct Params: Codable, Equatable { var gain = 1.6, high = 0.7, from = 0.55, size = 1.0, peak = 1.0, black = 0.0, shadow = 0.0, contrast = 0.0, sharp = 0.0, sat = 1.0, warm = 0.0, ai = false, aiAmount = 1.0, boost: Double? = nil      // boost: nil = off, 0...1 = super bright
  static let safe = 0.35 }
let PRESETS: [(String, String, Params)] = [
  ("Accurate", "exact colour, just brighter", Params(high: 0)),
  ("HDR", "exact colour + glowing highlights", Params()),
  ("Movie", "deep blacks, strong highlights", Params(gain: 1.35, high: 0.9, from: 0.5, black: 0.5, contrast: 0.05)),
  ("Game", "see into shadows, punchy", Params(gain: 1.8, high: 0.8, shadow: 0.35, sharp: 0.25, sat: 1.06)),
  ("Photo", "gentle, colour untouched", Params(gain: 1.5, high: 0.4, from: 0.7)),
  ("Reading", "calm white pages", Params(gain: 1.1, high: 0, warm: 0.15)),
  ("Night", "dim and warm", Params(gain: 1.0, high: 0.2, peak: 0.5, warm: 0.6)),
  ("Max", "everything the monitor allows", Params(gain: 2.2, high: 1, from: 0.45, black: 0.3, sharp: 0.15))]
let P3L = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!, dev = MTLCreateSystemDefaultDevice()!, queue = dev.makeCommandQueue()!
func did(_ s: NSScreen) -> CGDirectDisplayID { s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID }
func overlay(_ r: NSRect, _ level: Int) -> NSWindow {
  let w = NSWindow(contentRect: r, styleMask: .borderless, backing: .buffered, defer: false); w.level = NSWindow.Level(rawValue: level); w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false; w.hasShadow = false; w.isOpaque = false; w.backgroundColor = .clear
  w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]; w.animationBehavior = .none; w.setFrame(r, display: false); return w }
func picture(_ w: NSWindow) -> CALayer {
  let l = CALayer(); l.contentsGravity = .resize; l.isOpaque = true; if #available(macOS 26, *) { l.preferredDynamicRange = .high; l.contentsHeadroom = 16 } else { l.wantsExtendedDynamicRangeContent = true }
  let v = NSView(frame: NSRect(origin: .zero, size: w.frame.size)); v.wantsLayer = true; l.frame = v.bounds; v.layer!.addSublayer(l); w.contentView = v; return l }

// The overlay must not belong to any desktop: macOS slides desktop windows along and stops taking new pictures from them for about a second, so the old page got stuck on screen.
// A private space above the desktops stays put. These calls are not public, so they are looked up by name; if one is missing the overlay is an ordinary window again
enum Pin { typealias A = @convention(c) () -> Int32; typealias B = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64; typealias C = @convention(c) (Int32, UInt64, Int32) -> Void; typealias D = @convention(c) (Int32, CFArray) -> Void; typealias E = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32
  private static let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY); private static func f<T>(_ n: String, _ t: T.Type) -> T? { dlsym(lib, n).map { unsafeBitCast($0, to: t) } }
  private static let home: (Int32, UInt64, E)? = { guard let a = f("SLSMainConnectionID", A.self), let b = f("SLSSpaceCreate", B.self), let c = f("SLSSpaceSetAbsoluteLevel", C.self), let d = f("SLSShowSpaces", D.self), let e = f("SLSSpaceAddWindowsAndRemoveFromSpaces", E.self) else { return nil }; let me = a(), s = b(me, 1, nil); guard s != 0 else { return nil }; c(me, s, 100); d(me, [s] as CFArray); return (me, s, e) }()
  static func window(_ w: NSWindow) { if let h = home { _ = h.2(h.0, h.1, [w.windowNumber] as CFArray, 7) } } }
enum Mode: String { case off, light, enhanced }
final class Glow: NSObject, SCStreamOutput, SCStreamDelegate {
  static let calm = [1.0, 1.0, 0.0, 0.0, 0.0]      // what the AI moves: brightness x, highlights x, blacks +, shadows +, contrast +
  let curve = Curve(); var rec = true      // rec off = nothing is filmed
  private(set) var film = false      // is this screen being filmed right now? Never on a screen without HDR: there is no light to add there, so filming would only cost power
  static let plain = "no HDR on this screen, so it can't go brighter. Light version: nothing is filmed"
  var mode = Mode.off, p = Params(), cal = Cal(), split = 0.0, aiSays = "", ai = Glow.calm, aiHold = false, room = 1.0, note = "", changed: () -> Void = {}
  static let ask = "allow Screen Recording and reopen me, or switch recording off"; private var win: NSWindow?, layer: CALayer?, size = CGSize.zero, pool = [(MTLTexture, IOSurface)](), again = false, stream: SCStream?, pipe: MTLRenderPipelineState?, cache: CVMetalTextureCache?, mips: MTLTexture?, gen = 0
  private let work = DispatchQueue(label: "glow.render", qos: .userInteractive), lock = NSLock(); private var u = U(gain: 1, high: 0, room: 1, sharp: 0), beat = CACurrentMediaTime(), shown = false
  private(set) var frames = 0, gpu = 0.0
  var id: CGWindowID { CGWindowID(win?.windowNumber ?? 0) }
  override init() { super.init(); CVMetalTextureCacheCreate(nil, nil, dev, nil, &cache)
    let lib = try! dev.makeLibrary(source: SHADER, options: nil), d = MTLRenderPipelineDescriptor(); d.vertexFunction = lib.makeFunction(name: "vs"); d.fragmentFunction = lib.makeFunction(name: "fs"); d.colorAttachments[0].pixelFormat = .rgba16Float; pipe = try! dev.makeRenderPipelineState(descriptor: d)
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }; Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.think() } }
  // the room is what macOS allows right now; it falls when the brightness setting is raised, so it is re-read every second
  // After a restart or sleep macOS can offer no extra brightness at all (room 1.0). It only opens up for something brighter than white, and the app only draws brighter than white once there is room:
  // both waited for each other, and the app was on without brightening anything. So a tiny light in the corner asks first. It grows only if macOS does not react, and goes away as soon as there is room
  static let stuck = "macOS gives no extra brightness right now. Try lowering this screen's brightness a little in System Settings, Displays"; var diary: (String) -> Void = { _ in }
  private var spark: NSWindow?, step = 0, rest = 0.0
  private func dark() { spark?.orderOut(nil); spark = nil; step = 0 }
  private func ask(_ s: NSScreen) { guard CACurrentMediaTime() > rest else { return }; let sizes: [CGFloat] = [1, 4, 12, 30, 60]; guard step < sizes.count else { dark(); rest = CACurrentMediaTime() + 300; note = Glow.stuck; diary("macOS did not open extra brightness"); changed(); return }
    let n = sizes[step]; step += 1; rest = CACurrentMediaTime() + 0.9; let w = overlay(NSRect(x: s.frame.minX, y: s.frame.minY, width: n, height: n), NSWindow.Level.screenSaver.rawValue + 1), l = picture(w), k = Int(n * s.backingScaleFactor)
    if let o = IOSurface(properties: [.width: k, .height: k, .bytesPerElement: 8, .pixelFormat: kCVPixelFormatType_64RGBAHalf]) { o.lock(options: [], seed: nil); for y in 0..<k { let p = o.baseAddress.advanced(by: y * o.bytesPerRow).assumingMemoryBound(to: Float16.self); for x in 0..<k { for c in 0..<3 { p[x * 4 + c] = 3 }; p[x * 4 + 3] = 1 } }; o.unlock(options: [], seed: nil); if let c = P3L.copyPropertyList() { IOSurfaceSetValue(unsafeBitCast(o, to: IOSurfaceRef.self), kIOSurfaceColorSpace, c) }; l.contents = o }
    w.orderFrontRegardless(); Pin.window(w); spark?.orderOut(nil); spark = w; diary("asked macOS for extra brightness with a \(Int(n)) point light"); let g = gen; for t in [0.3, 0.6] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { if g == self.gen, let s = tcl(), head(s).now > 1.05 { self.tick() } } } }
  private func tick() { guard mode != .off else { return }; guard let s = tcl() else { stop(); note = "\(MON) not connected"; changed(); return }; let r = head(s).now
    if head(s).max > 1, r < 1.05 { ask(s) } else { if spark != nil { diary(String(format: "extra brightness is open: %.1f", r)); dark() }; if note == Glow.stuck { note = ""; changed() } }
    if abs(r - room) > 0.02 { room = max(1, r); push(); if !film { changed() } } else if !film { curve.hold() }
    if mode != .off { lock.lock(); let late = shown && CACurrentMediaTime() - beat > 2; lock.unlock(); if late { retry() } } }
  var gain: Double { get { p.gain } set { p.gain = newValue } }
  var high: Double { get { p.high } set { p.high = newValue } }
  func push() { let sup = p.boost != nil && room > 1.05, on = p.ai && film && mode == .enhanced && !sup && !aiHold, k = p.aiAmount, a = zip(Glow.calm, ai).map { $0 + (on ? ($1 - $0) * k : 0) }, top = sup ? room : max(1, room * p.peak), g = sup ? room * (1 + 2 * (p.boost ?? 0)) : min(max(0.5, p.gain * a[0]), mode == .light ? room : top)
    var n = U(gain: Float(g), high: Float(min(1, p.high * a[1])), room: Float(top), sharp: Float(p.sharp), from: Float(p.from), size: Float(p.size), black: Float(min(1, p.black + a[2])), contrast: Float(min(0.3, p.contrast + a[4])), shadow: Float(min(1, p.shadow + a[3])), sat: Float(p.sat), warm: Float(p.warm), split: Float(split)); n.boost = sup ? 1 : 0; if cal.on { n.gr = Float(cal.g[0]); n.gg = Float(cal.g[1]); n.gb = Float(cal.g[2]); n.er = Float(cal.e[0]); n.eg = Float(cal.e[1]); n.eb = Float(cal.e[2]) }; if mode == .light { n.high = 0; n.sharp = 0; n.black = 0; n.contrast = 0; n.shadow = 0; n.sat = 1; n.warm = 0; n.split = 0 }
    lock.lock(); let new = n != u; if new { u = n }; lock.unlock(); if !film { if mode != .off { curve.apply(n) } } else if mode != .off, new { work.async { self.redraw() } } }
  // ---- local AI: Apple's on-device image classifier (Vision) looks at a small copy of the screen every 1.5 s. It only moves light, never colour
  private var goal = Glow.calm, aiBusy = false, aiAt = 0.0, seen = 0
  private let brain = DispatchQueue(label: "glow.ai", qos: .utility), ci = CIContext(options: [.cacheIntermediates: false])
  static func look(_ im: CGImage) -> (kind: String, words: [String], goal: [Double]) {
    let n = 48; var px = [UInt8](repeating: 0, count: n * n * 4); CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.draw(im, in: CGRect(x: 0, y: 0, width: n, height: n))
    var mean = 0.0, white = 0.0, dark = 0.0; for i in 0..<(n * n) { let y = (Double(px[i*4]) * 0.23 + Double(px[i*4+1]) * 0.69 + Double(px[i*4+2]) * 0.08) / 255; mean += y; if y > 0.88 { white += 1 }; if y < 0.12 { dark += 1 } }; let t = Double(n * n); mean /= t; white /= t; dark /= t
    let r = VNClassifyImageRequest(); try? VNImageRequestHandler(cgImage: im).perform([r]); let o = (r.results ?? []).filter { $0.confidence > 0.25 }.sorted { $0.confidence > $1.confidence }, page = o.first { ["document", "screenshot", "printed_page", "text", "receipt", "chart", "diagram"].contains($0.identifier) }.map { Double($0.confidence) } ?? 0, words = o.prefix(4).map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
    let mid = 1 - white - dark
    if white > 0.45 { return ("bright page: white turned down", words, [0.6, 0.2, 0, 0, 0]) }; if page > 0.5 && dark > 0.5 { return ("dark page: clean blacks", words, [1.05, 0.4, 0.35, 0, 0]) }; if page > 0.5 { return ("page or app: gentle", words, [0.8, 0.4, 0, 0, 0]) }
    if dark > 0.55 { return mid > 0.25 ? ("dark scene: opening the shadows, lights shine", words, [1.15, 1.45, 0.25, 0.45, 0]) : ("night scene: deep blacks, lights shine", words, [1.05, 1.45, 0.8, 0, 0.05]) }
    if mean > 0.6 { return ("bright scene: more depth", words, [0.85, 1.25, 0.1, 0, 0.12]) }; return ("picture or video: full effect", words, [1.2, 1.4, 0.25, 0.1, 0.08]) }
  // in plain words, what it is doing right now
  var aiDoes: String { if p.boost != nil { return "paused: super bright is on" }; let k = p.aiAmount, n = ["brightness", "highlights", "blacks", "shadows", "contrast"]; let t = (0..<5).compactMap { i -> String? in let v = Int(((i == 4 ? goal[i] * 4 : goal[i]) - Glow.calm[i]) * k * 100); return abs(v) < 3 ? nil : String(format: "%@ %+d%%", n[i], v) }; return t.isEmpty ? "nothing to change" : t.joined(separator: ", ") }
  private func think() { guard p.ai, film, mode == .enhanced else { return }
    if zip(goal, ai).reduce(0, { $0 + abs($1.0 - $1.1) }) > 0.01 { ai = zip(goal, ai).map { $1 + ($0 - $1) * 0.16 }; push() }      // glide, so the screen never jumps
    guard !aiBusy, CACurrentMediaTime() - aiAt > 1.5 else { return }; lock.lock(); let f = frames; lock.unlock(); guard f != seen else { return }; seen = f; aiBusy = true; aiAt = CACurrentMediaTime()
    work.async { var b = self.last; self.brain.async { var r: (kind: String, words: [String], goal: [Double])?; if let big = b { let i = CIImage(cvPixelBuffer: big), q = i.transformed(by: CGAffineTransform(scaleX: 448 / i.extent.width, y: 448 / i.extent.width)); if let c = self.ci.createCGImage(q, from: q.extent.integral, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) { b = nil; r = Glow.look(c) } }
        DispatchQueue.main.async { self.aiBusy = false; if let r { self.goal = r.goal; let t = r.kind + (r.words.isEmpty ? "" : "  (sees: " + r.words.joined(separator: ", ") + ")"); if t != self.aiSays { self.aiSays = t; self.changed() } } } } } }
  // if the capture ever stops: start it again, up to 3 times a minute, then rest; App.heal wakes it again. Off is always the original picture
  private var tries = [Double]()
  private func retry() { let now = CACurrentMediaTime(), m = mode; tries = tries.filter { now - $0 < 60 } + [now]; if tries.count > 3 { set(.off); note = "the picture feed keeps stopping, trying again in a moment"; changed() } else { set(m) } }
  func stop() { gen += 1; mode = .off; dark(); rest = 0; curve.stop(); win?.orderOut(nil); let s = stream; stream = nil; if let s { Task { try? await s.stopCapture() } }; win?.orderOut(nil); win = nil; lock.lock(); shown = false; lock.unlock(); work.async { self.layer = nil; self.pool = []; self.mips = nil; self.last = nil } }
  func set(_ m: Mode) { stop(); work.sync {}; guard m != .off else { changed(); return }; guard let s = tcl() else { note = "\(MON) not connected"; changed(); return }; film = rec && head(s).max > 1; guard !film || CGPreflightScreenCaptureAccess() else { note = Glow.ask; changed(); return }; mode = m; room = max(1, head(s).now)
    #if !ANY
    if head(s).max <= 1 { note = "turn on HDR for the TCL in System Settings, Displays"; mode = .off; changed(); return }
    #endif
    if !film { guard curve.start(s) else { mode = .off; note = "this screen can't be brightened without recording"; changed(); return }; note = rec ? Glow.plain : ""; push(); let g = gen; for t in [0.3, 0.6, 1.2] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { if g == self.gen { self.tick() } } }; changed(); return }
    let w = overlay(s.frame, NSWindow.Level.screenSaver.rawValue); win = w; let px = CGSize(width: s.frame.width * s.backingScaleFactor, height: s.frame.height * s.backingScaleFactor)
    do { layer = picture(w); size = px; w.alphaValue = 0; w.orderFrontRegardless(); Pin.window(w); push(); let g = gen; Task { @MainActor in await self.capture(s, px, w, g) } }
    changed() }
  @MainActor private func capture(_ s: NSScreen, _ px: CGSize, _ w: NSWindow, _ g: Int) async {
    do { let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false); guard g == gen else { return }; guard let d = c.displays.first(where: { $0.displayID == did(s) }), let me = c.windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else { throw NSError(domain: "glow", code: 1) }   // without our own window in the exclude list it would film itself
      let f = SCStreamConfiguration(); f.captureDynamicRange = .hdrLocalDisplay; f.pixelFormat = kCVPixelFormatType_64RGBAHalf; f.colorSpaceName = CGColorSpace.displayP3_PQ; f.width = Int(px.width); f.height = Int(px.height); f.showsCursor = false; f.queueDepth = 3; f.minimumFrameInterval = CMTime(value: 1, timescale: 1000)      // every frame the monitor can show; nothing arrives while the screen is still
      let st = SCStream(filter: SCContentFilter(display: d, excludingWindows: [me]), configuration: f, delegate: self); try st.addStreamOutput(self, type: .screen, sampleHandlerQueue: work); try await st.startCapture(); if g != gen { try? await st.stopCapture(); return }; stream = st; lock.lock(); beat = CACurrentMediaTime(); lock.unlock(); note = ""; changed()
    } catch { guard g == gen else { return }; if CGPreflightScreenCaptureAccess() { retry() } else { note = Glow.ask; set(.off) } } }
  func stream(_ s: SCStream, didStopWithError e: Error) { DispatchQueue.main.async { if self.mode != .off { self.retry() } } }
  private var last: CVPixelBuffer?
  func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of t: SCStreamOutputType) {
    lock.lock(); beat = CACurrentMediaTime(); lock.unlock()
    guard let a = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first, let r = a[.status] as? Int, r == SCFrameStatus.complete.rawValue, let p = CMSampleBufferGetImageBuffer(b) else { return }; last = p; redraw() }
  private func surface() -> (MTLTexture, IOSurface)? { let W = Int(size.width), H = Int(size.height); guard W > 0, H > 0 else { return nil }
    if pool.isEmpty { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: W, height: H, mipmapped: false); d.usage = .renderTarget; d.storageMode = .shared
      for _ in 0..<3 { guard let o = IOSurface(properties: [.width: W, .height: H, .bytesPerElement: 8, .pixelFormat: kCVPixelFormatType_64RGBAHalf]) else { return nil }; let r = unsafeBitCast(o, to: IOSurfaceRef.self); if let c = P3L.copyPropertyList() { IOSurfaceSetValue(r, kIOSurfaceColorSpace, c) }; guard let t = dev.makeTexture(descriptor: d, iosurface: r, plane: 0) else { return nil }; pool.append((t, o)) } }
    guard let i = pool.firstIndex(where: { !$0.1.isInUse }) else { return nil }; let r = pool.remove(at: i); pool.append(r); return r }
  private func redraw() {
    guard let p = last, let l = layer, let cache, let pipe else { return }; let W = CVPixelBufferGetWidth(p), H = CVPixelBufferGetHeight(p); var ct: CVMetalTexture?; CVMetalTextureCacheCreateTextureFromImage(nil, cache, p, nil, .rgba16Float, W, H, 0, &ct); guard let ct, let t = CVMetalTextureGetTexture(ct), let b = queue.makeCommandBuffer() else { return }
    lock.lock(); var v = u; lock.unlock()
    if v.high > 0 { if mips == nil || mips!.width != W / 4 { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: W / 4, height: H / 4, mipmapped: true); d.usage = [.shaderRead, .renderTarget]; d.storageMode = .private; mips = dev.makeTexture(descriptor: d) }
      shrink(t, mips!, b) }
    guard let out = surface() else { if !again { again = true; work.asyncAfter(deadline: .now() + 0.003) { self.again = false; self.redraw() } }; return }; let rp = MTLRenderPassDescriptor(); rp.colorAttachments[0].texture = out.0; rp.colorAttachments[0].loadAction = .dontCare; rp.colorAttachments[0].storeAction = .store
    guard let e = b.makeRenderCommandEncoder(descriptor: rp) else { return }; e.setRenderPipelineState(pipe); e.setFragmentTexture(t, index: 0); e.setFragmentTexture(mips ?? t, index: 1); e.setFragmentBytes(&v, length: MemoryLayout<U>.stride, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
    b.addCompletedHandler { [weak self] c in _ = ct; _ = p; guard let self else { return }; self.lock.lock(); self.frames += 1; self.gpu += c.gpuEndTime - c.gpuStartTime; self.lock.unlock() }; b.commit(); b.waitUntilCompleted(); CATransaction.begin(); CATransaction.setDisableActions(true); l.contents = out.1; CATransaction.commit(); CATransaction.flush()
    lock.lock(); let first = !shown; shown = true; lock.unlock(); if first { DispatchQueue.main.async { if self.mode != .off { self.win?.alphaValue = 1 } } } }
  private lazy var copyPipe: MTLRenderPipelineState = { let src = "#include <metal_stdlib>\nusing namespace metal; struct V { float4 p [[position]]; float2 uv; }; vertex V v(uint i [[vertex_id]]) { float2 q = float2((i << 1) & 2, i & 2); V o; o.p = float4(q * 2 - 1, 0, 1); o.uv = float2(q.x, 1 - q.y); return o; } fragment float4 f(V i [[stage_in]], texture2d<float> t [[texture(0)]]) { constexpr sampler s(filter::linear); float3 p = pow(clamp(t.sample(s, i.uv).rgb, 0.0, 1.0), 1 / 78.84375); return float4(min(pow(max(p - .8359375, 0.0) / (18.8515625 - 18.6875 * p), 1 / .1593017578125) * 100, 1.0), 1); }"; let l = try! dev.makeLibrary(source: src, options: nil), d = MTLRenderPipelineDescriptor(); d.vertexFunction = l.makeFunction(name: "v"); d.fragmentFunction = l.makeFunction(name: "f"); d.colorAttachments[0].pixelFormat = .rgba16Float; return try! dev.makeRenderPipelineState(descriptor: d) }()
  private func shrink(_ t: MTLTexture, _ o: MTLTexture, _ b: MTLCommandBuffer) { let p = MTLRenderPassDescriptor(); p.colorAttachments[0].texture = o; p.colorAttachments[0].loadAction = .dontCare; p.colorAttachments[0].storeAction = .store; if let e = b.makeRenderCommandEncoder(descriptor: p) { e.setRenderPipelineState(copyPipe); e.setFragmentTexture(t, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding() }; if let e = b.makeBlitCommandEncoder() { e.generateMipmaps(for: o); e.endEncoding() } }
}

let COLS: [(String, Double, Double, Double)] = [("white",1,1,1),("grey50",0.5,0.5,0.5),("grey20",0.2,0.2,0.2),("red",0.8,0.2,0.2),("green",0.2,0.7,0.3),("skin",0.85,0.65,0.55),("blue",0.2,0.3,0.8),("black",0,0,0)]
final class Pattern: NSView { override func draw(_ r: NSRect) { NSColor(white: 0.2, alpha: 1).setFill(); bounds.fill(); for (i, c) in COLS.enumerated() { NSColor(srgbRed: c.1, green: c.2, blue: c.3, alpha: 1).setFill(); NSRect(x: 300 + i * 60, y: 300, width: 60, height: 60).fill() } } }
@MainActor func measure(_ glow: Glow) async {        // shows colour patches, reads the real composited light values back, compares them
  guard let s = tcl() else { print("no screen"); exit(1) }; let R = NSRect(x: s.frame.minX + 100, y: s.frame.minY + 100, width: 1080, height: 660), pw = overlay(R, NSWindow.Level.screenSaver.rawValue - 1); pw.contentView = Pattern(frame: NSRect(origin: .zero, size: R.size)); pw.orderFrontRegardless()
  func read() async -> [[Float]] { do { let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true), d = c.displays.first { $0.displayID == did(s) }!, f = SCStreamConfiguration(); f.captureDynamicRange = .hdrLocalDisplay; f.pixelFormat = kCVPixelFormatType_64RGBAHalf; f.colorSpaceName = CGColorSpace.displayP3_PQ; f.sourceRect = CGRect(x: 400, y: s.frame.height - 460, width: 480, height: 60); f.width = 480; f.height = 60; f.showsCursor = false
      let sb = try await SCScreenshotManager.captureSampleBuffer(contentFilter: SCContentFilter(display: d, excludingWindows: []), configuration: f); guard let p = CMSampleBufferGetImageBuffer(sb) else { return [] }; CVPixelBufferLockBaseAddress(p, .readOnly); defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }; let q = CVPixelBufferGetBaseAddress(p)!.advanced(by: 30 * CVPixelBufferGetBytesPerRow(p)).assumingMemoryBound(to: Float16.self); return COLS.indices.map { i in (0..<3).map { let p = pow(Double(q[(i * 60 + 30) * 4 + $0]), 1 / 78.84375); return Float(pow(max(p - 0.8359375, 0) / (18.8515625 - 18.6875 * p), 1 / 0.1593017578125) * 100) } } } catch { print("read failed", error); return [] } }
  func wait(_ t: Double) async { try? await Task.sleep(nanoseconds: UInt64(t * 1e9)) }
  await wait(0.8); let a = await read(); guard a.count == 8 else { exit(1) }; print("plain", a.map { $0.map { String(format: "%.3f", $0) }.joined(separator: "/") })
  glow.gain = 1.6; glow.set(.light); for t in 1...8 { await wait(1); let b = await read(); if b.count == 8 { print("light", t, "s grey50", b[1][0], "grey20", b[2][0], "white", b[0][0]) } }; do { let c = clock(), t0 = CACurrentMediaTime(); await wait(3); print(String(format: "light CPU %.2f%%", Double(clock() - c) / Double(CLOCKS_PER_SEC) / (CACurrentMediaTime() - t0) * 100)) }
  for (m, g, h) in [(Mode.light, 1.6, 0.0), (.enhanced, 1.0, 0.0), (.enhanced, 1.6, 0.0), (.enhanced, 2.2, 0.0), (.enhanced, 1.6, 0.7)] { glow.gain = g; glow.high = h; glow.set(m); await wait(2.2); let b = await read(); print("==", m.rawValue, "wanted x\(g) highlights \(h) | running \(glow.mode.rawValue) room \(glow.room) \(glow.note)"); guard b.count == 8 else { continue }
    for i in 0..<7 { let k = (0..<3).map { b[i][$0] / max(a[i][$0], 1e-4) }; print("  ", COLS[i].0, k.map { String(format: "x%.3f", $0) }.joined(separator: " "), String(format: "channel mismatch %.1f%%", (k.max()! / k.min()! - 1) * 100)) } }
  for m in [Mode.light, .enhanced] { for b in [0, 0.2, Params.safe, 1.0] { glow.p = Params(boost: b); glow.set(m); await wait(2); let r = await read(); if r.count == 8 { print("super", m.rawValue, b, (0..<7).map { i in let k = (0..<3).map { r[i][$0] / max(a[i][$0], 1e-4) }; return COLS[i].0 + String(format: " x%.2f (%.1f%%)", k.max()!, (k.max()! / k.min()! - 1) * 100) }.joined(separator: " | ")) } } }; glow.p = Params(); glow.set(.enhanced); await wait(1)
  print("-- controls, enhanced x1.6"); var base = Params(high: 0); for (n, q) in [("plain", base), ("black 1", Params(high: 0, black: 1)), ("shadow 1", Params(high: 0, shadow: 1)), ("contrast .3", Params(high: 0, contrast: 0.3)), ("saturation 1.2", Params(high: 0, sat: 1.2)), ("warm .5", Params(high: 0, warm: 0.5)), ("sharp 1", Params(high: 0, sharp: 1)), ("peak .6 gain 2.2", Params(gain: 2.2, high: 0, peak: 0.6))] { glow.p = q; glow.push(); await wait(0.35); let b = await read(); if b.count == 8 { print("  ", n, [0, 1, 2, 5].map { i in COLS[i].0 + " " + b[i].map { String(format: "%.3f", $0) }.joined(separator: "/") }.joined(separator: " | ")) } }; base.high = 0.7; glow.p = base; glow.push()
  glow.high = 0.7; let f0 = glow.frames, g0 = glow.gpu, c0 = clock(), t0 = CACurrentMediaTime(); for i in 0..<180 { pw.contentView!.frame.origin.x = CGFloat(i % 20); pw.displayIfNeeded(); await wait(1.0 / 60) }; let n = glow.frames - f0, dt = CACurrentMediaTime() - t0; print(String(format: "moving: %.0f frames/s, GPU %.2f ms a frame, app CPU %.1f%%", Double(n) / dt, n > 0 ? (glow.gpu - g0) / Double(n) * 1000 : 0, Double(clock() - c0) / Double(CLOCKS_PER_SEC) / dt * 100)); glow.stop(); await wait(0.3); exit(0) }

final class Model: ObservableObject {
  weak var app: App?; private var quiet = false
  @Published var mode = Mode.off { didSet { if !quiet, mode != oldValue { app?.choose(mode) } } }
  @Published var p = Params() { didSet { if !quiet, p != oldValue, let a = app { a.glow.p = p; a.save() } } }
  @Published var split = 0.0 { didSet { if !quiet, split != oldValue, let g = app?.glow { g.split = split; g.push() } } }
  @Published var says = ""
  @Published var does = ""
  @Published var area = false { didSet { if !quiet, area != oldValue { app?.D.set(area, forKey: "shotArea") } } }
  @Published var rec = true { didSet { if !quiet, rec != oldValue { app?.setRec(rec) } } }
  @Published var cal = Cal() { didSet { if !quiet, cal != oldValue { app?.setCal(cal) } } }
  @Published var note = ""; @Published var film = true
  @Published var room = 1.0
  @Published var mon = Monitor()
  @Published var mine: [String: Params] = [:]
  func load() { guard let g = app?.glow else { return }; quiet = true; if mode != g.mode { mode = g.mode }; if p != g.p { p = g.p }; if split != g.split { split = g.split }; if rec != g.rec { rec = g.rec }; says = g.aiSays; does = g.aiDoes; area = app?.D.bool(forKey: "shotArea") ?? false; if cal != g.cal { cal = g.cal }; note = g.note; film = g.film || g.mode == .off; room = g.room; if let s = tcl() { let n = Monitor(s); if n != mon { mon = n } }; if let d = app?.D.data(forKey: "mine"), let m = try? JSONDecoder().decode([String: Params].self, from: d) { mine = m }; quiet = false }
  func keep(_ n: String) { mine[n] = p; store() }
  func drop(_ n: String) { mine[n] = nil; store() }
  private func store() { if let d = try? JSONEncoder().encode(mine) { app?.D.set(d, forKey: "mine") } }
}
// ---- the look: same family as the game (pink, thick black lines, pills, hard shadows)
let INK = Color(red: 0.07, green: 0.07, blue: 0.07), PINK = Color(red: 1, green: 0.62, blue: 0.79), HOT = Color(red: 1, green: 0.18, blue: 0.53), SUN = Color(red: 1, green: 0.88, blue: 0.3), SKY = Color(red: 0.25, green: 0.71, blue: 1), CREAM = Color(red: 1, green: 0.96, blue: 0.98)
func F(_ s: CGFloat, _ w: Font.Weight = .bold) -> Font { .system(size: s, weight: w, design: .monospaced) }
struct Pill: ButtonStyle { var on = false, fill = Color.white
  func makeBody(configuration c: Configuration) -> some View { c.label.font(F(11.5)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(INK).padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity).background(Capsule().fill(on ? SUN : fill)).overlay(Capsule().strokeBorder(INK, lineWidth: 2)).background(Capsule().fill(INK).offset(x: c.isPressed ? 0 : 2, y: c.isPressed ? 0 : 2)).offset(x: c.isPressed ? 2 : 0, y: c.isPressed ? 2 : 0).contentShape(Capsule()) } }
struct Card<C: View>: View { let t: String, fill: Color; @State var open: Bool; let c: C
  init(_ t: String, _ fill: Color = .white, open: Bool = false, @ViewBuilder _ c: () -> C) { self.t = t; self.fill = fill; _open = State(initialValue: open); self.c = c() }
  var body: some View { VStack(alignment: .leading, spacing: 9) { Button { open.toggle() } label: { HStack { Text(t).font(F(13, .heavy)); Spacer(); Text(open ? "–" : "+").font(F(15, .heavy)) }.foregroundStyle(INK).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(t).accessibilityValue(open ? "open" : "closed"); if open { c } }
    .padding(11).background(RoundedRectangle(cornerRadius: 13).fill(fill)).overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(INK, lineWidth: 2)).background(RoundedRectangle(cornerRadius: 13).fill(INK).offset(x: 3, y: 3)) } }
struct Row: View { let t: String, help: String
  @Binding var v: Double
  let r: ClosedRange<Double>, d: Double
  var pct = true
  var text: String { pct ? "\(Int((v * 100).rounded()))%" : String(format: "%.2f×", v) }
  var body: some View { VStack(alignment: .leading, spacing: 3) {
    HStack { Text(t).font(F(11.5)); Spacer(); if abs(v - d) > 0.004 { Button("reset") { v = d }.font(F(9.5)).buttonStyle(.plain).foregroundStyle(HOT).accessibilityLabel("reset \(t)") }; Text(text).font(F(11.5)).monospacedDigit() }
    GeometryReader { g in let w = g.size.width - 20, q = (min(max(v, r.lowerBound), r.upperBound) - r.lowerBound) / (r.upperBound - r.lowerBound); ZStack(alignment: .leading) { Capsule().fill(.white).frame(height: 10); Capsule().fill(HOT).frame(width: 20 + w * q, height: 10); Capsule().strokeBorder(INK, lineWidth: 2).frame(height: 10); Circle().fill(SUN).overlay(Circle().strokeBorder(INK, lineWidth: 2)).frame(width: 20, height: 20).offset(x: w * q) }.frame(height: 20).contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { e in let k = min(max((e.location.x - 10) / w, 0), 1); v = r.lowerBound + k * (r.upperBound - r.lowerBound) }) }.frame(height: 20)
      .accessibilityElement().accessibilityLabel(t).accessibilityValue(text).accessibilityAdjustableAction { a in let st = (r.upperBound - r.lowerBound) / 20; v = min(max(v + (a == .increment ? st : -st), r.lowerBound), r.upperBound) }
    if !help.isEmpty { Text(help).font(F(9.5, .medium)).foregroundStyle(INK.opacity(0.7)) } }.foregroundStyle(INK) } }
struct Head: View { let t: String, ok: Bool, r: String; init(_ t: String, ok: Bool, _ r: String) { self.t = t; self.ok = ok; self.r = r }      // groups the cards by what they need
  var body: some View { HStack(spacing: 7) { Circle().fill(ok ? Color(red: 0.35, green: 0.85, blue: 0.45) : .white).overlay(Circle().strokeBorder(INK, lineWidth: 2)).frame(width: 13, height: 13); Text(t.uppercased()).font(F(11.5, .black)); Spacer(); Text(r).font(F(10.5)) }.foregroundStyle(INK).padding(.top, 6).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader) } }
struct Hold: View { let t: String, f: (Bool) -> Void; @State private var down = false      // works only while it is pressed
  var body: some View { Text(t).font(F(11.5)).foregroundStyle(INK).padding(.vertical, 6).frame(maxWidth: .infinity).background(Capsule().fill(down ? SUN : .white)).overlay(Capsule().strokeBorder(INK, lineWidth: 2)).contentShape(Capsule()).gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !down { down = true; f(true) } }.onEnded { _ in down = false; f(false) }).accessibilityLabel(t).accessibilityAddTraits(.isButton) } }
struct Sunny: View { let mode: Mode      // asleep = off, awake = light, starry = enhanced
  var body: some View { Canvas { c, z in let m = CGPoint(x: z.width / 2, y: z.height / 2), r = z.width * 0.29, ink = GraphicsContext.Shading.color(INK)
    for i in 0..<8 { let a = Double(i) * .pi / 4, l = mode == .off ? 1.18 : mode == .light ? 1.42 : 1.6; var p = Path(); p.move(to: CGPoint(x: m.x + cos(a) * r * 1.2, y: m.y + sin(a) * r * 1.2)); p.addLine(to: CGPoint(x: m.x + cos(a) * r * l, y: m.y + sin(a) * r * l)); c.stroke(p, with: ink, style: StrokeStyle(lineWidth: 6.5, lineCap: .round)); c.stroke(p, with: .color(mode == .off ? .white : SUN), style: StrokeStyle(lineWidth: 3, lineCap: .round)) }
    let f = Path(ellipseIn: CGRect(x: m.x - r, y: m.y - r, width: r * 2, height: r * 2)); c.fill(f, with: .color(mode == .off ? .white : SUN)); c.stroke(f, with: ink, lineWidth: 2.5)
    for s in [-1.0, 1.0] { let e = CGPoint(x: m.x + s * r * 0.42, y: m.y - r * 0.05); if mode == .off { var p = Path(); p.addArc(center: e, radius: r * 0.17, startAngle: .degrees(20), endAngle: .degrees(160), clockwise: false); c.stroke(p, with: ink, lineWidth: 2) } else { let k = r * (mode == .enhanced ? 0.2 : 0.15); c.fill(Path(ellipseIn: CGRect(x: e.x - k, y: e.y - k * 1.2, width: k * 2, height: k * 2.4)), with: ink); c.fill(Path(ellipseIn: CGRect(x: e.x - k * 0.5, y: e.y - k * 0.9, width: k * 0.9, height: k * 0.9)), with: .color(.white)) }
      c.fill(Path(ellipseIn: CGRect(x: m.x + s * r * 0.66 - 4, y: m.y + r * 0.24, width: 8, height: 5)), with: .color(HOT.opacity(0.55))) }
    var p = Path(); p.addArc(center: CGPoint(x: m.x, y: m.y + r * 0.2), radius: r * 0.17, startAngle: .degrees(10), endAngle: .degrees(170), clockwise: false); c.stroke(p, with: ink, style: StrokeStyle(lineWidth: 2, lineCap: .round)) }.accessibilityHidden(true) } }
struct Panel: View { @ObservedObject var m: Model
  @State private var name = ""
  func modeB(_ t: String, _ k: Mode) -> some View { Button(t) { m.mode = k }.buttonStyle(Pill(on: m.mode == k)).accessibilityAddTraits(m.mode == k ? .isSelected : []) }
  var body: some View { ScrollView { VStack(alignment: .leading, spacing: 13) {
    HStack(spacing: 8) { Sunny(mode: m.mode).frame(width: 74, height: 74); VStack(alignment: .leading, spacing: 3) { Text(NAME.uppercased()).font(F(NAME.count > 9 ? 17 : 21, .black)); Text(m.note.isEmpty ? (m.mode == .off ? "zzz… sleeping" : m.mode == .light ? (m.rec ? "awake! brightness only, exact colour" : "awake! nothing is recorded") : String(format: "full power! room for %.1f×", m.room)) : m.note).font(F(10.5, .medium)).fixedSize(horizontal: false, vertical: true) }; Spacer(minLength: 0) }
    if m.note == Glow.ask { Button("open Screen Recording settings") { CGRequestScreenCaptureAccess(); NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) }.buttonStyle(Pill(on: true)) }
    HStack(spacing: 9) { modeB("off", .off); modeB("light", .light); modeB("enhanced", .enhanced) }
    Card("SCREEN RECORDING", m.rec ? .white : Color(red: 0.86, green: 1, blue: 0.86), open: true) { Button(m.rec ? "recording: on" : "recording: off") { m.rec.toggle() }.buttonStyle(Pill(on: m.rec)).accessibilityLabel("screen recording").accessibilityValue(m.rec ? "on" : "off")
      Text(m.rec ? "everything works, but Netflix and other protected video can turn black. Switch this off to watch (⌃⌥⌘N)" : "made for Netflix and other protected video. No permission needed (⌃⌥⌘N)").font(F(10, .medium)).fixedSize(horizontal: false, vertical: true).foregroundStyle(INK) }
    Head("no permission needed", ok: true, "")
    #if ANY
    Card("YOUR SCREEN", Color(red: 0.8, green: 0.93, blue: 1), open: true) {
      if NSScreen.screens.count > 1 { LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 9) { ForEach(NSScreen.screens, id: \.self) { s in Button(Monitor(s).builtin ? "Mac screen" : s.localizedName) { m.app?.pick(s) }.buttonStyle(Pill(on: tcl() == s)).accessibilityAddTraits(tcl() == s ? .isSelected : []) } } } else { Text(m.mon.name).font(F(12)) }
      Text(m.mon.facts).font(F(10.5)).fixedSize(horizontal: false, vertical: true).foregroundStyle(INK)
      Text(m.p == m.mon.tuned().p ? "auto: " + m.mon.tuned().why : "using your own settings").font(F(10, .medium)).fixedSize(horizontal: false, vertical: true).foregroundStyle(INK)
      if m.mon.hdrAble && !m.mon.hdrOn && !m.mon.builtin { Button("turn on HDR: open Displays") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!) }.buttonStyle(Pill(on: true)) }
      HStack(spacing: 9) { Button("auto tune") { m.app?.retune() }.buttonStyle(Pill(fill: SUN)); if !m.mon.builtin { Button(m.mon.oled ? "panel: OLED" : "panel: LCD") { let was = m.p == m.mon.tuned().p; m.app?.D.set(!m.mon.oled, forKey: "oled." + m.mon.key); if was { m.app?.retune() } else { m.load() } }.buttonStyle(Pill()).accessibilityLabel("panel type").accessibilityValue(m.mon.oled ? "OLED" : "LCD") } } }
    #endif
    Card("BRIGHTNESS", open: true) { if m.p.boost == nil { Row(t: "normal content", help: "", v: $m.p.gain, r: 0.5...2.6, d: 1.6, pct: false) }
      Button(m.p.boost == nil ? "SUPER BRIGHT: off" : "SUPER BRIGHT: on") { m.p.boost = m.p.boost == nil ? 0.2 : nil }.buttonStyle(Pill(on: m.p.boost != nil)).accessibilityLabel("super bright").accessibilityValue(m.p.boost == nil ? "off" : "on").disabled(!m.mon.hdrOn).opacity(m.mon.hdrOn ? 1 : 0.45)
      if let b = m.p.boost { Row(t: b <= Params.safe ? "power (safe)" : "power (wild!)", help: "", v: Binding(get: { m.p.boost ?? 0 }, set: { m.p.boost = $0 }), r: 0...1, d: 0.2); Text(b <= Params.safe ? "white is at the monitor's limit, colours stay close" : "even brighter, but pictures look paler and flatter").font(F(10, .medium)).foregroundStyle(INK).fixedSize(horizontal: false, vertical: true) } }
    #if !ANY
    Card("COLOUR MATCH", Color(red: 0.8, green: 0.93, blue: 1), open: true) { let own = m.cal.g != [1, 1, 1]
      Button(own && m.cal.on ? "my TCL colours: on" : "my TCL colours: off") { if own { m.cal.on.toggle() } else { m.cal = .tcl } }.buttonStyle(Pill(on: own && m.cal.on)).accessibilityLabel("my TCL colours").accessibilityValue(own && m.cal.on ? "on" : "off")
      if m.mode == .off { Text("works while light or enhanced is on").font(F(10, .medium)).foregroundStyle(INK) } }
    #endif
    if m.mode != .enhanced { Text("blacks and warmth need enhanced ↑").font(F(10.5)).frame(maxWidth: .infinity) }
    Group {
      Card("BLACKS + DIMMING") { Row(t: "black depth", help: "helps the monitor dim its own zones", v: $m.p.black, r: 0...1, d: 0); Row(t: "lift shadows", help: "see into dark corners", v: $m.p.shadow, r: 0...1, d: 0); Row(t: "contrast", help: "", v: $m.p.contrast, r: -0.3...0.3, d: 0) }
      Card("WARMTH") { Row(t: "warmth", help: "0% = accurate", v: $m.p.warm, r: -1...1, d: 0) }
    }.disabled(m.mode != .enhanced).opacity(m.mode == .enhanced ? 1 : 0.45)
    Card("PRESETS", Color(red: 1, green: 0.95, blue: 0.7), open: true) { LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 9) { ForEach(PRESETS, id: \.0) { q in Button(q.0.lowercased()) { m.app?.apply(q.2) }.buttonStyle(Pill()).help(q.1) } }
      if !m.mine.isEmpty { LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 9) { ForEach(m.mine.keys.sorted(), id: \.self) { k in Button("♥ " + k) { if let q = m.mine[k] { m.app?.apply(q) } }.buttonStyle(Pill(fill: PINK)).contextMenu { Button("Delete") { m.drop(k) } } } } }
      HStack(spacing: 8) { TextField("name", text: $name, prompt: Text("name my look").foregroundStyle(INK.opacity(0.5))).textFieldStyle(.plain).font(F(11.5)).foregroundStyle(INK).padding(.horizontal, 10).padding(.vertical, 6).background(Capsule().fill(.white)).overlay(Capsule().strokeBorder(INK, lineWidth: 2)); Button("♥ save") { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { m.keep(n); name = "" } }.buttonStyle(Pill(fill: PINK)).frame(width: 84) } }
    Head("needs screen recording", ok: m.rec, m.rec ? "on" : "off")
    if !m.rec { Button("switch recording on for these") { m.rec = true }.buttonStyle(Pill(fill: SUN)) } else if !m.film { Text("these need a screen with HDR").font(F(10.5)).frame(maxWidth: .infinity) } else if m.mode != .enhanced { Text("these need enhanced ↑").font(F(10.5)).frame(maxWidth: .infinity) }
    Group {
      Card("LOCAL AI", Color(red: 0.8, green: 0.93, blue: 1), open: true) { Button(m.p.ai ? "on: watching the screen" : "off: tap to let it adjust") { m.p.ai.toggle() }.buttonStyle(Pill(on: m.p.ai)).accessibilityLabel("local AI").accessibilityValue(m.p.ai ? "on" : "off")
        if m.p.ai { Text(m.says.isEmpty ? "looking…" : m.says).font(F(10, .medium)).fixedSize(horizontal: false, vertical: true).foregroundStyle(INK); Text("now: " + m.does).font(F(10.5)).fixedSize(horizontal: false, vertical: true).foregroundStyle(INK); Row(t: "strength", help: "moves light and blacks, never colour", v: $m.p.aiAmount, r: 0...1, d: 1); Hold(t: "hold to see it without AI") { y in m.app?.glow.aiHold = y; m.app?.glow.push() } } }
      Card("HDR HIGHLIGHTS") { Row(t: "glow", help: "how much small bright things shine", v: $m.p.high, r: 0...1, d: 0.7); Row(t: "start point", help: "lower = more of the picture glows", v: $m.p.from, r: 0.2...0.95, d: 0.55); Row(t: "area size", help: "tells a lamp from a white page", v: $m.p.size, r: 0.3...2, d: 1); Row(t: "peak limit", help: "the brightest it may go", v: $m.p.peak, r: 0.3...1, d: 1) }
      Card("SATURATION + SHARPNESS") { Row(t: "saturation", help: "100% = accurate", v: $m.p.sat, r: 0...1.5, d: 1); Row(t: "sharpness", help: "0% = original", v: $m.p.sharp, r: 0...1, d: 0) }
      Card("BEFORE / AFTER") { Row(t: "split", help: "left of the pink line = original", v: $m.split, r: 0...1, d: 0) }
    }.disabled(!m.rec || !m.film || m.mode != .enhanced).opacity(m.rec && m.film && m.mode == .enhanced ? 1 : 0.45)
    Card("SCREENSHOT", open: true) { HStack(spacing: 9) { Button("whole screen") { m.area = false }.buttonStyle(Pill(on: !m.area)); Button("pick area") { m.area = true }.buttonStyle(Pill(on: m.area)) }; Text("⌃⌥⌘S copies it, silently. Add ⇧ for the other kind. macOS asks for permission the first time").font(F(10, .medium)).fixedSize(horizontal: false, vertical: true).foregroundStyle(INK) }
    Head("needs the camera", ok: false, "only while it runs")
    Card("PHONE MATCH", Color(red: 0.86, green: 1, blue: 0.86)) { Text("uses your iPhone to match the \(MON)'s whites and greys to the MacBook").font(F(10, .medium)).fixedSize(horizontal: false, vertical: true).foregroundStyle(INK); Button("start") { m.app?.phoneMatch() }.buttonStyle(Pill(fill: SUN));
      #if ANY
      if m.cal.g != [1, 1, 1] { Button(m.cal.on ? "my match: on" : "my match: off") { m.cal.on.toggle() }.buttonStyle(Pill(on: m.cal.on)) }
      #endif
    }
    HStack { Text("on/off ⌃⌥⌘B").font(F(10.5)); Spacer(); Button("quit") { NSApp.terminate(nil) }.buttonStyle(Pill()).frame(width: 64) }
  }.foregroundStyle(INK).padding(15) }.background(PINK).environment(\.colorScheme, .light) } }

final class App: NSObject, NSApplicationDelegate { var locked = false, asleep = false, offSince: Double?, last = ""
  // every 5 seconds: if it is off although the person wants it on (HDR was slow to come back, the picture feed broke, the monitor was away...), start it again
  func heal() { trace(); let want = Mode(rawValue: D.string(forKey: "mode") ?? "") ?? .off; guard want != .off, glow.mode == .off, !locked, !asleep, eye == nil, let s = tcl(), CGDisplayIsAsleep(did(s)) == 0 else { offSince = nil; return }
    #if !ANY
    guard head(s).max > 1 else { offSince = nil; return }
    #endif
    if glow.rec, head(s).max > 1, !CGPreflightScreenCaptureAccess() { return }
    let now = CACurrentMediaTime(); guard let t = offSince else { offSince = now; return }; if now - t > 9 { offSince = nil; write("off by itself, starting again"); glow.set(want) } }
  // a short diary in ~/Library/Logs, only on this Mac: when it went on or off and why. No pictures, no window names
  func trace() { let t = "\(glow.mode.rawValue) | wanted \(D.string(forKey: "mode") ?? "-") | \(glow.film ? "filming" : "not filming") | room \(String(format: "%.1f", glow.room)) | HDR \(tcl().map { head($0).max > 1 ? "yes" : "no" } ?? "no screen")\(locked ? " | locked" : "")\(asleep ? " | asleep" : "") | \(glow.note)"; if t != last { last = t; write(t) } }
  private let diary = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/\(NAME).log")
  func write(_ t: String) { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; let l = Data((f.string(from: Date()) + "  " + t + "\n").utf8); if let n = (try? FileManager.default.attributesOfItem(atPath: diary.path))?[.size] as? Int, n < 300_000, let h = try? FileHandle(forWritingTo: diary) { _ = try? h.seekToEnd(); try? h.write(contentsOf: l); try? h.close() } else { try? l.write(to: diary) } }
  // after sleep or a lock: back to what the person chose. (It used to remember the mode of the moment, and two sleeps in a row made it remember "off")
  func back() { if !locked, !asleep, eye == nil, glow.mode == .off { glow.set(Mode(rawValue: D.string(forKey: "mode") ?? "") ?? .off) } }
  let glow = Glow(), D = UserDefaults.standard; var item: NSStatusItem!, hot: EventHotKeyRef?
  func applicationDidFinishLaunching(_ n: Notification) { for (n, on) in [("com.apple.screenIsLocked", false), ("com.apple.screenIsUnlocked", true)] { DistributedNotificationCenter.default().addObserver(forName: Notification.Name(n), object: nil, queue: .main) { [weak self] _ in guard let self else { return }; self.locked = !on; if on { self.back() } else { self.glow.set(.off) } } }; 
    if CommandLine.arguments.contains("--simulate") { simulate(); print("cameras:", Eye.phones().map { $0.localizedName }); exit(0) }
    if let i = CommandLine.arguments.firstIndex(of: "--look") { for f in CommandLine.arguments[(i + 1)...] { if let im = NSImage(contentsOfFile: f)?.cgImage(forProposedRect: nil, context: nil, hints: nil) { let t = CACurrentMediaTime(), r = Glow.look(im); print((f as NSString).lastPathComponent, "->", r.kind, r.words, String(format: "%.0f ms", (CACurrentMediaTime() - t) * 1000)) } }; exit(0) }
    if CommandLine.arguments.contains("--fps") { Task { @MainActor in await fps(glow) }; return }
    if CommandLine.arguments.contains("--measure") { Task { @MainActor in await measure(glow) }; return }
    D.register(defaults: ["mode": "light", "lastOn": "light", "record": CGPreflightScreenCaptureAccess()]); glow.rec = D.bool(forKey: "record"); own()      // new here: start without recording, so macOS asks for nothing
    if CommandLine.arguments.contains("--curve") { curveTest(); return }
    #if ANY
    D.register(defaults: ["mode": tcl().map { head($0).max > 1 } == true ? "enhanced" : "off", "lastOn": "enhanced"])
    #endif
    ui.app = self; ui.load()
    if CommandLine.arguments.contains("--controls") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.controls() } }
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); item.button?.target = self; item.button?.action = #selector(tap); item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp]); glow.changed = { [weak self] in self?.draw(); self?.ui.load(); self?.trace() }; glow.diary = { [weak self] in self?.write($0) }; draw(); write("started"); Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.heal() }; glow.set(Mode(rawValue: D.string(forKey: "mode")!) ?? .light)
    let c = NSWorkspace.shared.notificationCenter; c.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in self.asleep = true; self.glow.set(.off) }; c.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in self.asleep = false; DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.back() } }
    func look() -> String { guard let t = tcl() else { return "" }; return "\(did(t)) \(t.frame) \(t.backingScaleFactor) \(head(t).max > 1)" }; var size = look(); NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in let f = look(); if f != size { size = f; self.own(); self.ui.load(); let m = Mode(rawValue: self.D.string(forKey: "mode")!) ?? .off; if !f.isEmpty, !self.locked { self.glow.note = ""; self.glow.set(m) } } }
    if let i = CommandLine.arguments.firstIndex(of: "--shot-test") { Shot.testFile = CommandLine.arguments[i + 1]; DispatchQueue.main.asyncAfter(deadline: .now() + 3) { let t = CACurrentMediaTime(); Shot.take(area: false, skip: self.glow.id) { print("shot failed") }; Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in if FileManager.default.fileExists(atPath: Shot.testFile!) { print(String(format: "shot ready in %.0f ms", (CACurrentMediaTime() - t) * 1000)); exit(0) } } } }
    // --heal: switches off behind the app's back, pretends two sleeps in a row, and checks that it comes back both times
    if CommandLine.arguments.contains("--heal") { func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }; func say(_ n: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", n, "|", self.last); fflush(stdout) }
      at(3) { say("on at the start", self.glow.mode != .off); self.glow.set(.off) }; at(4) { say("off behind its back", self.glow.mode == .off) }; at(21) { say("came back by itself", self.glow.mode != .off); c.post(name: NSWorkspace.screensDidSleepNotification, object: nil); c.post(name: NSWorkspace.screensDidSleepNotification, object: nil) }
      at(22) { say("off while asleep", self.glow.mode == .off); c.post(name: NSWorkspace.screensDidWakeNotification, object: nil) }; at(26) { say("on after two sleeps", self.glow.mode != .off); self.glow.set(.off); exit(0) } }
    if CommandLine.arguments.contains("--boards") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.phoneMatch() }; DispatchQueue.main.asyncAfter(deadline: .now() + 6) { exit(0) } }
    if CommandLine.arguments.contains("--tell") { for s in NSScreen.screens { let m = Monitor(s), t = m.tuned(); print(m.name, "|", m.key, "|", m.facts, "|", t.why, "| gain", t.p.gain, "high", t.p.high, "sharp", t.p.sharp, tcl() == s ? "| chosen" : "") }; exit(0) }
    var sp = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)); InstallEventHandler(GetApplicationEventTarget(), { _, e, p in let me = Unmanaged<App>.fromOpaque(p!).takeUnretainedValue(); var k = EventHotKeyID(); GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &k); if k.id == 1 { me.flip() } else if k.id == 4 { me.setRec(!me.glow.rec) } else { me.shoot(other: k.id == 3) }; return noErr }, 1, &sp, Unmanaged.passUnretained(self).toOpaque(), nil); RegisterEventHotKey(UInt32(kVK_ANSI_B), UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x474C4F57, id: 1), GetApplicationEventTarget(), 0, &hot)
    var nr: EventHotKeyRef?; RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x474C4F57, id: 4), GetApplicationEventTarget(), 0, &nr)
    for (i, x) in [(UInt32(2), 0), (UInt32(3), shiftKey)] { var h: EventHotKeyRef?; RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey | cmdKey | x), EventHotKeyID(signature: 0x474C4F57, id: i), GetApplicationEventTarget(), 0, &h) } }
  func shoot(other: Bool) { let area = D.bool(forKey: "shotArea") != other; Shot.take(area: area, skip: glow.mode == .off ? 0 : glow.id) { self.glow.note = "screenshots need Screen Recording permission"; self.ui.load() } }
  func setRec(_ y: Bool) { D.set(y, forKey: "record"); let m = glow.mode == .off ? .off : Mode(rawValue: D.string(forKey: "mode")!) ?? .off; glow.set(.off); glow.rec = y; glow.note = ""; if y && !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }; glow.set(m); ui.load() }
  func choose(_ m: Mode) { glow.note = ""; if glow.rec && m != .off && !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }; D.set(m.rawValue, forKey: "mode"); if m != .off { D.set(m.rawValue, forKey: "lastOn") }; glow.set(m) }
  func flip() { choose(glow.mode == .off ? Mode(rawValue: D.string(forKey: "lastOn")!) ?? .light : .off) }
  let pop = NSPopover()
  func draw() { item.button?.image = NSImage(systemSymbolName: glow.mode == .off ? "moon.zzz.fill" : glow.mode == .light ? "sun.max" : "sun.max.fill", accessibilityDescription: NAME) }
  @objc func tap() { if NSApp.currentEvent?.type == .rightMouseUp { flip() } else { controls() } }      // right-click = quick on / off
  func apply(_ q: Params) { var n = q; n.ai = glow.p.ai; n.aiAmount = glow.p.aiAmount; glow.p = n; save(); if glow.mode != .enhanced { choose(.enhanced) }; ui.load() }   // the AI switch stays as you set it
  func save() { if let d = try? JSONEncoder().encode(glow.p) { D.set(d, forKey: "params" + tail) }; glow.push() }
  // every screen keeps its own settings in the AnyGlow build; a screen it has not met is tuned from what it says about itself
  var tail = ""
  func own() {
    #if ANY
    let m = tcl().map { Monitor($0) } ?? Monitor(); tail = "." + m.key + (m.hdrOn ? "" : ".sdr"); glow.p = m.tuned().p; glow.cal = Cal()
    #endif
    if let d = D.data(forKey: "params" + tail), let q = try? JSONDecoder().decode(Params.self, from: d) { glow.p = q }; if let d = D.data(forKey: "cal" + tail), let q = try? JSONDecoder().decode(Cal.self, from: d) { glow.cal = q } }
  func pick(_ s: NSScreen) { let m = glow.mode; D.set(uuid(s), forKey: "screen"); own(); if m != .off { glow.set(m) }; ui.load() }
  func retune() { D.removeObject(forKey: "params" + tail); own(); glow.push(); ui.load() }
  let ui = Model(); var eye: Eye?
  func setCal(_ c: Cal) { glow.cal = c; if let d = try? JSONEncoder().encode(c) { D.set(d, forKey: "cal" + tail) }; glow.push(); ui.load() }
  func phoneMatch() { guard eye == nil else { return }; pop.performClose(nil); let was = glow.mode; glow.set(.off); let e = Eye(); eye = e; e.done = { c in self.eye = nil; if let c { self.setCal(c); self.choose(.enhanced) } else { self.glow.set(was) } }; if let n = e.start() { eye = nil; glow.set(was); glow.note = n; ui.load() } }
  @objc func controls() { if pop.isShown { pop.performClose(nil); return }; ui.load(); if pop.contentViewController == nil { let h = NSHostingController(rootView: Panel(m: ui)); h.sizingOptions = []; pop.contentViewController = h; pop.contentSize = NSSize(width: 372, height: 660); pop.behavior = .transient; pop.appearance = NSAppearance(named: .aqua); }
    guard let b = item.button else { return }; NSApp.activate(ignoringOtherApps: true); pop.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); pop.contentViewController?.view.window?.makeKey() }
}
// --fps: moves a picture on every refresh for 4 seconds in each mode and counts the frames that were really drawn
final class Mover: NSObject { let w: NSWindow; var n = 0, t = [Double](); init(_ w: NSWindow) { self.w = w }; @objc func step(_ l: CADisplayLink) { n += 1; w.contentView!.frame.origin.x = CGFloat(n % 20); w.displayIfNeeded() } }
@MainActor func fps(_ glow: Glow) async { guard let s = tcl() else { print("no screen"); exit(1) }; glow.rec = true; let w = overlay(NSRect(x: s.frame.minX + 100, y: s.frame.minY + 100, width: 400, height: 200), NSWindow.Level.screenSaver.rawValue - 1); w.contentView = Pattern(frame: NSRect(x: 0, y: 0, width: 400, height: 200)); w.orderFrontRegardless()
  for m in [Mode.off, .light, .enhanced] { glow.p = Params(); glow.set(m); try? await Task.sleep(nanoseconds: 2_000_000_000); let v = Mover(w), l = w.contentView!.displayLink(target: v, selector: #selector(Mover.step)); l.preferredFrameRateRange = CAFrameRateRange(minimum: Float(s.maximumFramesPerSecond), maximum: Float(s.maximumFramesPerSecond)); l.add(to: .main, forMode: .common); try? await Task.sleep(nanoseconds: 1_000_000_000); let n0 = v.n, f0 = glow.frames, g0 = glow.gpu, t0 = CACurrentMediaTime(); try? await Task.sleep(nanoseconds: 4_000_000_000); let dt = CACurrentMediaTime() - t0, f = glow.frames - f0; l.invalidate(); print(s.localizedName, m.rawValue, glow.film ? "filmed" : "not filmed", glow.note, String(format: "screen %d Hz, picture moved %.1f/s, we drew %.1f/s, GPU %.2f ms a frame", s.maximumFramesPerSecond, Double(v.n - n0) / dt, Double(f) / dt, f > 0 ? (glow.gpu - g0) / Double(f) * 1000 : 0)) }
  glow.stop(); exit(0) }
// --curve: prints what the recording-free mode does to the screen, then puts everything back
func curveTest() { let g = boss.glow; g.rec = false; guard let s = tcl() else { print("no screen"); exit(1) }; let was = Curve.read(did(s)); g.p = Params(gain: 1.6, high: 0); g.cal = Cal(); print(s.localizedName, "room before", head(s)); g.set(.enhanced)
  func show(_ n: String) { let t = Curve.read(did(s)), m = t[0].count - 1; print(n, "| mode", g.mode.rawValue, g.note, "| room", String(format: "%.2f", head(s).now), "| curve at 1/4, 1/2, white:", [m / 4, m / 2, m].map { i in t.map { String(format: "%.3f", $0[i]) }.joined(separator: "/") }.joined(separator: "  ")) }
  DispatchQueue.main.asyncAfter(deadline: .now() + 3) { show("x1.6"); g.p = Params(gain: 1, high: 0, warm: 0.5); g.push(); show("warm"); g.p = Params(high: 0, boost: 0.2); g.push(); show("super"); g.stop(); let now = Curve.read(did(s)); print("put back:", zip(was, now).allSatisfy { zip($0, $1).allSatisfy { abs($0 - $1) < 0.002 } }); exit(0) } }
let app = NSApplication.shared, boss = App(); app.setActivationPolicy(.accessory); app.delegate = boss; app.run()
