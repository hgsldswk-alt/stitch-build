import UIKit
import ImageIO
import UniformTypeIdentifiers

enum Seed {
    @MainActor static func gridImage(_ index: Int) throws -> URL {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240), format: format)
        let image = renderer.image { context in
            UIColor(hue: CGFloat(index) / 13, saturation: 0.23, brightness: 0.96, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 240, height: 240))
            ("\(index)" as NSString).draw(at: CGPoint(x: 83, y: 81),
                withAttributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 58, weight: .bold),
                                 .foregroundColor: UIColor.black])
        }
        let url = try ProjectStore.uniqueInput()
        guard let data = image.jpegData(compressionQuality: 0.92) else { throw StitchError.image }
        try data.write(to: url, options: .atomic)
        return url
    }

    static func images() throws -> [Source] {
        let width = 540
        let height = 890
        let report = [0, 490, 1_230, 1_730]
        let profileHeader = Launch.seed && Launch.screenshots
        let titleX: CGFloat = profileHeader ? 74 : 25
        let text = ["seed.1", "seed.2", "seed.3", "seed.4", "seed.5", "seed.6", "seed.7", "seed.8"]
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return try report.enumerated().map { index, offset in
            let image = renderer.image { context in
                UIColor(red: 0.95, green: 0.95, blue: 0.93, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                for i in 0..<32 {
                    let y = 63 + i * 86 - offset
                    guard !(1_130...1_380).contains(i * 86) else { continue }
                    let x = i.isMultiple(of: 2) ? 24 : 137 + 11 * (i % 5)
                    let bubble = CGRect(x: x, y: y, width: 285 + 19 * (i % 4), height: 46 + 9 * (i % 3))
                    (i.isMultiple(of: 2) ? UIColor.white : UIColor(red: 1, green: 0.83, blue: 0.78, alpha: 1)).setFill()
                    UIBezierPath(roundedRect: bubble, cornerRadius: 14).fill()
                    (L.t(text[(i * 3) % text.count]) as NSString).draw(in: bubble.insetBy(dx: 12, dy: 10),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 19, weight: .medium),
                                         .foregroundColor: UIColor(red: 0.14, green: 0.21, blue: 0.35, alpha: 1)])
                    UIColor(red: 0.26, green: 0.33, blue: 0.45, alpha: 1).setFill()
                    let mark = CGRect(x: x + 14, y: y + 38, width: 56 + 17 * (i % 7), height: 2)
                    context.fill(mark)
                }
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: 59))
                context.fill(CGRect(x: 0, y: height - 45, width: width, height: 45))
                if profileHeader {
                    UIColor(red: 0.30, green: 0.50, blue: 0.76, alpha: 1).setFill()
                    UIBezierPath(ovalIn: CGRect(x: 24, y: 10, width: 38, height: 38)).fill()
                    UIColor.white.setFill()
                    UIBezierPath(ovalIn: CGRect(x: 38, y: 16, width: 10, height: 10)).fill()
                    UIBezierPath(roundedRect: CGRect(x: 33, y: 29, width: 20, height: 12), cornerRadius: 6).fill()
                }
                (L.t("seed.title") as NSString).draw(at: CGPoint(x: titleX, y: 16),
                    withAttributes: [.font: UIFont.boldSystemFont(ofSize: 24), .foregroundColor: UIColor.black])
                UIColor.darkGray.setFill()
                context.fill(CGRect(x: 200, y: height - 15, width: 140, height: 5))
                UIColor.systemGray5.setFill()
                context.fill(CGRect(x: 23, y: height - 40, width: 470, height: 16))
            }
            let id = "seed-\(index)"
            let url = ProjectStore.inputs.appendingPathComponent(id)
            if !FileManager.default.fileExists(atPath: url.path), let data = image.pngData() { try data.write(to: url, options: .atomic) }
            return try Screenshots.imported(url, date: Date(timeIntervalSince1970: 1_785_569_000 + Double(index)), id: id)
        }
    }
}
