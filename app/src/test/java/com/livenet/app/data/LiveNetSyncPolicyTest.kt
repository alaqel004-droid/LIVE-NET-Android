package com.livenet.app.data

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LiveNetSyncPolicyTest {
    @Test
    fun acceptsOnlyFinancialTypesSupportedByTheLiveRpc() {
        listOf(
            "INCOME",
            "EXPENSE",
            "PERSONAL_CONTRIBUTION",
            "PERSONAL_WITHDRAWAL"
        ).forEach { assertTrue("$it should be supported", LiveNetSyncPolicy.supportsFinancialEntry(it)) }
    }

    @Test
    fun keepsSpecialFinancialWorkflowsOutOfTheGenericEntryRpc() {
        listOf(
            "TRANSFER",
            "REVERSAL",
            "OPENING_BALANCE",
            "transfer",
            "",
            "UNKNOWN"
        ).forEach { assertFalse("$it should not be supported", LiveNetSyncPolicy.supportsFinancialEntry(it)) }
    }
}
