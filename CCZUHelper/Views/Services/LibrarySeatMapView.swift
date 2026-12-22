//
//  LibrarySeatMapView.swift
//  CCZUHelper
//
//  图书馆座位图视图：基于馆区布局接口展示座位分布，支持缩放、定位与点选空闲座位。
//

import SwiftUI
import CCZUKit

/// 打开座位图所需的阅览室与时段上下文。
struct LibrarySeatMapTarget: Identifiable, Hashable {
    let roomId: Int
    let roomName: String
    let date: String
    let begin: Int

    var id: String { "\(roomId)-\(date)-\(begin)" }
}

struct LibrarySeatMapView: View {
    let library: LibrarySeatApplication
    let target: LibrarySeatMapTarget
    let onConfirm: (LibrarySeat) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var layout: LibraryRoomLayout?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selectedSeat: LibrarySeat?
    @State private var zoom: CGFloat = 1.0
    @State private var baseZoom: CGFloat = 1.0

    private let baseCellSize: CGFloat = 44
    private let baseSpacing: CGFloat = 4

    private var freeSeats: [LibrarySeat] {
        layout?.seats.compactMap { item -> LibrarySeat? in
            let seat = item.seat
            guard seat.enabled, seat.status.uppercased() == "FREE" else { return nil }
            return seat
        } ?? []
    }

    var body: some View {
        Group {
            if isLoading && layout == nil {
                ProgressView("common.loading".localized)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, layout == nil {
                ContentUnavailableView {
                    Label("library.seat.map.load_failed".localized, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("common.retry".localized) {
                        Task { await loadLayout() }
                    }
                }
            } else if let layout {
                mapContent(layout)
            } else {
                Color.clear
            }
        }
        .navigationTitle(target.roomName)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    guard let seat = selectedSeat else { return }
                    onConfirm(seat)
                    dismiss()
                } label: {
                    if let seat = selectedSeat {
                        Text("library.seat.map.selected".localized(with: seat.name))
                            .fontWeight(.semibold)
                    } else {
                        Text("library.seat.map.select".localized)
                    }
                }
                .disabled(selectedSeat == nil)
            }
        }
        .task { await loadLayout() }
    }

    private func mapContent(_ layout: LibraryRoomLayout) -> some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: max(2, baseSpacing * zoom)) {
                            ForEach(0..<layout.rows, id: \.self) { row in
                                HStack(spacing: max(2, baseSpacing * zoom)) {
                                    ForEach(0..<layout.columns, id: \.self) { column in
                                        mapCell(layout.cell(row: row, column: column))
                                    }
                                }
                            }
                        }
                        .padding(16)
                        .background(
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { toggleZoom() }
                        )
                    }
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged { value in
                                zoom = min(max(baseZoom * value.magnification, 0.18), 2.6)
                            }
                            .onEnded { _ in
                                baseZoom = zoom
                            }
                    )
                    bottomBar(layout: layout, proxy: proxy, containerWidth: geometry.size.width)
                }
            }
        }
    }

    private func bottomBar(layout: LibraryRoomLayout, proxy: ScrollViewProxy, containerWidth: CGFloat) -> some View {
        VStack(spacing: 8) {
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    controlButtons(layout: layout, proxy: proxy, containerWidth: containerWidth)
                    Spacer(minLength: 8)
                    legend
                }
                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        controlButtons(layout: layout, proxy: proxy, containerWidth: containerWidth)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 12) {
                        Spacer(minLength: 0)
                        legend
                    }
                }
            }
            .font(.caption)
            .padding(.horizontal, 16)

            HStack {
                Text(selectedSeat.map {
                    "library.seat.map.selected_summary".localized(with: $0.name)
                } ?? "library.seat.map.tip".localized)
                .font(.footnote)
                .foregroundStyle(selectedSeat == nil ? .secondary : .primary)
                Spacer()
                Text("library.seat.map.free_count".localized(with: freeSeats.count))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .background(.regularMaterial)
    }

    private func controlButtons(layout: LibraryRoomLayout, proxy: ScrollViewProxy, containerWidth: CGFloat) -> some View {
        HStack(spacing: 12) {
            Button {
                let layoutWidth = CGFloat(layout.columns) * (baseCellSize + baseSpacing)
                let fit = max(0.18, min(1.0, (containerWidth - 24) / max(layoutWidth, 1)))
                zoom = fit
                baseZoom = fit
            } label: {
                Label("library.seat.map.fit".localized, systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(.bordered)

            Button {
                locateSeat(proxy: proxy, layout: layout)
            } label: {
                Label("library.seat.map.locate".localized, systemImage: "scope")
            }
            .buttonStyle(.bordered)
        }
    }

    private var legend: some View {
        HStack(spacing: 10) {
            legendItem(color: Color(red: 0.09, green: 0.38, blue: 0.28), text: "library.seat.map.legend.selected".localized)
            legendItem(color: Color.primary.opacity(0.06), text: "library.seat.map.legend.available".localized, border: true)
            legendItem(color: Color.gray.opacity(0.24), text: "library.seat.map.legend.occupied".localized)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func legendItem(color: Color, text: String, border: Bool = false) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 12, height: 12)
                .overlay {
                    if border {
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(Color.primary.opacity(0.25), lineWidth: 1)
                    }
                }
            Text(text)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func mapCell(_ cell: LibraryLayoutCell?) -> some View {
        let size = baseCellSize * zoom
        if let cell {
            switch cell.type.lowercased() {
            case "seat":
                if let seat = cell.seat {
                    seatCell(seat, size: size)
                } else {
                    Color.clear.frame(width: size, height: size)
                }
            case "window":
                RoundedRectangle(cornerRadius: max(2, size * 0.14))
                    .fill(Color.blue.opacity(0.18))
                    .frame(width: size, height: max(4, size * 0.30))
                    .frame(width: size, height: size)
            case "door":
                Image(systemName: "door.left.hand.open")
                    .font(.system(size: max(10, size * 0.45)))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
            case "word":
                Text(cell.name ?? "")
                    .font(.system(size: max(8, size * 0.28)))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
            default:
                Color.clear.frame(width: size, height: size)
            }
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }

    private func seatCell(_ seat: LibrarySeat, size: CGFloat) -> some View {
        let available = seat.enabled && seat.status.uppercased() == "FREE"
        let isSelected = selectedSeat?.id == seat.id
        let fill: Color = isSelected
            ? Color(red: 0.09, green: 0.38, blue: 0.28)
            : (available ? Color.primary.opacity(0.06) : Color.gray.opacity(0.24))
        let textColor: Color = isSelected ? .white : (available ? .primary : .secondary)

        return Button {
            guard available else { return }
            if isSelected {
                selectedSeat = nil
            } else {
                selectedSeat = seat
            }
        } label: {
            Text(seat.name)
                .font(.system(size: max(9, size * 0.22), weight: isSelected ? .semibold : .regular))
                .foregroundStyle(textColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: max(4, size * 0.18))
                        .fill(fill)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: max(4, size * 0.18))
                        .stroke(
                            isSelected ? Color.clear : Color.primary.opacity(available ? 0.18 : 0.06),
                            lineWidth: 1
                        )
                }
                .overlay(alignment: .topTrailing) {
                    if available && !isSelected && (seat.window || seat.power) {
                        Circle()
                            .fill(seat.power ? Color.orange : Color.blue)
                            .frame(width: max(4, size * 0.12), height: max(4, size * 0.12))
                            .padding(max(2, size * 0.08))
                    }
                }
        }
        .buttonStyle(.plain)
        .id(seat.id)
        .accessibilityLabel(seat.name)
    }

    private func toggleZoom() {
        zoom = zoom > 1.2 ? 1.0 : 1.6
        baseZoom = zoom
    }

    private func locateSeat(proxy: ScrollViewProxy, layout: LibraryRoomLayout) {
        if let seat = selectedSeat {
            withAnimation { proxy.scrollTo(seat.id, anchor: .center) }
        } else if let firstFree = freeSeats.first {
            withAnimation { proxy.scrollTo(firstFree.id, anchor: .center) }
        }
    }

    @MainActor
    private func loadLayout() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            layout = try await library.getRoomLayout(
                roomId: target.roomId,
                date: target.date,
                begin: target.begin
            )
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }
}
