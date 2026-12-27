import BitChordCore
import SwiftUI

/// How the Library draws its shelves. `shelves` is the original look: a sideways row of cards per
/// shelf, capped at five with "Show all". The others list every item down the page.
enum LibraryLayout: String, CaseIterable, Identifiable {
    case shelves, list, compact, grid, smallGrid

    var id: String { rawValue }

    var label: String {
        switch self {
        case .shelves: return "Default"
        case .list: return "List"
        case .compact: return "Compact"
        case .grid: return "Grid"
        case .smallGrid: return "Small grid"
        }
    }

    static let storageKey = "libraryLayout"
}

/// What sits under each name.
enum LibrarySubtitleMode: String, CaseIterable, Identifiable {
    case typeAndCreator, none

    var id: String { rawValue }

    var label: String { self == .typeAndCreator ? "Type and creator" : "Nothing" }

    static let storageKey = "librarySubtitle"
}

/// The sheet behind the Library's sort button: the layout, what shows under the name, and the order.
struct LibraryLayoutSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @AppStorage(LibraryLayout.storageKey) private var layoutRaw = LibraryLayout.shelves.rawValue
    @AppStorage(LibrarySubtitleMode.storageKey) private var subtitleRaw = LibrarySubtitleMode.typeAndCreator.rawValue

    var body: some View {
        @Bindable var settings = settings
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Layout").font(.title3.weight(.semibold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(LibraryLayout.allCases) { option in
                            let selected = option.rawValue == layoutRaw
                            Button {
                                Haptics.shared.play(.select)
                                layoutRaw = option.rawValue
                            } label: {
                                VStack(spacing: 8) {
                                    LibraryLayoutPreview(layout: option)
                                        .frame(width: 104, height: 112)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 2.5 : 1)
                                        )
                                    Text(option.label)
                                        .font(.subheadline.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? .primary : .secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
                Divider()
                HStack {
                    Text("Under the name")
                    Spacer()
                    Picker("Under the name", selection: $subtitleRaw) {
                        ForEach(LibrarySubtitleMode.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    .pickerStyle(.menu)
                }
                Divider()
                HStack {
                    Text("Sorted by")
                    Spacer()
                    Picker("Sorted by", selection: $settings.librarySort) {
                        ForEach(LibrarySort.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
            }
            .padding(20)
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

/// A small drawing of each layout, like the pickers in other music apps.
private struct LibraryLayoutPreview: View {
    let layout: LibraryLayout

    private let tints: [Color] = [.red, .purple, .green, .orange, .blue, .pink, .teal, .indigo]

    var body: some View {
        ZStack {
            Color.black.opacity(0.85)
            switch layout {
            case .shelves:
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 5) {
                            ForEach(0..<3, id: \.self) { column in
                                RoundedRectangle(cornerRadius: 3).fill(tints[(row * 3 + column) % tints.count]).frame(width: 26, height: 26)
                            }
                        }
                    }
                }
            case .list: rows(count: 5, art: 15, spacing: 8)
            case .compact: rows(count: 7, art: 10, spacing: 5)
            case .grid: tiles(columns: 2, rows: 2, size: 38)
            case .smallGrid: tiles(columns: 3, rows: 3, size: 24)
            }
        }
    }

    private func rows(count: Int, art: CGFloat, spacing: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(0..<count, id: \.self) { index in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2.5).fill(tints[index % tints.count]).frame(width: art, height: art)
                    Capsule().fill(Color.white.opacity(0.55)).frame(width: 40, height: 3)
                }
            }
        }
        .padding(.leading, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tiles(columns: Int, rows: Int, size: CGFloat) -> some View {
        VStack(spacing: 6) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(0..<columns, id: \.self) { column in
                        VStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 4).fill(tints[(row * columns + column) % tints.count]).frame(width: size, height: size)
                            Capsule().fill(Color.white.opacity(0.55)).frame(width: size * 0.7, height: 3)
                        }
                    }
                }
            }
        }
    }
}
