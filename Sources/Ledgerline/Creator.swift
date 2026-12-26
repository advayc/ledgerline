import LedgerCore
import SwiftUI

struct Creator: View {
    @ObservedObject var session: Session
    private var problem: String? {
        do {
            try session.draft.validate()
            return nil
        } catch { return error.localizedDescription }
    }
    private func number(_ name: String, _ key: WritableKeyPath<DCF, Double>, rate: Bool = false) -> some View {
        let binding = Binding<Double>(
            get: { session.draft[keyPath: key] * (rate ? 100 : 1) },
            set: { session.draft[keyPath: key] = $0 / (rate ? 100 : 1) })
        return HStack(spacing: 5) {
            Text(name)
            Spacer()
            TextField(name, value: binding, format: .number.precision(.fractionLength(0...5)))
                .labelsHidden().multilineTextAlignment(.trailing).frame(width: 100)
                .foregroundStyle(Color.accentInk).monospacedDigit()
            Text(rate ? "%" : key == \DCF.multiple ? "×" : "m").foregroundStyle(Color.muted).frame(width: 14)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("New discounted cash flow").font(.title2.weight(.semibold)).padding(.bottom, 6)
            Text(
                "USD millions, except rates and multiples. All prefilled defaults are illustrative. Replace them with your own figures."
            ).font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            Form {
                Section {
                    TextField("Company", text: $session.draft.company)
                    Stepper("Base year    \(String(session.draft.year))", value: $session.draft.year, in: 1900...9989)
                    Stepper("Forecast    \(session.draft.years) years", value: $session.draft.years, in: 3...10)
                    Picker("Terminal value", selection: $session.draft.useExit) {
                        Text("Perpetuity growth").tag(false)
                        Text("Exit multiple").tag(true)
                    }
                }
                Section("Valuation") {
                    number("WACC", \.wacc, rate: true)
                    number("Terminal growth", \.terminal, rate: true)
                    number("Exit EV / EBITDA", \.multiple)
                    number("Diluted shares", \.shares)
                    number("Cash", \.cash)
                    number("Debt", \.debt)
                    number("Other investments", \.investments)
                    number("Other claims", \.minority)
                }
                Section("Operating drivers") {
                    number("Revenue", \.revenue)
                    number("Revenue growth", \.growth, rate: true)
                    number("EBIT margin", \.ebitMargin, rate: true)
                    number("Tax rate", \.tax, rate: true)
                    number("D&A / revenue", \.da, rate: true)
                    number("Capex / revenue", \.capex, rate: true)
                    number("NWC / revenue", \.nwc, rate: true)
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden).padding(.horizontal, -15)
            if let problem {
                Text(problem).font(.callout).foregroundStyle(Color.faultInk).padding(.vertical, 6).fixedSize(
                    horizontal: false, vertical: true)
            }
            HStack {
                Button("Cancel") { session.showCreator = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Build model") { session.create() }.mainAction().keyboardShortcut(.defaultAction).disabled(
                    problem != nil)
            }.padding(.top, 10)
        }.padding(20).frame(width: 400, height: 610)
    }
}
