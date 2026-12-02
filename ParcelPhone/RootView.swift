import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject var link: Link
    var body: some View {
        Group { if link.pairing == nil { PairView() } else { AgentsView() } }
            .overlay(alignment: .bottom) {
                if let n = link.note {
                    Text(n).font(.footnote).padding(.horizontal, 14).padding(.vertical, 8).background(.regularMaterial, in: Capsule()).padding(.bottom, 70)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .task { try? await Task.sleep(nanoseconds: 2_500_000_000); withAnimation { link.note = nil } }
                }
            }
            .animation(.easeOut(duration: 0.2), value: link.note)
    }
}

func stateName(_ s: Int) -> String { s == 1 ? "Waiting for you" : s == 0 ? "Working" : "Idle" }
func stateColor(_ s: Int) -> Color { s == 1 ? .orange : s == 0 ? .green : .secondary }

/// A coloured dot for an agent's state, pulsing while it works.
struct StateDot: View {
    let state: Int
    @State private var dim = false
    var body: some View {
        Circle().fill(stateColor(state)).frame(width: 9, height: 9).opacity(dim ? 0.35 : 1)
            .task(id: state) { dim = false; guard state == 0 else { return }; while !Task.isCancelled { try? await Task.sleep(nanoseconds: 650_000_000); withAnimation(.easeInOut(duration: 0.4)) { dim.toggle() } } }
    }
}

/// The tool's icon letter on a tinted square, standing in for a logo.
struct ToolBadge: View {
    let tool: String?
    var size: CGFloat = 22
    var body: some View {
        let t = (tool ?? "?").lowercased()
        let (letter, color): (String, Color) = t.hasPrefix("claude") ? ("C", .orange) : t.hasPrefix("codex") ? ("X", .green) : t.hasPrefix("gemini") ? ("G", .blue) : t.hasPrefix("cursor") ? ("U", .purple) : (String(t.prefix(1)).uppercased(), .gray)
        Text(letter).font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.white).frame(width: size, height: size).background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.28))
    }
}

/// A project's icon when Parcel sent one, else its letter on a hue of its own, as Parcel's sidebar does.
struct ProjectBadge: View {
    let name: String
    /// The icon, already decoded (`Link.icons`).
    var image: UIImage? = nil
    var size: CGFloat = 28
    var body: some View {
        if let img = image {
            Image(uiImage: img).resizable().interpolation(.high).scaledToFit().frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        } else {
            let hue = Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff } % 360) / 360
            Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(Color(hue: hue, saturation: 0.5, brightness: 0.35))
                .frame(width: size, height: size).background(Color(hue: hue, saturation: 0.45, brightness: 0.93), in: RoundedRectangle(cornerRadius: size * 0.25))
        }
    }
}

extension View {
    func card() -> some View { self.padding(14).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14)) }
}

func shortPath(_ p: String) -> String { p.replacingOccurrences(of: #"^/Users/[^/]+/"#, with: "~/", options: .regularExpression) }

/// A screen that hides the system back button keeps the edge swipe back.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }
    public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { viewControllers.count > 1 }
}

/// Something is on its way: a spinner and what for, and only after a wait the plain "nothing". Never "nothing"
/// first, which reads as an answer.
struct LoadingOrEmpty<Extra: View>: View {
    let loading: String
    let empty: String
    /// Seconds before it says there is nothing.
    var after: Double = 6
    @ViewBuilder var extra: () -> Extra
    @State private var waited = false
    var body: some View {
        VStack(spacing: 10) {
            if waited { Text(empty).font(.callout).foregroundStyle(.secondary) }
            else { ProgressView(); Text(loading).font(.callout).foregroundStyle(.secondary) }
            extra()
        }
        .accessibilityElement(children: .contain)
        .task { try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000)); waited = true }
    }
}

extension LoadingOrEmpty where Extra == EmptyView {
    init(loading: String, empty: String, after: Double = 6) { self.init(loading: loading, empty: empty, after: after, extra: { EmptyView() }) }
}
