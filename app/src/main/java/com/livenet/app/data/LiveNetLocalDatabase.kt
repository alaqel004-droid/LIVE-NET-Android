package com.livenet.app.data

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONObject
import java.util.UUID

/**
 * Offline-first local store. Financial entries are append-only; corrections
 * are recorded as reversal entries. Pending cloud writes remain in sync_outbox.
 */
class LiveNetLocalDatabase(context: Context) :
    SQLiteOpenHelper(context, "livenet_local.db", null, 4) {

    override fun onConfigure(db: SQLiteDatabase) {
        super.onConfigure(db)
        db.setForeignKeyConstraintsEnabled(true)
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("""CREATE TABLE stores (
            id TEXT PRIMARY KEY NOT NULL, network_id TEXT, name TEXT NOT NULL,
            contact_name TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL, archived_at INTEGER)""")
        db.execSQL("""CREATE TABLE orders (
            id TEXT PRIMARY KEY NOT NULL, network_id TEXT, store_id TEXT NOT NULL,
            item_description TEXT NOT NULL, quantity INTEGER NOT NULL CHECK(quantity > 0),
            total_minor INTEGER NOT NULL CHECK(total_minor >= 0),
            status TEXT NOT NULL CHECK(status IN ('PENDING','APPROVED','REJECTED')),
            created_at INTEGER NOT NULL, reviewed_at INTEGER, reviewed_by TEXT,
            rejection_reason TEXT, FOREIGN KEY(store_id) REFERENCES stores(id))""")
        db.execSQL("""CREATE TABLE financial_entries (
            id TEXT PRIMARY KEY NOT NULL, network_id TEXT, account_key TEXT NOT NULL,
            entry_type TEXT NOT NULL CHECK(entry_type IN
              ('INCOME','EXPENSE','TRANSFER','REVERSAL','PERSONAL_CONTRIBUTION','PERSONAL_WITHDRAWAL')),
            amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
            currency_code TEXT NOT NULL, description TEXT NOT NULL,
            related_entry_id TEXT, created_by TEXT NOT NULL, created_at INTEGER NOT NULL,
            FOREIGN KEY(related_entry_id) REFERENCES financial_entries(id))""")
        db.execSQL("""CREATE TABLE sync_outbox (
            id TEXT PRIMARY KEY NOT NULL, network_id TEXT, entity_type TEXT NOT NULL, entity_id TEXT NOT NULL,
            operation TEXT NOT NULL, payload TEXT NOT NULL, created_at INTEGER NOT NULL,
            attempts INTEGER NOT NULL DEFAULT 0, last_error TEXT,
            UNIQUE(entity_type, entity_id, operation))""")
        db.execSQL("CREATE INDEX idx_orders_status_created ON orders(status, created_at)")
        db.execSQL("CREATE INDEX idx_financial_account_created ON financial_entries(account_key, created_at)")
        db.execSQL("CREATE INDEX idx_outbox_created ON sync_outbox(created_at)")
        db.execSQL("CREATE INDEX idx_outbox_network_created ON sync_outbox(network_id, created_at)")
        db.execSQL("CREATE INDEX idx_stores_network_active ON stores(network_id, archived_at)")
        db.execSQL("CREATE INDEX idx_orders_network_status_created ON orders(network_id, status, created_at)")
        db.execSQL("CREATE INDEX idx_financial_network_account_created ON financial_entries(network_id, account_key, created_at)")
        createFinancialImmutabilityTriggers(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        // Additive migrations only. Never drop user data.
        if (oldVersion < 2) createFinancialImmutabilityTriggers(db)
        if (oldVersion < 3) {
            db.execSQL("ALTER TABLE sync_outbox ADD COLUMN network_id TEXT")
            db.execSQL("CREATE INDEX IF NOT EXISTS idx_outbox_network_created ON sync_outbox(network_id, created_at)")
        }
        if (oldVersion < 4) {
            db.execSQL("ALTER TABLE stores ADD COLUMN network_id TEXT")
            db.execSQL("ALTER TABLE orders ADD COLUMN network_id TEXT")
            db.execSQL("ALTER TABLE financial_entries ADD COLUMN network_id TEXT")
            db.execSQL("CREATE INDEX IF NOT EXISTS idx_stores_network_active ON stores(network_id, archived_at)")
            db.execSQL("CREATE INDEX IF NOT EXISTS idx_orders_network_status_created ON orders(network_id, status, created_at)")
            db.execSQL("CREATE INDEX IF NOT EXISTS idx_financial_network_account_created ON financial_entries(network_id, account_key, created_at)")
        }
    }

    private fun createFinancialImmutabilityTriggers(db: SQLiteDatabase) {
        db.execSQL("""
            CREATE TRIGGER IF NOT EXISTS financial_entries_no_update
            BEFORE UPDATE ON financial_entries
            BEGIN
                SELECT RAISE(ABORT, 'Financial entries are immutable; create a reversal entry.');
            END
        """)
        db.execSQL("""
            CREATE TRIGGER IF NOT EXISTS financial_entries_no_delete
            BEFORE DELETE ON financial_entries
            BEGIN
                SELECT RAISE(ABORT, 'Financial entries cannot be deleted; create a reversal entry.');
            END
        """)
    }

    fun createStore(networkId: String, name: String, contactName: String = "", phone: String = "", now: Long): String {
        require(networkId.isNotBlank()) { "معرف الشبكة مطلوب" }
        require(name.isNotBlank()) { "اسم البقالة مطلوب" }
        val id = UUID.randomUUID().toString()
        val payload = JSONObject().put("id", id).put("name", name.trim())
            .put("contact_name", contactName.trim()).put("phone", phone.trim()).toString()
        inTransaction { db ->
            db.insertOrThrow("stores", null, ContentValues().apply {
                put("id", id); put("network_id", networkId); put("name", name.trim()); put("contact_name", contactName.trim())
                put("phone", phone.trim()); put("created_at", now)
            })
            enqueue(db, networkId, "store", id, "UPSERT", payload, now)
        }
        return id
    }

    data class StoreSummary(val id: String, val name: String, val contactName: String, val phone: String, val createdAt: Long)

    /** Merge a cloud store into the local cache without replacing rows referenced by orders. */
    fun upsertStoreFromServer(networkId: String, storeId: String, name: String, contactName: String, phone: String, archived: Boolean, now: Long) {
        require(networkId.isNotBlank() && storeId.isNotBlank())
        val values = ContentValues().apply {
            put("name", name)
            put("contact_name", contactName)
            put("phone", phone)
            if (archived) put("archived_at", now) else putNull("archived_at")
        }
        inTransaction { db ->
            val hasPendingLocalChange = db.rawQuery(
                "SELECT 1 FROM sync_outbox WHERE network_id=? AND entity_type='store' AND entity_id=? LIMIT 1",
                arrayOf(networkId, storeId)
            ).use { it.moveToFirst() }
            if (!hasPendingLocalChange) {
                values.put("network_id", networkId)
                val changed = db.update("stores", values, "id=? AND (network_id=? OR network_id IS NULL)", arrayOf(storeId, networkId))
                if (changed == 0) {
                    val idAlreadyBelongsToAnotherNetwork = db.rawQuery(
                        "SELECT 1 FROM stores WHERE id=? LIMIT 1", arrayOf(storeId)
                    ).use { it.moveToFirst() }
                    if (!idAlreadyBelongsToAnotherNetwork) {
                        values.put("id", storeId)
                        values.put("network_id", networkId)
                        values.put("created_at", now)
                        db.insertOrThrow("stores", null, values)
                    }
                }
            }
        }
    }

    /** Active stores are read from the same durable database used by the sync outbox. */
    fun listActiveStores(networkId: String): List<StoreSummary> {
        require(networkId.isNotBlank())
        val result = mutableListOf<StoreSummary>()
        readableDatabase.rawQuery(
            "SELECT id, name, contact_name, phone, created_at FROM stores WHERE network_id=? AND archived_at IS NULL ORDER BY name COLLATE NOCASE, created_at",
            arrayOf(networkId)
        ).use { cursor ->
            while (cursor.moveToNext()) {
                result += StoreSummary(
                    cursor.getString(0), cursor.getString(1), cursor.getString(2),
                    cursor.getString(3), cursor.getLong(4)
                )
            }
        }
        return result
    }

    /** Archive rather than delete, preserving history and queuing a cloud change. */
    fun archiveStore(networkId: String, storeId: String, now: Long): Boolean {
        require(networkId.isNotBlank()) { "معرف الشبكة مطلوب" }
        var changed = 0
        inTransaction { db ->
            changed = db.update(
                "stores", ContentValues().apply { put("archived_at", now) },
                "id=? AND network_id=? AND archived_at IS NULL", arrayOf(storeId, networkId)
            )
            if (changed == 1) {
                // Preserve a not-yet-synced store creation payload. Replacing it with
                // an archive-only payload would make the server archive a row that
                // has never been created remotely.
                val pendingPayload = db.rawQuery(
                    "SELECT payload FROM sync_outbox WHERE network_id=? AND entity_type='store' AND entity_id=? AND operation='UPSERT' LIMIT 1",
                    arrayOf(networkId, storeId)
                ).use { cursor ->
                    if (cursor.moveToFirst()) runCatching { JSONObject(cursor.getString(0)) }.getOrNull()
                    else null
                } ?: JSONObject().put("id", storeId)
                pendingPayload.put("archived_at", now)
                enqueue(db, networkId, "store", storeId, "UPSERT", pendingPayload.toString(), now)
            }
        }
        return changed == 1
    }

    /** Cache the authenticated store identity locally without creating an admin store write. */
    fun cacheStore(networkId: String, storeId: String, name: String, now: Long) {
        require(networkId.isNotBlank())
        require(storeId.isNotBlank() && name.isNotBlank())
        writableDatabase.insertWithOnConflict("stores", null, ContentValues().apply {
            put("id", storeId)
            put("network_id", networkId)
            put("name", name)
            put("contact_name", "")
            put("phone", "")
            put("created_at", now)
            putNull("archived_at")
        }, SQLiteDatabase.CONFLICT_IGNORE)
        writableDatabase.execSQL("UPDATE stores SET network_id=? WHERE id=? AND network_id IS NULL", arrayOf(networkId, storeId))
    }

    fun createOrder(networkId: String, storeId: String, description: String, quantity: Int, totalMinor: Long, now: Long): String {
        require(networkId.isNotBlank()) { "معرف الشبكة مطلوب" }
        require(description.isNotBlank() && quantity > 0 && totalMinor >= 0)
        val id = UUID.randomUUID().toString()
        val payload = JSONObject().put("id", id).put("store_id", storeId)
            .put("description", description.trim()).put("quantity", quantity)
            .put("total_minor", totalMinor).put("status", "PENDING").put("created_at", now).toString()
        inTransaction { db ->
            val storeBelongsToNetwork = db.rawQuery(
                "SELECT 1 FROM stores WHERE id=? AND network_id=? LIMIT 1",
                arrayOf(storeId, networkId)
            ).use { it.moveToFirst() }
            require(storeBelongsToNetwork) { "البقالة لا تتبع الشبكة الحالية" }
            db.insertOrThrow("orders", null, ContentValues().apply {
                put("id", id); put("network_id", networkId); put("store_id", storeId); put("item_description", description.trim())
                put("quantity", quantity); put("total_minor", totalMinor)
                put("status", "PENDING"); put("created_at", now)
            })
            enqueue(db, networkId, "order", id, "UPSERT", payload, now)
        }
        return id
    }

    data class OrderSummary(
        val id: String, val storeId: String, val storeName: String, val description: String,
        val quantity: Int, val totalMinor: Long, val status: String, val createdAt: Long,
        val rejectionReason: String
    )

    fun listOrders(networkId: String, status: String? = null): List<OrderSummary> {
        require(networkId.isNotBlank())
        require(status == null || status in setOf("PENDING", "APPROVED", "REJECTED"))
        val rows = mutableListOf<OrderSummary>()
        val filter = if (status == null) "WHERE o.network_id=?" else "WHERE o.network_id=? AND o.status=?"
        val sql = """SELECT o.id, o.store_id, s.name, o.item_description, o.quantity,
            o.total_minor, o.status, o.created_at, COALESCE(o.rejection_reason, '')
            FROM orders o INNER JOIN stores s ON s.id=o.store_id AND s.network_id=o.network_id $filter
            ORDER BY o.created_at DESC"""
        readableDatabase.rawQuery(sql, if (status == null) arrayOf(networkId) else arrayOf(networkId, status)).use { c ->
            while (c.moveToNext()) rows += OrderSummary(
                c.getString(0), c.getString(1), c.getString(2), c.getString(3),
                c.getInt(4), c.getLong(5), c.getString(6), c.getLong(7), c.getString(8)
            )
        }
        return rows
    }
    /** Approval or rejection is an explicit administrator action. */
    fun reviewOrder(networkId: String, orderId: String, approved: Boolean, reviewerId: String, reason: String = "", now: Long): Boolean {
        require(networkId.isNotBlank()) { "معرف الشبكة مطلوب" }
        require(reviewerId.isNotBlank())
        if (!approved) require(reason.isNotBlank()) { "سبب الرفض مطلوب" }
        val status = if (approved) "APPROVED" else "REJECTED"
        var changed = 0
        inTransaction { db ->
            changed = db.update("orders", ContentValues().apply {
                put("status", status); put("reviewed_at", now); put("reviewed_by", reviewerId)
                put("rejection_reason", if (approved) "" else reason.trim())
            }, "id=? AND network_id=? AND status='PENDING'", arrayOf(orderId, networkId))
            if (changed == 1) {
                val payload = JSONObject().put("id", orderId).put("status", status)
                    .put("reviewed_by", reviewerId).put("reviewed_at", now)
                    .put("rejection_reason", if (approved) "" else reason.trim()).toString()
                enqueue(db, networkId, "order", orderId, "REVIEW", payload, now)
            }
        }
        return changed == 1
    }

    /** Amounts are stored in minor units; currency is never assumed by the app. */
    fun addFinancialEntry(
        networkId: String, accountKey: String, type: String, amountMinor: Long, currencyCode: String,
        description: String, createdBy: String, now: Long, relatedEntryId: String? = null
    ): String {
        require(networkId.isNotBlank() && accountKey.isNotBlank() && createdBy.isNotBlank() && amountMinor > 0)
        require(currencyCode.length in 3..8)
        require(type in setOf("INCOME", "EXPENSE", "TRANSFER", "PERSONAL_CONTRIBUTION", "PERSONAL_WITHDRAWAL", "REVERSAL"))
        if (type == "REVERSAL") require(!relatedEntryId.isNullOrBlank())
        val id = UUID.randomUUID().toString()
        val payload = JSONObject().put("id", id).put("account_key", accountKey)
            .put("entry_type", type).put("amount_minor", amountMinor)
            .put("currency_code", currencyCode).put("description", description)
            .put("created_by", createdBy).put("created_at", now)
            .put("related_entry_id", relatedEntryId).toString()
        inTransaction { db ->
            db.insertOrThrow("financial_entries", null, ContentValues().apply {
                put("id", id); put("network_id", networkId); put("account_key", accountKey); put("entry_type", type)
                put("amount_minor", amountMinor); put("currency_code", currencyCode)
                put("description", description); put("related_entry_id", relatedEntryId)
                put("created_by", createdBy); put("created_at", now)
            })
            enqueue(db, networkId, "financial_entry", id, "INSERT", payload, now)
        }
        return id
    }

    fun pendingSyncCount(networkId: String): Int {
        require(networkId.isNotBlank())
        return readableDatabase.rawQuery("SELECT COUNT(*) FROM sync_outbox WHERE network_id=?", arrayOf(networkId)).use {
            if (it.moveToFirst()) it.getInt(0) else 0
        }
    }

    data class PendingChange(
        val id: String, val entityType: String, val entityId: String,
        val operation: String, val payload: String, val attempts: Int,
        val createdAt: Long
    )

    /** Read a stable chronological page so deferred rows cannot starve later work. */
    fun readPendingChanges(
        networkId: String,
        limit: Int = 50,
        afterCreatedAt: Long? = null,
        afterId: String? = null
    ): List<PendingChange> {
        require(networkId.isNotBlank())
        require(limit in 1..500)
        require((afterCreatedAt == null) == (afterId == null))
        val cursorSql = if (afterCreatedAt == null) "" else
            " AND (created_at>? OR (created_at=? AND id>?))"
        val args = if (afterCreatedAt == null) {
            arrayOf(networkId, limit.toString())
        } else {
            arrayOf(networkId, afterCreatedAt.toString(), afterCreatedAt.toString(), afterId!!, limit.toString())
        }
        val changes = mutableListOf<PendingChange>()
        readableDatabase.rawQuery(
            "SELECT id, entity_type, entity_id, operation, payload, attempts, created_at FROM sync_outbox WHERE network_id=?$cursorSql ORDER BY created_at, id LIMIT ?",
            args
        ).use { cursor ->
            while (cursor.moveToNext()) {
                changes += PendingChange(
                    cursor.getString(0), cursor.getString(1), cursor.getString(2),
                    cursor.getString(3), cursor.getString(4), cursor.getInt(5), cursor.getLong(6)
                )
            }
        }
        return changes
    }

    /** Remove only after the server confirms durable acceptance. */
    fun acknowledgeSync(changeId: String) {
        writableDatabase.delete("sync_outbox", "id=?", arrayOf(changeId))
    }

    fun recordSyncFailure(changeId: String, message: String) {
        writableDatabase.execSQL(
            "UPDATE sync_outbox SET attempts=attempts+1, last_error=? WHERE id=?",
            arrayOf(message.take(500), changeId)
        )
    }

    private fun enqueue(db: SQLiteDatabase, networkId: String, entity: String, entityId: String, operation: String, payload: String, now: Long) {
        require(networkId.isNotBlank())
        db.insertWithOnConflict("sync_outbox", null, ContentValues().apply {
            put("id", UUID.randomUUID().toString()); put("network_id", networkId); put("entity_type", entity)
            put("entity_id", entityId); put("operation", operation)
            put("payload", payload); put("created_at", now)
        }, SQLiteDatabase.CONFLICT_REPLACE)
    }

    private inline fun inTransaction(block: (SQLiteDatabase) -> Unit) {
        val db = writableDatabase
        db.beginTransaction()
        try { block(db); db.setTransactionSuccessful() } finally { db.endTransaction() }
    }
}
