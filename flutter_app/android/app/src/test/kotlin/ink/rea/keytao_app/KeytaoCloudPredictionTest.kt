package ink.rea.keytao_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class KeytaoCloudPredictionTest {
    @Test
    fun postCommitSuggestionsDoNotStartComposition() {
        val state = requireNotNull(KeytaoImeState.fromJson(
            """{"prediction":true,"cloud_start":null,"cloud_focused":true,"candidates":[{"text":"你好"}]}""",
        ))
        assertTrue(state.prediction)
        assertTrue(state.cloudFocused)
        assertNull(state.cloudStart)
        assertFalse(state.hasComposition)
        assertTrue(state.nativeCandidates.isEmpty())
        assertEquals(listOf(KeytaoCandidate(0, "你好")), state.cloudCandidates)
    }

    @Test
    fun composingSuggestionsKeepTheirFullPageIndexes() {
        val state = requireNotNull(KeytaoImeState.fromJson(
            """
            {
                "preedit":"ni","cloud_start":1,"cloud_focused":true,
                "candidates":[{"text":"你"},{"text":"你好"},{"text":"你好吗"}],
                "candidatePanel":{"candidates":[{"text":"你"},{"text":"你好"},{"text":"你好吗"}]}
            }
            """,
        ))
        assertTrue(state.hasComposition)
        assertFalse(state.prediction)
        assertTrue(state.cloudFocused)
        assertEquals(1, state.cloudStart)
        assertEquals(listOf("你"), state.nativeCandidates.map { it.text })
        assertEquals(listOf("你"), state.nativeCandidatePanel.candidates.map { it.text })
        assertEquals(listOf(1, 2), state.cloudCandidates.map { it.index })
    }

    @Test
    fun missingPredictionFieldsKeepLegacyCandidates() {
        val state = requireNotNull(KeytaoImeState.fromJson("""{"candidates":[{"text":"你"}]}"""))
        assertTrue(state.hasComposition)
        assertFalse(state.prediction)
        assertFalse(state.cloudFocused)
        assertNull(state.cloudStart)
        assertEquals(state.candidates, state.nativeCandidates)
        assertTrue(state.cloudCandidates.isEmpty())
    }

    @Test
    fun cloudTouchableBoundsFollowKeyboardWithoutMovingItsTop() {
        assertNull(cloudBarBounds(false, 0, 48, 360, 9, 6, 36))
        assertEquals(CloudBarBounds(9, 6, 351, 42), cloudBarBounds(true, 0, 48, 360, 9, 6, 36))
        assertEquals(CloudBarBounds(89, 18, 343, 54), cloudBarBounds(true, 80, 60, 352, 9, 6, 36))
        assertEquals(CloudBarBounds(39, 158, 281, 194), cloudBarBounds(true, 30, 200, 290, 9, 6, 36))
    }
}
