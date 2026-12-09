import SwiftUI

struct PinsView: View {
  @Environment(AppState.self) private var appState

  var items: [HistoryItemDecorator]

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 5) {
        Image(systemName: "pin.fill")
          .font(.system(size: 11, weight: .regular))
        Text("Pinned")
        Text("\(items.count)").monospacedDigit()
      }
      .font(.system(size: 10, weight: .medium))
      .foregroundStyle(.secondary)
      .padding(.horizontal, 10)
      .padding(.top, 3)
      MultipleSelectionListView(items: items) { previous, item, next, index in
        HistoryItemView(item: item, previous: previous, next: next, index: index)
      }
    }
  }
}
