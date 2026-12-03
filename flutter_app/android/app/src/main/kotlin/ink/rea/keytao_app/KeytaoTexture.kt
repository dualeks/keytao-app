package ink.rea.keytao_app

import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/**
 * Keyboard background texture tiles, ported verbatim from the tile contract in
 * docs/theme-spec.md (A.3, 纹理图块). Everything after [cellSize] is integer math.
 */
internal object KeytaoTexture {
    val patterns = setOf("grain", "dots", "grid", "scanlines")

    private fun lowbias32(input: Int): Int {
        var x = input
        x = x xor (x ushr 16)
        x *= 0x7FEB352D
        x = x xor (x ushr 15)
        x *= 0x846CA68B.toInt()
        x = x xor (x ushr 16)
        return x
    }

    fun cellSize(scale: Double, density: Double): Int = max(1, floor(scale * density + 0.5).toInt())

    fun tileSize(pattern: String, cell: Int): Int = when (pattern) {
        "grain" -> min(64, 256 / cell) * cell
        "dots" -> 8 * cell
        "grid" -> 16 * cell
        else -> 3 * cell
    }

    private fun pixelAlpha(pattern: String, x: Int, y: Int, cell: Int, a: Int): Int = when (pattern) {
        "grain" -> {
            val v = lowbias32((((y / cell) shl 16) or (x / cell)) xor 0x9E3779B9.toInt()) ushr 24
            (a * v + 127) / 255
        }
        "dots" -> {
            val c = 32 * cell
            val r2 = (12 * cell) * (12 * cell)
            var inside = 0
            for (j in 0 until 4) {
                val dy = 8 * y + 2 * j + 1 - c
                for (i in 0 until 4) {
                    val dx = 8 * x + 2 * i + 1 - c
                    if (dx * dx + dy * dy <= r2) inside++
                }
            }
            (a * inside + 8) / 16
        }
        "grid" -> if (x < cell || y < cell) a else 0
        else -> if (y < cell) a else 0
    }

    /** A [tileSize]-square, row-major tile of unpremultiplied ARGB; RGB is 0 where alpha is 0. */
    fun tile(pattern: String, cell: Int, alpha: Int, red: Int, green: Int, blue: Int): IntArray {
        val size = tileSize(pattern, cell)
        val rgb = (red shl 16) or (green shl 8) or blue
        return IntArray(size * size) { index ->
            val a = pixelAlpha(pattern, index % size, index / size, cell, alpha)
            if (a == 0) 0 else (a shl 24) or rgb
        }
    }
}
