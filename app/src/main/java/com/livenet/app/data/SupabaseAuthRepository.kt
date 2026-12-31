package com.livenet.app.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.livenet.app.BuildConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

data class LiveNetSession(
    val accessToken: String,
    val refreshToken: String,
    val userId: String,
    val email: String
)

data class LiveNetAccess(
    val profileRole: String,
    val isActive: Boolean,
    val networkId: String?,
    val networkName: String?,
    val memberRole: String?,
    val currencyCode: String?,
    val timezone: String?,
    val storeId: String? = null,
    val storeName: String? = null
)

class SecureSessionStore(context: Context) {
    private val prefs = context.getSharedPreferences("livenet_secure_session", Context.MODE_PRIVATE)
    private val alias = "LIVE_NET_SESSION_KEY"

    fun save(session: LiveNetSession) {
        val json = JSONObject()
            .put("access_token", session.accessToken)
            .put("refresh_token", session.refreshToken)
            .put("user_id", session.userId)
            .put("email", session.email).toString().toByteArray(Charsets.UTF_8)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val encrypted = cipher.doFinal(json)
        val packed = cipher.iv + encrypted
        prefs.edit().putString("session", Base64.encodeToString(packed, Base64.NO_WRAP)).apply()
    }

    fun read(): LiveNetSession? = runCatching {
        val packed = Base64.decode(prefs.getString("session", null) ?: return null, Base64.NO_WRAP)
        require(packed.size > 12) { "INVALID_SESSION" }
        val iv = packed.copyOfRange(0, 12)
        val encrypted = packed.copyOfRange(12, packed.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(128, iv))
        val json = JSONObject(String(cipher.doFinal(encrypted), Charsets.UTF_8))
        LiveNetSession(
            json.getString("access_token"), json.getString("refresh_token"),
            json.getString("user_id"), json.optString("email")
        )
    }.getOrNull()

    fun clear() { prefs.edit().remove("session").apply() }

    private fun getOrCreateKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(
            alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true).build())
        return generator.generateKey()
    }
}

data class LiveNetNetwork(
    val id: String,
    val name: String,
    val currencyCode: String
)

data class LiveNetStoreApplication(
    val id: String,
    val applicantUserId: String,
    val status: String,
    val storeName: String,
    val contactName: String,
    val phone: String,
    val reviewNote: String,
    val createdAt: String,
    val networkId: String = ""
)

data class LiveNetStore(
    val id: String,
    val name: String,
    val contactName: String,
    val phone: String,
    val archived: Boolean
)

data class LiveNetFinancialSummary(
    val currencyCode: String, val totalBalanceMinor: Long, val incomeMinor: Long,
    val expenseMinor: Long, val netProfitMinor: Long, val maintenanceBalanceMinor: Long
)
data class LiveNetMaintenanceAllocation(
    val id: String, val periodStart: String, val periodEnd: String,
    val profitMinor: Long, val percent: String, val amountMinor: Long,
    val createdAt: String
)
data class LiveNetNetworkSettings(val maintenanceFundPercent: String)
data class LiveNetRegisteredDevice(
    val id: String, val label: String, val platform: String,
    val status: String, val lastSeenAt: String, val createdAt: String
)

data class LiveNetNetworkUser(
    val userId: String, val fullName: String, val phone: String,
    val role: String, val isActive: Boolean, val createdAt: String
)
data class LiveNetNetworkMember(val userId: String, val fullName: String, val role: String)

data class LiveNetPaymentReceipt(
    val id: String, val receiptNumber: String, val amountMinor: Long,
    val currencyCode: String, val method: String, val status: String,
    val note: String, val createdAt: String,
    val storeId: String = "", val storeName: String = "", val transferReference: String = ""
)
data class LiveNetCardProduct(
    val id: String, val name: String, val denominationMinor: Long,
    val currencyCode: String, val isActive: Boolean
)
data class LiveNetCardBatch(
    val id: String, val productId: String, val label: String,
    val quantityReceived: Int, val quantityRemaining: Int,
    val unitCostMinor: Long
)
data class LiveNetCardSale(
    val id: String, val storeName: String, val productName: String,
    val quantity: Int, val unitPriceMinor: Long, val totalMinor: Long,
    val currencyCode: String, val soldAt: String
)
data class LiveNetStoreCardStock(
    val productId: String, val productName: String, val denominationMinor: Long,
    val currencyCode: String, val quantityAvailable: Int
)

data class LiveNetFinancialAccount(
    val id: String, val key: String, val name: String, val type: String,
    val currencyCode: String, val balanceMinor: Long, val isActive: Boolean, val hasOpeningBalance: Boolean = false
)
data class LiveNetFinancialEntry(
    val id: String, val accountId: String, val type: String,
    val amountMinor: Long, val description: String, val createdAt: String,
    val relatedEntryId: String? = null
)
data class LiveNetOrder(
    val id: String,
    val storeId: String,
    val storeName: String,
    val description: String,
    val quantity: Int,
    val totalMinor: Long,
    val status: String,
    val createdAt: String,
    val rejectionReason: String
)

class SupabaseAuthRepository(context: Context) {
    private val sessions = SecureSessionStore(context.applicationContext)
    private val client = OkHttpClient()
    private val jsonType = "application/json; charset=utf-8".toMediaType()

    fun currentSession(): LiveNetSession? = sessions.read()

    suspend fun loadAccess(session: LiveNetSession): LiveNetAccess = withContext(Dispatchers.IO) {
        val profiles = get(
            "rest/v1/profiles?id=eq.${session.userId}&select=id,display_name,phone",
            session.accessToken
        )
        if (profiles.length() == 0) throw IllegalStateException("ملف المستخدم غير متاح في قاعدة LIVE NET الجديدة")
        val memberships = get(
            "rest/v1/network_memberships?user_id=eq.${session.userId}&status=eq.active&select=network_id,role,networks(name,currency_code,network_settings(settings))&order=created_at.asc&limit=1",
            session.accessToken
        )
        val membership = if (memberships.length() > 0) memberships.getJSONObject(0) else null
        val network = membership?.optJSONObject("networks")
        val networkSettings = network?.optJSONArray("network_settings")?.optJSONObject(0)
            ?: network?.optJSONObject("network_settings")
        val settings = networkSettings?.optJSONObject("settings")
        val storeRows = if (membership != null) get(
            "rest/v1/store_memberships?user_id=eq.${session.userId}&status=eq.active&stores.network_id=eq.${membership.optString("network_id")}&select=store_id,role,stores(network_id,name)&order=created_at.asc&limit=1",
            session.accessToken
        ) else org.json.JSONArray()
        val storeMembership = if (storeRows.length() > 0) storeRows.getJSONObject(0) else null
        val store = storeMembership?.optJSONObject("stores")
        val networkRole = membership?.optString("role").orEmpty()
        val memberRole = when (networkRole) {
            "owner", "admin" -> "admin"
            "operator" -> "operator"
            "viewer" -> "viewer"
            else -> null
        }
        LiveNetAccess(
            profileRole = if (membership == null) "pending" else if (storeMembership != null) "store_user" else "network_user",
            isActive = true,
            networkId = membership?.optString("network_id"),
            networkName = network?.optString("name"),
            memberRole = memberRole,
            currencyCode = network?.optString("currency_code")?.ifBlank { "SAR" },
            timezone = settings?.optString("timezone")?.ifBlank { "Asia/Riyadh" } ?: "Asia/Riyadh",
            storeId = storeMembership?.optString("store_id"),
            storeName = store?.optString("name")
        )
    }

    private fun get(path: String, token: String): org.json.JSONArray {
        val request = Request.Builder()
            .url(BuildConfig.SUPABASE_URL.trimEnd('/') + "/" + path)
            .addHeader("apikey", BuildConfig.SUPABASE_PUBLISHABLE_KEY)
            .addHeader("Authorization", "Bearer " + token)
            .get().build()
        client.newCall(request).execute().use { response ->
            val raw = response.body?.string().orEmpty()
            if (!response.isSuccessful) {
                val details = runCatching {
                    val error = JSONObject(raw)
                    error.optString("message").ifBlank {
                        error.optString("details").ifBlank { error.optString("hint") }
                    }
                }.getOrNull().orEmpty()
                val endpoint = path.substringBefore("?").substringAfterLast("/")
                val safeDetails = details.take(180)
                throw IllegalStateException(
                    if (safeDetails.isBlank()) "تعذر تحميل بيانات الحساب من $endpoint (HTTP ${response.code})"
                    else "تعذر تحميل بيانات الحساب من $endpoint (HTTP ${response.code}): $safeDetails"
                )
            }
            return org.json.JSONArray(raw)
        }
    }

    suspend fun createNetworkStore(
        session: LiveNetSession,
        networkId: String,
        storeId: String,
        name: String,
        contactName: String,
        phone: String
    ) = callRpc("live_net_create_store", session, JSONObject()
        .put("p_network_id", networkId).put("p_store_id", storeId)
        .put("p_name", name).put("p_contact_name", contactName).put("p_phone", phone))

    suspend fun archiveNetworkStore(
        session: LiveNetSession,
        networkId: String,
        storeId: String
    ) = callRpc("live_net_archive_store", session, JSONObject()
        .put("p_network_id", networkId).put("p_store_id", storeId))

    suspend fun fetchJoinableNetworks(
        session: LiveNetSession
    ): List<LiveNetNetwork> = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(BuildConfig.SUPABASE_URL.trimEnd('/') + "/rest/v1/rpc/live_net_list_joinable_networks")
            .addHeader("apikey", BuildConfig.SUPABASE_PUBLISHABLE_KEY)
            .addHeader("Authorization", "Bearer " + session.accessToken)
            .addHeader("Content-Type", "application/json")
            .post(JSONObject().toString().toRequestBody(jsonType))
            .build()
        client.newCall(request).execute().use { response ->
            val raw = response.body?.string().orEmpty()
            if (!response.isSuccessful) throw IllegalStateException("تعذر تحميل الشبكات المتاحة (HTTP ${response.code})")
            val rows = org.json.JSONArray(raw)
            buildList {
                for (i in 0 until rows.length()) {
                    val row = rows.getJSONObject(i)
                    add(LiveNetNetwork(row.getString("network_id"), row.optString("network_name"), row.optString("currency_code")))
                }
            }
        }
    }

    suspend fun fetchMyStoreApplication(
        session: LiveNetSession
    ): LiveNetStoreApplication? = withContext(Dispatchers.IO) {
        val rows = get(
            "rest/v1/store_access_requests?applicant_user_id=eq.${session.userId}&select=id,network_id,applicant_user_id,status,store_name,contact_name,phone,review_note,created_at&order=created_at.desc&limit=1",
            session.accessToken
        )
        if (rows.length() == 0) null else rows.getJSONObject(0).let {
            LiveNetStoreApplication(
                it.optString("id"), it.optString("applicant_user_id"), it.optString("status").uppercase(),
                it.optString("store_name"), it.optString("contact_name"), it.optString("phone"),
                it.optString("review_note"), it.optString("created_at"), it.optString("network_id")
            )
        }
    }

    suspend fun fetchNetworkStoreApplications(
        session: LiveNetSession,
        networkId: String
    ): List<LiveNetStoreApplication> = withContext(Dispatchers.IO) {
        val rows = get(
            "rest/v1/store_access_requests?network_id=eq.$networkId&status=eq.pending&select=id,applicant_user_id,status,store_name,contact_name,phone,review_note,created_at&order=created_at.asc",
            session.accessToken
        )
        buildList {
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                add(LiveNetStoreApplication(
                    row.getString("id"), row.getString("applicant_user_id"), row.optString("status").uppercase(),
                    row.optString("store_name"), row.optString("contact_name"), row.optString("phone"),
                    row.optString("review_note"), row.optString("created_at")
                ))
            }
        }
    }

    suspend fun reviewStoreApplication(
        session: LiveNetSession,
        applicationId: String,
        approved: Boolean,
        reviewNote: String
    ) = callRpc("live_net_review_store_access_request", session, JSONObject()
        .put("p_request_id", applicationId)
        .put("p_approve", approved)
        .put("p_review_note", if (approved) JSONObject.NULL else reviewNote.trim()))

    suspend fun submitNetworkAdminRequest(session: LiveNetSession, networkId: String) =
        callRpc("live_net_submit_network_admin_request", session, JSONObject()
            .put("p_network_id", networkId))

    suspend fun submitStoreApplication(
        session: LiveNetSession,
        networkId: String,
        storeName: String,
        contactName: String,
        phone: String
    ) = callRpc("live_net_submit_store_access_request", session, JSONObject()
        .put("p_network_id", networkId)
        .put("p_store_name", storeName.trim())
        .put("p_contact_name", contactName.trim())
        .put("p_phone", phone.trim()))

    suspend fun fetchFinancialSummary(
        session: LiveNetSession, networkId: String, periodStart: String, periodEnd: String
    ): LiveNetFinancialSummary = withContext(Dispatchers.IO) {
        val networks=get("rest/v1/networks?id=eq.$networkId&select=currency_code",session.accessToken)
        val currency=if(networks.length()>0) networks.getJSONObject(0).optString("currency_code").ifBlank{"SAR"} else "SAR"
        val balances=get("rest/v1/financial_account_balances?network_id=eq.$networkId&select=account_type,balance",session.accessToken)
        var total=0.0; var maintenance=0.0
        for(i in 0 until balances.length()){
            val row=balances.getJSONObject(i);val type=row.optString("account_type");val value=row.optDouble("balance")
            if(type in listOf("network","operational","maintenance","personal")) total+=value
            if(type=="maintenance") maintenance+=value
        }
        val postings=get("rest/v1/financial_postings?network_id=eq.$networkId&select=debit_amount,credit_amount,financial_accounts!financial_postings_account_id_fkey(account_type),financial_transactions!inner(transaction_type,occurred_at)&financial_transactions.occurred_at=gte.$periodStart&financial_transactions.occurred_at=lte.$periodEnd",session.accessToken)
        var income=0.0;var expense=0.0
        for(i in 0 until postings.length()){
            val row=postings.getJSONObject(i);val accountType=row.optJSONObject("financial_accounts")?.optString("account_type").orEmpty()
            val debit=row.optDouble("debit_amount");val credit=row.optDouble("credit_amount")
            if(accountType=="income") income+=credit-debit
            if(accountType=="expense") expense+=debit-credit
        }
        val incomeMinor=kotlin.math.round(income*100).toLong()
        val expenseMinor=kotlin.math.round(expense*100).toLong()
        LiveNetFinancialSummary(currency,kotlin.math.round(total*100).toLong(),incomeMinor,expenseMinor,
            incomeMinor-expenseMinor,kotlin.math.round(maintenance*100).toLong())
    }

    suspend fun fetchMaintenanceAllocations(session: LiveNetSession, networkId: String): List<LiveNetMaintenanceAllocation> = withContext(Dispatchers.IO) {
        val rows=get("rest/v1/maintenance_allocations?network_id=eq.$networkId&select=id,period_start,period_end,profit_base,allocation_percent,allocated_amount,created_at&order=created_at.desc&limit=24",session.accessToken)
        buildList {
            for(i in 0 until rows.length()){
                val row=rows.getJSONObject(i)
                add(LiveNetMaintenanceAllocation(row.getString("id"),row.optString("period_start"),row.optString("period_end"),
                    kotlin.math.round(row.optDouble("profit_base")*100).toLong(),row.optString("allocation_percent"),
                    kotlin.math.round(row.optDouble("allocated_amount")*100).toLong(),row.optString("created_at")))
            }
        }
    }

    suspend fun allocateMaintenanceProfit(session: LiveNetSession, networkId: String, periodStart: String, periodEnd: String) {
        val summary=fetchFinancialSummary(session,networkId,periodStart,periodEnd)
        require(summary.netProfitMinor>0) { "لا يوجد ربح موجب لتخصيص نسبة الصيانة" }
        val accounts=get("rest/v1/financial_accounts?network_id=eq.$networkId&is_active=eq.true&select=id,account_type,is_active&order=created_at.asc",session.accessToken)
        var sourceId:String?=null;var maintenanceId:String?=null
        for(i in 0 until accounts.length()){
            val row=accounts.getJSONObject(i)
            when(row.optString("account_type")){
                "network" -> if(sourceId==null) sourceId=row.getString("id")
                "operational" -> if(sourceId==null) sourceId=row.getString("id")
                "maintenance" -> if(maintenanceId==null) maintenanceId=row.getString("id")
            }
        }
        require(sourceId!=null && maintenanceId!=null) { "حساب الشبكة أو حساب الصيانة غير موجود" }
        callRpc("live_net_allocate_maintenance_fund",session,JSONObject()
            .put("p_network_id",networkId).put("p_source_account_id",sourceId).put("p_maintenance_account_id",maintenanceId)
            .put("p_profit_base",java.math.BigDecimal.valueOf(summary.netProfitMinor,2))
            .put("p_idempotency_key",java.util.UUID.nameUUIDFromBytes("$networkId:$periodStart:$periodEnd:maintenance".toByteArray()).toString())
            .put("p_period_start",periodStart).put("p_period_end",periodEnd))
    }

    suspend fun fetchRegisteredDevices(session: LiveNetSession, networkId: String): List<LiveNetRegisteredDevice> = withContext(Dispatchers.IO) {
        val rows = get(
            "rest/v1/registered_devices?network_id=eq.$networkId&select=id,device_label,platform,status,last_seen_at,created_at&order=last_seen_at.desc.nullslast&limit=200",
            session.accessToken
        )
        buildList {
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                add(LiveNetRegisteredDevice(
                    row.getString("id"),
                    row.optString("device_label").ifBlank { "جهاز بدون اسم" },
                    row.optString("platform").ifBlank { "غير محدد" },
                    row.optString("status").ifBlank { "unknown" },
                    row.optString("last_seen_at"),
                    row.optString("created_at")
                ))
            }
        }
    }

    suspend fun registerDevice(session: LiveNetSession, networkId: String, label: String, platform: String, fingerprint: String): String {
        val result = callRpc("live_net_register_device", session, JSONObject()
            .put("p_network_id", networkId)
            .put("p_device_label", label.trim().take(120))
            .put("p_platform", platform)
            .put("p_device_fingerprint", fingerprint))
        val id = result.optString("value").ifBlank { result.optString("live_net_register_device") }
        require(id.isNotBlank()) { "لم يُرجع الخادم معرّف الجهاز المسجل" }
        return id
    }

    suspend fun revokeRegisteredDevice(session: LiveNetSession, networkId: String, deviceId: String) {
        require(networkId.isNotBlank() && deviceId.isNotBlank())
        callRpc("live_net_revoke_device", session, JSONObject()
            .put("p_network_id", networkId)
            .put("p_device_id", deviceId))
    }

    suspend fun isRegisteredDeviceActive(session: LiveNetSession, networkId: String, deviceId: String): Boolean = withContext(Dispatchers.IO) {
        require(networkId.isNotBlank() && deviceId.isNotBlank())
        val rows = get(
            "rest/v1/registered_devices?id=eq.$deviceId&network_id=eq.$networkId&select=status&limit=1",
            session.accessToken
        )
        rows.length() == 1 && rows.getJSONObject(0).optString("status") == "active"
    }

    suspend fun fetchNetworkSettings(session: LiveNetSession, networkId: String): LiveNetNetworkSettings? = withContext(Dispatchers.IO) {
        val rows=get("rest/v1/network_settings?network_id=eq.$networkId&select=maintenance_allocation_percent",session.accessToken)
        if(rows.length()==0) null else LiveNetNetworkSettings(if(rows.getJSONObject(0).isNull("maintenance_allocation_percent")) "" else rows.getJSONObject(0).optString("maintenance_allocation_percent"))
    }

    suspend fun updateMaintenanceFundPercent(session: LiveNetSession, networkId: String, percent: String) {
        val rows=get("rest/v1/network_settings?network_id=eq.$networkId&select=personal_account_split_a,personal_account_split_b,settings",session.accessToken)
        val current=if(rows.length()>0) rows.getJSONObject(0) else JSONObject()
        callRpc("live_net_update_network_settings",session,JSONObject()
            .put("p_network_id",networkId).put("p_maintenance_percent",percent.toBigDecimal())
            .put("p_personal_split_a",if(current.isNull("personal_account_split_a")) JSONObject.NULL else current.opt("personal_account_split_a"))
            .put("p_personal_split_b",if(current.isNull("personal_account_split_b")) JSONObject.NULL else current.opt("personal_account_split_b"))
            .put("p_settings",if(current.has("settings")&&!current.isNull("settings")) current.getJSONObject("settings") else JSONObject()))
    }

    suspend fun updateNetworkTimezone(session: LiveNetSession, networkId: String, timezone: String) {
        require(timezone.trim().isNotBlank()) { "أدخل المنطقة الزمنية" }
        val rows = get("rest/v1/network_settings?network_id=eq.$networkId&select=maintenance_allocation_percent,personal_account_split_a,personal_account_split_b,settings", session.accessToken)
        val current = if (rows.length() > 0) rows.getJSONObject(0) else JSONObject()
        val settings = if (current.has("settings") && !current.isNull("settings")) current.getJSONObject("settings") else JSONObject()
        settings.put("timezone", timezone.trim())
        callRpc("live_net_update_network_settings", session, JSONObject()
            .put("p_network_id", networkId)
            .put("p_maintenance_percent", if (current.isNull("maintenance_allocation_percent")) JSONObject.NULL else current.opt("maintenance_allocation_percent"))
            .put("p_personal_split_a", if (current.isNull("personal_account_split_a")) JSONObject.NULL else current.opt("personal_account_split_a"))
            .put("p_personal_split_b", if (current.isNull("personal_account_split_b")) JSONObject.NULL else current.opt("personal_account_split_b"))
            .put("p_settings", settings))
    }

    suspend fun recordOpeningBalance(session: LiveNetSession, accountId: String, amountMinor: Long, description: String) =
        callRpc("live_net_post_account_entry",session,JSONObject()
            .put("p_account_id",accountId).put("p_entry_type","OPENING_BALANCE")
            .put("p_amount",java.math.BigDecimal.valueOf(amountMinor,2)).put("p_description",description.trim())
            .put("p_idempotency_key","opening:"+accountId))

    suspend fun fetchPendingNetworkUsers(session: LiveNetSession, networkId: String): List<LiveNetNetworkUser> = withContext(Dispatchers.IO) {
        val rows = get("rest/v1/store_access_requests?network_id=eq.$networkId&status=eq.pending&select=applicant_user_id,store_name,profiles!store_access_requests_applicant_user_id_fkey(display_name,phone,created_at)&order=created_at.asc", session.accessToken)
        buildList {
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                val userId = row.getString("applicant_user_id")
                val profile = row.optJSONObject("profiles")
                add(LiveNetNetworkUser(userId, profile?.optString("display_name").orEmpty(),
                    profile?.optString("phone").orEmpty(), "pending", false, profile?.optString("created_at").orEmpty()))
            }
        }
    }

    suspend fun fetchNetworkUsers(session: LiveNetSession, networkId: String): List<LiveNetNetworkUser> = withContext(Dispatchers.IO) {
        val rows = get("rest/v1/network_memberships?network_id=eq.$networkId&status=eq.active&select=user_id,role,profiles(display_name,phone,created_at)&order=created_at.asc", session.accessToken)
        buildList {
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                val profile = row.optJSONObject("profiles")
                add(LiveNetNetworkUser(row.getString("user_id"), profile?.optString("display_name").orEmpty(),
                    profile?.optString("phone").orEmpty(), row.optString("role"), true, profile?.optString("created_at").orEmpty()))
            }
        }
    }

    suspend fun approveNetworkUser(session: LiveNetSession, networkId: String, userId: String, role: String) =
        callRpc("live_net_approve_network_access_request", session, JSONObject()
            .put("p_network_id", networkId).put("p_user_id", userId).put("p_role", role))

    suspend fun updateNetworkUserRole(session: LiveNetSession, networkId: String, userId: String, role: String) =
        callRpc("live_net_add_network_member", session, JSONObject()
            .put("p_network_id", networkId).put("p_user_id", userId).put("p_role", role))

    suspend fun deactivateNetworkUser(session: LiveNetSession, networkId: String, userId: String, reason: String) =
        callRpc("live_net_set_network_member_status", session, JSONObject()
            .put("p_network_id", networkId).put("p_user_id", userId).put("p_status", "suspended"))

    suspend fun fetchNetworkMembers(session: LiveNetSession, networkId: String): List<LiveNetNetworkMember> = withContext(Dispatchers.IO) {
        val rows = get(
            "rest/v1/network_memberships?network_id=eq.$networkId&status=eq.active&select=user_id,role,profiles(display_name)&order=created_at.asc",
            session.accessToken
        )
        buildList {
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                add(LiveNetNetworkMember(
                    row.getString("user_id"),
                    row.optJSONObject("profiles")?.optString("display_name").orEmpty().ifBlank { "مستخدم" },
                    row.optString("role")
                ))
            }
        }
    }

    suspend fun createFinancialAccount(
        session: LiveNetSession,
        networkId: String,
        accountName: String,
        accountType: String,
        ownerUserId: String? = null
    ) = callRpc("live_net_create_financial_account", session, JSONObject()
        .put("p_network_id", networkId)
        .put("p_name", accountName.trim())
        .put("p_account_type", when(accountType) { "cashbox","bank" -> "operational"; "network_fund" -> "maintenance"; else -> accountType })
        .put("p_owner_user_id", ownerUserId?.takeIf { it.isNotBlank() }?.let { org.json.JSONObject.wrap(it) } ?: JSONObject.NULL))

    suspend fun fetchNetworkCardProducts(session: LiveNetSession, networkId: String): List<LiveNetCardProduct> = withContext(Dispatchers.IO) {
        val rows = get("rest/v1/card_products?network_id=eq.$networkId&select=id,name,denomination,is_active&order=created_at.asc", session.accessToken)
        val networks = get("rest/v1/networks?id=eq.$networkId&select=currency_code", session.accessToken)
        val currency = if (networks.length() > 0) networks.getJSONObject(0).optString("currency_code").ifBlank { "SAR" } else "SAR"
        buildList {
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                add(LiveNetCardProduct(row.getString("id"), row.optString("name"),
                    kotlin.math.round(row.optDouble("denomination") * 100.0).toLong(), currency, row.optBoolean("is_active")))
            }
        }
    }

    suspend fun fetchNetworkCardBatches(session: LiveNetSession, networkId: String): List<LiveNetCardBatch> = withContext(Dispatchers.IO) {
        val rows = get("rest/v1/card_batches?network_id=eq.$networkId&select=id,product_id,batch_code,received_quantity,unit_cost,received_at&order=received_at.desc", session.accessToken)
        val balances = get("rest/v1/card_batch_balances?network_id=eq.$networkId&select=batch_id,quantity_on_hand", session.accessToken)
        val byBatch = buildMap { for (i in 0 until balances.length()) { val b=balances.getJSONObject(i); put(b.getString("batch_id"), b.optInt("quantity_on_hand")) } }
        buildList {
            for (i in 0 until rows.length()) {
                val row=rows.getJSONObject(i); val id=row.getString("id")
                add(LiveNetCardBatch(id,row.getString("product_id"),row.optString("batch_code"),
                    row.optInt("received_quantity"),byBatch[id] ?: 0,
                    kotlin.math.round(row.optDouble("unit_cost")*100.0).toLong()))
            }
        }
    }

    suspend fun fetchNetworkCardSales(session: LiveNetSession, networkId: String, limit: Int = 100): List<LiveNetCardSale> = withContext(Dispatchers.IO) {
        val rows = get("rest/v1/card_sales?network_id=eq.$networkId&select=id,quantity,unit_price,total_amount,sold_at,stores(name),card_products(name)&order=sold_at.desc&limit=${limit.coerceIn(1,200)}", session.accessToken)
        val networks=get("rest/v1/networks?id=eq.$networkId&select=currency_code",session.accessToken)
        val currency=if(networks.length()>0) networks.getJSONObject(0).optString("currency_code").ifBlank{"SAR"} else "SAR"
        buildList {
            for(i in 0 until rows.length()){
                val row=rows.getJSONObject(i); val product=row.optJSONObject("card_products")
                add(LiveNetCardSale(row.getString("id"),row.optJSONObject("stores")?.optString("name").orEmpty(),
                    product?.optString("name").orEmpty(),row.optInt("quantity"),
                    kotlin.math.round(row.optDouble("unit_price")*100.0).toLong(),
                    kotlin.math.round(row.optDouble("total_amount")*100.0).toLong(),currency,row.optString("sold_at")))
            }
        }
    }

    suspend fun fetchStoreCardStock(session: LiveNetSession, storeId: String): List<LiveNetStoreCardStock> = withContext(Dispatchers.IO) {
        val stores=get("rest/v1/stores?id=eq.$storeId&select=network_id",session.accessToken)
        if(stores.length()==0) return@withContext emptyList()
        val networkId=stores.getJSONObject(0).getString("network_id")
        val balances=get("rest/v1/card_store_balances?store_id=eq.$storeId&select=product_id,quantity_available",session.accessToken)
        val products=get("rest/v1/card_products?network_id=eq.$networkId&select=id,name,denomination,is_active",session.accessToken)
        val productMap=buildMap { for(i in 0 until products.length()){val p=products.getJSONObject(i);put(p.getString("id"),p)} }
        val networks=get("rest/v1/networks?id=eq.$networkId&select=currency_code",session.accessToken)
        val currency=if(networks.length()>0) networks.getJSONObject(0).optString("currency_code").ifBlank{"SAR"} else "SAR"
        buildList {
            for(i in 0 until balances.length()){
                val row=balances.getJSONObject(i);val p=productMap[row.getString("product_id")] ?: continue
                add(LiveNetStoreCardStock(row.getString("product_id"),p.optString("name"),
                    kotlin.math.round(p.optDouble("denomination")*100.0).toLong(),currency,row.optInt("quantity_available")))
            }
        }
    }

    suspend fun fetchStorePaymentReceipts(session: LiveNetSession, storeId: String): List<LiveNetPaymentReceipt> = withContext(Dispatchers.IO) {
        val rows=get("rest/v1/store_payment_submissions?store_id=eq.$storeId&select=id,receipt_number,amount,payment_method,status,note,transfer_reference,created_at,store_id,stores(name)&order=created_at.desc",session.accessToken)
        val storeRows=get("rest/v1/stores?id=eq.$storeId&select=network_id",session.accessToken)
        val networkId=if(storeRows.length()>0) storeRows.getJSONObject(0).optString("network_id") else ""
        val networks=if(networkId.isNotBlank()) get("rest/v1/networks?id=eq.$networkId&select=currency_code",session.accessToken) else org.json.JSONArray()
        val currency=if(networks.length()>0) networks.getJSONObject(0).optString("currency_code").ifBlank{"SAR"} else "SAR"
        buildList { for(i in 0 until rows.length()){val row=rows.getJSONObject(i)
            add(LiveNetPaymentReceipt(row.getString("id"),row.optString("receipt_number"),kotlin.math.round(row.optDouble("amount")*100).toLong(),
                currency,row.optString("payment_method"),row.optString("status").uppercase(),row.optString("note"),row.optString("created_at"),
                row.optString("store_id"),row.optJSONObject("stores")?.optString("name").orEmpty(),row.optString("transfer_reference")))
        }}
    }

    suspend fun fetchNetworkPaymentReceipts(session: LiveNetSession, networkId: String): List<LiveNetPaymentReceipt> = withContext(Dispatchers.IO) {
        val rows=get("rest/v1/store_payment_submissions?network_id=eq.$networkId&select=id,store_id,receipt_number,amount,payment_method,status,note,transfer_reference,created_at,stores(name)&order=created_at.desc",session.accessToken)
        val networks=get("rest/v1/networks?id=eq.$networkId&select=currency_code",session.accessToken)
        val currency=if(networks.length()>0) networks.getJSONObject(0).optString("currency_code").ifBlank{"SAR"} else "SAR"
        buildList { for(i in 0 until rows.length()){val row=rows.getJSONObject(i)
            add(LiveNetPaymentReceipt(row.getString("id"),row.optString("receipt_number"),kotlin.math.round(row.optDouble("amount")*100).toLong(),
                currency,row.optString("payment_method"),row.optString("status").uppercase(),row.optString("note"),row.optString("created_at"),
                row.optString("store_id"),row.optJSONObject("stores")?.optString("name").orEmpty(),row.optString("transfer_reference")))
        }}
    }

    suspend fun reviewPaymentReceipt(session: LiveNetSession, receiptId: String, confirm: Boolean, financialAccountId: String?, reviewNote: String) =
        callRpc("live_net_review_store_payment",session,JSONObject()
            .put("p_receipt_id",receiptId).put("p_confirm",confirm)
            .put("p_financial_account_id",financialAccountId?.let{org.json.JSONObject.wrap(it)}?:JSONObject.NULL)
            .put("p_review_note",if(reviewNote.isBlank()) JSONObject.NULL else reviewNote.trim()))

    suspend fun submitPaymentReceipt(
        session: LiveNetSession, storeId: String, receiptNumber: String, amountMinor: Long,
        paymentMethod: String, transferReference: String, note: String
    ) = callRpc("live_net_submit_store_payment",session,JSONObject()
        .put("p_store_id",storeId).put("p_receipt_number",receiptNumber.trim())
        .put("p_amount",java.math.BigDecimal.valueOf(amountMinor,2))
        .put("p_payment_method",paymentMethod)
        .put("p_transfer_reference",if(transferReference.isBlank()) JSONObject.NULL else transferReference.trim())
        .put("p_note",note.trim())
        .put("p_idempotency_key",java.util.UUID.nameUUIDFromBytes("$storeId:$receiptNumber:$amountMinor:$paymentMethod:$transferReference".toByteArray()).toString()))

    suspend fun createCardProduct(session: LiveNetSession, networkId: String, name: String, denominationMinor: Long) =
        callRpc("live_net_create_card_product", session, JSONObject()
            .put("p_network_id", networkId).put("p_name", name.trim())
            .put("p_denomination", java.math.BigDecimal.valueOf(denominationMinor, 2)))

    suspend fun createCardBatch(session: LiveNetSession, networkId: String, productId: String, label: String, quantity: Int, unitCostMinor: Long) =
        callRpc("live_net_receive_card_batch", session, JSONObject()
            .put("p_network_id", networkId).put("p_product_id", productId).put("p_batch_code", label.trim())
            .put("p_quantity", quantity).put("p_unit_cost", java.math.BigDecimal.valueOf(unitCostMinor, 2))
            .put("p_idempotency_key", java.util.UUID.nameUUIDFromBytes("$networkId:$productId:${label.trim()}".toByteArray()).toString()))

    suspend fun deliverCardsToStore(session: LiveNetSession, batchId: String, storeId: String, quantity: Int, note: String, clientDeliveryId: String) =
        callRpc("live_net_deliver_cards_to_store", session, JSONObject()
            .put("p_batch_id", batchId).put("p_store_id", storeId).put("p_quantity", quantity)
            .put("p_idempotency_key", clientDeliveryId))

    suspend fun recordStoreCardSale(session: LiveNetSession, storeId: String, productId: String, quantity: Int, unitPriceMinor: Long, clientSaleId: String) =
        callRpc("live_net_sell_store_cards", session, JSONObject()
            .put("p_store_id", storeId).put("p_product_id", productId)
            .put("p_quantity", quantity).put("p_unit_price", java.math.BigDecimal.valueOf(unitPriceMinor, 2))
            .put("p_idempotency_key", clientSaleId))

    suspend fun fetchFinancialAccounts(session: LiveNetSession, networkId: String): List<LiveNetFinancialAccount> = withContext(Dispatchers.IO) {
        val accounts=get("rest/v1/financial_accounts?network_id=eq.$networkId&select=id,name,account_type,is_active&order=created_at.asc",session.accessToken)
        val balances=get("rest/v1/financial_account_balances?network_id=eq.$networkId&select=account_id,balance",session.accessToken)
        val openings=get("rest/v1/financial_postings?network_id=eq.$networkId&select=account_id,financial_accounts!financial_postings_account_id_fkey(account_type),financial_transactions!inner(transaction_type)&financial_transactions.transaction_type=eq.opening_balance",session.accessToken)
        val balanceMap=buildMap { for(i in 0 until balances.length()){val row=balances.getJSONObject(i);put(row.getString("account_id"),kotlin.math.round(row.optDouble("balance")*100).toLong())} }
        val opened=buildSet { for(i in 0 until openings.length()){val row=openings.getJSONObject(i);if(row.optJSONObject("financial_accounts")?.optString("account_type")!="network") add(row.getString("account_id"))} }
        val network=get("rest/v1/networks?id=eq.$networkId&select=currency_code",session.accessToken)
        val currency=if(network.length()>0) network.getJSONObject(0).optString("currency_code").ifBlank{"SAR"} else "SAR"
        buildList {
            for(i in 0 until accounts.length()){
                val row=accounts.getJSONObject(i);val id=row.getString("id")
                add(LiveNetFinancialAccount(id,row.optString("account_type"),row.optString("name"),row.optString("account_type"),
                    currency,balanceMap[id]?:0L,row.optBoolean("is_active"),id in opened))
            }
        }
    }

    suspend fun fetchFinancialEntries(session: LiveNetSession, networkId: String, limit: Int = 100): List<LiveNetFinancialEntry> = withContext(Dispatchers.IO) {
        val rows=get("rest/v1/financial_postings?network_id=eq.$networkId&select=transaction_id,account_id,debit_amount,credit_amount,financial_accounts!financial_postings_account_id_fkey(account_type),financial_transactions!inner(transaction_type,description,occurred_at)&order=created_at.desc&limit=${(limit.coerceIn(1,200))*4}",session.accessToken)
        buildList {
            for(i in 0 until rows.length()){
                val row=rows.getJSONObject(i);val tx=row.optJSONObject("financial_transactions")?:continue
                val accountType=row.optJSONObject("financial_accounts")?.optString("account_type").orEmpty()
                val txType=tx.optString("transaction_type")
                val debit=row.optDouble("debit_amount");val credit=row.optDouble("credit_amount")
                val type=when(txType){
                    "income" -> if(accountType=="income") "INCOME" else null
                    "expense" -> if(accountType=="expense") "EXPENSE" else null
                    "transfer" -> if(debit>0) "TRANSFER_IN" else "TRANSFER_OUT"
                    "contribution" -> if(accountType=="personal" && credit>0) "PERSONAL_CONTRIBUTION" else null
                    "withdrawal" -> if(accountType=="personal" && debit>0) "PERSONAL_WITHDRAWAL" else null
                    "opening_balance" -> if(accountType=="personal" && credit>0 || accountType!="personal" && debit>0) "OPENING_BALANCE" else null
                    "maintenance_allocation" -> if(accountType=="maintenance" && credit>0) "MAINTENANCE_ALLOCATION" else null
                    "adjustment" -> if(debit>0) "ADJUSTMENT_OUT" else "ADJUSTMENT_IN"
                    else -> null
                } ?: continue
                val amount=kotlin.math.abs(debit-credit)
                add(LiveNetFinancialEntry(row.getString("transaction_id"),row.getString("account_id"),type,
                    kotlin.math.round(kotlin.math.abs(amount)*100).toLong(),tx.optString("description"),tx.optString("occurred_at")))
            }
        }
    }

    suspend fun postFinancialTransfer(
        session: LiveNetSession, sourceAccountId: String, destinationAccountId: String,
        amountMinor: Long, description: String, clientTransferId: String
    ) = callRpc("live_net_post_account_transfer",session,JSONObject()
        .put("p_source_account_id",sourceAccountId).put("p_destination_account_id",destinationAccountId)
        .put("p_amount",java.math.BigDecimal.valueOf(amountMinor,2)).put("p_description",description.trim())
        .put("p_idempotency_key",clientTransferId))

    suspend fun reverseFinancialEntry(session: LiveNetSession, entryId: String, reason: String) =
        callRpc("live_net_reverse_financial_transaction",session,JSONObject().put("p_transaction_id",entryId).put("p_reason",reason.trim()))

    suspend fun reverseFinancialTransfer(session: LiveNetSession, entryId: String, reason: String) =
        callRpc("live_net_reverse_financial_transaction",session,JSONObject().put("p_transaction_id",entryId).put("p_reason",reason.trim()))

    suspend fun postFinancialEntry(session: LiveNetSession, accountId: String, entryType: String, amountMinor: Long, description: String, clientEntryId: String) =
        callRpc("live_net_post_account_entry",session,JSONObject()
            .put("p_account_id",accountId).put("p_entry_type",entryType)
            .put("p_amount",java.math.BigDecimal.valueOf(amountMinor,2)).put("p_description",description.trim())
            .put("p_idempotency_key",clientEntryId))

    suspend fun fetchNetworkStores(
        session: LiveNetSession,
        networkId: String
    ): List<LiveNetStore> = withContext(Dispatchers.IO) {
        val rows = get(
            "rest/v1/stores?network_id=eq.$networkId&select=id,name,contact_name,phone,status&order=name.asc",
            session.accessToken
        )
        buildList {
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                add(LiveNetStore(
                    id = row.getString("id"),
                    name = row.optString("name"),
                    contactName = row.optString("contact_name"),
                    phone = row.optString("phone"),
                    archived = row.optString("status") == "archived"
                ))
            }
        }
    }

    suspend fun fetchStoreOrders(
        session: LiveNetSession,
        storeId: String
    ): List<LiveNetOrder> = withContext(Dispatchers.IO) {
        val rows = get(
            "rest/v1/store_orders?store_id=eq.$storeId&select=id,store_id,item_description,quantity,total_amount,status,created_at,rejection_reason,stores(name)&order=created_at.desc",
            session.accessToken
        )
        buildList {
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                add(LiveNetOrder(
                    id = row.getString("id"),
                    storeId = row.getString("store_id"),
                    storeName = row.optJSONObject("stores")?.optString("name").orEmpty().ifBlank { "بقالة" },
                    description = row.optString("item_description"),
                    quantity = row.optInt("quantity"),
                    totalMinor = kotlin.math.round(row.optDouble("total_amount") * 100.0).toLong(),
                    status = row.optString("status").uppercase(),
                    createdAt = row.optString("created_at"),
                    rejectionReason = row.optString("rejection_reason")
                ))
            }
        }
    }

    suspend fun fetchNetworkOrders(
        session: LiveNetSession,
        networkId: String
    ): List<LiveNetOrder> = withContext(Dispatchers.IO) {
        val rows = get(
            "rest/v1/store_orders?network_id=eq.$networkId&select=id,store_id,item_description,quantity,total_amount,status,created_at,rejection_reason,stores(name)&order=created_at.desc",
            session.accessToken
        )
        buildList {
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                add(LiveNetOrder(
                    id = row.getString("id"),
                    storeId = row.getString("store_id"),
                    storeName = row.optJSONObject("stores")?.optString("name").orEmpty().ifBlank { "بقالة" },
                    description = row.optString("item_description"),
                    quantity = row.optInt("quantity"),
                    totalMinor = kotlin.math.round(row.optDouble("total_amount") * 100.0).toLong(),
                    status = row.optString("status").uppercase(),
                    createdAt = row.optString("created_at"),
                    rejectionReason = row.optString("rejection_reason")
                ))
            }
        }
    }

    suspend fun submitStoreOrder(
        session: LiveNetSession,
        storeId: String,
        clientRequestId: String,
        description: String,
        quantity: Int,
        totalMinor: Long
    ) = callRpc("live_net_submit_store_order", session, JSONObject()
        .put("p_store_id", storeId)
        .put("p_client_request_id", clientRequestId)
        .put("p_item_description", description)
        .put("p_quantity", quantity)
        .put("p_total_amount", java.math.BigDecimal.valueOf(totalMinor, 2)))

    suspend fun reviewStoreOrder(
        session: LiveNetSession,
        orderId: String,
        approved: Boolean,
        rejectionReason: String
    ) = callRpc("live_net_review_store_order", session, JSONObject()
        .put("p_order_id", orderId)
        .put("p_approve", approved)
        .put("p_rejection_reason", if (approved) JSONObject.NULL else rejectionReason))

    private suspend fun callRpc(name: String, session: LiveNetSession, args: JSONObject) =
        withContext(Dispatchers.IO) {
            val request = Request.Builder()
                .url(BuildConfig.SUPABASE_URL.trimEnd('/') + "/rest/v1/rpc/" + name)
                .addHeader("apikey", BuildConfig.SUPABASE_PUBLISHABLE_KEY)
                .addHeader("Authorization", "Bearer " + session.accessToken)
                .addHeader("Content-Type", "application/json")
                .post(args.toString().toRequestBody(jsonType)).build()
            client.newCall(request).execute().use { response ->
                val raw = response.body?.string().orEmpty()
                if (!response.isSuccessful) {
                    val message = runCatching {
                        val error = JSONObject(raw)
                        error.optString("message").ifBlank { error.optString("details") }
                    }.getOrNull().orEmpty()
                    throw IllegalStateException(message.ifBlank { "فشلت عملية المزامنة (HTTP ${response.code})" })
                }
                if (raw.isBlank()) {
                    JSONObject()
                } else {
                    when (val parsed = org.json.JSONTokener(raw).nextValue()) {
                        is JSONObject -> parsed
                        is org.json.JSONArray -> {
                            if (parsed.length() > 0 && parsed.opt(0) is JSONObject) parsed.getJSONObject(0)
                            else JSONObject().put("data", parsed)
                        }
                        else -> JSONObject().put("value", parsed)
                    }
                }
            }
        }

    suspend fun bootstrapFirstNetwork(
        session: LiveNetSession,
        networkName: String,
        currencyCode: String,
        timezone: String
    ): JSONObject = withContext(Dispatchers.IO) {
        require(networkName.trim().length >= 2) { "أدخل اسم الشبكة" }
        require(currencyCode.trim().matches(Regex("[A-Za-z]{3}"))) { "أدخل رمز عملة صحيحاً من ثلاثة أحرف" }
        val created = callRpc("live_net_create_network", session, JSONObject()
            .put("p_name", networkName.trim())
            .put("p_currency_code", currencyCode.trim().uppercase()))
        val networkId = created.optString("value").ifBlank { created.optString("live_net_create_network") }
        require(networkId.isNotBlank()) { "لم يُرجع الخادم معرّف الشبكة الجديدة" }
        callRpc("live_net_update_network_settings", session, JSONObject()
            .put("p_network_id", networkId)
            .put("p_maintenance_percent", JSONObject.NULL)
            .put("p_personal_split_a", JSONObject.NULL)
            .put("p_personal_split_b", JSONObject.NULL)
            .put("p_settings", JSONObject().put("timezone", timezone.trim().ifBlank { "Asia/Riyadh" })))
        JSONObject().put("network_id", networkId)
    }

    suspend fun signUp(email: String, password: String, fullName: String): LiveNetSession? = withContext(Dispatchers.IO) {
        require(email.isNotBlank() && password.length >= 8) { "أدخل بريداً صحيحاً وكلمة مرور من 8 أحرف على الأقل" }
        val redirect = java.net.URLEncoder.encode("livenet://auth/callback", "UTF-8")
        val result = post(
            "auth/v1/signup?redirect_to=$redirect",
            JSONObject().put("email", email.trim())
                .put("password", password)
                .put("data", JSONObject().put("display_name", fullName.trim()))
        )
        if (!result.has("access_token") || !result.has("refresh_token")) return@withContext null
        parseSession(result).also { sessions.save(it) }
    }

    suspend fun completeEmailConfirmation(uri: android.net.Uri): LiveNetSession = withContext(Dispatchers.IO) {
        val params = linkedMapOf<String, String>()
        uri.queryParameterNames.forEach { key ->
            uri.getQueryParameter(key)?.let { params[key] = it }
        }
        uri.fragment.orEmpty().split("&").mapNotNull { part ->
            val pieces = part.split("=", limit = 2)
            if (pieces.size == 2) {
                java.net.URLDecoder.decode(pieces[0], "UTF-8") to
                    java.net.URLDecoder.decode(pieces[1], "UTF-8")
            } else null
        }.forEach { (key, value) -> params[key] = value }

        val error = params["error_description"] ?: params["error"]
        if (!error.isNullOrBlank()) {
            throw IllegalStateException(error.replace("+", " "))
        }

        // Support confirmation links that return a token hash directly to the app.
        params["token_hash"]?.takeIf { it.isNotBlank() }?.let { tokenHash ->
            val type = params["type"]?.ifBlank { "signup" } ?: "signup"
            val verified = post(
                "auth/v1/verify",
                JSONObject().put("token_hash", tokenHash).put("type", type)
            )
            return@withContext parseSession(verified).also { sessions.save(it) }
        }

        val accessToken = params["access_token"]
            ?: throw IllegalStateException("رابط التأكيد غير مكتمل. أعد فتح أحدث رسالة تأكيد.")
        val refreshToken = params["refresh_token"]
            ?: throw IllegalStateException("لم يصل رمز الجلسة من رابط التأكيد.")
        val request = Request.Builder()
            .url(BuildConfig.SUPABASE_URL.trimEnd('/') + "/auth/v1/user")
            .addHeader("apikey", BuildConfig.SUPABASE_PUBLISHABLE_KEY)
            .addHeader("Authorization", "Bearer " + accessToken)
            .get().build()
        client.newCall(request).execute().use { response ->
            val raw = response.body?.string().orEmpty()
            if (!response.isSuccessful) {
                val message = runCatching {
                    val body = JSONObject(raw)
                    body.optString("msg").ifBlank { body.optString("message") }
                }.getOrNull().orEmpty()
                throw IllegalStateException(
                    message.ifBlank { "تعذر تأكيد البريد (HTTP ${response.code})" }
                )
            }
            val user = JSONObject(raw)
            LiveNetSession(
                accessToken, refreshToken, user.getString("id"), user.optString("email")
            ).also { sessions.save(it) }
        }
    }

    suspend fun resendSignupConfirmation(email: String) = withContext(Dispatchers.IO) {
        require(email.isNotBlank() && email.contains("@")) { "أدخل عنوان البريد الإلكتروني الصحيح أولاً" }
        post("auth/v1/resend", JSONObject()
            .put("type", "signup")
            .put("email", email.trim())
            .put("options", JSONObject().put("emailRedirectTo", "livenet://auth/callback")))
    }

    suspend fun signIn(email: String, password: String): LiveNetSession = withContext(Dispatchers.IO) {
        require(email.isNotBlank() && password.isNotBlank()) { "أدخل البريد الإلكتروني وكلمة المرور" }
        val body = JSONObject().put("email", email.trim()).put("password", password)
        val result = post("auth/v1/token?grant_type=password", body)
        val session = parseSession(result)
        sessions.save(session)
        session
    }

    suspend fun refreshSession(session: LiveNetSession): LiveNetSession = withContext(Dispatchers.IO) {
        val result = post(
            "auth/v1/token?grant_type=refresh_token",
            JSONObject().put("refresh_token", session.refreshToken)
        )
        parseSession(result).also { sessions.save(it) }
    }

    suspend fun restoreSession(): LiveNetSession? = withContext(Dispatchers.IO) {
        val old = sessions.read() ?: return@withContext null
        runCatching {
            val result = post("auth/v1/token?grant_type=refresh_token",
                JSONObject().put("refresh_token", old.refreshToken))
            parseSession(result).also { sessions.save(it) }
        }.getOrElse {
            sessions.clear()
            null
        }
    }

    suspend fun signOut() = withContext(Dispatchers.IO) {
        val session = sessions.read()
        if (session != null) {
            runCatching {
                val request = Request.Builder()
                    .url(BuildConfig.SUPABASE_URL.trimEnd('/') + "/auth/v1/logout?scope=local")
                    .addHeader("apikey", BuildConfig.SUPABASE_PUBLISHABLE_KEY)
                    .addHeader("Authorization", "Bearer " + session.accessToken)
                    .post(ByteArray(0).toRequestBody(null)).build()
                client.newCall(request).execute().use { }
            }
        }
        sessions.clear()
    }

    private fun post(path: String, body: JSONObject): JSONObject {
        val request = Request.Builder()
            .url(BuildConfig.SUPABASE_URL.trimEnd('/') + "/" + path)
            .addHeader("apikey", BuildConfig.SUPABASE_PUBLISHABLE_KEY)
            .addHeader("Content-Type", "application/json")
            .post(body.toString().toRequestBody(jsonType))
            .build()
        client.newCall(request).execute().use { response ->
            val raw = response.body?.string().orEmpty()
            if (!response.isSuccessful) {
                val message = runCatching {
                    val error = JSONObject(raw)
                    error.optString("msg").ifBlank {
                        error.optString("message").ifBlank { error.optString("error_description") }
                    }
                }.getOrNull().orEmpty()
                throw IllegalStateException(message.ifBlank { "تعذر تسجيل الدخول (HTTP ${response.code})" })
            }
            return JSONObject(raw)
        }
    }

    private fun parseSession(json: JSONObject): LiveNetSession {
        val user = json.optJSONObject("user") ?: throw IllegalStateException("لم يُرجع الخادم بيانات المستخدم")
        return LiveNetSession(
            json.getString("access_token"), json.getString("refresh_token"),
            user.getString("id"), user.optString("email")
        )
    }
}
