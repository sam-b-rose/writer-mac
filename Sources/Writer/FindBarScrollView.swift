import AppKit

final class FindBarScrollView: NSScrollView {
    private let findBarMargin: CGFloat = 8
    private var restingTopInset: CGFloat = 0
    private let scrollerRevealDistance: CGFloat = 40

    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        scrollerStyle = .overlay
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
        NotificationCenter.default.addObserver(self, selector: #selector(revealScroller), name: NSScrollView.didLiveScrollNotification, object: self)
    }

    required init?(coder: NSCoder) { nil }

    func hideScroller() {
        verticalScroller?.alphaValue = 0
    }

    @objc private func revealScroller() {
        verticalScroller?.alphaValue = 1
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard convert(event.locationInWindow, from: nil).x >= bounds.maxX - scrollerRevealDistance else { return }
        revealScroller()
        flashScrollers()
    }

    override func tile() {
        super.tile()
        guard let bar = findBarView, isFindBarVisible else {
            restingTopInset = contentView.contentInsets.top
            return
        }
        let barHeight = bar.frame.height
        let width = min(bounds.width - findBarMargin * 2, Theme.characterWidth * 64)
        bar.frame = NSRect(
            x: ((bounds.width - width) / 2).rounded(),
            y: safeAreaInsets.top + findBarMargin,
            width: width,
            height: barHeight
        )
        styleFloating(bar)
        if let scroller = verticalScroller {
            scroller.frame = NSRect(x: scroller.frame.minX, y: scroller.frame.minY - barHeight, width: scroller.frame.width, height: scroller.frame.height + barHeight)
        }
        let textTop = (documentView as? NSTextView)?.textContainerInset.height ?? 0
        var insets = contentView.contentInsets
        insets.top = max(restingTopInset, bar.frame.maxY + findBarMargin - textTop)
        if !NSEdgeInsetsEqual(contentView.contentInsets, insets) { contentView.contentInsets = insets }
    }

    private func styleFloating(_ bar: NSView) {
        bar.wantsLayer = true
        guard let layer = bar.layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = Theme.background.cgColor
            layer.borderColor = NSColor.separatorColor.cgColor
        }
        layer.borderWidth = 1
        layer.cornerRadius = 10
        layer.shadowOpacity = 0.12
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: -2)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if isFindBarVisible { tile() }
    }
}
