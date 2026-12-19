package io.customer.reactnative.sdk.extension

import io.customer.reactnative.sdk.constant.Keys
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MapExtensionsTest {
    @Test
    fun getIntValue_givenDoubleFromBridge_expectIntValue() {
        // ReadableMap.toHashMap() stores every JS number as a Double.
        val config: Map<String, Any?> = mapOf(
            Keys.Config.FLUSH_AT to 5.0,
            Keys.Config.FLUSH_INTERVAL to 10.0,
        )

        assertEquals(5, config.getIntValue(Keys.Config.FLUSH_AT))
        assertEquals(10, config.getIntValue(Keys.Config.FLUSH_INTERVAL))
    }

    @Test
    fun getIntValue_givenInt_expectIntValue() {
        val config: Map<String, Any?> = mapOf(Keys.Config.FLUSH_AT to 5)

        assertEquals(5, config.getIntValue(Keys.Config.FLUSH_AT))
    }

    @Test
    fun getIntValue_givenMissingOrNonNumericValue_expectNull() {
        val config: Map<String, Any?> = mapOf(Keys.Config.FLUSH_INTERVAL to "10")

        assertNull(config.getIntValue(Keys.Config.FLUSH_AT))
        assertNull(config.getIntValue(Keys.Config.FLUSH_INTERVAL))
        assertNull((null as Map<String, Any?>?).getIntValue(Keys.Config.FLUSH_AT))
    }
}
