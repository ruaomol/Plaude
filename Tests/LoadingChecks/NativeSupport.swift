import SwiftUI
import Foundation
// Host-only dependencies for exercising the actual production loading view.
typealias ViewState<Value> = SwiftUI.State<Value>
enum ReferenceAssets {
    static func url(_ path: String) -> URL { URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Reference/ClaudeUI/runtime/"+path) }
}
private struct ReducedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var plaudeReduceMotion: Bool { get { self[ReducedKey.self] } set { self[ReducedKey.self] = newValue } } }
enum Theme {
    static let surface = Color.white
    static let canvas = Color(red:0.94,green:0.93,blue:0.90)
    static let clay = Color(red:0.7765,green:0.3804,blue:0.2471)
    static let secondary = Color(red:0.3216,green:0.3176,blue:0.3059)
    static func adaptive(_ light: UInt,_ dark: UInt) -> Color { Color(red:Double((light>>16)&255)/255,green:Double((light>>8)&255)/255,blue:Double(light&255)/255) }
}
