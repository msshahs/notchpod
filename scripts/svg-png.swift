import AppKit
import WebKit
// usage: snap in.html out.png width height  (renders at 1x CSS px, transparent bg)
let a = CommandLine.arguments
let w = Double(a[3])!, h = Double(a[4])!
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
final class D: NSObject, WKNavigationDelegate {
  func webView(_ v: WKWebView, didFinish n: WKNavigation!) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
      let c = WKSnapshotConfiguration(); c.rect = CGRect(x: 0, y: 0, width: w, height: h); c.snapshotWidth = NSNumber(value: w / (NSScreen.main?.backingScaleFactor ?? 1)); c.afterScreenUpdates = true
      v.takeSnapshot(with: c) { img, err in
        guard let img, let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print(err as Any); exit(1) }
        let rep = NSBitmapImageRep(cgImage: cg)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
        exit(0)
      }
    }
  }
}
let d = D()
let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.borderless], backing: .buffered, defer: false)
let v = WKWebView(frame: NSRect(x: 0, y: 0, width: w, height: h))
v.setValue(false, forKey: "drawsBackground")
v.navigationDelegate = d
win.contentView = v
let u = URL(fileURLWithPath: a[1])
v.loadFileURL(u, allowingReadAccessTo: URL(fileURLWithPath: "/"))
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { print("timeout"); exit(2) }
app.run()
