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
        val session = SecureSessionStore(applicationContext).read() ?: return Result.retry()
        val database = LiveNetLocalDatabase(applicationContext)
        val api = SupabaseAuthRepository(applicationContext)
        var activeChange: LiveNetLocalDatabase.PendingChange? = null

        return try {
            val changes = database.readPendingChanges(50)
            for (change in changes) {
                activeChange = change
                if (change.entityType != "store" || change.operation != "UPSERT") {
                    database.recordSyncFailure(
                        change.id,
                        "نوع العملية غير مدعوم في إصدار المزامنة الحالي: ${change.entityType}/${change.operation}"
                    )
                    return Result.retry()
                }

                val payload = JSONObject(change.payload)
                if (payload.has("archived_at") && !payload.isNull("archived_at")) {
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
                database.acknowledgeSync(change.id)
                activeChange = null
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
