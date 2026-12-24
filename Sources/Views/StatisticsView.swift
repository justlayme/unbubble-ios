import Accessibility
import SwiftUI

/// The numbers of the chat, counted on this phone, and a picture or a page of them to share.
struct StatisticsView: View {
    @Environment(ExportEngine.self) private var engine
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var statistics: ChatStatistics?
    @State private var failure: String?
    @State private var maker = FileMaker(name: "statistics")

    private var hasBar: Bool { maker.isBusy || maker.failure != nil || maker.ready != nil }

    var body: some View {
        SheetPage(title: "Statistics", topped: hasBar && !FileBar.isPinned(textSize)) {
            if hasBar, !FileBar.isPinned(textSize) { FileBar(maker: maker) }
            if let statistics { content(statistics) }
            else if let failure { Text(failure).font(.subheadline.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            else { ProgressView().tint(Theme.signal).frame(maxWidth: .infinity).accessibilityLabel("Counting") }
        } foot: {
            if hasBar, FileBar.isPinned(textSize) { Foot { FileBar(maker: maker) } }
        }
        .shares(maker)
        .task { await count() }
        .onDisappear { maker.cancel() }
    }

    @ViewBuilder private func content(_ statistics: ChatStatistics) -> some View {
        let them = engine.ownName(of: .them) ?? engine.chatName
        let page = StatisticsPage(statistics: statistics, names: (me: "You", them: them))
        if statistics.messages.total == 0 { Text("There are no messages to count").pageHeading() } else {
            VStack(alignment: .leading, spacing: 8) {
                PixelText(text: statistics.messages.total.formatted())
                Text("\(statistics.messages.total == 1 ? "message" : "messages"), \(page.span)").font(.subheadline).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("statistics-total")
            share(statistics, them)
            Figures(items: [("Words", statistics.words.total.formatted()), ("Reactions", statistics.reactions.total.formatted()), ("Photos and files", statistics.attachments.total.formatted())])
            ForEach(page.charts(), id: \.title) { ChartCard(title: $0.title, chart: $0.chart) }
            facts(page)
            tallies("Words used most", statistics.topWords.prefix(12))
            tallies("Emoji used most", statistics.topEmoji.prefix(12))
            VStack(alignment: .leading, spacing: 8) {
                SmallLabel(text: "How this was counted").accessibilityAddTraits(.isHeader)
                ForEach(statistics.method(isRedacted: false), id: \.self) { Note($0) }
            }
            StatisticsShare(maker: maker)
        }
    }

    @ViewBuilder private func share(_ statistics: ChatStatistics, _ them: String) -> some View {
        if let percents = statistics.percents {
            VStack(alignment: .leading, spacing: 10) {
                Figures(items: [("You", "\(statistics.messages.me.formatted()), \(percents.me)%"), (them, "\(statistics.messages.them.formatted()), \(percents.them)%")])
                SplitBar(mine: statistics.messages.me, theirs: statistics.messages.them)
                if statistics.messages.unknown > 0 { Note("\(statistics.messages.unknown.formatted()) more could be either's.") }
            }
        } else { Note("Who sent which message is not known.") }
    }

    private func facts(_ page: StatisticsPage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Seam()
            ForEach(page.facts(), id: \.title) { fact in
                VStack(alignment: .leading, spacing: 3) {
                    SmallLabel(text: fact.title)
                    Text(fact.value).font(.title3.weight(.semibold))
                    Text(fact.detail).font(.footnote).foregroundStyle(Theme.soft)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Seam() }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func tallies(_ title: String, _ items: ArraySlice<ChatStatistics.Tally>) -> some View {
        if let most = items.first?.count {
            VStack(alignment: .leading, spacing: 10) {
                SmallLabel(text: title).accessibilityAddTraits(.isHeader)
                ForEach(items) { TallyRow(tally: $0, most: most) }
            }
        }
    }

    private func count() async {
        guard statistics == nil else { return }
        do { statistics = try await engine.statistics() } catch is CancellationError {
        } catch { failure = "This chat can't be counted just now: \(error.localizedDescription)" }
    }
}

/// A word or an emoji, how often, and that as a row of squares.
private struct TallyRow: View {
    let tally: ChatStatistics.Tally
    let most: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(tally.text).font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                Text(tally.count.formatted()).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.soft)
            }
            DrawnIn { drawn in
                Canvas { context, size in
                    let cells = 40, pitch = size.width / CGFloat(cells), lit = max(0.3, Double(tally.count) / Double(max(most, 1)) * Double(cells)) * drawn
                    for cell in 0..<cells where Double(cell) < lit {
                        context.fill(Path(CGRect(x: CGFloat(cell) * pitch, y: 0, width: pitch * 0.75 * CGFloat(min(1, lit - Double(cell))), height: size.height)), with: .color(Theme.ink))
                    }
                }
                .frame(height: 5)
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One chart, drawn in each time it comes into sight. A tap reads a bar, and the numbers are
/// there as a list too.
private struct ChartCard: View {
    let title: String
    let chart: SquareChart
    @State private var width: CGFloat = 0
    @State private var picked: Int?
    @State private var showsNumbers = false
    @ScaledMetric(relativeTo: .caption2) private var type: CGFloat = 11

    /// As large as fits under a column.
    private var size: CGFloat { min(type, 16) }
    private var room: SquareChart.Room { .init(width: max(width, 1), labels: size + 8) }
    private var line: String { picked.map { "\(chart.bars[$0].name): \(chart.bars[$0].count.formatted())" } ?? chart.summary }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SmallLabel(text: title).accessibilityAddTraits(.isHeader)
            Color.clear
                .frame(height: width > 0 ? chart.height(in: room) : 150)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .overlay { if width > 0 { DrawnIn { drawn in Canvas { context, _ in draw(context, drawn) } } } }
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    let bar = chart.bar(at: point, in: room)
                    picked = bar == picked ? nil : bar
                }
                .sensoryFeedback(.selection, trigger: picked)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(chart.summary)
                .accessibilityChartDescriptor(ChartWords(title: title, chart: chart))
            Text(line).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true).accessibilityHidden(picked == nil)
            Button { showsNumbers.toggle() } label: { FootnoteLabel(text: showsNumbers ? "Hide the numbers" : "Show the numbers") }
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.soft)
                .accessibilityLabel("\(showsNumbers ? "Hide" : "Show") the numbers, \(title)")
            if showsNumbers {
                VStack(alignment: .leading, spacing: 0) {
                    Seam()
                    ForEach(chart.bars) { bar in
                        HStack(alignment: .firstTextBaseline) {
                            Text(bar.name)
                            Spacer(minLength: 8)
                            Text(bar.count.formatted()).monospacedDigit()
                        }
                        .font(.footnote)
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) { Seam() }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func draw(_ context: GraphicsContext, _ drawn: Double) {
        for square in chart.squares(in: room) {
            guard square.level > 0 else { context.fill(Path(square.rect), with: .color(.white.opacity(0.06))); continue }
            let shade = min(1, max(0, (drawn * 1.25 - square.turn) / 0.25))
            context.fill(Path(square.rect), with: .color((square.isPeak ? Theme.signal : Theme.ink.opacity(square.level)).opacity(shade)))
        }
        if let picked {
            let box = chart.squares(in: room).filter { $0.bar == picked }.reduce(CGRect.null) { $0.union($1.rect) }
            context.stroke(Path(box.insetBy(dx: -1.5, dy: -1.5)), with: .color(Theme.signal), lineWidth: 1.5)
        }
        for label in chart.labels(in: room) {
            context.draw(Text(label.text).font(.system(size: size, weight: .medium)).foregroundStyle(Theme.soft), at: label.at, anchor: label.isLeading ? .leading : .center)
        }
    }
}

/// The chart for VoiceOver's own way of going through one.
private struct ChartWords: AXChartDescriptorRepresentable {
    let title: String
    let chart: SquareChart

    func makeChartDescriptor() -> AXChartDescriptor {
        AXChartDescriptor(title: title, summary: chart.summary, xAxis: AXCategoricalDataAxisDescriptor(title: title, categoryOrder: chart.bars.map(\.name)),
                          yAxis: AXNumericDataAxisDescriptor(title: "Messages", range: 0...Double(max(chart.most, 1)), gridlinePositions: []) { Int($0).formatted() },
                          series: [AXDataSeriesDescriptor(name: "Messages", isContinuous: false, dataPoints: chart.bars.map { AXDataPoint(x: $0.name, y: Double($0.count)) })])
    }
}

/// What the picture says is chosen here, and seen before it goes anywhere.
private struct StatisticsShare: View {
    @Environment(ExportEngine.self) private var engine
    let maker: FileMaker
    @State private var isNamed = false
    @State private var showsEmoji = true
    @State private var shape = StatisticsPage.Shape.tall
    @State private var preview: UIImage?
    @State private var failure: String?

    private struct Look: Equatable {
        let isNamed, showsEmoji: Bool
        let shape: StatisticsPage.Shape
        let marks: Int?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SmallLabel(text: "Share it", color: Theme.signal).accessibilityAddTraits(.isHeader)
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 420).frame(maxWidth: .infinity).overlay(Rectangle().strokeBorder(Theme.line))
                    .accessibilityLabel(isNamed ? "The picture as it will be, with both names" : "The picture as it will be, with no names")
            }
            if let failure { Text(failure).font(.footnote.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            VStack(spacing: 0) {
                Seam()
                SwitchRow(title: "Show the names", detail: "Off: it says Me and The other person. The PDF then leaves out the words list too, which can hold names.", isOn: $isNamed).accessibilityIdentifier("statistics-names")
                SwitchRow(title: "Show the emoji", isOn: $showsEmoji)
                ChoiceRow(title: "Picture", values: [(.tall, "Tall"), (.wide, "Wide")], value: $shape)
            }
            PrimaryButton(title: "Share the picture") { make("picture", .picture(shape)) }.disabled(maker.isBusy).accessibilityIdentifier("statistics-picture")
            QuietButton(title: "Make a one-page PDF") { make("PDF", .pdf) }.disabled(maker.isBusy)
            if !engine.marks.marks.redactions.isEmpty { Note("The words and emoji on it are counted without what you left out of files.") }
        }
        .task(id: Look(isNamed: isNamed, showsEmoji: showsEmoji, shape: shape, marks: engine.marks.marks.redactions.count)) { await look() }
    }

    private func look() async {
        do {
            let page = try await engine.statisticsPage(isNamed: isNamed, showsEmoji: showsEmoji).page, shape = shape
            let data = try await Task.detached(priority: .userInitiated) { try page.picture(shape) }.value
            guard !Task.isCancelled else { return }
            (preview, failure) = (UIImage(data: data), nil)
        } catch is CancellationError {
        } catch { (preview, failure) = (nil, error.localizedDescription) }
    }

    private func make(_ title: String, _ form: ExportEngine.StatisticsForm) {
        let engine = engine, isNamed = isNamed, showsEmoji = showsEmoji
        engine.make(title, in: maker) { _ in try await engine.statisticsFile(form, isNamed: isNamed, showsEmoji: showsEmoji) }
    }
}
