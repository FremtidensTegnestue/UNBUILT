import SwiftUI

struct Startside: View {
    @Environment(Navigation.self) private var navigation

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { space in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        let wordmarkSize = min(space.size.width * 0.27, 128)
                        Text("UNBUILT")
                            .font(.system(size: wordmarkSize, weight: .black))
                            .tracking(-wordmarkSize * 0.035)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .accessibilityAddTraits(.isHeader)
                        Text("by Fremtidens Tegnestue")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(Palette.brown)
                            .fixedSize(horizontal: false, vertical: true)
                        Rectangle()
                            .fill(Palette.search)
                            .frame(minHeight: 200)
                            .overlay {
                                DocPhoto(name: "skolestue")
                                    .scaledToFill()
                            }
                            .clipped()
                            .accessibilityHidden(true)
                            .padding(.vertical, 22)
                        Text("Registrér bygningsdele til genbrug.")
                            .font(.title2.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(minHeight: space.size.height, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            ActionButton("Åbn projekter") { navigation.push(.projects) }
                .padding(.top, 16)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .background(Palette.paper.ignoresSafeArea())
        .foregroundStyle(Palette.ink)
        .toolbar(.hidden, for: .navigationBar)
    }
}
