import Foundation

/// Original fE: explicit reduction OR the live system accessibility preference.
enum InterfaceMotion {
    static func reduced(mode: String, system: Bool) -> Bool { mode == "reduced" || system }
    static func detail(mode: String, system: Bool) -> String {
        if mode == "reduced" { return "减少界面切换、悬停与流式回复的动画。" }
        return system ? "跟随 macOS 设置；系统已开启“减弱动态效果”。" : "跟随 macOS 设置；当前显示完整动效。"
    }
    static func status(mode: String, system: Bool) -> String {
        reduced(mode:mode,system:system) ? "当前：减弱动效" : "当前：完整动效"
    }
}
