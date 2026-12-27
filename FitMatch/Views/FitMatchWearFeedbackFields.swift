import SwiftUI

struct FitMatchWearFeedbackFields: View {
    @Binding var feedback: FitMatchClosetWearFeedback

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("착용감") {
                Picker("착용감", selection: $feedback.comfort) {
                    Text("미선택").tag(nil as FitMatchWearComfort?)
                    ForEach(FitMatchWearComfort.allCases, id: \.self) { option in
                        Text(option.title).tag(Optional(option))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("착용감")
                .accessibilityIdentifier("fitmatch-wear-comfort")
            }
            LabeledContent("실제 착용 핏") {
                Picker("실제 착용 핏", selection: $feedback.fit) {
                    Text("미선택").tag(nil as FitMatchWearFit?)
                    ForEach(FitMatchWearFit.allCases, id: \.self) { option in
                        Text(option.title).tag(Optional(option))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("실제 착용 핏")
                .accessibilityIdentifier("fitmatch-wear-fit")
            }
            Text("착용감을 알려주시면 다음 사이즈 추천에 활용해요.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
