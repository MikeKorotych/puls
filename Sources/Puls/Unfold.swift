import SwiftUI

/// Something that comes and goes on the panel: it unfolds from under what is above it, and the window grows with it.
///
/// SwiftUI gives the window the final height at once and only then moves the content, which looks like a jump. Here the height
/// itself is what moves.
struct Unfold<Item: Equatable, Content: View>: View {
    private let item: Item?
    private let gap: CGFloat
    private let content: (Item) -> Content
    /// Stays while the content folds back, when there is no item any more.
    @State private var last: Item?
    @State private var isOpen: Bool
    /// Nothing until it is measured: what is there from the start does not move.
    @State private var height: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var isCalm

    /// `gap` is the space above the content. It folds too, so the stack around must have no spacing of its own.
    init(_ item: Item?, gap: CGFloat, @ViewBuilder content: @escaping (Item) -> Content) {
        self.item = item
        self.gap = gap
        self.content = content
        _last = State(initialValue: item)
        _isOpen = State(initialValue: item != nil)
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let shown = item ?? last {
                content(shown)
                    .padding(.top, gap)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                        if height == nil { height = new } else { withAnimation(motion) { height = new } }
                    }
                    // The same curve inside as for the height, so that the edge of a plate goes together with the window.
                    .animation(motion, value: shown)
                    .scaleEffect(isOpen || isCalm ? 1 : 0.96, anchor: .top)
                    .opacity(isOpen ? 1 : 0)
            }
        }
        .frame(height: isOpen ? height : 0, alignment: .top)
        // Cut only at the bottom: the plates are a little wider than the column.
        .mask { Rectangle().padding(.horizontal, -20) }
        .onChange(of: item) { old, new in
            if let new {
                last = new
                guard !isOpen else { return }
                if old == nil, height == nil { height = 0 }
                withAnimation(motion) { isOpen = true }
            } else {
                withAnimation(motion, completionCriteria: .logicallyComplete) { isOpen = false } completion: {
                    if !isOpen { (last, height) = (nil, nil) }
                }
            }
        }
    }

    private var motion: Animation? { isCalm ? .easeInOut(duration: 0.15) : Theme.unfolding }
}
