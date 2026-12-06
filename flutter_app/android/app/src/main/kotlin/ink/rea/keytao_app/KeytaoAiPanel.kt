package ink.rea.keytao_app

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.view.Gravity
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONObject
import java.util.concurrent.ExecutorService
import java.util.concurrent.Future

internal data class AiSource(
    val text: String,
    val selected: Boolean,
    val before: String,
    val after: String,
    val selectionStart: Int,
    val selectionEnd: Int,
)

internal fun latestAiSentence(before: String): String {
    val content = before.trimEnd()
    // Keep terminal punctuation and spaces so replacement deletes the exact suffix.
    val sentence = content.trimEnd { it in "。！？!?；;." }
    val boundary = sentence.indexOfLast { it in "。！？!?；;.\n\r" }
    val start = (boundary + 1 until content.length).firstOrNull { !content[it].isWhitespace() }
        ?: return ""
    return before.substring(start)
}

internal class KeytaoAiPanel(
    context: Context,
    private val executor: ExecutorService,
    private val capture: () -> AiSource?,
    private val write: (AiSource, String, Boolean) -> Boolean,
    private val onModeChanged: () -> Unit,
    private val openSubscription: (String) -> Unit,
    private val close: () -> Unit,
) : LinearLayout(context) {
    private val handler = Handler(Looper.getMainLooper())
    private val languages = linkedMapOf(
        "en" to "英语", "zh" to "中文", "ja" to "日语", "ko" to "韩语",
        "fr" to "法语", "de" to "德语", "es" to "西班牙语", "ru" to "俄语",
    )
    private val styles = linkedMapOf(
        "natural" to "自然", "formal" to "正式", "concise" to "精简", "friendly" to "友好",
    )
    private var theme = KeytaoImeTheme.fallback(context)
    private var translate = false
    private var target = "en"
    private var style = "natural"
    private var source: AiSource? = null
    private var result: String? = null
    private var detected = ""
    private var status = ""
    private var subscription: Pair<String, String>? = null
    private var generation = 0
    private var request: Future<*>? = null
    private val refresh = Runnable { load(force = false) }
    var live = false
        private set

    init {
        orientation = VERTICAL
        isClickable = true
    }

    fun open() = load()

    fun updateTheme(value: KeytaoImeTheme) {
        if (theme == value) return
        theme = value
        render()
    }

    fun editorChanged() {
        if (!live) return
        handler.removeCallbacks(refresh)
        handler.postDelayed(refresh, 550)
    }

    fun cancel() {
        generation++
        handler.removeCallbacks(refresh)
        request?.cancel(true)
    }

    private fun load(force: Boolean = true) {
        val next = capture()
        if (!force && next == source) return
        cancel()
        source = next
        result = null
        detected = ""
        subscription = null
        status = if (next == null) "请选择文字或输入一句话" else "处理中…"
        render()
        if (next == null) return
        val payload = JSONObject()
            .put("mode", if (translate) "translate" else "polish")
            .put("text", next.text)
            .put(if (translate) "targetLang" else "style", if (translate) target else style)
            .toString()
        val dataDir = KeytaoAndroidPaths.appDataDir(context).absolutePath
        val revision = generation
        request = executor.submit {
            val response = runCatching {
                if (!KeytaoNativeBridge.loaded) null
                else KeytaoNativeBridge.nativeAiTransform(dataDir, payload)?.let(::JSONObject)
            }.getOrNull()
            handler.post {
                if (generation != revision) return@post
                val data = response?.takeIf { it.optBoolean("ok") }?.optJSONObject("data")
                result = data?.optString("result")?.takeIf { it.isNotBlank() }
                detected = data?.optString("detectedLang").orEmpty()
                status = if (result != null) "" else response?.optString("error")
                    ?.takeIf { it.isNotBlank() } ?: "处理失败，请重试"
                val code = response?.optString("code").orEmpty()
                val guidance = when (code) {
                    "AUTH_REQUIRED" -> "请先登录 KeyTao App" to "前往登录"
                    "TRIAL_AVAILABLE" -> "可免费开启 3 天体验" to "开启 3 天试用"
                    "TRIAL_EXHAUSTED" -> "体验用量已用完" to "继续订阅使用"
                    "TRIAL_EXPIRED" -> "3 天免费体验已结束" to "继续订阅使用"
                    "SUBSCRIPTION_REQUIRED" -> "AI 订阅未开通或已到期" to "前往订阅"
                    "DAILY_QUOTA_EXCEEDED" -> "今日 AI 额度已用完" to "升级额度"
                    "MONTHLY_QUOTA_EXCEEDED" -> "当前周期 AI 额度已用完" to "升级额度"
                    else -> null
                }
                if (result == null && guidance != null) {
                    status = guidance.first
                    subscription = guidance.second to code
                }
                render()
            }
        }
    }

    private fun apply(replace: Boolean) {
        val original = source ?: return
        val output = result ?: return
        if (write(original, output, replace)) {
            close()
        } else {
            cancel()
            result = null
            status = "编辑位置已变化，请重试"
            render()
        }
    }

    private fun render() {
        removeAllViews()
        setBackgroundColor(theme.panelBackground.toArgb() or 0xff000000.toInt())
        if (live) {
            val row = row()
            addView(row, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            row.addView(button("×", action = close).apply { contentDescription = "关闭边打边译" })
            row.addView(button("译→" + target.uppercase()) {
                live = false
                onModeChanged()
                render()
            })
            row.addView(label(result ?: status).apply {
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            }, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            row.addView(subscription?.let { (label, reason) -> button(label) { openSubscription(reason) } }
                ?: if (result == null) button("翻译") { load() } else button("替换上屏") { apply(true) })
            return
        }

        addRow(
            button("← 返回", action = close),
            button("润色", selected = !translate) { translate = false; load() },
            button("翻译", selected = translate) { translate = true; load() },
            button("边打边译") {
                translate = true
                live = true
                onModeChanged()
                load()
            },
        )
        val options = if (translate) languages else styles
        addRow(*options.map { (id, name) ->
            button(if (id == "en") "英语 EN" else name, selected = id == (if (translate) target else style)) {
                if (translate) target = id else style = id
                load()
            }
        }.toTypedArray())

        val previews = LinearLayout(context).apply { orientation = VERTICAL }
        source?.let { previews.addView(label("原文  " + it.text)) }
        if (translate && detected.isNotEmpty()) {
            val language = languages[detected.substringBefore('-').lowercase()] ?: detected
            previews.addView(label("自动检测: " + language + " → " + languages[target]))
        }
        previews.addView(label(result ?: status))
        val scroll = ScrollView(context).apply { addView(previews) }
        addView(scroll, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        addRow(
            button("替换原文", enabled = result != null) { apply(true) },
            button("插入", enabled = result != null) { apply(false) },
            subscription?.let { (label, reason) -> button(label) { openSubscription(reason) } }
                ?: button("重试") { load() },
        )
    }

    private fun addRow(vararg items: TextView) {
        val row = row()
        items.forEach { row.addView(it) }
        addView(HorizontalScrollView(context).apply {
            isHorizontalScrollBarEnabled = false
            addView(row)
        })
    }

    private fun row() = LinearLayout(context).apply { gravity = Gravity.CENTER_VERTICAL }

    private fun label(value: String) = TextView(context).apply {
        text = value
        textSize = 13f
        gravity = Gravity.CENTER_VERTICAL
        setPadding(dp(6), dp(3), dp(6), dp(3))
        setTextColor(theme.candidateForeground.toArgb())
    }

    private fun button(
        title: String,
        selected: Boolean = false,
        enabled: Boolean = true,
        action: () -> Unit,
    ) = label(title).apply {
        maxLines = 1
        minimumHeight = dp(34)
        isEnabled = enabled
        alpha = if (enabled) 1f else 0.45f
        if (selected) {
            setBackgroundColor(theme.candidateSelectedBackground.toArgb())
            setTextColor(theme.candidateSelectedForeground.toArgb())
        }
        setOnClickListener { action() }
        accessibilityDelegate = object : android.view.View.AccessibilityDelegate() {
            override fun onInitializeAccessibilityNodeInfo(
                host: android.view.View,
                info: android.view.accessibility.AccessibilityNodeInfo,
            ) {
                super.onInitializeAccessibilityNodeInfo(host, info)
                info.className = android.widget.Button::class.java.name
                info.isSelected = selected
            }
        }
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density + 0.5f).toInt()
}
