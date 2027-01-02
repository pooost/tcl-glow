// Which screen to improve, and what it can do. The TCL Glow build always uses the TCL; the AnyGlow build (-D ANY) works with every screen and tunes itself to it.
import AppKit
import IOKit

#if ANY
let NAME = "AnyGlow Screen", MON = "monitor"
#else
let NAME = "TCL Glow", MON = "TCL"
#endif
let NOHDR = CommandLine.arguments.contains("--sdr")      // test: pretend the screen has no HDR
let SHUT = UserDefaults.standard.double(forKey: "shut"), BORN = Date()      // test: -shut 4 pretends that macOS gives no extra brightness for the first 4 seconds
func head(_ s: NSScreen) -> (now: Double, max: Double) { NOHDR ? (1, 1) : (SHUT > 0 && Date().timeIntervalSince(BORN) < SHUT ? 1 : Double(s.maximumExtendedDynamicRangeColorComponentValue), Double(s.maximumPotentialExtendedDynamicRangeColorComponentValue)) }

struct Monitor: Equatable {
  var name = "", key = "", builtin = false, hdrOn = false, hdrAble = false, nits: Double?, hz = 0, inch = 0.0, ppi = 0.0, oled = false
  // names of common OLED monitors whose name does not say OLED. The panel button corrects the rest
  static let oledNames = ["oled", "aw3423dw", "aw3225qf", "aw2725df", "aw2725q", "aw3425dw", "pg27aqdm", "pg27aqdp", "pg27ucdm", "pg32ucdm", "pg34wcdm", "pg39wcdm", "27gr95q", "27gs95q", "27gx79", "32gs95u", "34gs95q", "39gs95q", "45gr95q", "45gs95q", "mpg321urx", "mpg271qrx", "mpg341cqpx", "mag321upx", "mag271qpx", "fo32u2", "fo27q3", "pd32m", "g80sd", "g81sf", "g85sb", "g60sd", "g61sd", "g93s", "g95s"]
  init() {}
  init(_ s: NSScreen) { let id = did(s), z = CGDisplayScreenSize(id), h = head(s); name = s.localizedName; builtin = CGDisplayIsBuiltin(id) != 0; key = "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))"; hdrOn = h.max > 1; hdrAble = hdrOn; hz = s.maximumFramesPerSecond; inch = (z.width * z.width + z.height * z.height).squareRoot() / 25.4
    if z.width > 0 { ppi = Double(s.frame.width * s.backingScaleFactor) / (z.width / 25.4) }; let low = name.lowercased().replacingOccurrences(of: " ", with: ""); oled = Monitor.oledNames.contains { low.contains($0) }
    if let e = Monitor.edid(CGDisplayVendorNumber(id), CGDisplayModelNumber(id)) { if e["SupportsPQEOTF"] as? Bool == true { hdrAble = true }; if let l = e["Luminance"] as? [String: Any], let m = l["Max"] as? Double, m > 0 { nits = m / 65536 } }
    if let o = UserDefaults.standard.object(forKey: "oled." + key) as? Bool { oled = o } }
  // the facts a monitor tells the Mac about itself
  static func edid(_ v: UInt32, _ m: UInt32) -> [String: Any]? { var it = io_iterator_t(); guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebuffer"), &it) == KERN_SUCCESS else { return nil }; defer { IOObjectRelease(it) }
    while case let o = IOIteratorNext(it), o != 0 { defer { IOObjectRelease(o) }; if let d = IORegistryEntryCreateCFProperty(o, "DisplayAttributes" as CFString, nil, 0)?.takeRetainedValue() as? [String: Any], let p = d["ProductAttributes"] as? [String: Any], (p["LegacyManufacturerID"] as? Int).map({ UInt32(truncatingIfNeeded: $0) }) == v, (p["ProductID"] as? Int).map({ UInt32(truncatingIfNeeded: $0) }) == m { return d } }; return nil }
  var facts: String { var f = [String](); if inch > 5 { f.append(String(format: "%.0f inch", inch)) }; if hz > 0 { f.append("\(hz) Hz") }; f.append(builtin ? (hdrOn ? "bright XDR or HDR panel" : "normal brightness panel") : !hdrAble ? "no HDR" : hdrOn ? "HDR on" : "HDR off"); if let n = nits, !builtin { f.append(String(format: "says %.0f nits", n)) }; if oled { f.append("OLED") }; return f.joined(separator: ", ") }
  // settings made from those facts. Only light is tuned, never colour: nobody can know a monitor's colour error from its name
  func tuned() -> (p: Params, why: String) { var p = Params(high: 0.7, ai: true), why: String
    if !hdrOn { p.gain = 1; p.high = 0; why = hdrAble ? "HDR is off, so no extra brightness yet" : "no HDR, so it can't go brighter. Contrast, shadows, colour and warmth still work" }
    else if oled { p.gain = 1.3; p.high = 0.9; why = "OLED: strong highlights, gentler white pages" }
    else if builtin { p.gain = 1.5; why = "Mac screen: brighter pages, glowing highlights" }
    else if let n = nits, n < 500 { p.gain = 1.25; p.high = 0.4; why = "basic HDR: a small, safe boost" }
    else if let n = nits, n < 800 { p.gain = 1.4; p.high = 0.55; why = "medium HDR: a middle boost" }
    else if nits == nil { p.gain = 1.4; p.high = 0.6; why = "it doesn't say how bright it is, so a middle boost" }
    else { p.gain = 1.6; why = "strong HDR: full boost" }
    if ppi > 0 && ppi < 100 { p.sharp = 0.15; why += ", a little sharper" }
    return (p, why) } }

func uuid(_ s: NSScreen) -> String { guard let u = CGDisplayCreateUUIDFromDisplayID(did(s))?.takeRetainedValue() else { return "" }; return CFUUIDCreateString(nil, u) as String }
#if ANY
// your pick first, then the monitor with HDR, then the Mac's own screen with HDR, then any monitor
func tcl() -> NSScreen? { let all = NSScreen.screens; if let k = UserDefaults.standard.string(forKey: "screen"), let s = all.first(where: { uuid($0) == k }) { return s }; func own(_ s: NSScreen) -> Bool { CGDisplayIsBuiltin(did(s)) != 0 }
  return all.first { !own($0) && head($0).max > 1 } ?? all.first { head($0).max > 1 } ?? all.first { !own($0) } ?? all.first }
#else
func tcl() -> NSScreen? { NSScreen.screens.first { $0.localizedName.contains("27C3A") } }
#endif
