import Foundation

/// A failed admission is a transport outcome, never assistant prose. The
/// descriptor comes from Pi' typed failure verdict, not response matching.
public struct TurnFailure: Equatable {
    public let code: String
    public let retryable: Bool
    public var json: JSON { .object(["code":.string(code),"retryable":.bool(retryable)]) }
    public init(_ data: JSON) {
        code=data["code"].string.isEmpty ? "unknown":data["code"].string
        retryable=data["retryable"] == .bool(true)
    }
    public var message: String {
        switch code {
        case "companion_setup": return "通话连接未准备好，请重试。"
        case "auth", "auth_permanent": return "模型登录已失效，请重新登录。"
        case "billing", "billing_unverified": return "模型额度不足，请检查账户。"
        case "rate_limit", "rate_limited": return "模型请求过于频繁，请稍后重试。"
        case "model_not_found", "format_error": return "模型配置需要检查，请打开设置。"
        case "server_error", "timeout", "stream_drop", "empty_response", "invalid_response": return "模型暂时没有回应，可以重试。"
        default: return "这次回复未能完成，可以重试。"
        }
    }
    public static func admissionError(_ error: Error) -> Self? {
        guard let rpc=error as? RPCError else { return nil }
        if rpc.data["details"].string == "companion_setup_failed" {
            return Self(.object(["code":.string("companion_setup"),"retryable":.bool(true)]))
        }
        guard rpc.data["details"].string == "admitted_turn_failed" || rpc.message.contains("admitted_turn_failed") else { return nil }
        return Self(.object(["code":.string("unknown"),"retryable":.bool(true)]))
    }
}

extension Transcript {
    public var currentFailure: TurnFailure? {
        let start=items.lastIndex { $0.kind == .user || $0.input["companionEvent"] == .bool(true) } ?? items.startIndex
        guard let item=items[start...].last(where: { !$0.input["turnFailure"].isNull }) else { return nil }
        return TurnFailure(item.input["turnFailure"])
    }
}
