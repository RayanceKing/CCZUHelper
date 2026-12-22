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
    let challenge: LibraryCaptchaChallenge
    let onConfirm: ([LibraryCaptchaPoint]) -> Void
    let onRefresh: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var points: [LibraryCaptchaPoint] = []

    private let canvasWidth: CGFloat = 330
    private let canvasHeight: CGFloat = 200

    private var imageSize: CGSize {
        LibrarySeatImage.size(of: challenge.imageData)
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
                    if let wordImage = LibrarySeatImage.image(from: challenge.wordImageData) {
                        wordImage
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 100, height: 40)
                    }
                    Spacer()
                }

                GeometryReader { geometry in
                    ZStack {
                        if let image = LibrarySeatImage.image(from: challenge.imageData) {
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                        }

                        ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                            Circle()
                                .fill(Color.red.opacity(0.45))
                                .frame(width: 20, height: 20)
                                .position(
                                    x: CGFloat(point.x) / canvasWidth * geometry.size.width,
                                    y: CGFloat(point.y) / cssHeight * geometry.size.height
                                )
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .contentShape(Rectangle())
                    .onTapGesture { location in addPoint(location, in: geometry.size) }
                }
                .frame(width: canvasWidth, height: canvasHeight)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))

                Text("library.seat.captcha.progress".localized(with: points.count, challenge.wordCheckCount))
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                HStack {
                    Button {
                        onRefresh()
                        dismiss()
                    } label: {
                        Label("library.seat.captcha.refresh".localized, systemImage: "arrow.clockwise")
                    }

                    Spacer()

                    Button {
                        onConfirm(points)
                        dismiss()
                    } label: {
                        Text("common.confirm".localized)
                            .fontWeight(.semibold)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(points.count != challenge.wordCheckCount)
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
    }

    private func addPoint(_ location: CGPoint, in size: CGSize) {
        guard points.count < challenge.wordCheckCount,
              imageSize.width > 0, imageSize.height > 0 else { return }

        let fitScale = min(size.width / imageSize.width, size.height / imageSize.height)
        let displayedWidth = imageSize.width * fitScale
        let displayedHeight = imageSize.height * fitScale
        guard displayedWidth > 0, displayedHeight > 0 else { return }

        let originX = (size.width - displayedWidth) / 2
        let originY = (size.height - displayedHeight) / 2
        let x = ((location.x - originX) / displayedWidth * canvasWidth).rounded()
        let y = ((location.y - originY) / displayedHeight * cssHeight).rounded()

        guard x >= 0, x <= canvasWidth, y >= 0, y <= cssHeight else { return }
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
        onConfirm: { _ in },
        onRefresh: {}
    )
}
