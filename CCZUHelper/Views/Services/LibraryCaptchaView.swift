//
//  LibraryCaptchaView.swift
//  CCZUHelper
//
//  图书馆选座点选验证码。前端在 330px 宽的 img 上取 offsetX / offsetY，
//  这里按同样的坐标系换算点击位置。
//

import SwiftUI
import CCZUKit

struct LibraryCaptchaView: View {
    let onConfirm: (LibraryCaptchaChallenge, [LibraryCaptchaPoint]) -> Void
    let onRefresh: () async -> LibraryCaptchaChallenge?

    @Environment(\.dismiss) private var dismiss
    @State private var activeChallenge: LibraryCaptchaChallenge
    @State private var points: [LibraryCaptchaPoint] = []
    @State private var isRecognizing = false
    @State private var isRefreshing = false
    @State private var usingSuggestion = false
    @State private var suggestionConfidence: Int?

    init(
        challenge: LibraryCaptchaChallenge,
        onConfirm: @escaping (LibraryCaptchaChallenge, [LibraryCaptchaPoint]) -> Void,
        onRefresh: @escaping () async -> LibraryCaptchaChallenge?
    ) {
        self.onConfirm = onConfirm
        self.onRefresh = onRefresh
        _activeChallenge = State(initialValue: challenge)
    }

    private let canvasWidth: CGFloat = 330
    private let canvasHeight: CGFloat = 200

    private var imageSize: CGSize {
        LibrarySeatImage.size(of: activeChallenge.imageData)
    }

    private var cssHeight: CGFloat {
        guard imageSize.width > 0 else { return canvasHeight }
        return canvasWidth * imageSize.height / imageSize.width
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                HStack {
                    Text("library.seat.captcha.instruction".localized)
                    if let wordImage = LibrarySeatImage.image(from: activeChallenge.wordImageData) {
                        wordImage
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 100, height: 40)
                    }
                    Spacer()
                }

                GeometryReader { geometry in
                    ZStack {
                        if let image = LibrarySeatImage.image(from: activeChallenge.imageData) {
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                        }

                        ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                            if usingSuggestion && points.count == 1 {
                                Circle()
                                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                                    .background(Circle().fill(Color.orange.opacity(0.18)))
                                    .frame(width: 24, height: 24)
                                    .position(
                                        x: CGFloat(point.x) / canvasWidth * geometry.size.width,
                                        y: CGFloat(point.y) / cssHeight * geometry.size.height
                                    )
                            } else {
                                Circle()
                                    .fill(Color.red.opacity(0.45))
                                    .frame(width: 20, height: 20)
                                    .position(
                                        x: CGFloat(point.x) / canvasWidth * geometry.size.width,
                                        y: CGFloat(point.y) / cssHeight * geometry.size.height
                                    )
                            }
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .contentShape(Rectangle())
                    .onTapGesture { location in addPoint(location, in: geometry.size) }
                }
                .frame(width: canvasWidth, height: canvasHeight)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))

                Text("library.seat.captcha.progress".localized(with: points.count, activeChallenge.wordCheckCount))
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if isRecognizing || isRefreshing {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text((isRefreshing ? "library.seat.captcha.refreshing" : "library.seat.captcha.recognizing").localized)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if usingSuggestion, let confidence = suggestionConfidence {
                    let formattedConfidence = (Double(confidence) / 100)
                        .formatted(.percent.precision(.fractionLength(0)))
                    Text("library.seat.captcha.auto_filled".localized
                        .replacingOccurrences(of: "%@", with: formattedConfidence))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }

                HStack {
                    Button {
                        guard !isRefreshing else { return }
                        Task {
                            isRefreshing = true
                            defer { isRefreshing = false }
                            if let fresh = await onRefresh() {
                                points = []
                                usingSuggestion = false
                                suggestionConfidence = nil
                                activeChallenge = fresh
                            }
                        }
                    } label: {
                        Label("library.seat.captcha.refresh".localized, systemImage: "arrow.clockwise")
                    }
                    .disabled(isRefreshing)

                    Spacer()

                    Button {
                        onConfirm(activeChallenge, points)
                        dismiss()
                    } label: {
                        Text("common.confirm".localized)
                            .fontWeight(.semibold)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRefreshing || points.count != activeChallenge.wordCheckCount)
                }
            }
            .padding()
            .navigationTitle("library.seat.captcha.title".localized)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel".localized) { dismiss() }
                }
            }
        }
        .task(id: activeChallenge.token) {
            resetForNewChallenge()
            await recognize()
        }
    }

    /// 换一张后清空上一张遗留的点位与提示，避免旧标记残留、也避免挡住新的自动识别。
    @MainActor
    private func resetForNewChallenge() {
        points = []
        usingSuggestion = false
        suggestionConfidence = nil
        isRecognizing = false
    }

    /// 本地识别建议位置，仅作预填；用户可随时点选图片覆盖。
    @MainActor
    private func recognize() async {
        let token = activeChallenge.token
        guard activeChallenge.wordCheckCount == 1 else { return }
        isRecognizing = true
        let result = await LibraryCaptchaSolver.shared.suggest(
            imageData: activeChallenge.imageData,
            wordImageData: activeChallenge.wordImageData,
            count: activeChallenge.wordCheckCount
        )
        // 等待期间可能已换图，旧结果直接丢弃。
        guard activeChallenge.token == token, !Task.isCancelled else { return }
        isRecognizing = false
        guard let result, points.isEmpty else { return }
        let x = (result.normalizedPoint.x * canvasWidth).rounded()
        let y = (result.normalizedPoint.y * cssHeight).rounded()
        guard x >= 0, x <= canvasWidth, y >= 0, y <= cssHeight else { return }
        points = [LibraryCaptchaPoint(x: Int(x), y: Int(y))]
        usingSuggestion = true
        suggestionConfidence = Int((max(result.confidence, 0) * 100).rounded())
    }

    private func addPoint(_ location: CGPoint, in size: CGSize) {
        guard imageSize.width > 0, imageSize.height > 0 else { return }

        let fitScale = min(size.width / imageSize.width, size.height / imageSize.height)
        let displayedWidth = imageSize.width * fitScale
        let displayedHeight = imageSize.height * fitScale
        guard displayedWidth > 0, displayedHeight > 0 else { return }

        let originX = (size.width - displayedWidth) / 2
        let originY = (size.height - displayedHeight) / 2
        let x = ((location.x - originX) / displayedWidth * canvasWidth).rounded()
        let y = ((location.y - originY) / displayedHeight * cssHeight).rounded()

        guard x >= 0, x <= canvasWidth, y >= 0, y <= cssHeight else { return }
        usingSuggestion = false
        if points.count >= activeChallenge.wordCheckCount { points.removeAll() }
        points.append(LibraryCaptchaPoint(x: Int(x), y: Int(y)))
    }
}

#Preview {
    LibraryCaptchaView(
        challenge: LibraryCaptchaChallenge(
            token: "preview",
            wordCheckCount: 1,
            wordImageData: Data(),
            imageData: Data()
        ),
        onConfirm: { _, _ in },
        onRefresh: { nil }
    )
}
