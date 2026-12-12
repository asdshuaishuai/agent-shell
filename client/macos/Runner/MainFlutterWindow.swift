import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    RegisterGeneratedPlugins(registry: flutterViewController)
    LiveActivityPlugin.register(
      with: flutterViewController.registrar(forPlugin: "AgentShellLiveActivity")
    )

    super.awakeFromNib()

    // The tabs are the workbench's own, inside the window: the system's tabs
    // of windows are not wanted.
    self.tabbingMode = .disallowed

    // Agent Shell is a workspace app: start wide enough for chat + files/plan.
    // Apply after Flutter installs its view; the window controller can restore
    // its storyboard size during the first run loop pass.
    self.minSize = NSSize(width: 900, height: 640)

    #if DEBUG
    // The screenshots of the docs are taken of a window of a known size,
    // DEMO_WINDOW=1180x800; see lib/workbench/demo/demo_workbench.dart.
    var demoSize: NSSize?
    if let value = ProcessInfo.processInfo.environment["DEMO_WINDOW"] {
      let parts = value.split(separator: "x").compactMap { Double($0) }
      if parts.count == 2 {
        demoSize = NSSize(width: parts[0], height: parts[1])
      }
    }
    #endif
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
      guard let self else { return }
      #if DEBUG
      if let size = demoSize {
        self.setContentSize(size)
        self.center()
        return
      }
      #endif
      let visible = self.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
      let width = min(1440, (visible?.width ?? 1440) - 40)
      let height = min(900, (visible?.height ?? 900) - 40)
      self.setContentSize(NSSize(width: width, height: height))
      self.center()
    }
  }
}
