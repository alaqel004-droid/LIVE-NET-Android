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
    fun rejectsMalformedFinancialPayloadsBeforeSendingThem() {
        assertTrue(LiveNetSyncPolicy.isValidFinancialEntryPayload("INCOME", "account-id", 1250L, "entry-id"))
        assertFalse(LiveNetSyncPolicy.isValidFinancialEntryPayload("INCOME", "", 1250L, "entry-id"))
        assertFalse(LiveNetSyncPolicy.isValidFinancialEntryPayload("EXPENSE", "account-id", 0L, "entry-id"))
        assertFalse(LiveNetSyncPolicy.isValidFinancialEntryPayload("EXPENSE", "account-id", 1250L, ""))
        assertFalse(LiveNetSyncPolicy.isValidFinancialEntryPayload("TRANSFER", "account-id", 1250L, "entry-id"))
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
