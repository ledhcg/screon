import OpticalLink
import SwiftUI

/// A row of swatches: automatic (a new colour with every code) and the palettes. Made for the dark surface an orb sits on.
public struct OrbPalettePicker: View {
    @Binding private var selection: OrbPalette?
    private let name: (OrbPalette?) -> String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    #if os(iOS)
    private static let target: CGFloat = 44
    #else
    private static let target: CGFloat = 32
    #endif

    /// - Parameters:
    ///   - selection: nil is automatic.
    ///   - name: the localized name of a choice, for tooltips and VoiceOver.
    public init(selection: Binding<OrbPalette?>, name: @escaping (OrbPalette?) -> String) {
        _selection = selection
        self.name = name
    }

    public var body: some View {
        HStack(spacing: 2) {
            swatch(nil)
            ForEach(OrbPalette.allCases, id: \.self) { swatch($0) }
        }
        .accessibilityElement(children: .contain)
    }

    private func swatch(_ palette: OrbPalette?) -> some View {
        let isSelected = selection == palette
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { selection = palette }
        } label: {
            Circle()
                .fill(palette.map { AnyShapeStyle(Self.gradient($0)) } ?? AnyShapeStyle(Self.wheel))
                .frame(width: 18, height: 18)
                .padding(4)
                .overlay { Circle().strokeBorder(.white, lineWidth: isSelected ? 2 : 0) }
                .frame(width: Self.target, height: Self.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name(palette))
        .accessibilityLabel(name(palette))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private static func color(_ light: SIMD3<Float>) -> Color {
        Color(.sRGBLinear, red: Double(light.x), green: Double(light.y), blue: Double(light.z))
    }

    private static func gradient(_ palette: OrbPalette) -> LinearGradient {
        LinearGradient(colors: [color(palette.colors.shell), color(palette.colors.shell), color(palette.colors.accent)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// The palettes in a circle: "surprise me".
    private static let wheel = AngularGradient(
        colors: (OrbPalette.allCases + [OrbPalette.allCases[0]]).map { color($0.colors.shell) }, center: .center
    )
}
