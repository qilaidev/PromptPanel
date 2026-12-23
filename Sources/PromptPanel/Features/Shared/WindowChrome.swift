import AppKit

/// 主窗口与参考窗口共用的窗口外框。
///
/// 内容延伸到标题栏下面，由界面自己的顶栏兼任标题栏，省掉「空标题栏 + 工具栏」两层。
/// 空的 `NSToolbar` 配 `.unifiedCompact` 会把标题栏撑到 40pt，红绿灯因此与
/// `Constants.Layout.headerHeight` 高的顶栏垂直居中；没有它标题栏只有 32pt，按钮会偏上。
@MainActor
enum WindowChrome {
    /// 顶栏左侧留给红绿灯的宽度。
    static let trafficLightInset: CGFloat = 82

    static func apply(to window: NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .unifiedCompact
        let toolbar = NSToolbar()
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(name: nil) { appearance in
            // 与 Constants.VisualStyle.surface 相同，窗口拉伸时露出的底色才不会闪。
            appearance.isDark
                ? NSColor(srgbRed: 23 / 255, green: 24 / 255, blue: 28 / 255, alpha: 1)
                : NSColor(srgbRed: 248 / 255, green: 249 / 255, blue: 251 / 255, alpha: 1)
        }
        window.isOpaque = true
    }
}
