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
        val networkId = inputData.getString(KEY_NETWORK_ID) ?: return Result.failure()
        val session = SecureSessionStore(applicationContext).read() ?: return Result.retry()
        val database = LiveNetLocalDatabase(applicationContext)
        val api = SupabaseAuthRepository(applicationContext)

        return try {
            val changes = database.readPendingChanges(50)
            for (change in changes) {
                if (change.entityType != "store") {
                    database.recordSyncFailure(change.id, "نوع العملية غير مدعوم في إصدار المزامنة الحالي")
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
            }
            Result.success()
        } catch (error: Exception) {
            database.readPendingChanges(50).firstOrNull()?.let {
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
