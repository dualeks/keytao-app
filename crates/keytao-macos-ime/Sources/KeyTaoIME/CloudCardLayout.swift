import CoreGraphics

struct CloudCardLayout {
    static let maximumWidth: CGFloat = 540
    static let padX: CGFloat = 10
    static let padY: CGFloat = 6
    static let itemGap: CGFloat = 6
    static let candidateTabGap: CGFloat = 4
    private static let rowGap: CGFloat = 5

    let size: CGSize
    let frames: [CGRect]
    let rowCount: Int
    let topRowY: CGFloat
    let dividerX: CGFloat
    let tabOrigin: CGPoint?

    init(widths: [CGFloat], maxWidth: CGFloat, iconWidth: CGFloat, tabWidth: CGFloat,
         tabInHeader: Bool, tabBeforeFirst: Bool = false, rowHeight: CGFloat) {
        let cardMaxWidth = min(maxWidth, Self.maximumWidth)
        let rightLimit = cardMaxWidth - Self.padX
        let innerWidth = max(0, rightLimit - Self.padX)
        let rowStride = rowHeight + Self.rowGap
        let headerTabX = Self.padX + iconWidth + Self.itemGap
        let showsTab = tabInHeader
            ? headerTabX + tabWidth + Self.itemGap + 1 <= rightLimit
            : !widths.isEmpty && tabWidth + Self.candidateTabGap < innerWidth
        dividerX = headerTabX + (tabInHeader && showsTab ? tabWidth + Self.itemGap : 0)
        let headerEndX = dividerX + 1
        var frames: [CGRect] = []
        var row = 0
        var x = headerEndX + Self.itemGap
        var rightEdge = headerEndX

        for (index, naturalWidth) in widths.enumerated() {
            let badgeWidth = index == 0 && !tabInHeader && showsTab ? Self.candidateTabGap + tabWidth : 0
            let width = min(naturalWidth.rounded(.up), innerWidth - badgeWidth)
            let itemWidth = width + badgeWidth
            if x + itemWidth > rightLimit {
                row += 1
                x = Self.padX
            }
            let leadingWidth = tabBeforeFirst ? badgeWidth : 0
            frames.append(CGRect(x: x + leadingWidth, y: -CGFloat(row) * rowStride, width: width, height: rowHeight))
            rightEdge = max(rightEdge, x + itemWidth)
            x += itemWidth + Self.itemGap
        }

        rowCount = row + 1
        let top = Self.padY + CGFloat(row) * rowStride
        topRowY = top
        size = CGSize(width: min(cardMaxWidth, rightEdge + Self.padX),
                      height: top + rowHeight + Self.padY)
        self.frames = frames.map { $0.offsetBy(dx: 0, dy: top) }
        if !showsTab {
            tabOrigin = nil
        } else if tabInHeader {
            tabOrigin = CGPoint(x: headerTabX, y: top)
        } else {
            let first = self.frames[0]
            let x = tabBeforeFirst ? first.minX - Self.candidateTabGap - tabWidth : first.maxX + Self.candidateTabGap
            tabOrigin = CGPoint(x: x, y: first.minY)
        }
    }
}
