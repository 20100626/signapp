import Foundation
import WebKit

/// 线路地址：优先用服务器发布口（ntfy）上的最新地址，拿不到就退回包里写死的两条。
enum EndpointResolver {

    /// 包里写死的兜底线路（换隧道后不用重编译，只要发布口更新过就能自愈）
    static let builtin: [String] = [
        "https://fanyin-production.up.railway.app",
        "https://follc-112-126-95-116.run.pinggy-free.link"
    ]

    /// 和 App 里同一个发布口：最后一条消息就是「主线路|备用线路」
    static let topicURL = "https://ntfy.sh/vr-yufan-2f9a3c/json?poll=1&since=all"

    /// 返回第一个真正能连上的地址
    static func resolve(completion: @escaping (URL?) -> Void) {
        fetchPublished { published in
            var list: [String] = []
            for item in published + builtin where !list.contains(item) {
                list.append(item)
            }
            probe(list, index: 0, completion: completion)
        }
    }

    private static func fetchPublished(_ done: @escaping ([String]) -> Void) {
        guard let u = URL(string: topicURL) else { return done([]) }
        var req = URLRequest(url: u, timeoutInterval: 4)
        req.setValue("1", forHTTPHeaderField: "X-Pinggy-No-Screen")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data = data, let text = String(data: data, encoding: .utf8) else { return done([]) }
            var last = ""
            for line in text.split(separator: "\n") {
                guard let d = line.data(using: .utf8) else { continue }
                guard let any = try? JSONSerialization.jsonObject(with: d) else { continue }
                guard let obj = any as? [String: Any] else { continue }
                guard let msg = obj["message"] as? String, !msg.isEmpty else { continue }
                last = msg
            }
            let parts = last.split(separator: "|").map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            done(parts.filter { $0.hasPrefix("http") })
        }.resume()
    }

    private static func probe(_ list: [String], index: Int, completion: @escaping (URL?) -> Void) {
        guard index < list.count else { return completion(nil) }
        guard let base = URL(string: list[index]) else {
            return probe(list, index: index + 1, completion: completion)
        }
        var req = URLRequest(url: base.appendingPathComponent("api/ver"), timeoutInterval: 4)
        req.setValue("1", forHTTPHeaderField: "X-Pinggy-No-Screen")
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            if let h = resp as? HTTPURLResponse, h.statusCode == 200 {
                completion(base)
            } else {
                probe(list, index: index + 1, completion: completion)
            }
        }.resume()
    }
}
