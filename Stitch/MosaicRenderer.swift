import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

enum MosaicRenderer {
    struct Region {
        let mask: Mosaic
        let rect: CGRect
    }

    struct Effect {
        fileprivate enum Content {
            case mosaic(CGImage, destination: CGRect)
            case blur(CIImage, canvasToRaster: CGAffineTransform)
            case cover
        }

        fileprivate let region: Region
        fileprivate let content: Content
    }

    private static let renderer = CIContext(options: [.cacheIntermediates: false])

    static func regions(_ masks: [Mosaic], content: CGRect) -> [Region] {
        masks.map { mask in
            Region(mask: mask, rect: CGRect(x: content.minX + mask.rect.minX * content.width,
                                            y: content.maxY - mask.rect.maxY * content.height,
                                            width: mask.rect.width * content.width,
                                            height: mask.rect.height * content.height))
        }
    }

    static func drawEffects(_ regions: [Region], image: CGImage, imageRect: CGRect, visible: CGRect,
                            rasterScale: CGFloat, minimumBlock: CGFloat = 8,
                            background: CGColor = CGColor(gray: 1, alpha: 1), in context: CGContext) {
        let drawable = visible.intersection(imageRect)
        let effects = prepareEffects(regions.filter { $0.rect.intersects(drawable) },
                                     image: image, imageRect: imageRect, rasterScale: rasterScale,
                                     minimumBlock: minimumBlock, background: background)
        drawEffects(effects, visible: drawable, in: context)
    }

    static func prepareEffects(_ regions: [Region], image: CGImage, imageRect: CGRect,
                               rasterScale: CGFloat, minimumBlock: CGFloat = 8,
                               background: CGColor = CGColor(gray: 1, alpha: 1)) -> [Effect] {
        let regions = regions.filter { !$0.mask.solid && !$0.rect.intersection(imageRect).isEmpty }
        guard !regions.isEmpty else { return [] }

        let canvasToRaster = CGAffineTransform(a: rasterScale, b: 0, c: 0, d: rasterScale,
                                               tx: -imageRect.minX * rasterScale, ty: -imageRect.minY * rasterScale)
        let sourceRect = CGRect(x: 0, y: 0, width: imageRect.width * rasterScale, height: imageRect.height * rasterScale)
        let scaledImage = CIImage(cgImage: image).transformed(by: CGAffineTransform(
            scaleX: sourceRect.width / CGFloat(image.width), y: sourceRect.height / CGFloat(image.height)))
        let source = scaledImage.composited(over: CIImage(color: CIColor(cgColor: background)).cropped(to: sourceRect))
        let rasterToCanvas = canvasToRaster.inverted()
        return regions.map { region in
            let target = CGRect(x: (region.rect.minX - imageRect.minX) * rasterScale,
                                y: (region.rect.minY - imageRect.minY) * rasterScale,
                                width: region.rect.width * rasterScale, height: region.rect.height * rasterScale)
            let area = target.intersection(sourceRect)
            let sourceArea = area.integral.intersection(sourceRect)
            let block = max(minimumBlock, min(target.width, target.height) / 8)
            let input = source.clamped(to: sourceArea)
            if region.mask.blur == true {
                let blur = CIFilter.gaussianBlur()
                blur.inputImage = input
                blur.radius = Float(min(minimumBlock * 3, block))
                let content = blur.outputImage.map { Effect.Content.blur($0, canvasToRaster: canvasToRaster) } ?? .cover
                return Effect(region: region, content: content)
            }

            let gridToRaster = CGAffineTransform(a: block, b: 0, c: 0, d: block,
                                                 tx: target.minX, ty: target.maxY)
            let rasterToGrid = gridToRaster.inverted()
            let cells = area.applying(rasterToGrid).integral
            guard let pixels = renderer.createCGImage(input.transformed(by: rasterToGrid), from: cells) else {
                return Effect(region: region, content: .cover)
            }
            let destination = cells.applying(gridToRaster).applying(rasterToCanvas)
            return Effect(region: region, content: .mosaic(pixels, destination: destination))
        }
    }

    static func drawEffects(_ effects: [Effect], visible: CGRect, in context: CGContext) {
        guard !visible.isEmpty else { return }
        for effect in effects where effect.region.rect.intersects(visible) {
            let region = effect.region
            context.saveGState()
            context.clip(to: visible)
            clip(region, in: context)
            context.interpolationQuality = .none
            switch effect.content {
            case let .mosaic(pixels, destination):
                context.draw(pixels, in: destination)
            case let .blur(filtered, canvasToRaster):
                let output = region.rect.intersection(visible).applying(canvasToRaster).integral
                if let pixels = renderer.createCGImage(filtered, from: output) {
                    context.draw(pixels, in: output.applying(canvasToRaster.inverted()))
                } else {
                    cover(region, in: context)
                }
            case .cover:
                cover(region, in: context)
            }
            context.restoreGState()
        }
    }

    static func drawCovers(_ regions: [Region], visible: CGRect, in context: CGContext) {
        for region in regions where region.mask.solid && region.rect.intersects(visible) {
            context.saveGState()
            clip(region, in: context)
            cover(region, in: context)
            context.restoreGState()
        }
    }

    private static func clip(_ region: Region, in context: CGContext) {
        if region.mask.ellipse {
            context.addEllipse(in: region.rect)
            context.clip()
        } else {
            context.clip(to: region.rect)
        }
    }

    private static func cover(_ region: Region, in context: CGContext) {
        context.setFillColor(CGColor(gray: 42.0 / 255, alpha: 1))
        context.fill(region.rect)
    }
}
