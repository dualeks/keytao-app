import CoreGraphics

let short = CloudCardLayout(widths: [49.2, 57, 51], maxWidth: 640, headerEndX: 80, rowHeight: 24)
precondition(short.rowCount == 1)
precondition(short.frames.map(\.width) == [50, 57, 51])
precondition(short.frames.map(\.minX) == [86, 142, 205])
precondition(short.size == CGSize(width: 266, height: 36))

let phraseWidths: [CGFloat] = [134.1, 146, 148.3, 172, 190]
let wrapped = CloudCardLayout(widths: phraseWidths, maxWidth: 640, headerEndX: 80, rowHeight: 24)
precondition(wrapped.rowCount == 2)
precondition(wrapped.frames.map(\.width) == [135, 146, 149, 172, 190])
precondition(wrapped.frames.map(\.minY) == [35, 35, 35, 6, 6])
precondition(wrapped.frames[3].minX == 10)
precondition(wrapped.frames.allSatisfy { $0.maxX <= wrapped.size.width - 10 })
precondition(wrapped.size == CGSize(width: 538, height: 65))

let narrow = CloudCardLayout(widths: [370, 420], maxWidth: 400, headerEndX: 80, rowHeight: 24)
precondition(narrow.rowCount == 3)
precondition(narrow.frames.map(\.minY) == [35, 6])
precondition(narrow.frames.map(\.width) == [370, 380])
precondition(narrow.size.width == 400)

print("Cloud card layout tests passed")
