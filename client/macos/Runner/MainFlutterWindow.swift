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

    // Agent Shell is a workspace app: start wide enough for chat + files/plan.
    // Apply after Flutter installs its view; the window controller can restore
    // its storyboard size during the first run loop pass.
    self.minSize = NSSize(width: 900, height: 640)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
      guard let self else { return }
      let visible = self.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
      let width = min(1440, (visible?.width ?? 1440) - 40)
      let height = min(900, (visible?.height ?? 900) - 40)
      self.setContentSize(NSSize(width: width, height: height))
      self.center()
    }
  }
}
