import SwiftUI
import AppKit

@main struct PricePreviewRegression {
    @MainActor static func main() throws {
        let original = PriceBook()
        precondition(original.lowest == 288 && original.ranked.first?.id == "渠道 B")
        precondition(PriceBook(workload: .read).ranked.first?.id == "渠道 A")
        precondition(PriceBook(workload: .write).ranked.first?.id == "渠道 C")
        precondition(PriceBook(discount: true).lowest == 213 && PriceBook(discount: true).saving == 75)
        precondition(yuan(5) == "¥0.05" && yuan(1234) == "¥12.34")
        for model in SampleModel.allCases {
            for workload in Workload.allCases {
                for discount in [true, false] {
                    let book = PriceBook(model: model, workload: workload, discount: discount)
                    let totals = book.ranked.map { $0.cost(workload) }
                    precondition(totals.count == 3 && totals.sorted() == totals)
                    precondition(book.lowest > 0 && book.saving >= 0)
                    precondition(book.lowest + book.saving == PriceBook(model: model, workload: workload).lowest)
                }
            }
        }
        print("通过：18 种报价组合、计费口径、降价与排序")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let state = PreviewState()
        let host = NSHostingView(rootView: PricePanel(state: state))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        func render(_ name: String) throws -> NSSize {
            for _ in 0..<2 {
                RunLoop.current.run(until: Date().addingTimeInterval(0.28))
                window.setContentSize(host.fittingSize)
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                host.layoutSubtreeIfNeeded()
            }
            let size = host.fittingSize
            print(name, size)
            precondition(size.width == 360 && size.height >= 200 && size.height <= 480)
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let output = URL(fileURLWithPath: "build/price-\(name).png")
            try bitmap.representation(using: .png, properties: [:])!.write(to: output)
            return size
        }
        window.appearance = NSAppearance(named: .aqua)
        let home = try render("home")
        state.comparing = true
        let detail = try render("detail")
        precondition(detail.height > home.height)
        state.book.discount = true
        let sale = try render("sale")
        precondition(sale == detail)
        state.book.model = .gpt
        state.book.workload = .write
        window.appearance = NSAppearance(named: .darkAqua)
        let dark = try render("dark")
        precondition(dark == detail)
        state.comparing = false
        let back = try render("back")
        precondition(back == home && state.book.model == .gpt && state.book.workload == .write)
        print("通过：明暗外观、进入与返回、保留选择、变价前后布局稳定")
    }
}
