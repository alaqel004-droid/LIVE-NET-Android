package com.livenet.app.data

import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import java.io.Closeable
import java.net.URLEncoder
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.min

object LiveNetRealtimeEvents {
    private val mutableVersion = MutableStateFlow(0L)
    val version = mutableVersion.asStateFlow()

    fun signalChange() {
        mutableVersion.value = mutableVersion.value + 1L
    }
}

/**
 * Foreground Supabase Realtime listener. Database reads remain protected by RLS;
 * the socket only signals screens to reload their current network-scoped data.
 */
class LiveNetRealtimeClient(
    private val supabaseUrl: String,
    private val publishableKey: String,
    private val accessToken: String,
    private val networkId: String,
    private val onChange: () -> Unit
) : Closeable {
    private val handler = Handler(Looper.getMainLooper())
    private val refs = AtomicInteger(1)
    private val http = OkHttpClient.Builder()
        .pingInterval(20, TimeUnit.SECONDS)
        .build()

    @Volatile private var socket: WebSocket? = null
    @Volatile private var closed = false
    private var reconnectAttempt = 0

    private val heartbeat = object : Runnable {
        override fun run() {
            if (closed) return
            socket?.send(JSONObject()
                .put("topic", "phoenix")
                .put("event", "heartbeat")
                .put("payload", JSONObject())
                .put("ref", refs.getAndIncrement().toString())
                .toString())
            handler.postDelayed(this, 25_000L)
        }
    }

    private val reconnect = Runnable {
        if (!closed) connect()
    }

    fun connect() {
        if (closed || socket != null) return
        val base = supabaseUrl.trimEnd('/')
            .replaceFirst("https://", "wss://")
            .replaceFirst("http://", "ws://")
        val key = URLEncoder.encode(publishableKey, "UTF-8")
        val url = "$base/realtime/v1/websocket?apikey=$key&vsn=1.0.0"
        val request = Request.Builder().url(url).build()
        socket = http.newWebSocket(request, listener)
    }

    private val listener = object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            socket = webSocket
            reconnectAttempt = 0
            webSocket.send(joinMessage())
            handler.removeCallbacks(heartbeat)
            handler.postDelayed(heartbeat, 25_000L)
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            runCatching { JSONObject(text) }.getOrNull()?.let { message ->
                when (message.optString("event")) {
                    "postgres_changes" -> onChange()
                    "phx_reply" -> {
                        val payload = message.optJSONObject("payload")
                        if (payload?.optString("status") == "error") {
                            if (socket === webSocket) socket = null
                            webSocket.close(4001, "Realtime subscription rejected")
                            scheduleReconnect()
                        }
                    }
                }
            }
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            if (socket === webSocket) socket = null
            handler.removeCallbacks(heartbeat)
            scheduleReconnect()
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            if (socket === webSocket) socket = null
            handler.removeCallbacks(heartbeat)
            scheduleReconnect()
        }
    }

    private fun joinMessage(): String {
        val tables = listOf(
            "network_memberships", "stores", "financial_accounts", "financial_transactions",
            "financial_postings", "inventory_items", "stock_movements", "card_products",
            "card_batches", "card_inventory_movements", "card_sales", "payment_receipts",
            "maintenance_allocations", "sync_events", "store_access_requests", "store_orders",
            "card_store_movements", "store_payment_submissions", "registered_devices"
        )
        val changes = JSONArray()
        tables.forEach { table ->
            changes.put(JSONObject()
                .put("event", "*")
                .put("schema", "public")
                .put("table", table)
                .put("filter", "network_id=eq.$networkId"))
        }
        val config = JSONObject()
            .put("broadcast", JSONObject().put("self", false))
            .put("presence", JSONObject().put("key", ""))
            .put("postgres_changes", changes)
        return JSONObject()
            .put("topic", "realtime:live-net-$networkId")
            .put("event", "phx_join")
            .put("payload", JSONObject().put("config", config).put("access_token", accessToken))
            .put("ref", refs.getAndIncrement().toString())
            .toString()
    }

    private fun scheduleReconnect() {
        if (closed) return
        handler.removeCallbacks(reconnect)
        val delay = min(30_000L, 1_500L shl reconnectAttempt.coerceAtMost(4))
        reconnectAttempt += 1
        handler.postDelayed(reconnect, delay)
    }

    override fun close() {
        closed = true
        handler.removeCallbacks(heartbeat)
        handler.removeCallbacks(reconnect)
        socket?.close(1000, "LIVE NET screen closed")
        socket = null
        http.dispatcher.executorService.shutdown()
        http.connectionPool.evictAll()
    }
}
