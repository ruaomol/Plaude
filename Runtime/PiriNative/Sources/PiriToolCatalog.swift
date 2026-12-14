import AppKit
import Foundation

enum PiriToolCatalog {
    static let foregroundInteractionTools: Set<String> = ["desktop_app", "desktop_observe", "desktop_action", "media_playback"]

    /// A unique label can be bound to a fresh frame by the host. Numeric references and
    /// coordinates belong to the model request that actually received their observation.
    static func usesFreshDesktopLabel(_ arguments: [String: Any]) -> Bool {
        guard let kind = arguments["kind"] as? String, ["press", "click", "double_click", "type", "set_text", "scroll"].contains(kind),
              let label = arguments["label"] as? String,
              !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return ["observation", "element", "x", "y", "toX", "toY", "anchor_x", "anchor_y"]
            .allSatisfy { arguments[$0] == nil }
    }

    static func usesFreshScroll(_ arguments: [String: Any]) -> Bool {
        guard arguments["kind"] as? String == "scroll",
              arguments["direction"] != nil || arguments["delta"] != nil else { return false }
        return ["observation", "element", "label", "x", "y", "toX", "toY"].allSatisfy { arguments[$0] == nil }
    }

    struct Tool {
        let name: String
        let label: String
        let description: String
        let parameters: [String: Any]
    }

    private static func object(_ properties: [String: Any], required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
    }
    private static let string: [String: Any] = ["type": "string"]
    private static let number: [String: Any] = ["type": "number"]
    private static let boolean: [String: Any] = ["type": "boolean"]
    private static func enumeration(_ values: [String]) -> [String: Any] { ["type": "string", "enum": values] }
    private static func described(_ schema: [String: Any], _ description: String) -> [String: Any] {
        schema.merging(["description": description]) { old, _ in old }
    }

    static let fileActions = ["search","list","get_info","open","read_text","reveal"]
    static let all: [Tool] = [
        Tool(name: "desktop_app", label: "Manage macOS application",
             description: "Manage macOS apps and windows. list_windows returns IDs and geometry in points. For resize pass width and height, for move pass x and y of the top left in desktop coordinates. Use quit, hide or create_shortcut only on explicit request. Use observe=true for further UI work.",
             parameters: object([
                "action": enumeration(["open", "activate", "maximize", "resize", "move", "minimize", "restore", "quit", "hide", "reveal", "create_shortcut", "list_running", "list_windows"]),
                "app": described(string, "App name or Bundle ID (optional for listing and operations on the current window)."),
                "window_id": described(number, "Optional window number from list_windows, scoped to the same app."),
                "width": number, "height": number, "x": number, "y": number,
                "destination": described(string, "Target folder/path for create_shortcut (default ~/Desktop)."),
                "observe": boolean
             ], required: ["action"])),
        Tool(name: "desktop_observe", label: "Observe application window",
             description: "Read a macOS window and get its actual controls or picture. Listing windows and inspecting media status do not read the window. Use auto by default (native controls plus visual fallback). Use read_text=true for exact visible text and labels.",
             parameters: object([
                "app": string, "window_id": described(number, "A window number from list_windows. Provide its app too."),
                "scope": described(enumeration(["foreground", "conversation"]), "With no app specified, choose the real current app or re-read the exact last window verified in this conversation. A new turn always requires a new observation before input."),
                "vision": boolean, "read_text": boolean, "mode": enumeration(["auto", "ax", "vision"])
             ])),
        Tool(name: "desktop_action", label: "Operate application window",
             description: "Operate the verified macOS window. Prefer native element indices or an exact unique label; an exact unique label can be re-resolved on a fresh observation in the app, while element indices and coordinates require the latest frame. For a search, type into the field with replace=true and submit=true (or call type directly after clicking that field on the same unchanged window without clicking it again), then inspect the result. For a draft omit submit. Scroll on the content pane with direction=up|down.",
             parameters: object([
                "observation": described(string, "Optional observation ID; omit for latest in this turn."),
                "kind": enumeration(["press", "set_text", "click", "double_click", "drag", "scroll", "key", "type"]),
                "app": described(string, "App name or bundle ID when resolving a unique label. Optional if already using a verified window."),
                "window_id": described(number, "Optional exact window ID when resolving a label in the named app."),
                "scope": described(enumeration(["foreground", "conversation"]), "Select the current foreground or the last verified conversation window for a label."),
                "element": string, "text": string,
                "label": described(string, "Exact unique visible AX/OCR label. Supply only one of label, element, or coordinates."),
                "track_title": described(string, "When playing one song from a desktop list, give the exact visible title on the row being activated."),
                "track_artist": described(string, "Give the artist visible on that same song row for playback readback."),
                "x": described(number, "X coordinate in latest visual observation (from upper-left)."),
                "y": described(number, "Y coordinate in latest visual observation (from upper-left)."),
                "toX": number, "toY": number,
                "anchor_x": described(number, "Optional wheel target width fraction (0–1)."),
                "anchor_y": described(number, "Optional wheel target height fraction (0–1 from top)."),
                "direction": described(enumeration(["up", "down"]), "Wheel direction (up=earlier, down=later)."),
                "delta": described(number, "Wheel magnitude in pixels (e.g. 300; legacy signed if direction omitted: +=up, -=down)."),
                "key": string, "replace": boolean, "submit": boolean, "observe_after": boolean,
                "read_text": described(boolean, "For scroll, run OCR on the updated window when exact text is needed.")
             ], required: ["kind"])),
        Tool(name: "local_files", label: "Find and read local files",
             description: "Search or list named folders, get info, reveal, open or read a user-specified local document.",
             parameters: object([
                "action": enumeration(fileActions), "path": string, "query": string, "limit": number
             ], required: ["action"])),
        Tool(name: "ego_browser", label: "Operate websites like a human in Ego browser",
             description: "Operate Ego Lite in this conversation’s own space. Use open or site_search, then the latest snapshot for click, fill, press or scroll. Refresh references after a new turn. Use hand_off for login and resume after the user returns control. close releases the owned space and preserves user pages.",
             parameters: object([
                "action": enumeration(["site_search", "search", "search_jd", "open", "snapshot", "read", "click", "follow", "fill", "press", "scroll", "tabs", "select_tab", "hand_off", "resume", "close"]),
                "site": described(string, "Platform for site_search: jd, taobao, tmall, xiaohongshu, bilibili, zhihu, weibo, douban, xianyu, or bing."),
                "query": described(string, "Search keywords for site_search/search/search_jd."),
                "url": described(string, "Homepage URL (site_search), page URL (open), or link (follow)."),
                "selector": described(string, "Target from latest snapshot ('@18', 'text=...', 'loc=role:...', or CSS) for click/fill/press."),
                "text": described(string, "Text to enter for fill."),
                "submit": described(boolean, "With fill, press Enter and wait for rendered results."),
                "key": described(string, "Key name for press (e.g. Enter, Tab, Escape, ArrowDown, PageDown)."),
                "direction": enumeration(["up", "down"]),
                "tab": described(string, "Tab label (e.g. p1, p2) for select_tab."),
                "full_page": described(boolean, "Capture full-page semantic content for snapshot/read/open.")
             ], required: ["action"])),
        Tool(name: "media_playback", label: "Control current media playback",
             description: "Read playback state or control the active media (pause, resume, seek, skip). For a named song or video search, read the selected desktop app with desktop_observe and use its search field with desktop_action. Status alone does not search or change the selection.",
             parameters: object([
                "action": enumeration(["status", "pause", "resume", "seek", "skip"]),
                "target": described(enumeration(["current", "bilibili_desktop", "bilibili_ego", "netease"]),
                                    "Default current foreground player; use specific target if named (use current if user says Bilibili while a Bilibili player is active)."),
                "seconds": described(number, "Required for seek (absolute seconds, e.g. 2:30=150) and skip (signed delta, e.g. +30/-10; use ±15 if unspecified).")
             ], required: ["action"])),
    ]
}
