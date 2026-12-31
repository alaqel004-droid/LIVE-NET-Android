package com.livenet.app.data

import android.content.Context
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import org.json.JSONObject

class LiveNetSyncWorker(
    appContext: Context,
    params: WorkerParameters
) : CoroutineWorker(appContext, params) {

    override suspend fun doWork(): Result {
        val networkId = inputData.getString(KEY_NETWORK_ID)?.takeIf { it.isNotBlank() }
            ?: return Result.failure()
        val storedSession = SecureSessionStore(applicationContext).read() ?: return Result.retry()
        val api = SupabaseAuthRepository(applicationContext)
        val session = runCatching { api.refreshSession(storedSession) }.getOrElse { return Result.retry() }
        val database = LiveNetLocalDatabase(applicationContext)
        var activeChange: LiveNetLocalDatabase.PendingChange? = null

        return try {
            // Drain every pending row in stable pages; deferred rows cannot block later work.
            var afterCreatedAt: Long? = null
            var afterId: String? = null
            while (true) {
                val changes = database.readPendingChanges(networkId, 50, afterCreatedAt, afterId)
                if (changes.isEmpty()) break
                for (change in changes) {
                activeChange = change
                val payload = JSONObject(change.payload)
                when {
                    change.entityType == "store" && change.operation == "UPSERT" -> {
                        if (payload.has("archived_at") && !payload.isNull("archived_at")) {
                            // If creation and archival happened while offline, create
                            // (idempotently) before archiving. Existing cloud stores use
                            // the archive-only path.
                            if (payload.optString("name").isNotBlank()) {
                                api.createNetworkStore(
                                    session = session,
                                    networkId = networkId,
                                    storeId = change.entityId,
                                    name = payload.optString("name"),
                                    contactName = payload.optString("contact_name"),
                                    phone = payload.optString("phone")
                                )
                            }
                            api.archiveNetworkStore(session, networkId, change.entityId)
                        } else {
                            api.createNetworkStore(
                                session = session,
                                networkId = networkId,
                                storeId = change.entityId,
                                name = payload.optString("name"),
                                contactName = payload.optString("contact_name"),
                                phone = payload.optString("phone")
                            )
                        }
                    }
                    change.entityType == "order" && change.operation == "UPSERT" -> {
                        api.submitStoreOrder(
                            session = session,
                            storeId = payload.getString("store_id"),
                            clientRequestId = change.entityId,
                            description = payload.getString("description"),
                            quantity = payload.getInt("quantity"),
                            totalMinor = payload.getLong("total_minor")
                        )
                    }
                    change.entityType == "order" && change.operation == "REVIEW" -> {
                        val status = payload.optString("status")
                        if (status != "APPROVED" && status != "REJECTED") {
                            throw IllegalArgumentException("حالة اعتماد الطلب غير صحيحة")
                        }
                        api.reviewStoreOrder(
                            session = session,
                            orderId = change.entityId,
                            approved = status == "APPROVED",
                            rejectionReason = payload.optString("rejection_reason")
                        )
                    }
                    change.entityType == "financial_entry" && change.operation == "INSERT" -> {
                        // Use the server RPC's idempotency key so a retry after a lost
                        // response cannot create the same financial transaction twice.
                        val entryType = payload.optString("entry_type")
                        val accountId = payload.optString("account_key")
                        val amountMinor = payload.optLong("amount_minor", 0L)
                        if (!LiveNetSyncPolicy.supportsFinancialEntry(entryType)) {
                            database.recordSyncFailure(
                                change.id,
                                "نوع القيد يحتاج إلى مسار مزامنة مخصص: ${payload.optString("entry_type")}"
                            )
                            afterCreatedAt = change.createdAt
                            afterId = change.id
                            activeChange = null
                            continue
                        }
                        if (!LiveNetSyncPolicy.isValidFinancialEntryPayload(entryType, accountId, amountMinor, change.entityId)) {
                            database.recordSyncFailure(change.id, "بيانات القيد المالي غير مكتملة أو غير صالحة")
                            afterCreatedAt = change.createdAt
                            afterId = change.id
                            activeChange = null
                            continue
                        }
                        api.postFinancialEntry(
                            session = session,
                            accountId = accountId,
                            entryType = entryType,
                            amountMinor = amountMinor,
                            description = payload.optString("description"),
                            clientEntryId = change.entityId
                        )
                    }
                    else -> {
                        // Keep unsupported entries for a later worker version, but do not
                        // let one finance/application item block supported store/order sync.
                        database.recordSyncFailure(
                            change.id,
                            "بانتظار دعم هذا النوع من المزامنة: ${change.entityType}/${change.operation}"
                        )
                        afterCreatedAt = change.createdAt
                        afterId = change.id
                        activeChange = null
                        continue
                    }
                }
                database.acknowledgeSync(change.id)
                activeChange = null
                afterCreatedAt = change.createdAt
                afterId = change.id
                }
            }
            Result.success()
        } catch (error: Exception) {
            activeChange?.let {
                database.recordSyncFailure(it.id, error.message ?: "تعذر الاتصال بالخادم")
            }
            Result.retry()
        } finally {
            database.close()
        }
    }

    companion object {
        const val KEY_NETWORK_ID = "network_id"
        const val UNIQUE_WORK_NAME = "livenet-store-outbox-sync"
    }
}
