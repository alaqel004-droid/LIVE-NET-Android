package com.livenet.app.data

/**
 * Financial entry types that can be safely sent through the current
 * live_net_post_account_entry RPC by the offline outbox worker.
 *
 * Transfers, reversals and opening balances have dedicated server workflows
 * and must not be coerced into this RPC.
 */
internal object LiveNetSyncPolicy {
    private val supportedFinancialEntryTypes = setOf(
        "INCOME",
        "EXPENSE",
        "PERSONAL_CONTRIBUTION",
        "PERSONAL_WITHDRAWAL"
    )

    fun supportsFinancialEntry(entryType: String): Boolean =
        entryType in supportedFinancialEntryTypes

    fun isValidFinancialEntryPayload(
        entryType: String,
        accountId: String,
        amountMinor: Long,
        entityId: String
    ): Boolean = supportsFinancialEntry(entryType) &&
        accountId.isNotBlank() && amountMinor > 0L && entityId.isNotBlank()
}
