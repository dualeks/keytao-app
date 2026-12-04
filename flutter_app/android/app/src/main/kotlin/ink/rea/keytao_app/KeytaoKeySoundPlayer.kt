package ink.rea.keytao_app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * Low-latency SoundPool player for KeyTao built-in sound packs and user-uploaded
 * custom keypress audio clips under `<userRoot>/key-sounds/`.
 *
 * Supports independent per-key assignments (standard / delete / space / return):
 * - empty / null -> follow main `keySoundProfile`
 * - `"system"` -> explicitly fall back to Android's system key click
 * - `"builtin:<profile>"` or `"builtin:<profile>:<sourceSlot>"` -> synthesized WAV clip
 * - `<filename>` -> custom audio file from the user's audio library
 *
 * Uses `USAGE_MEDIA` + `CONTENT_TYPE_SONIFICATION` without requesting audio focus so
 * keypress sounds stay audible on Chinese OEM ROMs (HyperOS / ColorOS / OriginOS / OneUI)
 * even when system "Touch sounds" is disabled, while never interrupting music playback.
 */
internal class KeytaoKeySoundPlayer(private val context: Context) {
    private var soundPool: SoundPool? = null
    private var loadedSignature: String? = null
    private val slotSoundIds = ConcurrentHashMap<String, Int>()
    private val slotUsesSystem = ConcurrentHashMap.newKeySet<String>()
    private val readySoundIds = ConcurrentHashMap.newKeySet<Int>()

    @Volatile
    private var pendingPlaySampleId: Int = 0
    @Volatile
    private var pendingPlayVolume: Float = 0f

    @Synchronized
    fun updateConfig(config: KeytaoAndroidImeConfig) {
        if (!config.keySoundEnabled) {
            if (soundPool != null) release()
            return
        }
        val root = KeytaoAndroidPaths.userRootOrNull(context) ?: run {
            release()
            return
        }
        val soundsDir = File(root, "key-sounds")
        val resolved = resolveAllSlots(config, soundsDir)

        val signature = buildString {
            append(soundsDir.absolutePath)
            for (slot in SLOTS) {
                val entry = resolved[slot]
                append('|').append(slot).append('=')
                when (entry) {
                    is ResolvedSlot.AudioFile -> {
                        append(entry.file.name)
                            .append(':')
                            .append(entry.file.lastModified())
                            .append(':')
                            .append(entry.file.length())
                    }
                    ResolvedSlot.System, null -> append("system")
                }
            }
        }
        val anyAudio = resolved.values.any { it is ResolvedSlot.AudioFile }
        if (!anyAudio) {
            if (soundPool != null) release()
            loadedSignature = signature
            slotUsesSystem.clear()
            slotUsesSystem.addAll(SLOTS)
            return
        }
        if (signature == loadedSignature && soundPool != null) {
            return
        }
        release()
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        val pool = SoundPool.Builder()
            .setMaxStreams(6)
            .setAudioAttributes(attributes)
            .build()
        pool.setOnLoadCompleteListener { sp, sampleId, status ->
            if (status == 0 && sampleId != 0) {
                readySoundIds.add(sampleId)
                if (pendingPlaySampleId == sampleId) {
                    val vol = pendingPlayVolume
                    pendingPlaySampleId = 0
                    if (vol > 0f) {
                        runCatching { sp.play(sampleId, vol, vol, 1, 0, 1f) }
                    }
                }
            }
        }
        soundPool = pool
        loadedSignature = signature
        val pathToId = HashMap<String, Int>()
        for (slot in SLOTS) {
            when (val entry = resolved[slot]) {
                is ResolvedSlot.AudioFile -> {
                    val path = entry.file.absolutePath
                    val existing = pathToId[path]
                    if (existing != null) {
                        slotSoundIds[slot] = existing
                    } else {
                        val soundId = runCatching { pool.load(path, 1) }.getOrDefault(0)
                        if (soundId != 0) {
                            pathToId[path] = soundId
                            slotSoundIds[slot] = soundId
                        } else {
                            slotUsesSystem.add(slot)
                        }
                    }
                }
                ResolvedSlot.System, null -> slotUsesSystem.add(slot)
            }
        }
    }

    fun play(soundEffect: Int, volume: Float, config: KeytaoAndroidImeConfig? = null): Boolean {
        if (config != null && loadedSignature == null && config.keySoundEnabled) {
            updateConfig(config)
        }
        val slot = when (soundEffect) {
            AudioManager.FX_KEYPRESS_DELETE -> "delete"
            AudioManager.FX_KEYPRESS_SPACEBAR -> "space"
            AudioManager.FX_KEYPRESS_RETURN -> "return"
            else -> "standard"
        }
        if (slotUsesSystem.contains(slot)) {
            return false
        }
        val pool = soundPool ?: return false
        val soundId = slotSoundIds[slot] ?: slotSoundIds["standard"] ?: return false
        val clamped = volume.coerceIn(0f, 1f)
        if (clamped <= 0f) return true
        if (!readySoundIds.contains(soundId)) {
            pendingPlaySampleId = soundId
            pendingPlayVolume = clamped
            return true
        }
        return runCatching { pool.play(soundId, clamped, clamped, 1, 0, 1f) != 0 }.getOrDefault(false)
    }

    @Synchronized
    fun release() {
        slotSoundIds.clear()
        slotUsesSystem.clear()
        readySoundIds.clear()
        pendingPlaySampleId = 0
        pendingPlayVolume = 0f
        loadedSignature = null
        runCatching { soundPool?.release() }
        soundPool = null
    }

    private sealed interface ResolvedSlot {
        data object System : ResolvedSlot
        data class AudioFile(val file: File) : ResolvedSlot
    }

    private fun resolveAllSlots(
        config: KeytaoAndroidImeConfig,
        soundsDir: File,
    ): Map<String, ResolvedSlot> {
        val rawOverrides = mapOf(
            "standard" to sanitizeSelection(config.keySoundCustomStandard),
            "delete" to sanitizeSelection(config.keySoundCustomDelete),
            "space" to sanitizeSelection(config.keySoundCustomSpace),
            "return" to sanitizeSelection(config.keySoundCustomReturn),
        )
        val out = HashMap<String, ResolvedSlot>(4)
        for (slot in SLOTS) {
            val overrideVal = rawOverrides[slot]
            val resolved = when {
                overrideVal != null -> resolveSelection(overrideVal, slot, soundsDir)
                config.keySoundProfile == "custom" -> {
                    val fallback = rawOverrides["standard"]
                    if (fallback != null) resolveSelection(fallback, slot, soundsDir) else ResolvedSlot.System
                }
                config.keySoundProfile in BUILTIN_PROFILES -> {
                    resolveBuiltinFile(config.keySoundProfile, slot, soundsDir) ?: ResolvedSlot.System
                }
                else -> ResolvedSlot.System
            }
            out[slot] = resolved
        }
        return out
    }

    private fun resolveSelection(selection: String, targetSlot: String, soundsDir: File): ResolvedSlot {
        if (selection == "system") return ResolvedSlot.System
        if (selection.startsWith("builtin:")) {
            val parts = selection.removePrefix("builtin:").split(':')
            val prof = parts.firstOrNull()?.takeIf { it in BUILTIN_PROFILES } ?: return ResolvedSlot.System
            val srcSlot = parts.getOrNull(1)?.takeIf { it in SLOTS } ?: targetSlot
            return resolveBuiltinFile(prof, srcSlot, soundsDir) ?: ResolvedSlot.System
        }
        val file = File(soundsDir, selection).takeIf { it.isFile && it.length() in 12..MAX_AUDIO_BYTES }
        return if (file != null) ResolvedSlot.AudioFile(file) else ResolvedSlot.System
    }

    private fun resolveBuiltinFile(profile: String, slot: String, soundsDir: File): ResolvedSlot.AudioFile? {
        val file = File(soundsDir, "builtin-$profile-$slot.wav")
            .takeIf { it.isFile && it.length() in 12..MAX_AUDIO_BYTES }
        return file?.let { ResolvedSlot.AudioFile(it) }
    }

    companion object {
        private const val MAX_AUDIO_BYTES = 2L * 1024L * 1024L
        private val SLOTS = listOf("standard", "delete", "space", "return")
        private val BUILTIN_PROFILES = setOf(
            "mechanical_blue",
            "mechanical_brown",
            "mahjong_thock",
            "typewriter",
            "waterdrop",
        )

        internal fun sanitizeFilename(raw: String?): String? = sanitizeSelection(raw)

        internal fun sanitizeSelection(raw: String?): String? {
            val trimmed = raw?.trim().orEmpty()
            if (trimmed.isEmpty() ||
                trimmed.length > 128 ||
                trimmed.contains('/') ||
                trimmed.contains('\\') ||
                trimmed.contains("..") ||
                trimmed.startsWith('.')
            ) {
                return null
            }
            if (trimmed == "system") return "system"
            if (trimmed.startsWith("builtin:")) {
                val parts = trimmed.removePrefix("builtin:").split(':')
                val prof = parts.firstOrNull() ?: return null
                if (prof !in BUILTIN_PROFILES) return null
                return when (parts.size) {
                    1 -> "builtin:$prof"
                    2 -> if (parts[1] in SLOTS) "builtin:$prof:${parts[1]}" else null
                    else -> null
                }
            }
            return trimmed
        }
    }
}
