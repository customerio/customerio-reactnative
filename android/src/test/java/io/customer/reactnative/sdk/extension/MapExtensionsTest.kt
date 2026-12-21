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

    @Test
    fun getFlushIntervalSeconds_givenWholeAndFractionalSeconds_expectWholeSecondsOfAtLeastOne() {
        assertEquals(10, mapOf(Keys.Config.FLUSH_INTERVAL to 10.0).getFlushIntervalSeconds(Keys.Config.FLUSH_INTERVAL))
        assertEquals(1, mapOf(Keys.Config.FLUSH_INTERVAL to 0.5).getFlushIntervalSeconds(Keys.Config.FLUSH_INTERVAL))
        assertEquals(2, mapOf(Keys.Config.FLUSH_INTERVAL to 2.7).getFlushIntervalSeconds(Keys.Config.FLUSH_INTERVAL))
    }

    @Test
    fun getFlushIntervalSeconds_givenZeroNegativeOrInvalid_expectNullForSdkDefault() {
        assertNull(mapOf(Keys.Config.FLUSH_INTERVAL to 0.0).getFlushIntervalSeconds(Keys.Config.FLUSH_INTERVAL))
        assertNull(mapOf(Keys.Config.FLUSH_INTERVAL to -1.0).getFlushIntervalSeconds(Keys.Config.FLUSH_INTERVAL))
        assertNull(mapOf(Keys.Config.FLUSH_INTERVAL to Double.NaN).getFlushIntervalSeconds(Keys.Config.FLUSH_INTERVAL))
        assertNull(mapOf(Keys.Config.FLUSH_INTERVAL to "10").getFlushIntervalSeconds(Keys.Config.FLUSH_INTERVAL))
        assertNull(emptyMap<String, Any?>().getFlushIntervalSeconds(Keys.Config.FLUSH_INTERVAL))
    }
}
