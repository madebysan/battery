import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var connecting = false

    var body: some View {
        ZStack(alignment: .top) {
            Glow.paper.ignoresSafeArea()
            GlowAura(hue: 86).offset(y: -140)
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Text("Battery").font(Glow.serif(64))
                Text("Your energy, stress and sleep, worked out from Apple Health.")
                    .font(.title3)
                    .foregroundStyle(Glow.ink.opacity(0.8))
                    .padding(.top, 6)

                VStack(alignment: .leading, spacing: 18) {
                    point("heart", "Reads", "It asks for all of your Apple Health data once, so new measures can be added later without asking again. Today it uses heart rate, HRV, sleep, steps, activity, respiratory rate and weight.")
                    point("square.and.pencil", "Writes", "Only the weight and blood pressure you enter or import yourself.")
                    point("lock", "Stays here", "Everything is worked out on this iPhone. There is no account and no server.")
                }
                .padding(.top, 36)

                Spacer()
                Button {
                    connecting = true
                    Task {
                        await model.connect()
                        connecting = false
                    }
                } label: {
                    Text(connecting ? "Opening Apple Health…" : "Connect Apple Health")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .foregroundStyle(.white)
                        .background(Glow.ink, in: Capsule())
                }
                .disabled(connecting)
                Button("Look around with demo data") { model.setDemo(true) }
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.top, 6)
            }
            .padding(28)
            .foregroundStyle(Glow.ink)
        }
    }

    private func point(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.body.weight(.medium)).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(text).font(.subheadline).foregroundStyle(Glow.ink.opacity(0.7))
            }
        }
        .accessibilityElement(children: .combine)
    }
}
