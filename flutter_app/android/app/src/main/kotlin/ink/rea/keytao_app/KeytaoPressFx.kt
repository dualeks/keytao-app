package ink.rea.keytao_app

import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.util.SparseArray
import android.view.View
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

enum class KeytaoPressBody {
    NONE, SINK, SCALE, BOUNCE, JELLY, LIFT, GLOW, FLASH, RIPPLE, OUTLINE, LABEL_POP, COLOR_CYCLE;

    companion object {
        fun parse(value: String): KeytaoPressBody = when (value) {
            "none" -> NONE
            "scale" -> SCALE
            "bounce" -> BOUNCE
            "jelly" -> JELLY
            "lift" -> LIFT
            "glow" -> GLOW
            "flash" -> FLASH
            "ripple" -> RIPPLE
            "outline" -> OUTLINE
            "labelPop" -> LABEL_POP
            "colorCycle" -> COLOR_CYCLE
            else -> SINK
        }
    }
}

internal class KeytaoPressSlots {
    val slots = Array(8) { Slot() }
    private var slotsByKey = arrayOfNulls<Slot>(0)
    private var holds = IntArray(0)
    private var instant = BooleanArray(0)
    private val instantSlot = Slot().apply { visible = true }
    var generation = 0L
        private set
    var activeCount = 0
        private set

    fun clear(keyCount: Int) {
        generation++
        if (holds.size != keyCount) {
            slotsByKey = arrayOfNulls(keyCount)
            holds = IntArray(keyCount)
            instant = BooleanArray(keyCount)
        } else {
            slotsByKey.fill(null)
            holds.fill(0)
            instant.fill(false)
        }
        for (slot in slots) slot.keyIndex = -1
        activeCount = 0
    }

    fun slotFor(keyIndex: Int): Slot? = if (instant[keyIndex]) instantSlot else slotsByKey[keyIndex]

    fun isHeld(keyIndex: Int): Boolean = holds[keyIndex] != 0

    fun hold(keyIndex: Int, legacy: Boolean): Boolean {
        val previous = holds[keyIndex]
        // The sign records whether the first pointer used the legacy animator.
        holds[keyIndex] = previous + if (previous < 0 || (previous == 0 && legacy)) -1 else 1
        return previous == 0
    }

    fun release(keyIndex: Int, now: Long): Boolean {
        val previous = holds[keyIndex]
        if (previous == 0) return false
        holds[keyIndex] = previous + if (previous < 0) 1 else -1
        if (previous == 1) {
            instant[keyIndex] = false
            slotsByKey[keyIndex]?.released = now
        }
        return previous == -1
    }

    fun holdInstant(keyIndex: Int) {
        instant[keyIndex] = true
        slotsByKey[keyIndex]?.let(::remove)
    }

    fun acquire(keyIndex: Int, now: Long, body: KeytaoPressBody): Slot? {
        val previous = slotsByKey[keyIndex]
        var slot = previous
        if (slot == null) {
            for (candidate in slots) {
                if (candidate.keyIndex < 0) {
                    slot = candidate
                    break
                }
                if (candidate.released >= 0 && (slot == null || candidate.released < slot.released)) {
                    slot = candidate
                }
            }
        }
        if (slot == null) return null

        val from = if (previous != null && body != KeytaoPressBody.RIPPLE) {
            previous.amountAt(now).coerceIn(0f, 1f)
        } else {
            0f
        }
        if (slot.keyIndex >= 0) slotsByKey[slot.keyIndex] = null else activeCount++
        slotsByKey[keyIndex] = slot
        slot.keyIndex = keyIndex
        slot.body = body
        slot.started = now
        slot.released = -1L
        slot.from = from
        slot.visible = false
        return slot
    }

    fun advance(now: Long): Boolean {
        var animating = false
        for (slot in slots) {
            if (slot.keyIndex < 0) continue
            val runDuration = slot.runDuration()
            val up = slot.released
            val releaseDuration = slot.releaseDuration()
            val elapsed = now - slot.started
            val finished = if (runDuration > 0f) elapsed >= runDuration else now - up >= releaseDuration
            if (up >= 0 && finished) {
                remove(slot)
                continue
            }
            slot.visible = runDuration == 0f || elapsed < runDuration
            if (!slot.visible) continue
            slot.amount = slot.amountAt(now)
            slot.run = pressProgress(elapsed, runDuration)
            slot.decay = if (up < 0) 0f else pressProgress(now - up, releaseDuration)
            slot.rippleSize = if (slot.body != KeytaoPressBody.RIPPLE || up < 0) slot.amount else {
                pressMix(slot.downAmount(up), 1f, pressEase(slot.decay))
            }
            animating = animating || when {
                runDuration > 0f || up >= 0 -> true
                slot.body == KeytaoPressBody.NONE || slot.body == KeytaoPressBody.COLOR_CYCLE -> false
                else -> elapsed < slot.duration
            }
        }
        return animating
    }

    private fun remove(slot: Slot) {
        slotsByKey[slot.keyIndex] = null
        slot.keyIndex = -1
        activeCount--
    }

    class Slot {
        var keyIndex = -1
        var body = KeytaoPressBody.NONE
        var started = 0L
        var released = -1L
        var duration = 0f
        var from = 0f
        var originX = 0f
        var originY = 0f
        var color: Int? = null
        var rippleColor = 0
        var visible = false
        var amount = 0f
        var run = 0f
        var decay = 0f
        var rippleSize = 0f

        val swapFill: Boolean
            get() = released < 0 && (body == KeytaoPressBody.NONE || body == KeytaoPressBody.SINK || body == KeytaoPressBody.SCALE)
        val swapForeground: Boolean
            get() = swapFill || body == KeytaoPressBody.RIPPLE
        val drawOnTop: Boolean
            get() = visible && when (body) {
                KeytaoPressBody.JELLY, KeytaoPressBody.LABEL_POP -> true
                KeytaoPressBody.SINK, KeytaoPressBody.SCALE, KeytaoPressBody.BOUNCE, KeytaoPressBody.LIFT -> amount != 0f
                KeytaoPressBody.GLOW -> color != null && amount > 0f
                else -> false
            }
        val offsetY: Float
            get() = when (body) {
                KeytaoPressBody.SINK -> amount
                KeytaoPressBody.LIFT -> -3f * amount
                else -> 0f
            }

        fun scale(horizontal: Boolean): Float = when (body) {
            KeytaoPressBody.SCALE -> 1f - .08f * amount
            KeytaoPressBody.BOUNCE -> 1f - .10f * amount
            KeytaoPressBody.JELLY -> if (horizontal) pressJellyAxis(run, 1.18f, .90f, 1.05f) else pressJellyAxis(run, .82f, 1.10f, .95f)
            else -> 1f
        }

        fun rippleRadius(rect: RectF): Float {
            val x = maxOf(abs(rect.left - originX), abs(rect.right - originX))
            val y = maxOf(abs(rect.top - originY), abs(rect.bottom - originY))
            return sqrt(x * x + y * y) * rippleSize
        }

        fun downAmount(now: Long): Float = pressMix(from, 1f, pressEase(pressProgress(now - started, duration)))

        fun amountAt(now: Long): Float {
            val up = released
            if (up < 0) return downAmount(now)
            val t = pressProgress(now - up, duration)
            return downAmount(up) * (1f - if (body == KeytaoPressBody.BOUNCE) pressBack(t) else pressEase(t))
        }

        fun runDuration(): Float = when (body) {
            KeytaoPressBody.JELLY -> (2f * duration).coerceIn(200f, 400f)
            KeytaoPressBody.FLASH -> pressLifetime(duration, 1.6f)
            KeytaoPressBody.LABEL_POP -> (2f * duration).coerceIn(120f, 400f)
            else -> 0f
        }

        fun releaseDuration(): Float = when (body) {
            KeytaoPressBody.NONE, KeytaoPressBody.JELLY, KeytaoPressBody.FLASH, KeytaoPressBody.LABEL_POP -> 0f
            KeytaoPressBody.COLOR_CYCLE -> (3f * duration).coerceIn(300f, 600f)
            else -> duration
        }
    }
}

internal class ShadowLayer(var color: Int, var offsetY: Float, var blur: Float, val filter: BlurMaskFilter? = null)

internal class KeytaoPressFx(private val view: View) {
    val state = KeytaoPressSlots()
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    val rect = RectF()
    val detailRect = RectF()
    val rippleMatrix = Matrix()
    val baseShadow = ShadowLayer(Color.TRANSPARENT, 0f, 0f)
    private val liftShadow = effectShadow(6f)
    private val glowShadow = effectShadow(8f)
    private val liftOnly = listOf(liftShadow)
    private val glowOnly = listOf(glowShadow)
    private val liftPair = listOf(baseShadow, liftShadow)
    private val glowPair = listOf(baseShadow, glowShadow)
    private val rippleShaders = SparseArray<RadialGradient>()
    private val hsv = FloatArray(3)
    private var hueOffset = 0f
    private var durationScale = 1f
    private var fxNow = 0L
    private var framePosted = false
    private val frame = Runnable {
        framePosted = false
        view.invalidate()
    }

    fun readDurationScale() {
        durationScale = runCatching {
            Settings.Global.getFloat(view.context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
        }.getOrDefault(1f).takeIf { it.isFinite() && it >= 0f } ?: 1f
    }

    fun clear(keyCount: Int) {
        state.clear(keyCount)
        fxNow = 0L
        cancelFrame()
    }

    fun updateTheme(keyCount: Int) {
        clear(keyCount)
        rippleShaders.clear()
        readDurationScale()
    }

    fun press(keyIndex: Int, style: KeytaoKeyStyle, x: Float, y: Float, now: Long) {
        hueOffset = (hueOffset + 47f) % 360f
        val duration = (style.pressDuration * durationScale).coerceAtMost(600f)
        val body = style.pressEffect
        if (duration == 0f || body == KeytaoPressBody.NONE) {
            state.holdInstant(keyIndex)
            return
        }
        val slot = state.acquire(keyIndex, now, body) ?: return
        slot.duration = duration
        slot.originX = x
        slot.originY = y
        slot.color = style.pressEffectColor?.toArgb()
        if (body == KeytaoPressBody.COLOR_CYCLE && slot.color != null) {
            val color = checkNotNull(slot.color)
            Color.colorToHSV(color, hsv)
            hsv[0] = (hsv[0] + hueOffset) % 360f
            slot.color = Color.HSVToColor(Color.alpha(color), hsv)
        }
        if (body == KeytaoPressBody.RIPPLE) {
            slot.rippleColor = style.pressedBackground.toArgb()
            rippleShader(slot.rippleColor)
        }
    }

    fun onDraw() {
        if (state.activeCount == 0) {
            cancelFrame()
            fxNow = 0L
            return
        }
        val now = SystemClock.uptimeMillis()
        if (now - fxNow >= FRAME_INTERVAL_MS) fxNow = now
        if (state.advance(fxNow)) {
            if (!framePosted) {
                framePosted = true
                view.postOnAnimationDelayed(frame, (fxNow + FRAME_INTERVAL_MS - now).coerceAtLeast(0L))
            }
        } else {
            cancelFrame()
        }
    }

    private fun cancelFrame() {
        if (!framePosted) return
        view.removeCallbacks(frame)
        framePosted = false
    }

    fun rippleShader(color: Int): RadialGradient {
        rippleShaders[color]?.let { return it }
        val shader = RadialGradient(
            0f, 0f, 1f, intArrayOf(color, color, color and 0x00ffffff),
            floatArrayOf(0f, 1f, 1f), Shader.TileMode.CLAMP,
        )
        rippleShaders.put(color, shader)
        return shader
    }

    fun shadowLayers(base: List<ShadowLayer>, slot: KeytaoPressSlots.Slot): List<ShadowLayer> {
        if (slot.amount <= 0f) return base
        if (slot.body == KeytaoPressBody.LIFT) {
            liftShadow.color = 0x40000000
            liftShadow.offsetY = dp(3f * slot.amount)
            return withBase(base, liftOnly, liftPair)
        }
        if (slot.body == KeytaoPressBody.GLOW && Build.VERSION.SDK_INT >= 28) {
            glowShadow.color = pressFade(slot.color ?: return base, slot.amount)
            if (Color.alpha(glowShadow.color) > 0) return withBase(base, glowOnly, glowPair)
        }
        return base
    }

    private fun withBase(base: List<ShadowLayer>, extra: List<ShadowLayer>, pair: List<ShadowLayer>): List<ShadowLayer> {
        if (base.isEmpty()) return extra
        val layer = base[0]
        baseShadow.color = layer.color
        baseShadow.offsetY = layer.offsetY
        baseShadow.blur = layer.blur
        return pair
    }

    private fun effectShadow(blurDp: Float): ShadowLayer {
        val blur = if (Build.VERSION.SDK_INT >= 28) dp(blurDp) else 0f
        val filter = if (blur > 0f) BlurMaskFilter(blur, BlurMaskFilter.Blur.NORMAL) else null
        return ShadowLayer(Color.TRANSPARENT, 0f, blur, filter)
    }

    fun drawHalo(canvas: Canvas, rect: RectF, radius: Float, slot: KeytaoPressSlots.Slot) {
        val color = slot.color ?: return
        if (slot.amount <= 0f) return
        val outset = dp(1f)
        detailRect.set(rect)
        detailRect.inset(-outset, -outset)
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 2f * outset
        paint.color = pressFade(color, slot.amount)
        canvas.drawRoundRect(detailRect, radius + outset, radius + outset, paint)
    }

    fun drawCoating(canvas: Canvas, rect: RectF, radius: Float, slot: KeytaoPressSlots.Slot) {
        val color = slot.color ?: return
        when (slot.body) {
            KeytaoPressBody.FLASH -> {
                paint.style = Paint.Style.FILL
                paint.color = pressFade(color, .6f * (1f - slot.run))
                canvas.drawRoundRect(rect, radius, radius, paint)
            }
            KeytaoPressBody.OUTLINE -> {
                val stroke = dp(2.5f * slot.amount)
                if (stroke <= 0f) return
                val inset = stroke / 2f
                detailRect.set(rect)
                detailRect.inset(inset, inset)
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = stroke
                paint.color = color
                val innerRadius = (radius - inset).coerceAtLeast(0f)
                canvas.drawRoundRect(detailRect, innerRadius, innerRadius, paint)
            }
            else -> Unit
        }
    }

    private fun dp(value: Float): Float = value * view.resources.displayMetrics.density

    companion object {
        private const val FRAME_INTERVAL_MS = 12L
    }
}

internal val PRESS_FX_JITTER = floatArrayOf(.12f, .83f, .45f, .67f, .29f, .91f, .05f, .58f, .36f, .74f, .18f, .97f)

internal fun pressLifetime(duration: Float, multiplier: Float): Float = (duration * multiplier).coerceIn(120f, 600f)

private fun pressProgress(elapsed: Long, duration: Float): Float =
    if (duration > 0f) (elapsed / duration).coerceIn(0f, 1f) else 1f

private fun pressEase(t: Float): Float {
    val u = 1f - t
    return 1f - u * u * u
}

private fun pressBack(t: Float): Float {
    val u = t - 1f
    return 1f + (2.70158f * u + 1.70158f) * u * u
}

internal fun pressJellyAxis(t: Float, first: Float, second: Float, third: Float): Float = when {
    t < .3f -> pressMix(1f, first, t / .3f)
    t < .5f -> pressMix(first, second, (t - .3f) / .2f)
    t < .7f -> pressMix(second, third, (t - .5f) / .2f)
    else -> pressMix(third, 1f, (t - .7f) / .3f)
}

internal fun pressLabelEnvelope(t: Float): Float = sin(PI * t).toFloat()

private fun pressMix(start: Float, end: Float, t: Float): Float = start + (end - start) * t

internal fun pressFade(color: Int, opacity: Float): Int =
    (color and 0x00ffffff) or ((Color.alpha(color) * opacity).roundToInt() shl 24)

internal fun pressColorMix(start: Int, end: Int, t: Float): Int = Color.argb(
    pressMix(Color.alpha(start).toFloat(), Color.alpha(end).toFloat(), t).roundToInt(),
    pressMix(Color.red(start).toFloat(), Color.red(end).toFloat(), t).roundToInt(),
    pressMix(Color.green(start).toFloat(), Color.green(end).toFloat(), t).roundToInt(),
    pressMix(Color.blue(start).toFloat(), Color.blue(end).toFloat(), t).roundToInt(),
)
