import AppKit

// The History window's Stats tab (spec "Stats tab"). It fills the card between
// the header and the footer. For now it shows its empty state only; the
// chart and the figures come with the stats themselves.

final class StatsView: NSView {
    private let empty = EmptyStateView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        addSubview(empty)
        NSLayoutConstraint.activate([
            empty.topAnchor.constraint(equalTo: topAnchor),
            empty.bottomAnchor.constraint(equalTo: bottomAnchor),
            empty.leadingAnchor.constraint(equalTo: leadingAnchor),
            empty.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The empty state: the seven bars, `title` and one line. The range
    /// control in the header stays.
    func showEmpty(title: String, body: String) {
        empty.set(title: title, body: body)
        empty.isHidden = false
    }
}
