import SwiftUI

/// The rows of a chat of any length. Apple's table makes a row's view when it comes into sight
/// and uses it again after, so a chat of a hundred thousand messages opens, jumps and scrolls
/// like a short one. SwiftUI's own stacks keep what they have shown, and lose the place when
/// rows are added above it.
struct ReaderTable<Row: View>: UIViewRepresentable {
    let reader: ChatReader
    /// Both are read by the page, which makes this again when one changes. The last row is not a
    /// message: it is what stands under them all.
    let count: Int
    let goal: Int?
    /// Goes up when what rows say has changed, which can make them higher.
    let version: Int
    @ViewBuilder let row: (Int) -> Row

    func makeCoordinator() -> Coordinator { Coordinator(reader) }

    func makeUIView(context: Context) -> Table {
        let table = Table(frame: .zero, style: .plain)
        table.register(UITableViewCell.self, forCellReuseIdentifier: "message")
        (table.dataSource, table.delegate) = (context.coordinator, context.coordinator)
        (table.separatorStyle, table.allowsSelection, table.backgroundColor) = (.none, false, .clear)
        (table.estimatedRowHeight, table.rowHeight) = (72, UITableView.automaticDimension)
        (table.sectionHeaderTopPadding, table.keyboardDismissMode) = (0, .onDrag)
        table.contentInset = UIEdgeInsets(top: 10, left: 0, bottom: 24, right: 0)
        table.accessibilityIdentifier = "chat"
        table.laidOut = { [weak coordinator = context.coordinator, weak table] in if let table { coordinator?.move(table) } }
        return table
    }

    func updateUIView(_ table: Table, context: Context) {
        let coordinator = context.coordinator
        coordinator.row = { index in AnyView(row(index)) }
        if coordinator.count != count {
            coordinator.count = count
            table.reloadData()
        } else if coordinator.version != version, let paths = table.indexPathsForVisibleRows {
            table.reconfigureRows(at: paths)
        }
        coordinator.version = version
        if let goal {
            coordinator.goal = goal
            coordinator.move(table)
        }
    }

    final class Table: UITableView {
        var laidOut: () -> Void = {}
        private var width: CGFloat = 0
        /// The message at the top, as of the last time the page was this wide.
        private var first: IndexPath?

        override func layoutSubviews() {
            let isResized = width > 0 && bounds.width != width
            width = bounds.width
            super.layoutSubviews()
            // Turned, or a window made wider: every row has another height, and the reader
            // should still be looking at the same message.
            if isResized, let first {
                for _ in 0..<2 {
                    scrollToRow(at: first, at: .top, animated: false)
                    super.layoutSubviews()
                }
            } else {
                first = indexPathForRow(at: CGPoint(x: 1, y: contentOffset.y + adjustedContentInset.top + 1)) ?? first
            }
            laidOut()
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
        private let reader: ChatReader
        var row: (Int) -> AnyView = { _ in AnyView(EmptyView()) }
        var count = 0, version = 0
        var goal: Int?
        private var isMoving = false

        init(_ reader: ChatReader) { self.reader = reader }

        func tableView(_ table: UITableView, numberOfRowsInSection section: Int) -> Int { count }

        func tableView(_ table: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
            let cell = table.dequeueReusableCell(withIdentifier: "message", for: path)
            cell.contentConfiguration = UIHostingConfiguration { row(path.row).id(path.row) }.margins(.all, 0).minSize(width: 0, height: 0)
            (cell.backgroundColor, cell.selectionStyle) = (.clear, .none)
            return cell
        }

        /// Puts the message that was asked for in the middle, once there is a page to put it on.
        func move(_ table: UITableView) {
            guard let goal, !isMoving, goal < count, table.bounds.height > 0, table.bounds.width > 0 else { return }
            isMoving = true
            self.goal = nil
            let path = IndexPath(row: goal, section: 0)
            // Heights are a guess until a row has been drawn, so it is aimed again with those of
            // the rows that now are. The last time it no longer moves.
            for _ in 0..<3 {
                if goal >= count - 2 { table.scrollToRow(at: IndexPath(row: count - 1, section: 0), at: .bottom, animated: false) }
                else { table.scrollToRow(at: path, at: table.rectForRow(at: path).height > table.bounds.height * 0.8 ? .top : .middle, animated: false) }
                table.layoutIfNeeded()
            }
            isMoving = false
            let isMarked = reader.landed == goal
            Task { [reader, weak table] in
                reader.goal = nil
                if let table { self.look(table, byHand: false) }
                if isMarked, let cell = table?.cellForRow(at: path) { UIAccessibility.post(notification: .layoutChanged, argument: cell) }
            }
        }

        func scrollViewDidScroll(_ view: UIScrollView) {
            guard !isMoving, goal == nil, let table = view as? UITableView else { return }
            look(table, byHand: view.isTracking || view.isDecelerating)
        }

        private func look(_ table: UITableView, byHand: Bool) {
            guard let first = table.indexPathForRow(at: CGPoint(x: 1, y: table.contentOffset.y + table.adjustedContentInset.top + 1)) ?? table.indexPathsForVisibleRows?.first else { return }
            reader.see(min(first.row, count - 2), byHand: byHand)
        }
    }
}
