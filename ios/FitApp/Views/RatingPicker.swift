import SwiftUI

/// A 1–10 picker as two rows of large buttons, easy to hit with tired hands.
struct RatingPicker: View {
    let title: String
    let lowLabel: String
    let highLabel: String
    @Binding var value: Int?

    init(title: String, lowLabel: String, highLabel: String, value: Binding<Int?>) {
        self.title = title
        self.lowLabel = lowLabel
        self.highLabel = highLabel
        self._value = value
    }

    init(scale: RatingScale, value: Binding<Int?>) {
        self.init(title: scale.title, lowLabel: scale.lowLabel, highLabel: scale.highLabel, value: value)
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if let value {
                    Text("\(value)/10").font(.headline).foregroundStyle(.secondary)
                }
            }
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(1...10, id: \.self) { number in
                    let selected = value == number
                    Button {
                        value = number
                    } label: {
                        Text("\(number)")
                            .font(.title3.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(selected ? Color.accentColor : Color.secondary.opacity(0.15),
                                        in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(title) \(number)")
                }
            }
            HStack {
                Text("1 = \(lowLabel)")
                Spacer()
                Text("10 = \(highLabel)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}
