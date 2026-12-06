import SwiftUI

/// One sleep, mind, food or study entry on the home screen.
struct DailyEntryRow: View {
    let entry: DailyEntry

    var body: some View {
        let text = DailyEntryText(entry)
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: text.icon)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(text.title).font(.headline)
                    Spacer()
                    Text(entry.date, format: .dateTime.weekday(.abbreviated).month().day().hour().minute())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !text.detail.isEmpty {
                    Text(text.detail).font(.subheadline).foregroundStyle(.secondary)
                }
                if let note = text.note {
                    Text(note).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
