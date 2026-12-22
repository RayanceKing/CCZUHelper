//
//  LibraryCaptchaSolver.swift
//  CCZUHelper
//
//  图书馆选座点选验证码的本地识别：字形分割（颜色/轮廓）+ 形状匹配。
//
//  验证码的风景底图始终固定，叠加的手写汉字是紫/蓝/红/品红色系，与绿色
//  山体和天蓝天空区分明显，因此可以直接按颜色阈值提取出干净的字形掩膜，
//  不再依赖带背景的裁剪块相似度：
//  1. best_v3 检测场景手写字的候选框（漏检时用颜色掩膜连通域兜底）；
//  2. 从背景图提取彩色文字掩膜并去噪，提示字图用 Otsu 提取字形，并用霍夫
//     直线检测剔除穿过提示字的长干扰线；
//  3. 候选字按每个检测框裁剪，旋转 ±28° 搜索，归一化到 80×80 后与提示字
//     做 92 分位对称倒角距离（高分位更能惩罚形状局部不匹配，对细笔画提示字更稳定）；
//  4. 距离最小者作为建议点。字形提取不可用时回退到 v8_encoder 向量匹配。
//  模型来自 CCZUKit 同源的 Text_select_captcha v8 流水线，已转换为 Core ML
//  并放在 Models/CaptchaModels 下，推理全程离线、不发送任何图片到服务器。
//

import Foundation
import CoreML
import CoreGraphics
import ImageIO

/// 本地识别给出的建议（坐标为相对背景图宽高的 0~1 归一化值）。
struct LibraryCaptchaSuggestion: Sendable {
    let normalizedPoint: CGPoint
    let confidence: Float
    let margin: Float
    let candidateCount: Int
    let boxes: [CGRect]
}

actor LibraryCaptchaSolver {
    static let shared = LibraryCaptchaSolver()

    private static let detectorName = "best_v3"
    private static let encoderName = "v8_encoder"
    private static let detectorSize = 640
    private static let detectorPad: UInt8 = 114
    private static let encoderSize = 112
    private static let encoderPad: UInt8 = 128
    private static let detectorConfidence: Float = 0.3

    private var detectorModel: MLModel?
    private var encoderModel: MLModel?
    private var detectorLoadFailed = false
    private var encoderLoadFailed = false

    /// 识别当前验证码，返回最可能的点击位置；任何环节不可用时返回 nil（回退手动点选）。
    func suggest(imageData: Data, wordImageData: Data, count: Int = 1) async -> LibraryCaptchaSuggestion? {
        guard count == 1 else { return nil }
        guard let background = Self.decodeBuffer(imageData),
              let word = Self.decodeBuffer(wordImageData),
              background.width > 0, background.height > 0,
              word.width > 0, word.height > 0 else { return nil }

        let boxes = detectBoxes(in: background)
        if let matched = Self.shapeMatchSuggestion(background: background, word: word, boxes: boxes) {
            return matched
        }
        // 色彩/轮廓方式不可用时回退到原有编码向量匹配。
        return encoderSuggestion(background: background, word: word, boxes: boxes)
    }

    private func detectBoxes(in background: PixelBuffer) -> [CGRect] {
        guard let detector = loadDetector(),
              let detection = Self.detectorInput(background),
              let output = Self.predict(detector, input: detection.array, output: "output0") else { return [] }
        return Self.decodeDetections(
            output,
            scale: detection.scale,
            offset: detection.offset,
            imageWidth: background.width,
            imageHeight: background.height
        )
    }

    /// 原有的编码向量匹配，作为颜色掩膜不可用时的兜底。
    private func encoderSuggestion(background: PixelBuffer, word: PixelBuffer, boxes: [CGRect]) -> LibraryCaptchaSuggestion? {
        guard !boxes.isEmpty, let encoder = loadEncoder() else { return nil }
        let prompt = Self.cropPrompt(from: word)
        guard let promptEmbedding = Self.embed(prompt, model: encoder) else { return nil }

        var bestIndex = -1
        var bestSimilarity: Float = -1
        var secondSimilarity: Float = -1
        for (index, box) in boxes.enumerated() {
            guard let crop = Self.crop(background, rect: box.insetBy(dx: -1, dy: -1)) else { continue }
            guard let embedding = Self.embed(crop, model: encoder) else { continue }
            let similarity = Self.cosine(promptEmbedding, embedding)
            if similarity > bestSimilarity {
                secondSimilarity = bestSimilarity
                bestSimilarity = similarity
                bestIndex = index
            } else if similarity > secondSimilarity {
                secondSimilarity = similarity
            }
        }
        guard bestIndex >= 0 else { return nil }

        let width = CGFloat(background.width)
        let height = CGFloat(background.height)
        let chosen = boxes[bestIndex]
        let point = CGPoint(x: chosen.midX / width, y: chosen.midY / height)
        let normalizedBoxes = boxes.map {
            CGRect(x: $0.minX / width, y: $0.minY / height, width: $0.width / width, height: $0.height / height)
        }
        return LibraryCaptchaSuggestion(
            normalizedPoint: point,
            confidence: bestSimilarity,
            margin: bestSimilarity - max(secondSimilarity, -1),
            candidateCount: boxes.count,
            boxes: normalizedBoxes
        )
    }

    // MARK: - 模型加载

    private func loadDetector() -> MLModel? {
        if let detectorModel { return detectorModel }
        if detectorLoadFailed { return nil }
        if let model = Self.loadModel(named: Self.detectorName) {
            detectorModel = model
            return model
        }
        detectorLoadFailed = true
        return nil
    }

    private func loadEncoder() -> MLModel? {
        if let encoderModel { return encoderModel }
        if encoderLoadFailed { return nil }
        if let model = Self.loadModel(named: Self.encoderName) {
            encoderModel = model
            return model
        }
        encoderLoadFailed = true
        return nil
    }

    private nonisolated static func loadModel(named name: String) -> MLModel? {
        guard let url = modelURL(named: name) else { return nil }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        if url.pathExtension == "mlmodelc" {
            return try? MLModel(contentsOf: url, configuration: configuration)
        }
        // 若工程未自动编译 .mlpackage，则运行时编译一次。
        guard let compiled = try? MLModel.compileModel(at: url) else { return nil }
        return try? MLModel(contentsOf: compiled, configuration: configuration)
    }

    private nonisolated static func modelURL(named name: String) -> URL? {
        let bundle = Bundle.main
        if let url = bundle.url(forResource: name, withExtension: "mlmodelc") {
            return url
        }
        if let url = bundle.url(forResource: name, withExtension: "mlpackage") {
            return url
        }
        for ext in ["mlmodelc", "mlpackage"] {
            if let urls = bundle.urls(forResourcesWithExtension: ext, subdirectory: nil),
               let match = urls.first(where: { $0.deletingPathExtension().lastPathComponent == name }) {
                return match
            }
        }
        // 模型可能位于子目录（如 Resources/CaptchaModels），递归兜底。
        if let enumerator = FileManager.default.enumerator(at: bundle.bundleURL, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator {
                let component = url.lastPathComponent
                if component == "\(name).mlmodelc" || component == "\(name).mlpackage" {
                    return url
                }
            }
        }
        return nil
    }

    private nonisolated static func predict(_ model: MLModel, input: MLMultiArray, output: String) -> MLMultiArray? {
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["images": input]),
              let result = try? model.prediction(from: provider),
              let value = result.featureValue(for: output)?.multiArrayValue else { return nil }
        return value
    }

    // MARK: - 像素缓冲

    private struct PixelBuffer {
        let width: Int
        let height: Int
        var bytes: [UInt8] // RGBA8，行优先，自上而下，不透明
    }

    private nonisolated static func decodeBuffer(_ data: Data) -> PixelBuffer? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return PixelBuffer(width: width, height: height, bytes: bytes)
    }

    // MARK: - 缩放与 letterbox

    /// 双三次缩放，与 OpenCV INTER_CUBIC（a = -0.75）的像素中心对齐方式一致。
    private nonisolated static func resize(_ source: PixelBuffer, width: Int, height: Int) -> PixelBuffer {
        if source.width == width && source.height == height { return source }
        var output = [UInt8](repeating: 255, count: width * height * 4)
        let xTaps = taps(sourceCount: source.width, destCount: width)
        let yTaps = taps(sourceCount: source.height, destCount: height)
        let sw = source.width
        source.bytes.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst in
                for y in 0..<height {
                    let yt = yTaps[y]
                    let dstRow = y * width * 4
                    for x in 0..<width {
                        let xt = xTaps[x]
                        var r: Float = 0, g: Float = 0, b: Float = 0
                        for j in 0..<4 {
                            let wy = yt.weights[j]
                            if wy == 0 { continue }
                            let rowBase = yt.indices[j] * sw * 4
                            for i in 0..<4 {
                                let w = wy * xt.weights[i]
                                let p = rowBase + xt.indices[i] * 4
                                r += w * Float(src[p])
                                g += w * Float(src[p + 1])
                                b += w * Float(src[p + 2])
                            }
                        }
                        let p = dstRow + x * 4
                        dst[p] = UInt8(clamping: Int(r.rounded()))
                        dst[p + 1] = UInt8(clamping: Int(g.rounded()))
                        dst[p + 2] = UInt8(clamping: Int(b.rounded()))
                        dst[p + 3] = 255
                    }
                }
            }
        }
        return PixelBuffer(width: width, height: height, bytes: output)
    }

    private struct Taps {
        let indices: [Int]
        let weights: [Float]
    }

    private nonisolated static func cubicWeight(_ x: Float) -> Float {
        let a: Float = -0.75
        let v = abs(x)
        if v <= 1 {
            return ((a + 2) * v - (a + 3)) * v * v + 1
        }
        if v < 2 {
            return ((a * v - 5 * a) * v + 8 * a) * v - 4 * a
        }
        return 0
    }

    private nonisolated static func reflect101(_ index: Int, _ count: Int) -> Int {
        if count <= 1 { return 0 }
        var value = index
        while value < 0 || value >= count {
            if value < 0 { value = -value } else { value = 2 * (count - 1) - value }
        }
        return value
    }

    private nonisolated static func taps(sourceCount: Int, destCount: Int) -> [Taps] {
        var result: [Taps] = []
        result.reserveCapacity(destCount)
        let scale = Double(sourceCount) / Double(destCount)
        for dst in 0..<destCount {
            let src = (Double(dst) + 0.5) * scale - 0.5
            let origin = Int(floor(src))
            var indices: [Int] = []
            var weights: [Float] = []
            var sum: Float = 0
            for i in 0..<4 {
                let tap = origin - 1 + i
                let weight = cubicWeight(Float(src - Double(tap)))
                indices.append(reflect101(tap, sourceCount))
                weights.append(weight)
                sum += weight
            }
            if abs(sum) < 1e-6 { sum = 1 }
            for i in 0..<4 { weights[i] /= sum }
            result.append(Taps(indices: indices, weights: weights))
        }
        return result
    }

    private nonisolated static func letterbox(
        _ source: PixelBuffer,
        size: Int,
        pad: UInt8
    ) -> (buffer: PixelBuffer, scale: Double, offsetX: Int, offsetY: Int) {
        let scale = min(Double(size) / Double(source.width), Double(size) / Double(source.height))
        let newWidth = max(1, Int((Double(source.width) * scale).rounded()))
        let newHeight = max(1, Int((Double(source.height) * scale).rounded()))
        let resized = resize(source, width: newWidth, height: newHeight)
        let offsetX = (size - newWidth) / 2
        let offsetY = (size - newHeight) / 2
        var canvas = [UInt8](repeating: pad, count: size * size * 4)
        for i in stride(from: 3, to: canvas.count, by: 4) { canvas[i] = 255 }
        canvas.withUnsafeMutableBufferPointer { dst in
            resized.bytes.withUnsafeBufferPointer { src in
                for y in 0..<newHeight {
                    let srcStart = y * newWidth * 4
                    let dstStart = ((offsetY + y) * size + offsetX) * 4
                    guard let srcBase = src.baseAddress, let dstBase = dst.baseAddress else { continue }
                    dstBase.advanced(by: dstStart).update(from: srcBase.advanced(by: srcStart), count: newWidth * 4)
                }
            }
        }
        return (PixelBuffer(width: size, height: size, bytes: canvas), scale, offsetX, offsetY)
    }

    private nonisolated static func crop(_ source: PixelBuffer, rect: CGRect) -> PixelBuffer? {
        let x0 = max(0, Int(floor(rect.minX)))
        let y0 = max(0, Int(floor(rect.minY)))
        let x1 = min(source.width, Int(ceil(rect.maxX)))
        let y1 = min(source.height, Int(ceil(rect.maxY)))
        let width = x1 - x0
        let height = y1 - y0
        guard width > 0, height > 0 else { return nil }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            let srcStart = ((y0 + row) * source.width + x0) * 4
            let dstStart = row * width * 4
            bytes.replaceSubrange(dstStart..<(dstStart + width * 4), with: source.bytes[srcStart..<(srcStart + width * 4)])
        }
        return PixelBuffer(width: width, height: height, bytes: bytes)
    }

    // MARK: - 检测

    private struct DetectorInput {
        let array: MLMultiArray
        let scale: Double
        let offsetX: Int
        let offsetY: Int
        var offset: (x: Int, y: Int) { (offsetX, offsetY) }
    }

    private nonisolated static func detectorInput(_ background: PixelBuffer) -> DetectorInput? {
        let size = detectorSize
        let lb = letterbox(background, size: size, pad: detectorPad)
        guard let array = try? MLMultiArray(shape: [1, 3, size as NSNumber, size as NSNumber], dataType: .float32) else { return nil }
        let plane = size * size
        let pointer = array.dataPointer.bindMemory(to: Float.self, capacity: 3 * plane)
        let bytes = lb.buffer.bytes
        for i in 0..<plane {
            let p = i * 4
            pointer[i] = Float(bytes[p]) / 255
            pointer[plane + i] = Float(bytes[p + 1]) / 255
            pointer[2 * plane + i] = Float(bytes[p + 2]) / 255
        }
        return DetectorInput(array: array, scale: lb.scale, offsetX: lb.offsetX, offsetY: lb.offsetY)
    }

    private nonisolated static func decodeDetections(
        _ array: MLMultiArray,
        scale: Double,
        offset: (x: Int, y: Int),
        imageWidth: Int,
        imageHeight: Int
    ) -> [CGRect] {
        let count = array.count
        guard count >= 6 else { return [] }
        let pointer = array.dataPointer.bindMemory(to: Float.self, capacity: count)
        let rows = count / 6
        let width = Double(imageWidth)
        let height = Double(imageHeight)
        var boxes: [CGRect] = []
        for row in 0..<rows {
            let base = row * 6
            let score = pointer[base + 4]
            guard score >= detectorConfidence else { continue }
            let cls = pointer[base + 5]
            guard abs(cls) < 0.5 else { continue } // 仅取 target（场景字）
            let rawX1 = (Double(pointer[base]) - Double(offset.x)) / scale
            let rawY1 = (Double(pointer[base + 1]) - Double(offset.y)) / scale
            let rawX2 = (Double(pointer[base + 2]) - Double(offset.x)) / scale
            let rawY2 = (Double(pointer[base + 3]) - Double(offset.y)) / scale
            let x1 = Int(max(0, min(width, rawX1)))
            let y1 = Int(max(0, min(height, rawY1)))
            let x2 = Int(max(0, min(width, rawX2)))
            let y2 = Int(max(0, min(height, rawY2)))
            guard x2 - x1 >= 4, y2 - y1 >= 4 else { continue }
            let candidate = CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
            // 同一目标有时会被模型重复检出，按 IoU 去重避免重复候选参与打分。
            let duplicated = boxes.contains { existing in
                let inter = existing.intersection(candidate)
                guard !inter.isNull, inter.width > 0, inter.height > 0 else { return false }
                let interArea = inter.width * inter.height
                let unionArea = existing.width * existing.height + candidate.width * candidate.height - interArea
                return unionArea > 0 && interArea / unionArea > 0.5
            }
            guard !duplicated else { continue }
            boxes.append(candidate)
        }
        return boxes
    }

    // MARK: - 编码

    private nonisolated static func cropPrompt(from word: PixelBuffer) -> PixelBuffer {
        let width = word.width
        let height = word.height
        var minX = width, minY = height, maxX = -1, maxY = -1
        let bytes = word.bytes
        for y in 0..<height {
            for x in 0..<width {
                let p = (y * width + x) * 4
                let gray = 0.299 * Double(bytes[p]) + 0.587 * Double(bytes[p + 1]) + 0.114 * Double(bytes[p + 2])
                if gray < 245 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return word }
        let rect = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        return crop(word, rect: rect) ?? word
    }

    private nonisolated static func encoderInput(_ image: PixelBuffer) -> MLMultiArray? {
        let size = encoderSize
        let lb = letterbox(image, size: size, pad: encoderPad)
        let plane = size * size
        let bytes = lb.buffer.bytes

        var red = [Float](repeating: 0, count: plane)
        var green = [Float](repeating: 0, count: plane)
        var blue = [Float](repeating: 0, count: plane)
        var sum = [Double](repeating: 0, count: 3)
        var sumSquares = [Double](repeating: 0, count: 3)
        for i in 0..<plane {
            let p = i * 4
            let r = Float(bytes[p]) / 255
            let g = Float(bytes[p + 1]) / 255
            let b = Float(bytes[p + 2]) / 255
            red[i] = r
            green[i] = g
            blue[i] = b
            sum[0] += Double(r); sumSquares[0] += Double(r) * Double(r)
            sum[1] += Double(g); sumSquares[1] += Double(g) * Double(g)
            sum[2] += Double(b); sumSquares[2] += Double(b) * Double(b)
        }

        guard let array = try? MLMultiArray(shape: [1, 4, size as NSNumber, size as NSNumber], dataType: .float32) else { return nil }
        let pointer = array.dataPointer.bindMemory(to: Float.self, capacity: 4 * plane)
        let n = Double(plane)
        let channels = [red, green, blue]
        for c in 0..<3 {
            let mean = sum[c] / n
            let variance = max(0, sumSquares[c] / n - mean * mean)
            let std = Float(max(sqrt(variance), 1e-6))
            let meanF = Float(mean)
            let channel = channels[c]
            let offset = c * plane
            for i in 0..<plane {
                pointer[offset + i] = (channel[i] - meanF) / std
            }
        }

        // 第 4 通道：letterbox 后 RGB 图的 Sobel 梯度幅值 / 4，夹到 0~1。
        var gray = [Float](repeating: 0, count: plane)
        for i in 0..<plane {
            let p = i * 4
            let value = (0.299 * Float(bytes[p]) + 0.587 * Float(bytes[p + 1]) + 0.114 * Float(bytes[p + 2])).rounded()
            gray[i] = value / 255
        }
        let channelOffset = 3 * plane
        for y in 0..<size {
            let yUp = reflect101(y - 1, size) * size
            let yMid = y * size
            let yDown = reflect101(y + 1, size) * size
            for x in 0..<size {
                let xLeft = reflect101(x - 1, size)
                let xRight = reflect101(x + 1, size)
                let topLeft = gray[yUp + xLeft]
                let topMid = gray[yUp + x]
                let topRight = gray[yUp + xRight]
                let midLeft = gray[yMid + xLeft]
                let midRight = gray[yMid + xRight]
                let bottomLeft = gray[yDown + xLeft]
                let bottomMid = gray[yDown + x]
                let bottomRight = gray[yDown + xRight]
                let gx = -topLeft + topRight - 2 * midLeft + 2 * midRight - bottomLeft + bottomRight
                let gy = -topLeft - 2 * topMid - topRight + bottomLeft + 2 * bottomMid + bottomRight
                let magnitude = sqrt(gx * gx + gy * gy) / 4
                pointer[channelOffset + yMid + x] = min(max(magnitude, 0), 1)
            }
        }
        return array
    }

    private nonisolated static func embed(_ image: PixelBuffer, model: MLModel) -> [Float]? {
        guard let input = encoderInput(image) else { return nil }
        guard let output = predict(model, input: input, output: "embedding") else { return nil }
        let count = output.count
        let pointer = output.dataPointer.bindMemory(to: Float.self, capacity: count)
        return Array(UnsafeBufferPointer(start: pointer, count: count))
    }

    private nonisolated static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        let count = min(a.count, b.count)
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        for i in 0..<count {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        guard normA > 0, normB > 0 else { return 0 }
        return dot / sqrt(normA * normB)
    }

    // MARK: - 颜色掩膜与形状匹配
    //
    // 验证码的风景底图固定不变，叠加的手写汉字使用紫/蓝/红/品红色系，
    // 与以绿色、天蓝为主的背景颜色差异明显：可先按颜色阈值提取干净字形，
    // 再与提示字掩膜做旋转搜索 + 92 分位倒角距离匹配，明显优于直接对
    // 带背景的裁剪块做向量相似度比较。

    private struct MaskGrid {
        let width: Int
        let height: Int
        var pixels: [UInt8] // 0 / 1
    }

    private nonisolated static func shapeMatchSuggestion(
        background: PixelBuffer,
        word: PixelBuffer,
        boxes: [CGRect]
    ) -> LibraryCaptchaSuggestion? {
        let size = 80
        let fullMask = glyphMask(from: background)
        let promptGrid = promptMask(from: word)
        guard let prompt = normalizeMask(promptGrid, size: size, rotationDegrees: 0) else { return nil }
        let promptDT = distanceTransform(prompt, size: size)

        // 以检测框为主；若有字形连通域未被任何检测框覆盖（漏检），再补进来。
        var candidateBoxes = boxes
        for componentBox in componentBoxes(from: fullMask) {
            let center = CGPoint(x: componentBox.midX, y: componentBox.midY)
            if boxes.contains(where: { $0.contains(center) }) { continue }
            candidateBoxes.append(componentBox)
        }
        guard !candidateBoxes.isEmpty else { return nil }

        struct Candidate {
            let box: CGRect
            let center: CGPoint
            let score: Float
        }
        var candidates: [Candidate] = []
        candidates.reserveCapacity(candidateBoxes.count)

        for box in candidateBoxes {
            guard let local = cropMask(fullMask, rect: box),
                  let bounds = maskBounds(local),
                  maskCount(local) >= 25 else { continue }
            var best = Float.greatestFiniteMagnitude
            for step in -7...7 {
                let degrees = Double(step * 4)
                guard let normalized = normalizeMask(local, size: size, rotationDegrees: degrees) else { continue }
                let score = chamferScore(candidate: normalized, prompt: prompt, promptDT: promptDT, size: size)
                if score < best { best = score }
            }
            guard best.isFinite else { continue }
            let originX = max(0, Int(floor(box.minX)))
            let originY = max(0, Int(floor(box.minY)))
            let tight = CGRect(
                x: originX + bounds.minX,
                y: originY + bounds.minY,
                width: bounds.maxX - bounds.minX + 1,
                height: bounds.maxY - bounds.minY + 1
            )
            candidates.append(Candidate(box: tight, center: CGPoint(x: tight.midX, y: tight.midY), score: best))
        }
        guard !candidates.isEmpty else { return nil }
        candidates.sort { $0.score < $1.score }

        let bestCandidate = candidates[0]
        let margin: Float
        if candidates.count > 1 {
            margin = max(0, candidates[1].score - bestCandidate.score)
        } else {
            margin = 2
        }
        let confidence = 1 / (1 + exp(-Double(margin)))
        let width = CGFloat(background.width)
        let height = CGFloat(background.height)
        let point = CGPoint(x: bestCandidate.center.x / width, y: bestCandidate.center.y / height)
        let normalizedBoxes = candidates.map {
            CGRect(
                x: $0.box.minX / width,
                y: $0.box.minY / height,
                width: $0.box.width / width,
                height: $0.box.height / height
            )
        }
        return LibraryCaptchaSuggestion(
            normalizedPoint: point,
            confidence: Float(confidence),
            margin: margin,
            candidateCount: candidates.count,
            boxes: normalizedBoxes
        )
    }

    private nonisolated static func glyphMask(from image: PixelBuffer) -> MaskGrid {
        let width = image.width
        let height = image.height
        let total = width * height
        var pixels = [UInt8](repeating: 0, count: total)
        image.bytes.withUnsafeBufferPointer { src in
            for i in 0..<total {
                let p = i * 4
                if isGlyphColor(r: Int(src[p]), g: Int(src[p + 1]), b: Int(src[p + 2])) {
                    pixels[i] = 1
                }
            }
        }
        var grid = MaskGrid(width: width, height: height, pixels: pixels)
        let components = componentLists(grid)
        for component in components where component.count < 12 {
            for index in component { grid.pixels[index] = 0 }
        }
        return grid
    }

    /// 背景是固定的绿色山景与天蓝天空，文字则是高饱和的紫/品红/蓝/红色。
    /// 过滤掉黄绿区间（约 40~200 度）并保留高饱和、深通道接近 0 的像素。
    private nonisolated static func isGlyphColor(r: Int, g: Int, b: Int) -> Bool {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        guard minC < 40, maxC > 70 else { return false }
        let delta = maxC - minC
        guard delta > 0, delta * 255 / maxC > 150 else { return false }
        var hue: Int
        if maxC == r {
            hue = 60 * (g - b) / delta
            if hue < 0 { hue += 360 }
        } else if maxC == g {
            hue = 120 + 60 * (b - r) / delta
        } else {
            hue = 240 + 60 * (r - g) / delta
        }
        if hue < 0 { hue += 360 }
        if hue >= 360 { hue -= 360 }
        return hue <= 40 || hue >= 200
    }

    private nonisolated static func promptMask(from image: PixelBuffer) -> MaskGrid {
        let width = image.width
        let height = image.height
        let total = width * height
        var gray = [UInt8](repeating: 0, count: total)
        var histogram = [Int](repeating: 0, count: 256)
        image.bytes.withUnsafeBufferPointer { src in
            for i in 0..<total {
                let p = i * 4
                let value = Int((0.299 * Double(src[p]) + 0.587 * Double(src[p + 1]) + 0.114 * Double(src[p + 2])).rounded())
                let clamped = min(255, max(0, value))
                gray[i] = UInt8(clamped)
                histogram[clamped] += 1
            }
        }
        // Otsu 阈值：提示字图是极浅的灰字白底，固定阈值容易漏掉笔画。
        var sumAll = 0.0
        for level in 0..<256 { sumAll += Double(level) * Double(histogram[level]) }
        var sumBackground = 0.0
        var weightBackground = 0.0
        var maxVariance = -1.0
        var threshold = 0
        let totalDouble = Double(total)
        for level in 0..<256 {
            weightBackground += Double(histogram[level])
            if weightBackground == 0 { continue }
            let weightForeground = totalDouble - weightBackground
            if weightForeground == 0 { break }
            sumBackground += Double(level) * Double(histogram[level])
            let meanBackground = sumBackground / weightBackground
            let meanForeground = (sumAll - sumBackground) / weightForeground
            let variance = weightBackground * weightForeground
                * (meanBackground - meanForeground) * (meanBackground - meanForeground)
            if variance > maxVariance {
                maxVariance = variance
                threshold = level
            }
        }
        var grid = MaskGrid(width: width, height: height, pixels: [UInt8](repeating: 0, count: total))
        for i in 0..<total where Int(gray[i]) <= threshold { grid.pixels[i] = 1 }
        // 提示字图上可能附带随机干扰线：去掉与主体相比明显细小的独立片段。
        let components = componentLists(grid)
        guard let largest = components.map({ $0.count }).max(), largest > 0 else { return grid }
        for component in components where Double(component.count) < Double(largest) * 0.12 {
            for index in component { grid.pixels[index] = 0 }
        }
        removeInterferenceLines(&grid)
        // 去掉去线后残存的孤立像素点。
        for component in componentLists(grid) where component.count < 5 {
            for index in component { grid.pixels[index] = 0 }
        }
        return grid
    }

    /// 检测并剔除提示字图中的长直干扰线（词图约 70×36，干扰线通常超过 20 像素，
    /// 而汉字笔画更短）。在霍夫空间内找得票数足够且空间跨度足够长的直线，
    /// 将距离该直线 1 像素内的前景像素清除，可多次执行以处理多条线。
    private nonisolated static func removeInterferenceLines(_ grid: inout MaskGrid) {
        let width = grid.width
        let height = grid.height
        let thetaBins = 360
        let maxRho = Int(ceil(hypot(Double(width), Double(height))))
        let rhoCount = maxRho * 2 + 1
        var cosTable = [Double](repeating: 0, count: thetaBins)
        var sinTable = [Double](repeating: 0, count: thetaBins)
        for t in 0..<thetaBins {
            let angle = Double(t) * Double.pi / Double(thetaBins)
            cosTable[t] = cos(angle)
            sinTable[t] = sin(angle)
        }
        let voteThreshold = 8
        let minimumLength = 22.0
        let distanceTolerance = 1.0

        for _ in 0..<4 {
            var xs: [Int] = []
            var ys: [Int] = []
            for y in 0..<height {
                let row = y * width
                for x in 0..<width where grid.pixels[row + x] != 0 {
                    xs.append(x)
                    ys.append(y)
                }
            }
            guard xs.count >= voteThreshold else { return }
            var accumulator = [Int](repeating: 0, count: thetaBins * rhoCount)
            for i in 0..<xs.count {
                let px = Double(xs[i])
                let py = Double(ys[i])
                for t in 0..<thetaBins {
                    let rho = Int((px * cosTable[t] + py * sinTable[t]).rounded()) + maxRho
                    if rho >= 0, rho < rhoCount {
                        accumulator[t * rhoCount + rho] += 1
                    }
                }
            }
            // 按得票从高到低检查，跳过长度不足的笔画，取第一条足够长的直线。
            var peaks: [(votes: Int, theta: Int, rho: Int)] = []
            for t in 0..<thetaBins {
                let base = t * rhoCount
                for r in 0..<rhoCount {
                    let votes = accumulator[base + r]
                    if votes >= voteThreshold {
                        peaks.append((votes, t, r - maxRho))
                    }
                }
            }
            peaks.sort { $0.votes > $1.votes }
            var removed = false
            for peak in peaks {
                let cosValue = cosTable[peak.theta]
                let sinValue = sinTable[peak.theta]
                let rhoValue = Double(peak.rho)
                var minAlong = Double.greatestFiniteMagnitude
                var maxAlong = -Double.greatestFiniteMagnitude
                var count = 0
                for i in 0..<xs.count {
                    let distance = abs(Double(xs[i]) * cosValue + Double(ys[i]) * sinValue - rhoValue)
                    guard distance <= distanceTolerance else { continue }
                    let along = -Double(xs[i]) * sinValue + Double(ys[i]) * cosValue
                    if along < minAlong { minAlong = along }
                    if along > maxAlong { maxAlong = along }
                    count += 1
                }
                guard count >= voteThreshold, maxAlong - minAlong >= minimumLength else { continue }
                // 避免把单笔画汉字（如一、二）误当干扰线整笔删掉。
                let remaining = xs.count - count
                guard remaining >= 15, Double(remaining) >= Double(xs.count) * 0.25 else { continue }
                for i in 0..<xs.count {
                    let distance = abs(Double(xs[i]) * cosValue + Double(ys[i]) * sinValue - rhoValue)
                    if distance <= distanceTolerance {
                        grid.pixels[ys[i] * width + xs[i]] = 0
                    }
                }
                removed = true
                break
            }
            if !removed { return }
        }
    }

    private nonisolated static func componentLists(_ grid: MaskGrid) -> [[Int]] {
        let width = grid.width
        let height = grid.height
        let total = width * height
        var visited = [UInt8](repeating: 0, count: total)
        var components: [[Int]] = []
        var stack: [Int] = []
        for start in 0..<total where grid.pixels[start] != 0 && visited[start] == 0 {
            var component: [Int] = []
            visited[start] = 1
            stack.removeAll(keepingCapacity: true)
            stack.append(start)
            while let index = stack.popLast() {
                component.append(index)
                let x = index % width
                let y = index / width
                for dy in -1...1 {
                    let ny = y + dy
                    guard ny >= 0, ny < height else { continue }
                    for dx in -1...1 {
                        if dx == 0 && dy == 0 { continue }
                        let nx = x + dx
                        guard nx >= 0, nx < width else { continue }
                        let neighbor = ny * width + nx
                        if grid.pixels[neighbor] != 0 && visited[neighbor] == 0 {
                            visited[neighbor] = 1
                            stack.append(neighbor)
                        }
                    }
                }
            }
            components.append(component)
        }
        return components
    }

    private nonisolated static func maskBounds(_ mask: MaskGrid) -> (minX: Int, minY: Int, maxX: Int, maxY: Int)? {
        var minX = mask.width, minY = mask.height, maxX = -1, maxY = -1
        for y in 0..<mask.height {
            let row = y * mask.width
            for x in 0..<mask.width where mask.pixels[row + x] != 0 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return (minX, minY, maxX, maxY)
    }

    private nonisolated static func maskCount(_ mask: MaskGrid) -> Int {
        mask.pixels.reduce(0) { $0 + Int($1) }
    }

    private nonisolated static func cropMask(_ mask: MaskGrid, rect: CGRect) -> MaskGrid? {
        let x0 = max(0, Int(floor(rect.minX)))
        let y0 = max(0, Int(floor(rect.minY)))
        let x1 = min(mask.width, Int(ceil(rect.maxX)))
        let y1 = min(mask.height, Int(ceil(rect.maxY)))
        let width = x1 - x0
        let height = y1 - y0
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        for row in 0..<height {
            let srcStart = (y0 + row) * mask.width + x0
            let dstStart = row * width
            for col in 0..<width { pixels[dstStart + col] = mask.pixels[srcStart + col] }
        }
        return MaskGrid(width: width, height: height, pixels: pixels)
    }

    /// 检测框全部缺失时，用字形掩膜自身膨胀分组得到候选框。
    private nonisolated static func componentBoxes(from mask: MaskGrid) -> [CGRect] {
        let width = mask.width
        let height = mask.height
        let radius = 3
        var dilated = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width where mask.pixels[y * width + x] != 0 {
                let y0 = max(0, y - radius), y1 = min(height - 1, y + radius)
                let x0 = max(0, x - radius), x1 = min(width - 1, x + radius)
                for ny in y0...y1 {
                    for nx in x0...x1 { dilated[ny * width + nx] = 1 }
                }
            }
        }
        let grouped = componentLists(MaskGrid(width: width, height: height, pixels: dilated))
        var boxes: [CGRect] = []
        for component in grouped {
            var minX = width, minY = height, maxX = -1, maxY = -1
            var count = 0
            for index in component where mask.pixels[index] != 0 {
                let x = index % width
                let y = index / width
                count += 1
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
            guard count >= 40, maxX >= minX, maxY >= minY else { continue }
            boxes.append(CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
        }
        return boxes
    }

    /// 裁剪字形 → 补成正方形 → 旋转 → 收紧包围盒 → 面积平均缩放到 size×size → 阈值二值化。
    private nonisolated static func normalizeMask(
        _ grid: MaskGrid,
        size: Int,
        rotationDegrees: Double
    ) -> [UInt8]? {
        guard let bounds = maskBounds(grid) else { return nil }
        let cropWidth = bounds.maxX - bounds.minX + 1
        let cropHeight = bounds.maxY - bounds.minY + 1
        let side = max(cropWidth, cropHeight)
        var canvas = [UInt8](repeating: 0, count: side * side)
        let offsetX = (side - cropWidth) / 2
        let offsetY = (side - cropHeight) / 2
        for y in 0..<cropHeight {
            let srcRow = (bounds.minY + y) * grid.width + bounds.minX
            let dstRow = (offsetY + y) * side + offsetX
            for x in 0..<cropWidth { canvas[dstRow + x] = grid.pixels[srcRow + x] }
        }
        if abs(rotationDegrees) > 0.01 {
            canvas = rotateMask(canvas, side: side, degrees: rotationDegrees)
        }
        var minX = side, minY = side, maxX = -1, maxY = -1
        for y in 0..<side {
            let row = y * side
            for x in 0..<side where canvas[row + x] != 0 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let width = maxX - minX + 1
        let height = maxY - minY + 1
        let horizontalTaps = areaTaps(source: width, destination: size)
        let verticalTaps = areaTaps(source: height, destination: size)
        var horizontal = [Float](repeating: 0, count: height * size)
        for y in 0..<height {
            let srcRow = (minY + y) * side + minX
            let dstRow = y * size
            for dx in 0..<size {
                let taps = horizontalTaps[dx]
                var sum: Float = 0
                for k in 0..<taps.indices.count where canvas[srcRow + taps.indices[k]] != 0 {
                    sum += taps.weights[k]
                }
                horizontal[dstRow + dx] = sum
            }
        }
        var output = [UInt8](repeating: 0, count: size * size)
        for dy in 0..<size {
            let taps = verticalTaps[dy]
            for x in 0..<size {
                var sum: Float = 0
                for k in 0..<taps.indices.count {
                    sum += taps.weights[k] * horizontal[taps.indices[k] * size + x]
                }
                if sum > 0.35 { output[dy * size + x] = 1 }
            }
        }
        return output
    }

    private nonisolated static func rotateMask(_ source: [UInt8], side: Int, degrees: Double) -> [UInt8] {
        let radians = degrees * Double.pi / 180
        let alpha = Float(cos(radians))
        let beta = Float(sin(radians))
        let center = Float(side) / 2
        var output = [UInt8](repeating: 0, count: side * side)
        for dy in 0..<side {
            let oy = Float(dy) - center
            for dx in 0..<side {
                let ox = Float(dx) - center
                let sx = alpha * ox - beta * oy + center
                let sy = beta * ox + alpha * oy + center
                let ix = Int(sx.rounded())
                let iy = Int(sy.rounded())
                if ix >= 0, ix < side, iy >= 0, iy < side, source[iy * side + ix] != 0 {
                    output[dy * side + dx] = 1
                }
            }
        }
        return output
    }

    private struct ResampleTaps {
        let indices: [Int]
        let weights: [Float]
    }

    private nonisolated static func areaTaps(source: Int, destination: Int) -> [ResampleTaps] {
        var result: [ResampleTaps] = []
        result.reserveCapacity(destination)
        let scale = Double(source) / Double(destination)
        let norm = 1.0 / scale
        for d in 0..<destination {
            let start = Double(d) * scale
            let end = Double(d + 1) * scale
            let first = max(0, Int(floor(start)))
            let last = min(source, Int(ceil(end)))
            var indices: [Int] = []
            var weights: [Float] = []
            for s in first..<last {
                let overlap = min(end, Double(s + 1)) - max(start, Double(s))
                if overlap > 0 {
                    indices.append(s)
                    weights.append(Float(overlap * norm))
                }
            }
            result.append(ResampleTaps(indices: indices, weights: weights))
        }
        return result
    }

    /// 精确欧氏距离变换（Felzenszwalb）：返回每个像素到最近前景像素的距离。
    private nonisolated static func distanceTransform(_ mask: [UInt8], size: Int) -> [Float] {
        let n = size
        let total = n * n
        let infinity: Float = 1e12
        var squared = [Float](repeating: infinity, count: total)
        for i in 0..<total where mask[i] != 0 { squared[i] = 0 }
        var row = [Float](repeating: 0, count: n)
        var result = [Float](repeating: 0, count: n)
        for y in 0..<n {
            let base = y * n
            for x in 0..<n { row[x] = squared[base + x] }
            edt1D(row, &result)
            for x in 0..<n { squared[base + x] = result[x] }
        }
        for x in 0..<n {
            for y in 0..<n { row[y] = squared[y * n + x] }
            edt1D(row, &result)
            for y in 0..<n { squared[y * n + x] = result[y] }
        }
        var distances = [Float](repeating: 0, count: total)
        for i in 0..<total { distances[i] = sqrt(max(0, squared[i])) }
        return distances
    }

    private nonisolated static func edt1D(_ f: [Float], _ d: inout [Float]) {
        let n = f.count
        guard n > 0 else { return }
        var v = [Int](repeating: 0, count: n)
        var z = [Float](repeating: 0, count: n + 1)
        var k = 0
        v[0] = 0
        z[0] = -Float.greatestFiniteMagnitude
        z[1] = Float.greatestFiniteMagnitude
        for q in 1..<n {
            var s: Float
            while true {
                let p = v[k]
                s = ((f[q] + Float(q * q)) - (f[p] + Float(p * p))) / Float(2 * (q - p))
                if s <= z[k] {
                    k -= 1
                } else {
                    break
                }
            }
            k += 1
            v[k] = q
            z[k] = s
            z[k + 1] = Float.greatestFiniteMagnitude
        }
        k = 0
        for q in 0..<n {
            while z[k + 1] < Float(q) { k += 1 }
            let p = v[k]
            let diff = Float(q - p)
            d[q] = diff * diff + f[p]
        }
    }

    private nonisolated static func chamferScore(
        candidate: [UInt8],
        prompt: [UInt8],
        promptDT: [Float],
        size: Int
    ) -> Float {
        let candidateDT = distanceTransform(candidate, size: size)
        var fromCandidate: [Float] = []
        var fromPrompt: [Float] = []
        fromCandidate.reserveCapacity(1024)
        fromPrompt.reserveCapacity(1024)
        for i in 0..<(size * size) {
            if candidate[i] != 0 { fromCandidate.append(promptDT[i]) }
            if prompt[i] != 0 { fromPrompt.append(candidateDT[i]) }
        }
        guard !fromCandidate.isEmpty, !fromPrompt.isEmpty else { return .greatestFiniteMagnitude }
        return percentile(fromCandidate, 0.92) + percentile(fromPrompt, 0.92)
    }

    private nonisolated static func percentile(_ values: [Float], _ q: Float) -> Float {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let position = q * Float(sorted.count - 1)
        let lower = Int(floor(position))
        let upper = min(sorted.count - 1, lower + 1)
        let fraction = position - Float(lower)
        return sorted[lower] * (1 - fraction) + sorted[upper] * fraction
    }
}
