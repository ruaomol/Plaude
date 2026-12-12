import Foundation
@main struct ReferenceIconChecks {
    static func main() throws {
        let data = try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
        let source = try JSONSerialization.jsonObject(with:data) as! [String:Any]
        precondition(ReferenceIconMetrics.animated == Set(source["animated"] as! [String]))
        let pairs = source["weights"] as! [[String:Double]]
        for pair in pairs {
            precondition(abs(ReferenceIconMetrics.weight(pair["size"]!)-pair["weight"]!)<0.001,"Native optical weight diverges from original Icon")
        }
        print("PASS: source icon animation set and \(pairs.count) native optical-size weights")
    }
}
