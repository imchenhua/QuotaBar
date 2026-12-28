import Foundation

enum Workload: String, CaseIterable {
    case read = "长文阅读", balanced = "日常对话", write = "内容生成"

    // 固定总量为 100 万 tokens，避免把用量变化误作渠道价差。
    var inputShare: Int {
        switch self {
        case .read: return 90
        case .balanced: return 70
        case .write: return 30
        }
    }
    var mix: String { "输入 \(inputShare) 万 · 输出 \(100 - inputShare) 万" }
}

struct Rate: Identifiable {
    let id: String
    let input: Int
    let output: Int

    // 单价为每百万 tokens 的人民币分，合计后再四舍五入到分。
    func cost(_ workload: Workload) -> Int {
        (input * workload.inputShare + output * (100 - workload.inputShare) + 50) / 100
    }
}

func yuan(_ fen: Int) -> String { String(format: "¥%d.%02d", fen / 100, fen % 100) }

enum SampleModel: String, CaseIterable {
    case mini = "GPT-5 mini", gpt = "GPT-5", deep = "DeepSeek V3"

    func rates(discount: Bool) -> [Rate] {
        let scale = self == .mini ? 1 : self == .gpt ? 5 : 2
        let prices: [(String, Int, Int)] = self == .deep
            ? [("渠道 A", 130, 420), ("渠道 B", 80, 580), ("渠道 C", discount ? 100 : 200, discount ? 320 : 350)]
            : [("渠道 A", 120, 840), ("渠道 B", 180, 540), ("渠道 C", discount ? 150 : 260, discount ? 360 : 420)]
        return prices.map { Rate(id: $0.0, input: $0.1 * scale, output: $0.2 * scale) }
    }
}

struct PriceBook {
    var model = SampleModel.mini
    var workload = Workload.balanced
    var discount = false

    var ranked: [Rate] {
        model.rates(discount: discount).sorted {
            ($0.cost(workload), $0.id) < ($1.cost(workload), $1.id)
        }
    }
    var lowest: Int { ranked[0].cost(workload) }
    var saving: Int {
        let baseline = model.rates(discount: false).map { $0.cost(workload) }.min()!
        return baseline - lowest
    }
}
