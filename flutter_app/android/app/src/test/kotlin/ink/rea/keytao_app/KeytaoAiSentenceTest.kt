package ink.rea.keytao_app

import org.junit.Assert.assertEquals
import org.junit.Test

class KeytaoAiSentenceTest {
    @Test
    fun capturesExactSuffixIncludingPunctuationAndSpaces() {
        assertEquals("这一句！  ", latestAiSentence("上一句。  这一句！  "))
        assertEquals("👩‍💻 ok?", latestAiSentence("First.\n👩‍💻 ok?"))
        assertEquals("", latestAiSentence("\n  "))
    }
}
