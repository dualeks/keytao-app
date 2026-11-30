package ink.rea.keytao_app

import kotlin.math.ceil
import kotlin.math.max

internal class KeyStackViewport(
    private val count: Int,
    private val height: Float,
    private val gap: Float,
    requestedItemHeight: Float?,
    minimumItemHeight: Float,
    scroll: Float,
) {
    private val visibleSlots = count.coerceIn(1, 4)
    val itemHeight = max(minimumItemHeight, requestedItemHeight ?: (height - gap * (visibleSlots - 1)) / visibleSlots)
    private val stride = itemHeight + gap
    val maxScroll = max(0f, count * stride - gap - height)
    val offset = scroll.coerceIn(0f, maxScroll)
    val visible: IntRange get() = (offset / stride).toInt() until ceil((offset + height) / stride).toInt().coerceAtMost(count)

    fun top(index: Int) = index * stride - offset

    fun indexAt(y: Float): Int? {
        if (y < 0f || y >= height) return null
        val index = ((y + offset) / stride).toInt()
        return index.takeIf { it < count && y < top(it) + itemHeight }
    }
}
