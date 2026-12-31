package com.livenet.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.MutableStateFlow
import java.util.concurrent.TimeUnit

private val Deep = Color(0xFF07172D)
private val Deep2 = Color(0xFF0D2545)
private val Blue = Color(0xFF2675E8)
private val Cyan = Color(0xFF42D5F2)
private val Gold = Color(0xFFE9BC62)
private val SurfaceDark = Color(0xFF102B4D)
private val TextMain = Color(0xFFF4F8FF)
private val TextSoft = Color(0xFFA8BED8)
private val Green = Color(0xFF48D5A5)

private data class NavItem(val id: String, val label: String, val icon: ImageVector)
private val navItems = listOf(
    NavItem("home", "الرئيسية", Icons.Default.Home),
    NavItem("stores", "البقالات", Icons.Default.Storefront),
    NavItem("finance", "المالية", Icons.Default.AccountBalanceWallet),
    NavItem("more", "المزيد", Icons.Default.GridView)
)

class MainActivity : ComponentActivity() {
    private val authRedirect = MutableStateFlow<android.net.Uri?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        authRedirect.value = intent?.data
        window.statusBarColor = android.graphics.Color.rgb(7, 23, 45)
        window.navigationBarColor = android.graphics.Color.rgb(11, 32, 59)
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = 0
        setContent { LiveNetApp(authRedirect) }
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        authRedirect.value = intent.data
    }
}

@Composable
private fun LiveNetApp(authRedirect: MutableStateFlow<android.net.Uri?>) {
    var page by remember { mutableStateOf("home") }
    val context = androidx.compose.ui.platform.LocalContext.current
    val auth = remember { com.livenet.app.data.SupabaseAuthRepository(context.applicationContext) }
    val authScope = rememberCoroutineScope()
    var session by remember { mutableStateOf<com.livenet.app.data.LiveNetSession?>(null) }
    var access by remember { mutableStateOf<com.livenet.app.data.LiveNetAccess?>(null) }
    var checkingSession by remember { mutableStateOf(true) }
    var accessError by remember { mutableStateOf<String?>(null) }

    DisposableEffect(session?.accessToken, access?.networkId, access?.isActive) {
        val activeSession = session
        val activeNetworkId = access?.networkId
        val realtime = if (activeSession != null && access?.isActive == true && !activeNetworkId.isNullOrBlank()) {
            com.livenet.app.data.LiveNetRealtimeClient(
                BuildConfig.SUPABASE_URL,
                BuildConfig.SUPABASE_PUBLISHABLE_KEY,
                activeSession.accessToken,
                activeNetworkId
            ) { com.livenet.app.data.LiveNetRealtimeEvents.signalChange() }.also { it.connect() }
        } else null
        onDispose { realtime?.close() }
    }

    val redirectUri by authRedirect.collectAsState()
    LaunchedEffect(redirectUri, checkingSession) {
        // Restore or refresh any saved session before handling an incoming email link.
        // This prevents the startup restore from overwriting a freshly confirmed session.
        if (checkingSession) return@LaunchedEffect
        val uri = redirectUri ?: return@LaunchedEffect
        if (uri.scheme == "livenet" && uri.host == "auth" && uri.path == "/callback") {
            accessError = null
            runCatching { auth.completeEmailConfirmation(uri) }
                .onSuccess { confirmed ->
                    session = confirmed
                    runCatching { auth.loadAccess(confirmed) }
                        .onSuccess { access = it; accessError = null }
                        .onFailure { accessError = it.message ?: "تم تأكيد البريد، لكن تعذر تحميل الصلاحيات" }
                }
                .onFailure { accessError = it.message ?: "تعذر تأكيد البريد الإلكتروني" }
            authRedirect.value = null
        }
    }

    LaunchedEffect(access?.networkId) {
        access?.networkId?.let { schedulePeriodicSync(context.applicationContext, it) }
    }
    LaunchedEffect(session?.userId, access?.networkId, access?.isActive) {
        val activeSession = session
        val activeNetworkId = access?.networkId
        if (activeSession != null && access?.isActive == true && !activeNetworkId.isNullOrBlank()) {
            val prefs = context.applicationContext.getSharedPreferences("livenet_device_registration", android.content.Context.MODE_PRIVATE)
            val savedNetwork = prefs.getString("network_id", null)
            var deviceId = prefs.getString("device_id", null).takeIf { savedNetwork == activeNetworkId }
            if (deviceId.isNullOrBlank()) {
                val fingerprint = prefs.getString("fingerprint", null) ?: java.util.UUID.randomUUID().toString().also {
                    prefs.edit().putString("fingerprint", it).apply()
                }
                val deviceLabel = (android.os.Build.MANUFACTURER + " " + android.os.Build.MODEL).trim().ifBlank { "جهاز Android" }
                runCatching { auth.registerDevice(activeSession, activeNetworkId, deviceLabel, "android", fingerprint) }
                    .onSuccess { id ->
                        deviceId = id
                        prefs.edit().putString("network_id", activeNetworkId).putString("device_id", id).apply()
                    }
                    .onFailure { accessError = it.message ?: "تعذر تسجيل هذا الجهاز في الشبكة" }
            }
            val registeredId = deviceId
            if (!registeredId.isNullOrBlank()) {
                suspend fun enforceDeviceStatus(): Boolean {
                    val active = runCatching { auth.isRegisteredDeviceActive(activeSession, activeNetworkId, registeredId) }
                        .getOrElse { return true }
                    if (!active) {
                        prefs.edit().remove("network_id").remove("device_id").apply()
                        accessError = "تم إيقاف تسجيل هذا الجهاز من إدارة الشبكة. سجّل الدخول من جهاز معتمد."
                        session = null
                        access = null
                        auth.signOut()
                        return false
                    }
                    return true
                }
                if (enforceDeviceStatus()) {
                    while (true) {
                        kotlinx.coroutines.delay(30_000)
                        if (!enforceDeviceStatus()) break
                    }
                }
            }
        }
    }

    LaunchedEffect(Unit) {
        val restored = auth.restoreSession()
        session = restored
        if (restored != null) {
            runCatching { auth.loadAccess(restored) }
                .onSuccess { access = it }
                .onFailure { accessError = it.message ?: "تعذر التحقق من الصلاحيات" }
        }
        checkingSession = false
    }

    MaterialTheme(colorScheme = darkColorScheme(primary = Blue, secondary = Cyan, background = Deep, surface = SurfaceDark)) {
        CompositionLocalProvider(androidx.compose.ui.platform.LocalLayoutDirection provides androidx.compose.ui.unit.LayoutDirection.Rtl) {
            when {
                checkingSession -> Box(Modifier.fillMaxSize().background(Deep), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = Cyan)
                }
                accessError != null -> AccessStatusScreen(
                    title = "تعذر التحقق من الحساب",
                    message = accessError!!,
                    onSignOut = {
                        session = null
                        access = null
                        accessError = null
                        authScope.launch { auth.signOut() }
                    }
                )
                session == null -> AuthScreen(
                    scope = authScope,
                    onResendConfirmation = { email -> auth.resendSignupConfirmation(email) },
                    onSignIn = { email, password ->
                        accessError = null
                        val newSession = auth.signIn(email, password)
                        session = newSession
                        runCatching { auth.loadAccess(newSession) }
                            .onSuccess { access = it; accessError = null }
                            .onFailure { accessError = it.message ?: "تعذر التحقق من الصلاحيات" }
                    },
                    onSignUp = { fullName, email, password ->
                        accessError = null
                        val newSession = auth.signUp(email, password, fullName)
                        if (newSession != null) {
                            session = newSession
                            runCatching { auth.loadAccess(newSession) }
                                .onSuccess { access = it; accessError = null }
                                .onFailure { accessError = it.message ?: "تعذر التحقق من الصلاحيات" }
                        }
                        newSession != null
                    }
                )
                access == null -> AccessStatusScreen(
                    title = "تعذر تحميل الصلاحيات",
                    message = "تعذر قراءة ملف المستخدم وعضويته من قاعدة البيانات.",
                    onSignOut = { session = null; access = null; authScope.launch { auth.signOut() } }
                )
                !access!!.isActive -> AccessStatusScreen(
                    title = "الحساب غير مفعّل",
                    message = "هذا الحساب غير مفعّل حالياً. يرجى التواصل مع إدارة الشبكة.",
                    onSignOut = { session = null; access = null; authScope.launch { auth.signOut() } }
                )
                access!!.profileRole == "pending" && access!!.networkId == null && session != null -> PendingAccountScreen(
                    session = session!!,
                    auth = auth,
                    onCreateFirstNetwork = { networkName, currency, timezone ->
                        val activeSession = session ?: throw IllegalStateException("انتهت جلسة الدخول")
                        auth.bootstrapFirstNetwork(activeSession, networkName, currency, timezone)
                        access = auth.loadAccess(activeSession)
                    },
                    onSignOut = { session = null; access = null; authScope.launch { auth.signOut() } }
                )
                access!!.networkId == null -> AccessStatusScreen(
                    title = "لا توجد عضوية شبكة",
                    message = "الحساب مسجل، لكنه غير مرتبط بشبكة LIVE NET. يلزم اعتماد الإدارة وربط الحساب بالشبكة.",
                    onSignOut = { session = null; access = null; authScope.launch { auth.signOut() } }
                )
                access!!.profileRole == "store_user" && access!!.storeId != null && access!!.networkId != null && session != null -> StorePortalPage(
                    modifier = Modifier.fillMaxSize(),
                    session = session!!,
                    storeId = access!!.storeId!!,
                    storeName = access!!.storeName ?: "بقالتك",
                    networkId = access!!.networkId!!,
                    currencyCode = access!!.currencyCode ?: "SAR",
                    auth = auth,
                    onSignOut = { session = null; access = null; authScope.launch { auth.signOut() } }
                )
                access!!.memberRole == "viewer" && session != null -> ViewerPortalPage(
                    modifier = Modifier.fillMaxSize(),
                    session = session!!,
                    networkId = access!!.networkId!!,
                    onSignOut = { session = null; access = null; authScope.launch { auth.signOut() } }
                )
                access!!.memberRole == "operator" && session != null -> OperatorPortalPage(
                    modifier = Modifier.fillMaxSize(),
                    session = session!!,
                    networkId = access!!.networkId!!,
                    onSignOut = { session = null; access = null; authScope.launch { auth.signOut() } }
                )
                access!!.memberRole != "admin" -> AccessStatusScreen(
                    title = "صلاحيات الحساب",
                    message = "تم التحقق من عضويتك في الشبكة. لا تتوفر لهذا الدور صلاحيات إدارة الشبكة.",
                    onSignOut = { session = null; access = null; authScope.launch { auth.signOut() } }
                )
                else -> Scaffold(
                    containerColor = Deep,
                    bottomBar = {
                        NavigationBar(containerColor = Color(0xFF0B203B), contentColor = TextSoft) {
                            navItems.forEach { item ->
                                NavigationBarItem(
                                    selected = page == item.id || (page in listOf("cards", "orders") && item.id == "stores") || (page in listOf("devices", "reports", "settings", "users") && item.id == "more"),
                                    onClick = { page = item.id },
                                    icon = { Icon(item.icon, null, Modifier.size(21.dp)) },
                                    label = { Text(item.label, fontSize = 10.sp, fontWeight = FontWeight.SemiBold) },
                                    colors = NavigationBarItemDefaults.colors(
                                        selectedIconColor = Cyan, selectedTextColor = Cyan,
                                        indicatorColor = Color(0xFF183B63),
                                        unselectedIconColor = TextSoft, unselectedTextColor = TextSoft
                                    )
                                )
                            }
                        }
                    }
                ) { padding ->
                    if (page == "home") Dashboard(Modifier.fillMaxSize().padding(padding), session!!, access!!.networkId!!, access!!.currencyCode ?: "SAR", access!!.timezone ?: "Asia/Riyadh") { page = it }
                    else ModulePage(page, Modifier.fillMaxSize().padding(padding), access!!.networkId!!, session!!, access!!.currencyCode ?: "SAR", access!!.timezone ?: "Asia/Riyadh", onSignOut = { session = null; access = null; accessError = null; authScope.launch { auth.signOut() } }) { page = it }
                }
            }
        }
    }
}

@Composable
private fun ViewerPortalPage(
    modifier: Modifier,
    session: com.livenet.app.data.LiveNetSession,
    networkId: String,
    onSignOut: () -> Unit
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val api = remember { com.livenet.app.data.SupabaseAuthRepository(context.applicationContext) }
    val scope = rememberCoroutineScope()
    var orders by remember { mutableStateOf<List<com.livenet.app.data.LiveNetOrder>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    fun refresh() {
        scope.launch {
            loading = true
            runCatching { api.fetchNetworkOrders(session, networkId) }
                .onSuccess { orders = it; error = null }
                .onFailure { error = it.message ?: "تعذر تحميل ملخص الطلبات" }
            loading = false
        }
    }
    LaunchedEffect(networkId) { refresh() }
    LiveNetRealtimeRefresh(networkId) { refresh() }
    Column(modifier.background(Deep)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 15.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("LIVE NET • حساب المشاهدة", color = Cyan, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                Text("ملخص طلبات البقالات", color = TextMain, fontSize = 17.sp, fontWeight = FontWeight.ExtraBold)
            }
            IconButton(onClick = { refresh() }) { Icon(Icons.Default.Refresh, "تحديث", tint = Cyan) }
            IconButton(onClick = onSignOut) { Icon(Icons.Default.Logout, "تسجيل الخروج", tint = TextSoft) }
        }
        error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp, modifier = Modifier.padding(12.dp)) }
        when {
            loading && orders.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Cyan) }
            orders.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { EmptyState("لا توجد طلبات", "ستظهر ملخصات الطلبات عند تسجيلها.") }
            else -> LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(13.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(orders.size) { index ->
                    val order = orders[index]
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(13.dp)).background(SurfaceDark).padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(order.storeName, color = TextMain, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                            Text(order.description + " • " + order.quantity, color = TextSoft, fontSize = 9.sp)
                        }
                        Text(when (order.status) { "APPROVED" -> "معتمد"; "REJECTED" -> "مرفوض"; else -> "قيد المراجعة" }, color = when (order.status) { "APPROVED" -> Green; "REJECTED" -> Color(0xFFFF9B9B); else -> Gold }, fontSize = 9.sp)
                    }
                }
            }
        }
    }
}

@Composable
private fun OperatorPortalPage(
    modifier: Modifier,
    session: com.livenet.app.data.LiveNetSession,
    networkId: String,
    onSignOut: () -> Unit
) {
    Column(modifier.background(Deep)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 15.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("LIVE NET • بوابة التشغيل", color = Cyan, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                Text("إدارة الطلبات اليومية", color = TextMain, fontSize = 17.sp, fontWeight = FontWeight.ExtraBold)
            }
            IconButton(onClick = onSignOut) { Icon(Icons.Default.Logout, "تسجيل الخروج", tint = TextSoft) }
        }
        OrderManagementPage(Modifier.weight(1f).fillMaxWidth(), {}, session, networkId)
    }
}

@Composable
private fun PendingAccountScreen(
    session: com.livenet.app.data.LiveNetSession,
    auth: com.livenet.app.data.SupabaseAuthRepository,
    onCreateFirstNetwork: suspend (String, String, String) -> Unit,
    onSignOut: () -> Unit
) {
    var networks by remember { mutableStateOf<List<com.livenet.app.data.LiveNetNetwork>>(emptyList()) }
    var application by remember { mutableStateOf<com.livenet.app.data.LiveNetStoreApplication?>(null) }
    var loading by remember { mutableStateOf(true) }
    var loadError by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

    LaunchedEffect(session.userId) {
        runCatching {
            networks = auth.fetchJoinableNetworks(session)
            application = auth.fetchMyStoreApplication(session)
        }.onFailure { loadError = it.message ?: "تعذر تحميل بيانات الانضمام" }
        loading = false
    }

    if (loading) {
        Box(Modifier.fillMaxSize().background(Deep), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(color = Cyan)
        }
    } else if (loadError != null) {
        AccessStatusScreen("تعذر تحميل الشبكات", loadError!!, onSignOut)
    } else if (networks.isEmpty()) {
        FirstNetworkSetupScreen(onCreateFirstNetwork, onSignOut)
    } else if (application?.status == "PENDING") {
        PendingNetworkAccessScreen(
            session = session,
            auth = auth,
            networkId = application?.networkId?.ifBlank { networks.firstOrNull()?.id.orEmpty() }.orEmpty(),
            isAdminRequest = application?.storeName == "طلب صلاحية إدارية",
            onSignOut = onSignOut
        )
    } else if (application?.status == "APPROVED") {
        AccessStatusScreen(
            "تم اعتماد الطلب",
            if (application?.storeName == "طلب صلاحية إدارية")
                "تمت الموافقة على صلاحية مدير الشبكة. سجّل الخروج ثم ادخل مجدداً لتفعيلها."
            else "سجّل الخروج ثم ادخل مجدداً لتفعيل بوابة البقالة.",
            onSignOut
        )
    } else {
        var selectedNetwork by remember { mutableStateOf(networks.first()) }
        var expanded by remember { mutableStateOf(false) }
        var storeName by remember { mutableStateOf(application?.storeName.orEmpty()) }
        var contactName by remember { mutableStateOf("") }
        var phone by remember { mutableStateOf("") }
        var sending by remember { mutableStateOf(false) }
        var error by remember { mutableStateOf(application?.reviewNote?.takeIf { it.isNotBlank() }) }

        Column(
            Modifier.fillMaxSize().background(Deep).padding(22.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center
        ) {
            Header()
            Spacer(Modifier.height(20.dp))
            Text("طلب الانضمام إلى الشبكة", color = TextMain, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold)
            Text("اختر الشبكة وحدّد نوع الحساب المطلوب.", color = TextSoft, fontSize = 11.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            Spacer(Modifier.height(12.dp))
            Box(Modifier.fillMaxWidth()) {
                OutlinedButton(onClick = { expanded = true }, modifier = Modifier.fillMaxWidth()) {
                    Text("${selectedNetwork.name}  •  ${selectedNetwork.currencyCode}", color = TextMain)
                }
                DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                    networks.forEach { network ->
                        DropdownMenuItem(
                            text = { Text("${network.name}  •  ${network.currencyCode}") },
                            onClick = { selectedNetwork = network; expanded = false }
                        )
                    }
                }
            }
            Spacer(Modifier.height(12.dp))
            Text("للحساب الإداري أو التشغيلي، أرسل طلب صلاحية إدارية. وللبقالة، أكمل النموذج أدناه.", color = Cyan, fontSize = 10.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            Spacer(Modifier.height(10.dp))
            Button(
                onClick = {
                    sending = true
                    scope.launch {
                        runCatching { auth.submitNetworkAdminRequest(session, selectedNetwork.id) }
                            .onSuccess {
                                application = com.livenet.app.data.LiveNetStoreApplication(
                                    it.optString("value"), session.userId, "PENDING",
                                    "طلب صلاحية إدارية", "", "", "", "", selectedNetwork.id
                                )
                            }
                            .onFailure { error = it.message ?: "تعذر إرسال طلب الصلاحية الإدارية" }
                        sending = false
                    }
                },
                enabled = !sending,
                modifier = Modifier.fillMaxWidth().height(46.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF1B4777))
            ) { Text(if (sending) "جارٍ إرسال الطلب..." else "طلب صلاحية مدير الشبكة") }
            Spacer(Modifier.height(12.dp))
            Spacer(Modifier.height(16.dp))
            OutlinedTextField(value = storeName, onValueChange = { storeName = it; error = null }, modifier = Modifier.fillMaxWidth(), label = { Text("اسم البقالة") }, singleLine = true)
            Spacer(Modifier.height(9.dp))
            OutlinedTextField(value = contactName, onValueChange = { contactName = it }, modifier = Modifier.fillMaxWidth(), label = { Text("اسم المسؤول (اختياري)") }, singleLine = true)
            Spacer(Modifier.height(9.dp))
            OutlinedTextField(value = phone, onValueChange = { phone = it }, modifier = Modifier.fillMaxWidth(), label = { Text("رقم التواصل (اختياري)") }, singleLine = true)
            error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 11.sp, modifier = Modifier.padding(top = 8.dp)) }
            Spacer(Modifier.height(15.dp))
            Button(
                onClick = {
                    sending = true
                    scope.launch {
                        runCatching { auth.submitStoreApplication(session, selectedNetwork.id, storeName, contactName, phone) }
                            .onSuccess { application = com.livenet.app.data.LiveNetStoreApplication("", session.userId, "PENDING", storeName.trim(), contactName.trim(), phone.trim(), "", "", selectedNetwork.id) }
                            .onFailure { error = it.message ?: "تعذر إرسال الطلب" }
                        sending = false
                    }
                },
                enabled = !sending && storeName.trim().length >= 2,
                modifier = Modifier.fillMaxWidth().height(48.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Blue)
            ) { Text(if (sending) "جارٍ إرسال الطلب..." else "إرسال طلب الانضمام") }
            TextButton(onClick = onSignOut) { Text("تسجيل الخروج", color = TextSoft) }
        }
    }
}

@Composable
private fun PendingNetworkAccessScreen(
    session: com.livenet.app.data.LiveNetSession,
    auth: com.livenet.app.data.SupabaseAuthRepository,
    networkId: String,
    isAdminRequest: Boolean,
    onSignOut: () -> Unit
) {
    val scope = rememberCoroutineScope()
    var sending by remember { mutableStateOf(false) }
    var converted by remember { mutableStateOf(isAdminRequest) }
    var error by remember { mutableStateOf<String?>(null) }
    Column(
        Modifier.fillMaxSize().background(Deep).padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Header()
        Spacer(Modifier.height(25.dp))
        Icon(Icons.Default.AdminPanelSettings, null, tint = Gold, modifier = Modifier.size(42.dp))
        Spacer(Modifier.height(14.dp))
        Text("طلب الانضمام قيد المراجعة", color = TextMain, fontSize = 19.sp, fontWeight = FontWeight.Bold)
        Text(
            if (converted) "طلب صلاحية مدير الشبكة قيد المراجعة لدى مالك الشبكة."
            else "يوجد طلب انضمام سابق لهذا الحساب. إذا كان الحساب لمستخدم إداري وليس لبقالة، يمكنك تحويل الطلب إلى طلب صلاحية مدير الشبكة.",
            color = TextSoft, fontSize = 12.sp,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            modifier = Modifier.padding(top = 9.dp)
        )
        error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp, modifier = Modifier.padding(top = 9.dp)) }
        if (!converted) {
            Spacer(Modifier.height(16.dp))
            Button(
                onClick = {
                    sending = true
                    error = null
                    scope.launch {
                        runCatching { auth.submitNetworkAdminRequest(session, networkId) }
                            .onSuccess { converted = true }
                            .onFailure { error = it.message ?: "تعذر تحويل الطلب" }
                        sending = false
                    }
                },
                enabled = !sending && networkId.isNotBlank(),
                modifier = Modifier.fillMaxWidth().height(47.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Blue)
            ) { Text(if (sending) "جارٍ تحويل الطلب..." else "تحويله إلى طلب صلاحية مدير") }
        }
        Spacer(Modifier.height(14.dp))
        OutlinedButton(onClick = onSignOut) { Text("تسجيل الخروج", color = TextSoft) }
    }
}

@Composable
private fun AccessStatusScreen(title: String, message: String, onSignOut: () -> Unit) {
    Column(
        Modifier.fillMaxSize().background(Deep).padding(25.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Header()
        Spacer(Modifier.height(28.dp))
        Icon(Icons.Default.AdminPanelSettings, null, tint = Gold, modifier = Modifier.size(42.dp))
        Spacer(Modifier.height(15.dp))
        Text(title, color = TextMain, fontSize = 19.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(9.dp))
        Text(message, color = TextSoft, fontSize = 12.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        Spacer(Modifier.height(23.dp))
        OutlinedButton(onClick = onSignOut) { Text("تسجيل الخروج") }
    }
}

@Composable
private fun FirstNetworkSetupScreen(
    onCreate: suspend (String, String, String) -> Unit,
    onSignOut: () -> Unit
) {
    var networkName by remember { mutableStateOf("") }
    var currency by remember { mutableStateOf("") }
    var timezone by remember { mutableStateOf("Asia/Riyadh") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

    Column(
        Modifier.fillMaxSize().background(Deep).padding(23.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Header()
        Spacer(Modifier.height(22.dp))
        Text("إعداد الشبكة لأول مرة", color = TextMain, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold)
        Text("سيتم تعيين هذا الحساب مديراً أولاً للشبكة إذا لم تكن هناك شبكة مهيأة مسبقاً.", color = TextSoft, fontSize = 11.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        Spacer(Modifier.height(18.dp))
        OutlinedTextField(networkName, { networkName = it; error = null }, Modifier.fillMaxWidth(), label = { Text("اسم الشبكة") }, singleLine = true)
        Spacer(Modifier.height(9.dp))
        OutlinedTextField(currency, { currency = it.uppercase().take(3); error = null }, Modifier.fillMaxWidth(), label = { Text("رمز العملة (3 أحرف) مثل SAR") }, singleLine = true)
        Spacer(Modifier.height(9.dp))
        OutlinedTextField(timezone, { timezone = it; error = null }, Modifier.fillMaxWidth(), label = { Text("المنطقة الزمنية") }, singleLine = true)
        error?.let { Spacer(Modifier.height(8.dp)); Text(it, color = Color(0xFFFFA3A3), fontSize = 11.sp) }
        Spacer(Modifier.height(16.dp))
        Button(
            onClick = {
                busy = true
                error = null
                scope.launch {
                    runCatching { onCreate(networkName, currency, timezone) }
                        .onFailure { error = it.message ?: "تعذر إنشاء الشبكة" }
                    busy = false
                }
            },
            enabled = !busy && networkName.trim().length >= 2 && currency.matches(Regex("[A-Z]{3}")) && timezone.isNotBlank(),
            modifier = Modifier.fillMaxWidth().height(49.dp),
            colors = ButtonDefaults.buttonColors(containerColor = Blue),
            shape = RoundedCornerShape(13.dp)
        ) {
            if (busy) CircularProgressIndicator(color = Color.White, modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
            else Text("إنشاء الشبكة وتعييني مديراً")
        }
        TextButton(onClick = onSignOut) { Text("تسجيل الخروج", color = TextSoft) }
    }
}

@Composable
private fun AuthScreen(
    scope: kotlinx.coroutines.CoroutineScope,
    onResendConfirmation: suspend (String) -> Unit,
    onSignIn: suspend (String, String) -> Unit,
    onSignUp: suspend (String, String, String) -> Boolean
) {
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var fullName by remember { mutableStateOf("") }
    var registering by remember { mutableStateOf(false) }
    var success by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    Column(
        Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Deep2, Deep, Color(0xFF06101F))))
            .padding(horizontal = 25.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Header()
        Spacer(Modifier.height(30.dp))
        Text(if (registering) "إنشاء حساب جديد" else "تسجيل الدخول", color = TextMain, fontSize = 23.sp, fontWeight = FontWeight.ExtraBold)
        Spacer(Modifier.height(7.dp))
        Text(if (registering) "أنشئ حسابك للبدء في إعداد الشبكة أو طلب الانضمام" else "استخدم حساب LIVE NET المعتمد", color = TextSoft, fontSize = 12.sp)
        Spacer(Modifier.height(23.dp))
        if (registering) {
            OutlinedTextField(
                value = fullName, onValueChange = { fullName = it; error = null },
                modifier = Modifier.fillMaxWidth(), singleLine = true,
                label = { Text("الاسم الكامل") },
                leadingIcon = { Icon(Icons.Default.Person, null, tint = Cyan) }
            )
            Spacer(Modifier.height(9.dp))
        }
        OutlinedTextField(
            value = email, onValueChange = { email = it; error = null; success = null },
            modifier = Modifier.fillMaxWidth(), singleLine = true,
            label = { Text("البريد الإلكتروني") },
            leadingIcon = { Icon(Icons.Default.Email, null, tint = Cyan) }
        )
        Spacer(Modifier.height(11.dp))
        OutlinedTextField(
            value = password, onValueChange = { password = it; error = null },
            modifier = Modifier.fillMaxWidth(), singleLine = true,
            label = { Text("كلمة المرور") },
            leadingIcon = { Icon(Icons.Default.Lock, null, tint = Cyan) },
            visualTransformation = androidx.compose.ui.text.input.PasswordVisualTransformation()
        )
        error?.let {
            Spacer(Modifier.height(9.dp))
            Text(it, color = Color(0xFFFFA3A3), fontSize = 11.sp)
        }
        success?.let {
            Spacer(Modifier.height(9.dp))
            Text(it, color = Green, fontSize = 11.sp)
        }
        Spacer(Modifier.height(19.dp))
        Button(
            onClick = {
                busy = true
                error = null
                scope.launch {
                    runCatching {
                        if (registering) {
                            val hasSession = onSignUp(fullName, email, password)
                            if (!hasSession) success = "تم إنشاء الحساب. تحقق من بريدك الإلكتروني لتأكيده ثم سجّل الدخول."
                        } else onSignIn(email, password)
                    }.onFailure { error = it.message ?: if (registering) "تعذر إنشاء الحساب" else "تعذر تسجيل الدخول" }
                    busy = false
                }
            },
            enabled = !busy && email.isNotBlank() && password.length >= 8 && (!registering || fullName.trim().length >= 2),
            modifier = Modifier.fillMaxWidth().height(51.dp),
            shape = RoundedCornerShape(14.dp),
            colors = ButtonDefaults.buttonColors(containerColor = Blue)
        ) {
            if (busy) CircularProgressIndicator(color = Color.White, modifier = Modifier.size(19.dp), strokeWidth = 2.dp)
            else Text(if (registering) "إنشاء الحساب" else "دخول آمن", fontWeight = FontWeight.Bold)
        }
        TextButton(onClick = { registering = !registering; error = null; success = null }) {
            Text(if (registering) "لديك حساب؟ تسجيل الدخول" else "مستخدم جديد؟ إنشاء حساب", color = Cyan)
        }
        if (!registering) {
            TextButton(
                enabled = !busy && email.contains("@"),
                onClick = {
                    busy = true
                    error = null
                    success = null
                    scope.launch {
                        runCatching { onResendConfirmation(email) }
                            .onSuccess { success = "إذا كان الحساب بانتظار التأكيد، فستُرسل رسالة جديدة. افحص الوارد والرسائل غير المرغوب فيها." }
                            .onFailure { error = it.message ?: "تعذرت إعادة إرسال رسالة التأكيد" }
                        busy = false
                    }
                }
            ) { Text("لم تصلك رسالة التأكيد؟ إعادة الإرسال", color = Cyan, fontSize = 12.sp) }
        }
        Text("تُحفظ جلسة الدخول مشفّرة على الجهاز.", color = TextSoft, fontSize = 10.sp)
    }
}

@Composable
private fun LiveNetRealtimeRefresh(networkId: String, onRefresh: () -> Unit) {
    val latestRefresh by rememberUpdatedState(onRefresh)
    LaunchedEffect(networkId) {
        var firstEmission = true
        com.livenet.app.data.LiveNetRealtimeEvents.version.collect {
            if (firstEmission) firstEmission = false else latestRefresh()
        }
    }
}

private fun schedulePeriodicSync(context: android.content.Context, networkId: String) {
    val constraints = androidx.work.Constraints.Builder()
        .setRequiredNetworkType(androidx.work.NetworkType.CONNECTED).build()
    val request = androidx.work.PeriodicWorkRequestBuilder<com.livenet.app.data.LiveNetSyncWorker>(
        15, TimeUnit.MINUTES
    ).setInputData(androidx.work.workDataOf(
        com.livenet.app.data.LiveNetSyncWorker.KEY_NETWORK_ID to networkId
    )).setConstraints(constraints).build()
    androidx.work.WorkManager.getInstance(context).enqueueUniquePeriodicWork(
        com.livenet.app.data.LiveNetSyncWorker.UNIQUE_WORK_NAME,
        androidx.work.ExistingPeriodicWorkPolicy.UPDATE,
        request
    )
}

private fun scheduleImmediateSync(context: android.content.Context, networkId: String) {
    val request = androidx.work.OneTimeWorkRequestBuilder<com.livenet.app.data.LiveNetSyncWorker>()
        .setInputData(androidx.work.workDataOf(
            com.livenet.app.data.LiveNetSyncWorker.KEY_NETWORK_ID to networkId
        ))
        .setConstraints(androidx.work.Constraints.Builder()
            .setRequiredNetworkType(androidx.work.NetworkType.CONNECTED).build())
        .build()
    androidx.work.WorkManager.getInstance(context).enqueueUniqueWork(
        com.livenet.app.data.LiveNetSyncWorker.UNIQUE_WORK_NAME + "-immediate",
        androidx.work.ExistingWorkPolicy.REPLACE,
        request
    )
}

@Composable
private fun Dashboard(
    modifier: Modifier,
    session: com.livenet.app.data.LiveNetSession,
    networkId: String,
    currencyCode: String,
    timezone: String,
    go: (String) -> Unit
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val api = remember { com.livenet.app.data.SupabaseAuthRepository(context.applicationContext) }
    var summary by remember { mutableStateOf<com.livenet.app.data.LiveNetFinancialSummary?>(null) }
    var recentEntries by remember { mutableStateOf<List<com.livenet.app.data.LiveNetFinancialEntry>>(emptyList()) }
    var summaryError by remember { mutableStateOf<String?>(null) }
    var summaryLoading by remember { mutableStateOf(true) }
    val realtimeVersion by com.livenet.app.data.LiveNetRealtimeEvents.version.collectAsState()
    LaunchedEffect(networkId, session.userId, realtimeVersion) {
        summaryLoading = true
        runCatching {
            val cal = java.util.Calendar.getInstance(java.util.TimeZone.getTimeZone(timezone))
            val end = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).apply { timeZone = cal.timeZone }.format(cal.time)
            cal.set(java.util.Calendar.DAY_OF_MONTH, 1)
            val start = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).apply { timeZone = cal.timeZone }.format(cal.time)
            api.fetchFinancialSummary(session, networkId, start, end)
        }.onSuccess { summary = it; summaryError = null }
            .onFailure { summaryError = it.message ?: "تعذر تحميل الملخص المالي" }
        runCatching { api.fetchFinancialEntries(session, networkId, 5) }
            .onSuccess { recentEntries = it }
        summaryLoading = false
    }
    fun money(value: Long): String {
        val digits = when (currencyCode.uppercase()) {
            "JPY", "KRW", "CLP", "VND", "ISK", "UGX", "XAF", "XOF" -> 0
            "KWD", "BHD", "OMR", "JOD", "TND", "LYD", "IQD" -> 3
            else -> 2
        }
        return java.math.BigDecimal.valueOf(value).movePointLeft(digits).setScale(digits, java.math.RoundingMode.HALF_UP).toPlainString() + " " + currencyCode
    }
    val income = summary?.incomeMinor ?: 0L
    val expense = summary?.expenseMinor ?: 0L
    val maxMovement = maxOf(income, expense, 1L)
    LazyColumn(
        modifier = modifier.background(Brush.verticalGradient(listOf(Deep, Color(0xFF0A1E38), Deep))),
        contentPadding = PaddingValues(start = 17.dp, end = 17.dp, top = 17.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(17.dp)
    ) {
        item { Header() }
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("مرحباً بك", color = TextSoft, fontSize = 12.sp)
                    Text("لوحة التحكم", color = TextMain, fontSize = 25.sp, fontWeight = FontWeight.ExtraBold)
                    Text("إدارة شبكتك.. بوضوح وتحكم", color = TextSoft, fontSize = 11.sp)
                }
                Surface(shape = CircleShape, color = SurfaceDark) {
                    IconButton(onClick = { go("orders") }) { Icon(Icons.Default.NotificationsNone, "طلبات بانتظار المراجعة", tint = Cyan) }
                }
            }
        }
        item { FinanceHero(go, summary?.let { money(it.totalBalanceMinor) } ?: if (summaryLoading) "جارٍ التحميل…" else "—", summary?.let { money(it.incomeMinor) } ?: "—", summary?.let { money(it.expenseMinor) } ?: "—", summary?.let { money(it.netProfitMinor) } ?: "—", summary?.let { money(it.maintenanceBalanceMinor) } ?: "—") }
        summaryError?.let { item { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) } }
        item { SectionTitle("مؤشرات الأداء", "ملخص الفترة الحالية حتى اليوم") }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                SmallMetric("الإيرادات", summary?.let { money(it.incomeMinor) } ?: "—", Icons.Default.TrendingUp, Green, Modifier.weight(1f))
                SmallMetric("المصروفات", summary?.let { money(it.expenseMinor) } ?: "—", Icons.Default.TrendingDown, Gold, Modifier.weight(1f))
            }
        }
        item { ChartPanel(income.toFloat() / maxMovement.toFloat(), expense.toFloat() / maxMovement.toFloat(), summary?.let { money(it.incomeMinor) } ?: "—", summary?.let { money(it.expenseMinor) } ?: "—") }
        item { SectionTitle("الوصول السريع", "كل أدوات الإدارة في متناولك") }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    ActionCard("مبيعات الكروت", "بيع وتوزيع للبقالات", Icons.Default.PointOfSale, Modifier.weight(1f)) { go("cards") }
                    ActionCard("طلبات البقالات", "مراجعة واعتماد", Icons.Default.ReceiptLong, Modifier.weight(1f)) { go("orders") }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    ActionCard("الحسابات والصناديق", "الأرصدة والحركات", Icons.Default.AccountBalanceWallet, Modifier.weight(1f)) { go("finance") }
                    ActionCard("الأجهزة والشبكة", "متابعة الأجهزة", Icons.Default.Router, Modifier.weight(1f)) { go("devices") }
                }
            }
        }
        item { RecentPanel(recentEntries) }
        item { SyncPanel() }
    }
}

@Composable
private fun Header() {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(23.dp))
            .background(Brush.linearGradient(listOf(Color(0xFF173E6C), Deep2, Color(0xFF102D51))))
            .padding(horizontal = 16.dp, vertical = 15.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        androidx.compose.foundation.Image(
            painter = painterResource(R.drawable.ic_livenet_logo),
            contentDescription = "شعار LIVE NET Wi-Fi 5G",
            modifier = Modifier.size(57.dp).clip(RoundedCornerShape(16.dp))
        )
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text("LIVE NET", color = Color.White, fontSize = 23.sp, fontWeight = FontWeight.Black, letterSpacing = 1.2.sp)
            Text("تقنيات ذكية .. لشبكة أقوى", color = TextSoft, fontSize = 11.sp, fontWeight = FontWeight.Medium)
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text("5G", color = Cyan, fontSize = 22.sp, fontWeight = FontWeight.Black)
            Box(Modifier.width(28.dp).height(2.dp).clip(CircleShape).background(Gold))
        }
    }
}

@Composable
private fun FinanceHero(go: (String) -> Unit, balance: String, income: String, expense: String, net: String, maintenance: String) {
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(25.dp))
            .background(Brush.linearGradient(listOf(Color(0xFF216BD0), Color(0xFF123A69), Color(0xFF0E2B50))))
            .clickable { go("finance") }.padding(19.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("المركز المالي", color = Color(0xFFD9ECFF), fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            Surface(color = Color(0x2AFFFFFF), shape = RoundedCornerShape(11.dp)) {
                Icon(Icons.Default.AccountBalanceWallet, null, tint = Gold, modifier = Modifier.padding(9.dp).size(19.dp))
            }
        }
        Spacer(Modifier.height(13.dp))
        Text("إجمالي الأرصدة", color = Color(0xFFBFD8F2), fontSize = 11.sp)
        Text(balance, color = Color.White, fontSize = 28.sp, fontWeight = FontWeight.ExtraBold)
        Text("إجمالي أرصدة الحسابات التشغيلية", color = Color(0xFFBFD8F2), fontSize = 10.sp)
        Spacer(Modifier.height(16.dp))
        HorizontalDivider(color = Color.White.copy(alpha = .2f))
        Spacer(Modifier.height(13.dp))
        Column(verticalArrangement = Arrangement.spacedBy(11.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                HeroValue("الإيرادات", income, Modifier.weight(1f))
                HeroValue("المصروفات", expense, Modifier.weight(1f))
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                HeroValue("صافي الربح", net, Modifier.weight(1f))
                HeroValue("مخصص الصيانة", maintenance, Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun HeroValue(label: String, value: String, modifier: Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(label, color = TextSoft, fontSize = 10.sp)
        Text(value, color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun SectionTitle(title: String, subtitle: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, color = TextMain, fontSize = 16.sp, fontWeight = FontWeight.ExtraBold)
            Text(subtitle, color = TextSoft, fontSize = 10.sp)
        }
        Box(Modifier.width(4.dp).height(29.dp).clip(CircleShape).background(Brush.verticalGradient(listOf(Cyan, Blue))))
    }
}

@Composable
private fun SmallMetric(title: String, value: String, icon: ImageVector, tint: Color, modifier: Modifier) {
    Row(modifier.clip(RoundedCornerShape(18.dp)).background(SurfaceDark).padding(13.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(title, color = TextSoft, fontSize = 11.sp)
            Text(value, color = TextMain, fontSize = 22.sp, fontWeight = FontWeight.ExtraBold)
        }
        Box(Modifier.size(36.dp).clip(RoundedCornerShape(12.dp)).background(tint.copy(alpha = .13f)), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = tint, modifier = Modifier.size(19.dp))
        }
    }
}

@Composable
private fun ChartPanel(incomeRatio: Float, expenseRatio: Float, incomeLabel: String, expenseLabel: String) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(21.dp)).background(SurfaceDark).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("الحركة المالية", color = TextMain, fontSize = 14.sp, fontWeight = FontWeight.Bold)
        Text("مقارنة الإيرادات والمصروفات خلال الفترة", color = TextSoft, fontSize = 10.sp)
        Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("الإيرادات", color = TextSoft, fontSize = 10.sp, modifier = Modifier.width(65.dp))
                Box(Modifier.weight(1f).height(9.dp).clip(CircleShape).background(Color(0xFF243C56))) {
                    Box(Modifier.fillMaxWidth(incomeRatio.coerceIn(0f, 1f)).fillMaxHeight().background(Cyan))
                }
                Text(incomeLabel, color = TextMain, fontSize = 9.sp, modifier = Modifier.width(95.dp), textAlign = androidx.compose.ui.text.style.TextAlign.End)
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("المصروفات", color = TextSoft, fontSize = 10.sp, modifier = Modifier.width(65.dp))
                Box(Modifier.weight(1f).height(9.dp).clip(CircleShape).background(Color(0xFF243C56))) {
                    Box(Modifier.fillMaxWidth(expenseRatio.coerceIn(0f, 1f)).fillMaxHeight().background(Gold))
                }
                Text(expenseLabel, color = TextMain, fontSize = 9.sp, modifier = Modifier.width(95.dp), textAlign = androidx.compose.ui.text.style.TextAlign.End)
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(17.dp)) {
            Legend(Cyan, "الإيرادات")
            Legend(Gold, "المصروفات")
        }
    }
}

@Composable
private fun Legend(color: Color, label: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(Modifier.size(7.dp).clip(CircleShape).background(color))
        Text(label, color = TextSoft, fontSize = 10.sp)
    }
}

@Composable
private fun ActionCard(title: String, subtitle: String, icon: ImageVector, modifier: Modifier, click: () -> Unit) {
    Column(
        modifier.height(112.dp).clip(RoundedCornerShape(18.dp)).background(SurfaceDark)
            .clickable(onClick = click).padding(13.dp),
        verticalArrangement = Arrangement.SpaceBetween
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(38.dp).clip(RoundedCornerShape(12.dp)).background(Color(0xFF1A4776)), contentAlignment = Alignment.Center) {
                Icon(icon, null, tint = Cyan, modifier = Modifier.size(20.dp))
            }
            Spacer(Modifier.weight(1f))
            Icon(Icons.Default.ArrowOutward, null, tint = Color(0xFF7592B2), modifier = Modifier.size(15.dp))
        }
        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, color = TextMain, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            Text(subtitle, color = TextSoft, fontSize = 9.sp)
        }
    }
}

@Composable
private fun RecentPanel(entries: List<com.livenet.app.data.LiveNetFinancialEntry>) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(SurfaceDark).padding(16.dp)) {
        Text("آخر القيود المالية", color = TextMain, fontSize = 14.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(9.dp))
        if (entries.isEmpty()) {
            Text("لا توجد قيود مالية مسجلة حتى الآن.", color = TextSoft, fontSize = 10.sp)
        } else entries.take(4).forEach { entry ->
            val label = when (entry.type) {
                "INCOME" -> "إيراد"
                "EXPENSE" -> "مصروف"
                "TRANSFER_IN", "TRANSFER_OUT" -> "تحويل"
                "PERSONAL_CONTRIBUTION" -> "مساهمة شخصية"
                "PERSONAL_WITHDRAWAL" -> "سحب شخصي"
                "OPENING_BALANCE" -> "رصيد افتتاحي"
                "REVERSAL" -> "قيد عكسي"
                else -> entry.type
            }
            Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(31.dp).clip(RoundedCornerShape(9.dp)).background(Color(0xFF1A4776)), contentAlignment = Alignment.Center) {
                    Icon(Icons.Default.History, null, tint = Cyan, modifier = Modifier.size(16.dp))
                }
                Spacer(Modifier.width(9.dp))
                Column(Modifier.weight(1f)) {
                    Text(entry.description.ifBlank { label }, color = TextMain, fontSize = 10.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                    Text(label, color = TextSoft, fontSize = 9.sp)
                }
            }
        }
    }
}

@Composable
private fun SyncPanel() {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Color(0xFF103B3A)).padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Default.CloudQueue, null, tint = Green, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text("تتم مزامنة طلبات البقالات تلقائياً عند توفر الاتصال", color = Color(0xFFB9F0DF), fontSize = 10.sp, modifier = Modifier.weight(1f))
        Box(Modifier.size(7.dp).clip(CircleShape).background(Green))
    }
}

@Composable
private fun DeviceManagementPage(
    modifier: Modifier,
    session: com.livenet.app.data.LiveNetSession,
    networkId: String,
    onBack: () -> Unit
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val api = remember { com.livenet.app.data.SupabaseAuthRepository(context.applicationContext) }
    val scope = rememberCoroutineScope()
    var devices by remember { mutableStateOf<List<com.livenet.app.data.LiveNetRegisteredDevice>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var revokeDevice by remember { mutableStateOf<com.livenet.app.data.LiveNetRegisteredDevice?>(null) }
    var revokingId by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }

    fun refresh() {
        scope.launch {
            loading = true
            runCatching { api.fetchRegisteredDevices(session, networkId) }
                .onSuccess { devices = it; error = null }
                .onFailure { error = it.message ?: "تعذر تحميل الأجهزة المسجلة" }
            loading = false
        }
    }
    LaunchedEffect(networkId) { refresh() }
    LiveNetRealtimeRefresh(networkId) { refresh() }

    Column(modifier.fillMaxSize().background(Deep)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 13.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowForward, "رجوع", tint = TextMain) }
            Column(Modifier.weight(1f)) {
                Text("الأجهزة والشبكة", color = TextMain, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold)
                Text("الأجهزة المسجلة في قاعدة LIVE NET", color = TextSoft, fontSize = 10.sp)
            }
            IconButton(onClick = { refresh() }) { Icon(Icons.Default.Refresh, "تحديث", tint = Cyan) }
        }
        when {
            loading && devices.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Cyan) }
            error != null -> Box(Modifier.fillMaxSize().padding(20.dp), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(error!!, color = Color(0xFFFFA3A3), fontSize = 12.sp)
                    Spacer(Modifier.height(10.dp))
                    OutlinedButton(onClick = { refresh() }) { Text("إعادة المحاولة") }
                }
            }
            devices.isEmpty() -> Box(Modifier.fillMaxSize().padding(20.dp), contentAlignment = Alignment.Center) {
                EmptyState("لا توجد أجهزة مسجلة", "لم يتم تسجيل أجهزة في سجل الشبكة حتى الآن. لن نعرض أجهزة افتراضية.")
            }
            else -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(14.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                item {
                    Text("عدد الأجهزة المسجلة: ${devices.size}", color = Cyan, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                }
                items(devices.size) { index ->
                    val device = devices[index]
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(15.dp)).background(SurfaceDark).padding(13.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(40.dp).clip(RoundedCornerShape(12.dp)).background(Color(0xFF1A4776)), contentAlignment = Alignment.Center) {
                            Icon(Icons.Default.Devices, null, tint = Cyan)
                        }
                        Spacer(Modifier.width(11.dp))
                        Column(Modifier.weight(1f)) {
                            Text(device.label, color = TextMain, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                            Text(device.platform, color = TextSoft, fontSize = 10.sp)
                            Text(if (device.lastSeenAt.isBlank()) "لم يسجل وقت التسجيل" else "وقت التسجيل: ${device.lastSeenAt}", color = TextSoft, fontSize = 9.sp)
                        }
                        Column(horizontalAlignment = Alignment.End) {
                            Text(if (device.status.equals("active", true)) "نشط" else "موقوف",
                                color = if (device.status.equals("active", true)) Green else Color(0xFFFF9B9B),
                                fontSize = 9.sp, fontWeight = FontWeight.Bold)
                            if (device.status.equals("active", true)) {
                                TextButton(onClick = { revokeDevice = device }, enabled = revokingId == null) {
                                    Text(if (revokingId == device.id) "جارٍ..." else "إيقاف", color = Color(0xFFFF9B9B), fontSize = 9.sp)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if (notice != null) {
        Text(notice ?: "", color = Green, fontSize = 10.sp, modifier = Modifier.padding(horizontal = 14.dp))
    }
    if (revokeDevice != null) {
        val selected = revokeDevice!!
        AlertDialog(
            onDismissRequest = { if (revokingId == null) revokeDevice = null },
            containerColor = SurfaceDark,
            title = { Text("إيقاف الجهاز", color = TextMain, fontWeight = FontWeight.Bold) },
            text = { Text("سيتم إيقاف تسجيل هذا الجهاز في الشبكة. هل تريد المتابعة؟", color = TextSoft, fontSize = 12.sp) },
            confirmButton = {
                TextButton(enabled = revokingId == null, onClick = {
                    revokingId = selected.id
                    scope.launch {
                        runCatching { api.revokeRegisteredDevice(session, networkId, selected.id) }
                            .onSuccess { notice = "تم إيقاف الجهاز."; revokeDevice = null; refresh() }
                            .onFailure { error = it.message ?: "تعذر إيقاف الجهاز" }
                        revokingId = null
                    }
                }) { Text(if (revokingId == selected.id) "جارٍ الإيقاف..." else "تأكيد الإيقاف", color = Color(0xFFFF9B9B)) }
            },
            dismissButton = { TextButton(onClick = { revokeDevice = null }) { Text("إلغاء", color = Cyan) } }
        )
    }
}

@Composable
private fun ReportsPage(modifier: Modifier, onBack: () -> Unit, session: com.livenet.app.data.LiveNetSession, networkId: String, currencyCode: String, timezone: String) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val api = remember { com.livenet.app.data.SupabaseAuthRepository(context.applicationContext) }
    val scope = rememberCoroutineScope()
    fun fmt(date: java.util.Date): String = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).apply { timeZone = java.util.TimeZone.getTimeZone(timezone) }.format(date)
    var from by remember { mutableStateOf(fmt(java.util.Calendar.getInstance(java.util.TimeZone.getTimeZone(timezone)).apply { set(java.util.Calendar.DAY_OF_MONTH, 1) }.time)) }
    var to by remember { mutableStateOf(fmt(java.util.Date())) }
    var summary by remember { mutableStateOf<com.livenet.app.data.LiveNetFinancialSummary?>(null) }
    var sales by remember { mutableStateOf<List<com.livenet.app.data.LiveNetCardSale>>(emptyList()) }
    var accounts by remember { mutableStateOf<List<com.livenet.app.data.LiveNetFinancialAccount>>(emptyList()) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    fun amount(value: Long): String = java.math.BigDecimal.valueOf(value).movePointLeft(2).stripTrailingZeros().toPlainString() + " " + currencyCode
    var exportNotice by remember { mutableStateOf<String?>(null) }
    val exportLauncher = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.CreateDocument("text/csv")
    ) { uri ->
        if (uri != null) {
            val currentSummary = summary
            val currentSales = sales.toList()
            val currentAccounts = accounts.toList()
            val currentFrom = from
            val currentTo = to
            scope.launch {
                runCatching {
                    val csv = buildString {
                        append('\uFEFF')
                        fun cell(value: String): String = "\"" + value.replace("\"", "\"\"") + "\""
                        appendLine(listOf("LIVE NET", "تقرير مالي ومبيعات", "من", currentFrom, "إلى", currentTo).joinToString(",") { cell(it) })
                        appendLine()
                        appendLine(listOf("الملخص المالي", "القيمة").joinToString(",") { cell(it) })
                        currentSummary?.let { data ->
                            listOf(
                                "إجمالي الأرصدة" to data.totalBalanceMinor,
                                "الإيرادات" to data.incomeMinor,
                                "المصروفات" to data.expenseMinor,
                                "صافي الربح" to data.netProfitMinor,
                                "رصيد الصيانة والتطوير" to data.maintenanceBalanceMinor
                            ).forEach { (label, value) -> appendLine(cell(label) + "," + cell(amount(value))) }
                        }
                        appendLine()
                        appendLine(listOf("مبيعات الكروت", "البقالة", "المنتج", "الكمية", "القيمة", "التاريخ").joinToString(",") { cell(it) })
                        currentSales.forEach { sale ->
                            appendLine(listOf(sale.storeName, sale.productName, sale.quantity.toString(), amount(sale.totalMinor), sale.soldAt).joinToString(",") { cell(it) })
                        }
                        appendLine()
                        appendLine(listOf("أرصدة الحسابات", "نوع الحساب", "الرصيد").joinToString(",") { cell(it) })
                        currentAccounts.forEach { account ->
                            appendLine(listOf(account.name, account.type, amount(account.balanceMinor)).joinToString(",") { cell(it) })
                        }
                    }
                    kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                        context.contentResolver.openOutputStream(uri)?.use { it.write(csv.toByteArray(Charsets.UTF_8)) }
                            ?: throw IllegalStateException("تعذر فتح ملف التصدير")
                    }
                }.onSuccess { exportNotice = "تم تصدير التقرير بصيغة CSV." }
                    .onFailure { exportNotice = it.message ?: "تعذر تصدير التقرير." }
            }
        }
    }
    fun load() {
        if (from.length != 10 || to.length != 10 || from > to) { error = "أدخل تاريخين صحيحين بصيغة YYYY-MM-DD."; return }
        scope.launch {
            busy = true
            error = null
            runCatching { Triple(api.fetchFinancialSummary(session, networkId, from, to), api.fetchNetworkCardSales(session, networkId, 200), api.fetchFinancialAccounts(session, networkId)) }
                .onSuccess { result ->
                    summary = result.first
                    sales = result.second.filter { it.soldAt.take(10) >= from && it.soldAt.take(10) <= to }
                    accounts = result.third
                }.onFailure { error = it.message ?: "تعذر تحميل التقرير من الخادم." }
            busy = false
        }
    }
    LaunchedEffect(networkId, session.userId) { load() }
    Column(modifier.fillMaxSize().background(Deep)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowForward, "رجوع", tint = TextMain) }
            Text("التقارير والتحليلات", color = TextMain, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold, modifier = Modifier.weight(1f))
            IconButton(onClick = { load() }) { Icon(Icons.Default.Refresh, "تحديث", tint = Cyan) }
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(14.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
            item { Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Brush.linearGradient(listOf(Color(0xFF1D5BA5), Deep2))).padding(16.dp)) {
                Text("LIVE NET • تقارير مباشرة", color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                Text("الأداء المالي والمبيعات", color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold)
                Text("الأرقام مستمدة من السجلات المحفوظة في قاعدة البيانات.", color = TextSoft, fontSize = 10.sp)
            } }
            item { Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(SurfaceDark).padding(12.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                Text("الفترة الزمنية", color = TextMain, fontWeight = FontWeight.Bold, fontSize = 12.sp)
                OutlinedTextField(value = from, onValueChange = { from = it }, label = { Text("من YYYY-MM-DD") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(value = to, onValueChange = { to = it }, label = { Text("إلى YYYY-MM-DD") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                Button(onClick = { load() }, enabled = !busy, modifier = Modifier.fillMaxWidth()) { Text(if (busy) "جارٍ تحميل البيانات..." else "تحديث التقرير") }
                OutlinedButton(
                    onClick = { exportNotice = null; exportLauncher.launch("LIVE-NET-Report-$from-$to.csv") },
                    enabled = !busy && summary != null,
                    modifier = Modifier.fillMaxWidth()
                ) { Icon(Icons.Default.FileDownload, null); Spacer(Modifier.width(6.dp)); Text("تصدير التقرير إلى CSV") }
            } }
            exportNotice?.let { item { Text(it, color = if (it.startsWith("تم")) Green else Color(0xFFFFA3A3), fontSize = 11.sp) } }
            if (error != null) item { Text(error ?: "", color = Color(0xFFFFA3A3), fontSize = 11.sp) }
            if (summary != null) {
                val data = summary!!
                item { SectionTitle("الملخص المالي", from + " إلى " + to) }
                item { DataSummaryRow("إجمالي الأرصدة", amount(data.totalBalanceMinor), "الأرصدة الحالية للحسابات المشمولة", Icons.Default.AccountBalance) }
                item { DataSummaryRow("الإيرادات", amount(data.incomeMinor), "خلال الفترة المحددة", Icons.Default.TrendingUp) }
                item { DataSummaryRow("المصروفات", amount(data.expenseMinor), "خلال الفترة المحددة", Icons.Default.TrendingDown) }
                item { DataSummaryRow("صافي الربح", amount(data.netProfitMinor), "الإيرادات ناقص المصروفات", Icons.Default.Assessment) }
                item { DataSummaryRow("رصيد الصيانة والتطوير", amount(data.maintenanceBalanceMinor), "الرصيد الحالي", Icons.Default.BuildCircle) }
            }
            item { SectionTitle("تقرير مبيعات الكروت", "ضمن الفترة المختارة") }
            item { Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(SurfaceDark).padding(13.dp)) {
                Text("إجمالي الكمية: " + sales.sumOf { it.quantity }, color = TextMain, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                Text("إجمالي قيمة المبيعات: " + amount(sales.sumOf { it.totalMinor }), color = Cyan, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                Text("عدد عمليات البيع: " + sales.size, color = TextSoft, fontSize = 10.sp)
            } }
            if (sales.isEmpty() && !busy) item { EmptyState("لا توجد مبيعات في الفترة", "ستظهر عمليات البيع المسجلة فعلياً فقط.") }
            items(sales.size) { index ->
                val sale = sales[index]
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(SurfaceDark).padding(11.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(sale.storeName + " • " + sale.productName, color = TextMain, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        Text(sale.quantity.toString() + " بطاقة • " + sale.soldAt.take(16), color = TextSoft, fontSize = 9.sp)
                    }
                    Text(amount(sale.totalMinor), color = Cyan, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                }
            }
            item { SectionTitle("أرصدة الحسابات", "الرصيد الحالي لكل حساب مالي") }
            if (accounts.isEmpty() && !busy) item { EmptyState("لا توجد حسابات مالية", "ستظهر الحسابات بعد تسجيلها في الإدارة المالية.") }
            items(accounts.size) { index ->
                val account = accounts[index]
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(SurfaceDark).padding(11.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(account.name, color = TextMain, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        Text(account.type, color = TextSoft, fontSize = 9.sp)
                    }
                    Text(amount(account.balanceMinor), color = Cyan, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                }
            }
        }
    }
}


@Composable
private fun NetworkSettingsPage(modifier: Modifier, session: com.livenet.app.data.LiveNetSession, networkId: String, currencyCode: String, currentTimezone: String, onBack: () -> Unit, onUsers: () -> Unit, onFinance: () -> Unit, onSignOut: () -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val api = remember { com.livenet.app.data.SupabaseAuthRepository(context.applicationContext) }
    val scope = rememberCoroutineScope()
    val localDb = remember { com.livenet.app.data.LiveNetLocalDatabase(context.applicationContext) }
    var pendingCount by remember { mutableIntStateOf(localDb.pendingSyncCount()) }
    DisposableEffect(localDb) { onDispose { localDb.close() } }
    var timezone by remember { mutableStateOf(currentTimezone.ifBlank { "Asia/Riyadh" }) }
    var saving by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var confirmSignOut by remember { mutableStateOf(false) }
    Column(modifier.fillMaxSize().background(Deep)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowForward, "رجوع", tint = TextMain) }
            Text("إعدادات الشبكة", color = TextMain, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold)
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(15.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            item { Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Brush.linearGradient(listOf(Color(0xFF1D5BA5), Deep2))).padding(16.dp)) {
                Text("LIVE NET • التحكم والإعداد", color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                Text("إعدادات الشبكة", color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold)
                Text("الإعدادات التي تُحفظ هنا تُحدّث إعدادات الشبكة في الخادم.", color = TextSoft, fontSize = 10.sp)
            } }
            item { Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(SurfaceDark).padding(13.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SectionTitle("الإعدادات الإقليمية", "العملة والمنطقة الزمنية")
                Text("عملة الشبكة: " + currencyCode, color = TextMain, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                OutlinedTextField(value = timezone, onValueChange = { timezone = it; notice = null }, label = { Text("المنطقة الزمنية") }, supportingText = { Text("مثال: Asia/Riyadh") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                Button(onClick = {
                    saving = true
                    error = null
                    notice = null
                    scope.launch {
                        runCatching { api.updateNetworkTimezone(session, networkId, timezone) }
                            .onSuccess { notice = "تم حفظ المنطقة الزمنية على الخادم. ستستخدمها العمليات والتقارير عند إعادة تحميل بيانات الشبكة." }
                            .onFailure { error = it.message ?: "تعذر حفظ الإعداد" }
                        saving = false
                    }
                }, enabled = !saving && timezone.isNotBlank(), modifier = Modifier.fillMaxWidth()) { Text(if (saving) "جارٍ الحفظ..." else "حفظ إعدادات المنطقة الزمنية") }
            } }
            if (notice != null) item { Text(notice ?: "", color = Green, fontSize = 11.sp) }
            if (error != null) item { Text(error ?: "", color = Color(0xFFFFA3A3), fontSize = 11.sp) }
            item { Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(SurfaceDark).padding(13.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SectionTitle("المزامنة", "طابور العمليات المحلية")
                Text(if (pendingCount == 0) "لا توجد عمليات محلية بانتظار الإرسال." else "عمليات بانتظار المزامنة: " + pendingCount, color = TextMain, fontSize = 11.sp)
                OutlinedButton(onClick = {
                    scheduleImmediateSync(context.applicationContext, networkId)
                    notice = "تم طلب تشغيل المزامنة. سيُعاد إرسال العمليات عند توفر اتصال بالشبكة."
                    pendingCount = localDb.pendingSyncCount()
                }, modifier = Modifier.fillMaxWidth()) { Text("مزامنة الآن") }
            } }
            item { SectionTitle("إدارة النظام", "الانتقال إلى الوظائف الإدارية") }
            item { ModuleRow("المستخدمون والصلاحيات", "اعتماد المستخدمين وإدارة أدوارهم", Icons.Default.AdminPanelSettings, onUsers) }
            item { ModuleRow("الحسابات والصناديق", "الأرصدة والحركات المالية والصيانة", Icons.Default.AccountBalanceWallet, onFinance) }
            item { SectionTitle("الجلسة الحالية", "إجراءات هذا الجهاز فقط") }
            item { ModuleRow("تسجيل الخروج", "إنهاء جلسة الدخول على هذا الهاتف", Icons.Default.Logout) { confirmSignOut = true } }
            item { Text("تسجيل الخروج لا يحذف بيانات الشبكة ولا يؤثر في جلسات الأجهزة الأخرى.", color = TextSoft, fontSize = 10.sp) }
        }
    }
    if (confirmSignOut) AlertDialog(onDismissRequest = { confirmSignOut = false }, containerColor = SurfaceDark,
        title = { Text("تأكيد تسجيل الخروج", color = TextMain) },
        text = { Text("هل تريد إنهاء جلسة هذا الهاتف؟", color = TextSoft) },
        confirmButton = { TextButton(onClick = { confirmSignOut = false; onSignOut() }) { Text("تسجيل الخروج", color = Color(0xFFFFA3A3)) } },
        dismissButton = { TextButton(onClick = { confirmSignOut = false }) { Text("إلغاء", color = Cyan) } })
}


@Composable
private fun ModulePage(page: String, modifier: Modifier, networkId: String, session: com.livenet.app.data.LiveNetSession, currencyCode: String, timezone: String, onSignOut: () -> Unit, back: (String) -> Unit) {
    var showSignOutConfirmation by remember { mutableStateOf(false) }
    val title = when (page) {
        "stores" -> "إدارة البقالات"
        "cards" -> "مبيعات الكروت"
        "orders" -> "طلبات البقالات"
        "finance" -> "الحسابات والصناديق"
        "devices" -> "الأجهزة والشبكة"
        "reports" -> "التقارير والتحليلات"
        "settings" -> "الإعدادات"
        "users" -> "المستخدمون والصلاحيات"
        else -> "المزيد"
    }
    if (page == "stores") {
        StoreManagementPage(modifier, back, networkId, session)
        return
    }
    if (page == "orders") {
        OrderManagementPage(modifier, back, session, networkId)
        return
    }
    if (page == "finance") {
        FinancePage(modifier, back, session, networkId, timezone)
        return
    }
    if (page == "cards") {
        CardManagementPage(modifier, back, session, networkId, currencyCode)
        return
    }
    if (page == "devices") {
        DeviceManagementPage(modifier, session, networkId) { back("more") }
        return
    }
    if (page == "reports") { ReportsPage(modifier, { back("more") }, session, networkId, currencyCode, timezone); return }
    if (page == "settings") { NetworkSettingsPage(modifier, session, networkId, currencyCode, timezone, { back("more") }, { back("users") }, { back("finance") }, onSignOut); return }
    if (page == "users") {
        UserManagementPage(modifier, back, session, networkId)
        return
    }
    Column(modifier.background(Deep)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 13.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { back(if (page in listOf("cards", "orders")) "stores" else if (page in listOf("devices", "reports", "settings")) "more" else "home") }) {
                Icon(Icons.Default.ArrowForward, "رجوع", tint = TextMain)
            }
            Text(title, color = TextMain, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold)
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(17.dp), verticalArrangement = Arrangement.spacedBy(11.dp)) {
            item {
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Brush.linearGradient(listOf(Color(0xFF1D5BA5), Deep2))).padding(19.dp)) {
                    Text("LIVE NET  •  5G", color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.height(8.dp))
                    Text(title, color = Color.White, fontSize = 21.sp, fontWeight = FontWeight.ExtraBold)
                    Text("إدارة ومتابعة هذا القسم", color = TextSoft, fontSize = 11.sp)
                }
            }
            when (page) {
                "more" -> {
                    item { ModuleRow("الأجهزة والشبكة", "متابعة الأجهزة المسجلة وحالة السجل", Icons.Default.Router) { back("devices") } }
                    item { ModuleRow("التقارير والتحليلات", "الملخص المالي ومبيعات الكروت", Icons.Default.Analytics) { back("reports") } }
                    item { ModuleRow("الإعدادات", "إعدادات الشبكة والمزامنة والصلاحيات", Icons.Default.Settings) { back("settings") } }
                }
                else -> item { EmptyState("القسم غير معروف", "ارجع إلى القائمة الرئيسية واختر أحد الأقسام المتاحة.") }
            }
        }
    }
    if (showSignOutConfirmation) {
        AlertDialog(
            onDismissRequest = { showSignOutConfirmation = false },
            containerColor = SurfaceDark,
            title = { Text("تأكيد تسجيل الخروج", color = TextMain, fontWeight = FontWeight.Bold) },
            text = { Text("هل تريد إنهاء جلسة الدخول على هذا الهاتف؟ ستبقى بيانات الشبكة محفوظة، ولن تتأثر جلسات الأجهزة الأخرى.", color = TextSoft, fontSize = 12.sp) },
            confirmButton = {
                TextButton(onClick = { showSignOutConfirmation = false; onSignOut() }) {
                    Text("تسجيل الخروج", color = Color(0xFFFFA3A3), fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = {
                TextButton(onClick = { showSignOutConfirmation = false }) { Text("إلغاء", color = Cyan) }
            }
        )
    }
}

@Composable
private fun UserManagementPage(
    modifier: Modifier,
    back: (String) -> Unit,
    session: com.livenet.app.data.LiveNetSession,
    networkId: String
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val api = remember { com.livenet.app.data.SupabaseAuthRepository(context.applicationContext) }
    val scope = rememberCoroutineScope()
    var pending by remember { mutableStateOf<List<com.livenet.app.data.LiveNetNetworkUser>>(emptyList()) }
    var members by remember { mutableStateOf<List<com.livenet.app.data.LiveNetNetworkUser>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var busyId by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    var deactivateUser by remember { mutableStateOf<com.livenet.app.data.LiveNetNetworkUser?>(null) }
    var deactivateReason by remember { mutableStateOf("") }

    fun refresh() {
        scope.launch {
            loading = true
            runCatching {
                pending = api.fetchPendingNetworkUsers(session, networkId)
                members = api.fetchNetworkUsers(session, networkId)
            }.onFailure { error = it.message ?: "تعذر تحميل المستخدمين" }
            loading = false
        }
    }
    LaunchedEffect(networkId, session.userId) { refresh() }
    LiveNetRealtimeRefresh(networkId) { refresh() }

    Column(modifier.background(Deep)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 13.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { back("settings") }) { Icon(Icons.Default.ArrowForward, "رجوع", tint = TextMain) }
            Text("المستخدمون والصلاحيات", color = TextMain, fontSize = 18.sp, fontWeight = FontWeight.ExtraBold, modifier = Modifier.weight(1f))
            IconButton(onClick = { refresh() }) { Icon(Icons.Default.Refresh, "تحديث", tint = Cyan) }
        }
        if (loading && pending.isEmpty() && members.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Cyan) }
            return@Column
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(15.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            item {
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Brush.linearGradient(listOf(Color(0xFF1D5BA5), Deep2))).padding(16.dp)) {
                    Text("إدارة الوصول", color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    Text("اعتماد المستخدمين وتحديد صلاحياتهم", color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.ExtraBold)
                    Text("لا يُمنح أي حساب صلاحية إدارة الشبكة تلقائياً.", color = TextSoft, fontSize = 10.sp)
                }
            }
            error?.let { item { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) } }
            notice?.let { item { Text(it, color = Green, fontSize = 10.sp) } }
            item { SectionTitle("حسابات بانتظار الاعتماد", "اختر دور المستخدم عند إضافته إلى هذه الشبكة") }
            if (pending.isEmpty()) item { EmptyState("لا توجد حسابات معلّقة", "سيظهر هنا المستخدمون الجدد الذين لم يُمنحوا عضوية بعد.") }
            else items(pending.size) { index ->
                val user = pending[index]
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(SurfaceDark).padding(12.dp)) {
                    Text(user.fullName.ifBlank { "مستخدم جديد" }, color = TextMain, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    Text(user.phone.ifBlank { user.userId.take(8) + "…" }, color = TextSoft, fontSize = 9.sp)
                    Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                        Button(onClick = {
                            busyId = user.userId
                            scope.launch {
                                runCatching { api.approveNetworkUser(session, networkId, user.userId, "operator") }
                                    .onSuccess { notice = "تم اعتماد المستخدم كمشغّل."; refresh() }
                                    .onFailure { error = it.message ?: "تعذر اعتماد المستخدم" }
                                busyId = null
                            }
                        }, enabled = busyId == null, modifier = Modifier.weight(1f), colors = ButtonDefaults.buttonColors(containerColor = Blue)) {
                            Text(if (busyId == user.userId) "جارٍ..." else "اعتماد كمشغّل", fontSize = 10.sp)
                        }
                        OutlinedButton(onClick = {
                            busyId = user.userId
                            scope.launch {
                                runCatching { api.approveNetworkUser(session, networkId, user.userId, "viewer") }
                                    .onSuccess { notice = "تم اعتماد المستخدم كمشاهد."; refresh() }
                                    .onFailure { error = it.message ?: "تعذر اعتماد المستخدم" }
                                busyId = null
                            }
                        }, enabled = busyId == null, modifier = Modifier.weight(1f)) { Text("اعتماد كمشاهد", fontSize = 10.sp) }
                    }
                    OutlinedButton(
                        onClick = {
                            busyId = user.userId
                            scope.launch {
                                runCatching { api.approveNetworkUser(session, networkId, user.userId, "admin") }
                                    .onSuccess { notice = "تم اعتماد المستخدم مديراً للشبكة."; refresh() }
                                    .onFailure { error = it.message ?: "تعذر اعتماد المستخدم مديراً؛ تأكد من أنك مالك الشبكة." }
                                busyId = null
                            }
                        },
                        enabled = busyId == null,
                        modifier = Modifier.fillMaxWidth().padding(top = 6.dp)
                    ) { Text(if (busyId == user.userId) "جارٍ..." else "اعتماد كمدير للشبكة", fontSize = 10.sp, color = Gold) }
                }
            }
            item { SectionTitle("أعضاء الشبكة", "الأدوار الحالية وحالة الوصول") }
            if (members.isEmpty()) item { EmptyState("لا يوجد أعضاء إضافيون", "ستظهر هنا حسابات المستخدمين المعتمدين.") }
            else items(members.size) { index ->
                val user = members[index]
                val roleLabel = when (user.role) { "owner" -> "مالك الشبكة"; "admin" -> "مدير الشبكة"; "operator" -> "مشغّل"; "viewer" -> "مشاهد"; else -> user.role }
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(13.dp)).background(SurfaceDark).padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(user.fullName.ifBlank { "مستخدم" }, color = TextMain, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        Text(user.phone.ifBlank { user.userId.take(8) + "…" }, color = TextSoft, fontSize = 9.sp)
                        Text(roleLabel + if (user.isActive) " • نشط" else " • موقوف", color = if (user.isActive) Green else Color(0xFFFFA3A3), fontSize = 9.sp)
                    }
                    if (user.role !in listOf("admin", "owner") && user.isActive) {
                        Column(horizontalAlignment = Alignment.End) {
                            TextButton(onClick = {
                                val nextRole = if (user.role == "operator") "viewer" else "operator"
                                busyId = user.userId
                                scope.launch {
                                    runCatching { api.updateNetworkUserRole(session, networkId, user.userId, nextRole) }
                                        .onSuccess { notice = "تم تحديث دور المستخدم."; refresh() }
                                        .onFailure { error = it.message ?: "تعذر تحديث الدور" }
                                    busyId = null
                                }
                            }, enabled = busyId == null) {
                                Text(if (user.role == "operator") "تحويل إلى مشاهد" else "تحويل إلى مشغّل", color = Cyan, fontSize = 9.sp)
                            }
                            TextButton(onClick = { deactivateUser = user; deactivateReason = ""; error = null }, enabled = busyId == null) {
                                Text("إيقاف الحساب", color = Color(0xFFFFA3A3), fontSize = 9.sp)
                            }
                        }
                    }
                }
            }
        }
    }
    deactivateUser?.let { user ->
        AlertDialog(
            onDismissRequest = { if (busyId == null) deactivateUser = null },
            containerColor = SurfaceDark,
            title = { Text("إيقاف حساب المستخدم", color = TextMain, fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(user.fullName, color = TextSoft, fontSize = 11.sp)
                    OutlinedTextField(value = deactivateReason, onValueChange = { deactivateReason = it }, label = { Text("سبب الإيقاف (مطلوب)") })
                    error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
                }
            },
            confirmButton = {
                TextButton(enabled = busyId == null && deactivateReason.trim().length >= 3, onClick = {
                    busyId = user.userId
                    scope.launch {
                        runCatching { api.deactivateNetworkUser(session, networkId, user.userId, deactivateReason) }
                            .onSuccess { deactivateUser = null; notice = "تم إيقاف الحساب."; refresh() }
                            .onFailure { error = it.message ?: "تعذر إيقاف الحساب" }
                        busyId = null
                    }
                }) { Text(if (busyId == user.userId) "جارٍ..." else "تأكيد الإيقاف", color = Color(0xFFFFA3A3)) }
            },
            dismissButton = { TextButton(onClick = { deactivateUser = null }) { Text("إلغاء", color = TextSoft) } }
        )
    }
}

@Composable
private fun CardManagementPage(
    modifier: Modifier,
    back: (String) -> Unit,
    session: com.livenet.app.data.LiveNetSession,
    networkId: String,
    currencyCode: String
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val api = remember { com.livenet.app.data.SupabaseAuthRepository(context.applicationContext) }
    val scope = rememberCoroutineScope()
    var products by remember { mutableStateOf<List<com.livenet.app.data.LiveNetCardProduct>>(emptyList()) }
    var batches by remember { mutableStateOf<List<com.livenet.app.data.LiveNetCardBatch>>(emptyList()) }
    var sales by remember { mutableStateOf<List<com.livenet.app.data.LiveNetCardSale>>(emptyList()) }
    var stores by remember { mutableStateOf<List<com.livenet.app.data.LiveNetStore>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    var showProduct by remember { mutableStateOf(false) }
    var showBatch by remember { mutableStateOf(false) }
    var showDelivery by remember { mutableStateOf(false) }
    var productName by remember { mutableStateOf("") }
    var denomination by remember { mutableStateOf("") }
    var batchLabel by remember { mutableStateOf("") }
    var batchQuantity by remember { mutableStateOf("") }
    var batchCost by remember { mutableStateOf("0") }
    var deliveryQuantity by remember { mutableStateOf("") }
    var deliveryRequestId by remember { mutableStateOf(java.util.UUID.randomUUID().toString()) }
    var deliveryNote by remember { mutableStateOf("") }
    var selectedProduct by remember { mutableStateOf<com.livenet.app.data.LiveNetCardProduct?>(null) }
    var selectedBatch by remember { mutableStateOf<com.livenet.app.data.LiveNetCardBatch?>(null) }
    var selectedStore by remember { mutableStateOf<com.livenet.app.data.LiveNetStore?>(null) }
    var productMenu by remember { mutableStateOf(false) }
    var batchMenu by remember { mutableStateOf(false) }
    var storeMenu by remember { mutableStateOf(false) }

    fun refresh() {
        scope.launch {
            loading = true
            runCatching {
                products = api.fetchNetworkCardProducts(session, networkId)
                batches = api.fetchNetworkCardBatches(session, networkId)
                sales = api.fetchNetworkCardSales(session, networkId)
                stores = api.fetchNetworkStores(session, networkId).filter { !it.archived }
                selectedProduct = selectedProduct?.let { old -> products.firstOrNull { it.id == old.id } } ?: products.firstOrNull()
                selectedBatch = selectedBatch?.let { old -> batches.firstOrNull { it.id == old.id } } ?: batches.firstOrNull { it.quantityRemaining > 0 }
                selectedStore = selectedStore?.let { old -> stores.firstOrNull { it.id == old.id } } ?: stores.firstOrNull()
                error = null
            }.onFailure { error = it.message ?: "تعذر تحميل مخزون الكروت" }
            loading = false
        }
    }
    LaunchedEffect(networkId, session.userId) { refresh() }
    LiveNetRealtimeRefresh(networkId) { refresh() }

    fun digits(code: String): Int = when (code.uppercase()) {
        "JPY", "KRW", "CLP", "VND", "ISK", "UGX", "XAF", "XOF" -> 0
        "KWD", "BHD", "OMR", "JOD", "TND", "LYD", "IQD" -> 3
        else -> 2
    }
    fun toMinor(value: String, code: String): Long? = runCatching {
        java.math.BigDecimal(value.trim().replace(',', '.')).movePointRight(digits(code))
            .setScale(0, java.math.RoundingMode.UNNECESSARY).longValueExact().takeIf { it > 0 }
    }.getOrNull()
    fun showMoney(value: Long, code: String): String =
        java.math.BigDecimal.valueOf(value).movePointLeft(digits(code)).toPlainString() + " " + code

    Column(modifier.background(Deep)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 13.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { back("home") }) { Icon(Icons.Default.ArrowForward, "رجوع", tint = TextMain) }
            Text("مبيعات ومخزون الكروت", color = TextMain, fontSize = 18.sp, fontWeight = FontWeight.ExtraBold, modifier = Modifier.weight(1f))
            IconButton(onClick = { refresh() }) { Icon(Icons.Default.Refresh, "تحديث", tint = Cyan) }
        }
        if (loading && products.isEmpty() && batches.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Cyan) }
            return@Column
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(15.dp), verticalArrangement = Arrangement.spacedBy(11.dp)) {
            item {
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Brush.linearGradient(listOf(Color(0xFF1D5BA5), Deep2))).padding(17.dp)) {
                    Text("LIVE NET  •  مخزون الكروت", color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    Text("توريد ومتابعة مخزون البقالات", color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold)
                    Text("التسليم من دفعات الشبكة إلى البقالات فقط.", color = TextSoft, fontSize = 10.sp)
                }
            }
            error?.let { item { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) } }
            notice?.let { item { Text(it, color = Green, fontSize = 10.sp) } }
            item {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    Button(onClick = { productName = ""; denomination = ""; showProduct = true; error = null }, modifier = Modifier.weight(1f), colors = ButtonDefaults.buttonColors(containerColor = Blue)) { Text("منتج جديد", fontSize = 10.sp) }
                    OutlinedButton(onClick = { batchLabel = ""; batchQuantity = ""; batchCost = "0"; showBatch = true; error = null }, modifier = Modifier.weight(1f), enabled = products.isNotEmpty()) { Text("دفعة كروت", fontSize = 10.sp) }
                }
                Button(onClick = { deliveryQuantity = ""; deliveryNote = ""; deliveryRequestId = java.util.UUID.randomUUID().toString(); showDelivery = true; error = null }, modifier = Modifier.fillMaxWidth(), enabled = batches.any { it.quantityRemaining > 0 } && stores.isNotEmpty(), colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF176B62))) {
                    Icon(Icons.Default.LocalShipping, null); Spacer(Modifier.width(7.dp)); Text("تسليم كروت إلى بقالة")
                }
            }
            item { SectionTitle("منتجات الكروت", "فئات الكروت وقيمتها الاسمية") }
            if (products.isEmpty()) item { EmptyState("لا توجد منتجات", "أنشئ أول فئة كروت قبل إدخال دفعة مخزون.") }
            else items(products.size) { index ->
                val product = products[index]
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(SurfaceDark).padding(13.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(product.name, color = TextMain, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                        Text(if (product.isActive) "نشط" else "غير نشط", color = TextSoft, fontSize = 9.sp)
                    }
                    Text(showMoney(product.denominationMinor, product.currencyCode), color = Cyan, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                }
            }
            item { SectionTitle("دفعات المخزون", "المتبقي في مخزون الشبكة بعد التسليم") }
            if (batches.isEmpty()) item { EmptyState("لا توجد دفعات مخزون", "أضف دفعة بعد إنشاء المنتج.") }
            else items(batches.size) { index ->
                val batch = batches[index]
                val product = products.firstOrNull { it.id == batch.productId }
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(SurfaceDark).padding(13.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(product?.name ?: "منتج", color = TextMain, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                        Text("دفعة: ${batch.label} • مستلم: ${batch.quantityReceived}", color = TextSoft, fontSize = 9.sp)
                    }
                    Column(horizontalAlignment = Alignment.End) {
                        Text(batch.quantityRemaining.toString(), color = Cyan, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold)
                        Text("متبقي", color = TextSoft, fontSize = 9.sp)
                    }
                }
            }
            item { SectionTitle("سجل مبيعات البقالات", "العمليات المسجلة من حسابات البقالات") }
            if (sales.isEmpty()) item { EmptyState("لا توجد مبيعات مسجلة", "ستظهر عمليات بيع الكروت بعد تسجيلها من بوابة البقالة.") }
            else items(sales.size) { index ->
                val sale = sales[index]
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(13.dp)).background(SurfaceDark).padding(11.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(sale.productName.ifBlank { "كرت" }, color = TextMain, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        Text(sale.storeName + " • الكمية " + sale.quantity, color = TextSoft, fontSize = 9.sp)
                    }
                    Column(horizontalAlignment = Alignment.End) {
                        Text(showMoney(sale.totalMinor, sale.currencyCode), color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        Text("الإجمالي", color = TextSoft, fontSize = 9.sp)
                    }
                }
            }
        }
    }

    if (showProduct) AlertDialog(
        onDismissRequest = { if (!busy) showProduct = false }, containerColor = SurfaceDark,
        title = { Text("إنشاء منتج كروت", color = TextMain, fontWeight = FontWeight.Bold) },
        text = { Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(value = productName, onValueChange = { productName = it }, label = { Text("اسم الفئة") })
            OutlinedTextField(value = denomination, onValueChange = { denomination = it.filter { ch -> ch.isDigit() || ch == '.' || ch == ',' } }, label = { Text("القيمة الاسمية") })
            Text("العملة: تُستخدم عملة الشبكة المحددة عند التأسيس.", color = TextSoft, fontSize = 10.sp)
            error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
        } },
        confirmButton = { TextButton(enabled = !busy && productName.trim().length >= 2, onClick = {
            val minor = toMinor(denomination, currencyCode)
            if (minor == null) { error = "أدخل قيمة اسمية صحيحة"; return@TextButton }
            busy = true
            scope.launch {
                runCatching { api.createCardProduct(session, networkId, productName, minor) }
                    .onSuccess { showProduct = false; notice = "تم إنشاء المنتج."; refresh() }
                    .onFailure { error = it.message ?: "تعذر إنشاء المنتج" }
                busy = false
            }
        }) { Text(if (busy) "جارٍ..." else "حفظ", color = Cyan) } },
        dismissButton = { TextButton(onClick = { showProduct = false }) { Text("إلغاء", color = TextSoft) } }
    )

    if (showBatch) AlertDialog(
        onDismissRequest = { if (!busy) showBatch = false }, containerColor = SurfaceDark,
        title = { Text("إضافة دفعة مخزون", color = TextMain, fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Box {
                    OutlinedButton(onClick = { productMenu = true }, modifier = Modifier.fillMaxWidth()) { Text(selectedProduct?.name ?: "اختر المنتج", color = TextMain) }
                    DropdownMenu(expanded = productMenu, onDismissRequest = { productMenu = false }) {
                        products.forEach { product -> DropdownMenuItem(text = { Text(product.name) }, onClick = { selectedProduct = product; productMenu = false }) }
                    }
                }
                OutlinedTextField(value = batchLabel, onValueChange = { batchLabel = it }, label = { Text("رقم / وصف الدفعة") })
                OutlinedTextField(value = batchQuantity, onValueChange = { batchQuantity = it.filter(Char::isDigit) }, label = { Text("عدد الكروت") })
                OutlinedTextField(value = batchCost, onValueChange = { batchCost = it.filter { ch -> ch.isDigit() || ch == '.' || ch == ',' } }, label = { Text("تكلفة الكرت الواحد") })
                error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
            }
        },
        confirmButton = { TextButton(enabled = !busy && selectedProduct != null && batchLabel.isNotBlank() && (batchQuantity.toIntOrNull() ?: 0) > 0, onClick = {
            val product = selectedProduct ?: return@TextButton
            val cost = if (batchCost == "0") 0L else toMinor(batchCost, product.currencyCode) ?: -1L
            if (cost < 0) { error = "أدخل تكلفة صحيحة"; return@TextButton }
            busy = true
            scope.launch {
                runCatching { api.createCardBatch(session, networkId, product.id, batchLabel, batchQuantity.toInt(), cost) }
                    .onSuccess { showBatch = false; notice = "تم تسجيل دفعة المخزون."; refresh() }
                    .onFailure { error = it.message ?: "تعذر تسجيل الدفعة" }
                busy = false
            }
        }) { Text(if (busy) "جارٍ..." else "إضافة الدفعة", color = Cyan) } },
        dismissButton = { TextButton(onClick = { showBatch = false }) { Text("إلغاء", color = TextSoft) } }
    )

    if (showDelivery) AlertDialog(
        onDismissRequest = { if (!busy) showDelivery = false }, containerColor = SurfaceDark,
        title = { Text("تسليم كروت إلى بقالة", color = TextMain, fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Box {
                    OutlinedButton(onClick = { batchMenu = true }, modifier = Modifier.fillMaxWidth()) { Text(selectedBatch?.let { batch -> (products.firstOrNull { it.id == batch.productId }?.name ?: "منتج") + " • " + batch.label } ?: "اختر الدفعة", color = TextMain) }
                    DropdownMenu(expanded = batchMenu, onDismissRequest = { batchMenu = false }) {
                        batches.filter { it.quantityRemaining > 0 }.forEach { batch -> DropdownMenuItem(text = { Text((products.firstOrNull { it.id == batch.productId }?.name ?: "منتج") + " • " + batch.label + " • متبقي " + batch.quantityRemaining) }, onClick = { selectedBatch = batch; batchMenu = false }) }
                    }
                }
                Box {
                    OutlinedButton(onClick = { storeMenu = true }, modifier = Modifier.fillMaxWidth()) { Text(selectedStore?.name ?: "اختر البقالة", color = TextMain) }
                    DropdownMenu(expanded = storeMenu, onDismissRequest = { storeMenu = false }) {
                        stores.forEach { store -> DropdownMenuItem(text = { Text(store.name) }, onClick = { selectedStore = store; storeMenu = false }) }
                    }
                }
                OutlinedTextField(value = deliveryQuantity, onValueChange = { deliveryQuantity = it.filter(Char::isDigit) }, label = { Text("الكمية") })
                OutlinedTextField(value = deliveryNote, onValueChange = { deliveryNote = it }, label = { Text("ملاحظة (اختياري)") })
                error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
            }
        },
        confirmButton = { TextButton(enabled = !busy && selectedBatch != null && selectedStore != null && (deliveryQuantity.toIntOrNull() ?: 0) > 0, onClick = {
            val batch = selectedBatch ?: return@TextButton
            val store = selectedStore ?: return@TextButton
            val quantity = deliveryQuantity.toIntOrNull() ?: 0
            if (quantity > batch.quantityRemaining) { error = "الكمية أكبر من المتبقي في الدفعة"; return@TextButton }
            busy = true
            scope.launch {
                runCatching { api.deliverCardsToStore(session, batch.id, store.id, quantity, deliveryNote, deliveryRequestId) }
                    .onSuccess { showDelivery = false; notice = "تم تسليم الكروت وتحديث مخزون البقالة."; refresh() }
                    .onFailure { error = it.message ?: "تعذر تسليم الكروت" }
                busy = false
            }
        }) { Text(if (busy) "جارٍ..." else "تأكيد التسليم", color = Cyan) } },
        dismissButton = { TextButton(onClick = { showDelivery = false }) { Text("إلغاء", color = TextSoft) } }
    )
}

@Composable
private fun FinancePage(
    modifier: Modifier,
    back: (String) -> Unit,
    session: com.livenet.app.data.LiveNetSession,
    networkId: String,
    timezone: String
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val api = remember { com.livenet.app.data.SupabaseAuthRepository(context.applicationContext) }
    val scope = rememberCoroutineScope()
    var accounts by remember { mutableStateOf<List<com.livenet.app.data.LiveNetFinancialAccount>>(emptyList()) }
    var entries by remember { mutableStateOf<List<com.livenet.app.data.LiveNetFinancialEntry>>(emptyList()) }
    var receipts by remember { mutableStateOf<List<com.livenet.app.data.LiveNetPaymentReceipt>>(emptyList()) }
    var allocations by remember { mutableStateOf<List<com.livenet.app.data.LiveNetMaintenanceAllocation>>(emptyList()) }
    var showAllocation by remember { mutableStateOf(false) }
    var periodStart by remember {
        val cal = java.util.Calendar.getInstance(java.util.TimeZone.getTimeZone(timezone))
        cal.set(java.util.Calendar.DAY_OF_MONTH, 1)
        cal.add(java.util.Calendar.MONTH, -1)
        val formatter = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).apply { timeZone = cal.timeZone }
        mutableStateOf(formatter.format(cal.time))
    }
    var periodEnd by remember {
        val cal = java.util.Calendar.getInstance(java.util.TimeZone.getTimeZone(timezone))
        cal.set(java.util.Calendar.DAY_OF_MONTH, 1)
        cal.add(java.util.Calendar.DAY_OF_MONTH, -1)
        val formatter = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).apply { timeZone = cal.timeZone }
        mutableStateOf(formatter.format(cal.time))
    }
    var reviewReceipt by remember { mutableStateOf<com.livenet.app.data.LiveNetPaymentReceipt?>(null) }
    var reviewConfirm by remember { mutableStateOf(true) }
    var reviewNote by remember { mutableStateOf("") }
    var receiptAccount by remember { mutableStateOf<com.livenet.app.data.LiveNetFinancialAccount?>(null) }
    var receiptAccountExpanded by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    var showEntry by remember { mutableStateOf(false) }
    var showTransfer by remember { mutableStateOf(false) }
    var transferSource by remember { mutableStateOf<com.livenet.app.data.LiveNetFinancialAccount?>(null) }
    var transferDestination by remember { mutableStateOf<com.livenet.app.data.LiveNetFinancialAccount?>(null) }
    var transferAmount by remember { mutableStateOf("") }
    var transferDescription by remember { mutableStateOf("تحويل بين الحسابات") }
    var transferRequestId by remember { mutableStateOf(java.util.UUID.randomUUID().toString()) }
    var transferSourceExpanded by remember { mutableStateOf(false) }
    var transferDestinationExpanded by remember { mutableStateOf(false) }
    var showAccount by remember { mutableStateOf(false) }
    var selectedAccount by remember { mutableStateOf<com.livenet.app.data.LiveNetFinancialAccount?>(null) }
    var amountText by remember { mutableStateOf("") }
    var description by remember { mutableStateOf("") }
    var clientEntryId by remember { mutableStateOf(java.util.UUID.randomUUID().toString()) }
    var accountName by remember { mutableStateOf("") }
    var maintenancePercent by remember { mutableStateOf("0") }
    var showMaintenance by remember { mutableStateOf(false) }
    var openingAccount by remember { mutableStateOf<com.livenet.app.data.LiveNetFinancialAccount?>(null) }
    var openingAmount by remember { mutableStateOf("") }
    var openingDescription by remember { mutableStateOf("رصيد افتتاحي") }
    var reversingEntry by remember { mutableStateOf<com.livenet.app.data.LiveNetFinancialEntry?>(null) }
    var reversalReason by remember { mutableStateOf("") }
    var accountType by remember { mutableStateOf("cashbox") }
    var accountOwner by remember { mutableStateOf<com.livenet.app.data.LiveNetNetworkMember?>(null) }
    var members by remember { mutableStateOf<List<com.livenet.app.data.LiveNetNetworkMember>>(emptyList()) }
    var ownerExpanded by remember { mutableStateOf(false) }
    var typeExpanded by remember { mutableStateOf(false) }
    var accountExpanded by remember { mutableStateOf(false) }
    var entryType by remember { mutableStateOf("INCOME") }

    fun refresh() {
        scope.launch {
            loading = true
            runCatching {
                val loadedAccounts = api.fetchFinancialAccounts(session, networkId)
                val loadedEntries = api.fetchFinancialEntries(session, networkId)
                val loadedReceipts = api.fetchNetworkPaymentReceipts(session, networkId)
                val loadedAllocations = api.fetchMaintenanceAllocations(session, networkId)
                members = api.fetchNetworkMembers(session, networkId)
                receipts = loadedReceipts
                allocations = loadedAllocations
                maintenancePercent = api.fetchNetworkSettings(session, networkId)?.maintenanceFundPercent ?: "0"
                accounts = loadedAccounts
                entries = loadedEntries
                if (selectedAccount == null) selectedAccount = loadedAccounts.firstOrNull()
                else selectedAccount = loadedAccounts.firstOrNull { it.id == selectedAccount?.id }
                error = null
            }.onFailure { error = it.message ?: "تعذر تحميل الحسابات المالية" }
            loading = false
        }
    }
    LaunchedEffect(networkId, session.userId) { refresh() }
    LiveNetRealtimeRefresh(networkId) { refresh() }

    fun currencyDigits(code: String): Int = when (code.uppercase()) {
        "JPY", "KRW", "CLP", "VND", "ISK", "UGX", "XAF", "XOF" -> 0
        "KWD", "BHD", "OMR", "JOD", "TND", "LYD", "IQD" -> 3
        else -> 2
    }
    fun formatMinor(value: Long, code: String): String {
        val digits = currencyDigits(code)
        return java.math.BigDecimal.valueOf(value).movePointLeft(digits)
            .setScale(digits, java.math.RoundingMode.HALF_UP).toPlainString() + " " + code
    }
    fun parseMinor(value: String, code: String): Long? = runCatching {
        val digits = currencyDigits(code)
        java.math.BigDecimal(value.trim().replace(',', '.'))
            .movePointRight(digits).setScale(0, java.math.RoundingMode.UNNECESSARY).longValueExact()
            .takeIf { it > 0 }
    }.getOrNull()

    Column(modifier.background(Deep)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 13.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { back("home") }) { Icon(Icons.Default.ArrowForward, "رجوع", tint = TextMain) }
            Text("الحسابات والصناديق", color = TextMain, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold, modifier = Modifier.weight(1f))
            IconButton(onClick = { refresh() }) { Icon(Icons.Default.Refresh, "تحديث", tint = Cyan) }
        }
        if (loading && accounts.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Cyan) }
            return@Column
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(15.dp), verticalArrangement = Arrangement.spacedBy(11.dp)) {
            item {
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Brush.linearGradient(listOf(Color(0xFF1D5BA5), Deep2))).padding(17.dp)) {
                    Text("LIVE NET  •  الإدارة المالية", color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    Text("الأرصدة والحركات الفعلية", color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold, modifier = Modifier.padding(top = 5.dp))
                    Text("لا تُنشأ أرصدة أو نسب توزيع افتراضية.", color = TextSoft, fontSize = 10.sp)
                }
            }
            error?.let { item { Text(it, color = Color(0xFFFFA3A3), fontSize = 11.sp) } }
            notice?.let { item { Text(it, color = Green, fontSize = 11.sp) } }
            item {
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(SurfaceDark).padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("مخصص الصيانة والتطوير", color = TextMain, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        Text("النسبة المحددة حالياً: $maintenancePercent%", color = Cyan, fontSize = 13.sp)
                    }
                    TextButton(onClick = { showMaintenance = true }) { Text("تعديل النسبة", color = Cyan) }
                }
            }
            item {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { accountName = ""; accountType = "cashbox"; accountOwner = null; showAccount = true; error = null }, modifier = Modifier.weight(1f), colors = ButtonDefaults.buttonColors(containerColor = Blue)) {
                        Icon(Icons.Default.Add, null); Spacer(Modifier.width(5.dp)); Text("إنشاء حساب")
                    }
                    OutlinedButton(onClick = { amountText = ""; description = ""; clientEntryId = java.util.UUID.randomUUID().toString(); entryType = if (selectedAccount?.type == "personal") "PERSONAL_CONTRIBUTION" else "INCOME"; showEntry = true; error = null }, modifier = Modifier.weight(1f), enabled = accounts.any { it.isActive }) {
                        Icon(Icons.Default.PostAdd, null); Spacer(Modifier.width(5.dp)); Text("قيد مالي")
                    }
                }
            }
            item {
                OutlinedButton(
                    onClick = {
                        transferSource = accounts.firstOrNull { it.isActive }
                        transferDestination = accounts.firstOrNull { it.isActive && it.id != transferSource?.id }
                        transferAmount = ""
                        transferDescription = "تحويل بين الحسابات"
                        transferRequestId = java.util.UUID.randomUUID().toString()
                        showTransfer = true
                        error = null
                    },
                    enabled = accounts.count { it.isActive } >= 2,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(Icons.Default.SwapHoriz, null)
                    Spacer(Modifier.width(7.dp))
                    Text("تحويل بين الحسابات")
                }
            }
            item { SectionTitle("الحسابات المالية", "كل حساب مستقل ويُحتسب رصيده من دفتر القيود") }
            if (accounts.isEmpty()) item { EmptyState("لا توجد حسابات مالية", "أنشئ الصندوق الرئيسي وحسابات الشبكة أولاً.") }
            else items(accounts.size) { index ->
                val account = accounts[index]
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(SurfaceDark).padding(14.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(account.name, color = TextMain, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                            Text(account.key + "  •  " + account.type, color = TextSoft, fontSize = 10.sp)
                        }
                        Text(if (account.isActive) "نشط" else "موقوف", color = if (account.isActive) Green else TextSoft, fontSize = 10.sp)
                    }
                    Text(formatMinor(account.balanceMinor, account.currencyCode), color = Cyan, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold, modifier = Modifier.padding(top = 9.dp))
                    Text("الرصيد الحالي", color = TextSoft, fontSize = 9.sp)
                    if (!account.hasOpeningBalance) {
                        TextButton(onClick = { openingAccount = account; openingAmount = ""; openingDescription = "رصيد افتتاحي"; error = null }) {
                            Text("تسجيل الرصيد الافتتاحي", color = Cyan, fontSize = 10.sp)
                        }
                    }
                }
            }
            item {
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(SurfaceDark).padding(12.dp)) {
                    Text("توزيع مخصص الصيانة والتطوير", color = TextMain, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    Text("يُحسب من صافي الربح المحقق للفترة، ثم يُحوّل المبلغ إلى حساب المخصص.", color = TextSoft, fontSize = 10.sp, modifier = Modifier.padding(top = 4.dp))
                    Button(onClick = { showAllocation = true; error = null }, modifier = Modifier.fillMaxWidth().padding(top = 8.dp), colors = ButtonDefaults.buttonColors(containerColor = Blue)) {
                        Text("إقفال فترة وتحويل المخصص")
                    }
                }
            }
            item { SectionTitle("سجل تخصيص الصيانة", "فترات تم إقفالها وتحويل مخصصها") }
            if (allocations.isEmpty()) item { EmptyState("لا توجد فترات مخصصة", "سيظهر هنا سجل التحويلات الدورية إلى صندوق الصيانة.") }
            else items(allocations.size) { index ->
                val allocation = allocations[index]
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(SurfaceDark).padding(11.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(allocation.periodStart + " إلى " + allocation.periodEnd, color = TextMain, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                        Text("ربح الفترة: ${formatMinor(allocation.profitMinor, accounts.firstOrNull()?.currencyCode ?: "")} • ${allocation.percent}%", color = TextSoft, fontSize = 9.sp)
                    }
                    Text(formatMinor(allocation.amountMinor, accounts.firstOrNull()?.currencyCode ?: ""), color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                }
            }
            item { SectionTitle("سندات القبض", "مراجعة التحصيلات قبل ترحيلها إلى الحساب المالي") }
            val pendingReceipts = receipts.filter { it.status == "PENDING" }
            if (pendingReceipts.isEmpty()) item { EmptyState("لا توجد سندات بانتظار المراجعة", "ستظهر هنا سندات البقالات النقدية والتحويلات البنكية.") }
            else items(pendingReceipts.size) { index ->
                val receipt = pendingReceipts[index]
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(SurfaceDark).padding(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("سند ${receipt.receiptNumber}", color = TextMain, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                            Text(receipt.storeName.ifBlank { "بقالة" } + " • " + if (receipt.method == "CASH") "نقدي" else "تحويل بنكي", color = TextSoft, fontSize = 9.sp)
                        }
                        Text(formatMinor(receipt.amountMinor, receipt.currencyCode), color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    }
                    if (receipt.method == "BANK_TRANSFER" && receipt.transferReference.isNotBlank()) Text("مرجع التحويل: " + receipt.transferReference, color = TextSoft, fontSize = 9.sp, modifier = Modifier.padding(top = 4.dp))
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                        Button(onClick = {
                            reviewReceipt = receipt
                            reviewConfirm = true
                            reviewNote = ""
                            receiptAccount = accounts.firstOrNull { it.isActive && it.currencyCode == receipt.currencyCode }
                        }, modifier = Modifier.weight(1f), colors = ButtonDefaults.buttonColors(containerColor = Green)) { Text("تأكيد القبض", color = Deep, fontSize = 10.sp) }
                        OutlinedButton(onClick = {
                            reviewReceipt = receipt
                            reviewConfirm = false
                            reviewNote = ""
                            receiptAccount = null
                        }, modifier = Modifier.weight(1f)) { Text("رفض السند", color = Color(0xFFFFA3A3), fontSize = 10.sp) }
                    }
                }
            }
            item { SectionTitle("آخر القيود", "سجل مالي محفوظ دون تعديل أو حذف القيود السابقة") }
            if (entries.isEmpty()) item { EmptyState("لا توجد قيود مالية", "ستظهر هنا الإيرادات والمصروفات والمساهمات والسحوبات.") }
            else items(entries.size) { index ->
                val entry = entries[index]
                val account = accounts.firstOrNull { it.id == entry.accountId }
                val label = when (entry.type) {
                    "INCOME" -> "إيراد"
                    "EXPENSE" -> "مصروف"
                    "PERSONAL_CONTRIBUTION" -> "مساهمة شخصية"
                    "PERSONAL_WITHDRAWAL" -> "سحب شخصي"
                    "TRANSFER_IN" -> "تحويل وارد"
                    "TRANSFER_OUT" -> "تحويل صادر"
                    "OPENING_BALANCE" -> "رصيد افتتاحي"
                    "REVERSAL" -> "قيد عكسي"
                    else -> entry.type
                }
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(13.dp)).background(SurfaceDark).padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(entry.description.ifBlank { label }, color = TextMain, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        Text((account?.name ?: "حساب") + "  •  " + label, color = TextSoft, fontSize = 9.sp)
                    }
                    Column(horizontalAlignment = Alignment.End) {
                        Text(formatMinor(entry.amountMinor, account?.currencyCode ?: ""), color = if (entry.type in listOf("INCOME","TRANSFER_IN","PERSONAL_CONTRIBUTION","OPENING_BALANCE")) Green else Color(0xFFFFB4A8), fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        val reversed = entries.any { it.type == "REVERSAL" && it.relatedEntryId == entry.id }
                        if (!reversed && entry.type in listOf("INCOME","EXPENSE","PERSONAL_CONTRIBUTION","PERSONAL_WITHDRAWAL","TRANSFER_IN","TRANSFER_OUT")) {
                            TextButton(onClick = { reversingEntry = entry; reversalReason = ""; error = null }) {
                                Text("عكس القيد", color = Color(0xFFFFB4A8), fontSize = 9.sp)
                            }
                        }
                    }
                }
            }
        }
    }

    if (showAllocation) AlertDialog(
        onDismissRequest = { if (!busy) showAllocation = false },
        containerColor = SurfaceDark,
        title = { Text("إقفال فترة مالية", color = TextMain, fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(value = periodStart, onValueChange = { periodStart = it }, label = { Text("بداية الفترة YYYY-MM-DD") }, singleLine = true)
                OutlinedTextField(value = periodEnd, onValueChange = { periodEnd = it }, label = { Text("نهاية الفترة YYYY-MM-DD") }, singleLine = true)
                Text("سيحسب الخادم الإيرادات ناقص المصروفات خلال الفترة، ويحوّل النسبة المعتمدة من الصندوق الرئيسي إلى صندوق الصيانة. لا تُحتسب الحسابات الشخصية.", color = TextSoft, fontSize = 10.sp)
                error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy && periodStart.matches(Regex("\\d{4}-\\d{2}-\\d{2}")) && periodEnd.matches(Regex("\\d{4}-\\d{2}-\\d{2}")) && periodEnd >= periodStart, onClick = {
                busy = true
                scope.launch {
                    runCatching { api.allocateMaintenanceProfit(session, networkId, periodStart, periodEnd) }
                        .onSuccess { showAllocation = false; notice = "تم إقفال الفترة وتسجيل مخصص الصيانة."; refresh() }
                        .onFailure { error = it.message ?: "تعذر إقفال الفترة أو سبق تخصيصها" }
                    busy = false
                }
            }) { Text(if (busy) "جارٍ..." else "احتساب وتحويل", color = Cyan) }
        },
        dismissButton = { TextButton(onClick = { showAllocation = false }) { Text("إلغاء", color = TextSoft) } }
    )

    reviewReceipt?.let { receipt ->
        AlertDialog(
            onDismissRequest = { if (!busy) reviewReceipt = null },
            containerColor = SurfaceDark,
            title = { Text(if (reviewConfirm) "تأكيد سند القبض" else "رفض سند القبض", color = TextMain, fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(receipt.storeName + " • " + receipt.receiptNumber, color = TextSoft, fontSize = 10.sp)
                    Text(formatMinor(receipt.amountMinor, receipt.currencyCode), color = Cyan, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    if (reviewConfirm) {
                        Box {
                            OutlinedButton(onClick = { receiptAccountExpanded = true }, modifier = Modifier.fillMaxWidth()) {
                                Text(receiptAccount?.name ?: "اختر حساب الإيداع", color = TextMain)
                            }
                            DropdownMenu(expanded = receiptAccountExpanded, onDismissRequest = { receiptAccountExpanded = false }) {
                                accounts.filter { it.isActive && it.currencyCode == receipt.currencyCode && it.type != "personal" }.forEach { account ->
                                    DropdownMenuItem(text = { Text(account.name) }, onClick = { receiptAccount = account; receiptAccountExpanded = false })
                                }
                            }
                        }
                        Text("سيُنشأ قيد إيراد واحد مرتبط بالسند عند التأكيد.", color = TextSoft, fontSize = 10.sp)
                    } else {
                        OutlinedTextField(value = reviewNote, onValueChange = { reviewNote = it }, label = { Text("سبب الرفض (مطلوب)") })
                    }
                    error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
                }
            },
            confirmButton = {
                TextButton(enabled = !busy && (if (reviewConfirm) receiptAccount != null else reviewNote.trim().length >= 2), onClick = {
                    busy = true
                    scope.launch {
                        runCatching { api.reviewPaymentReceipt(session, receipt.id, reviewConfirm, receiptAccount?.id, reviewNote) }
                            .onSuccess {
                                reviewReceipt = null
                                notice = if (reviewConfirm) "تم تأكيد السند وترحيل الإيراد." else "تم رفض السند."
                                refresh()
                            }
                            .onFailure { error = it.message ?: "تعذرت مراجعة السند" }
                        busy = false
                    }
                }) { Text(if (busy) "جارٍ..." else if (reviewConfirm) "تأكيد وترحيل" else "تأكيد الرفض", color = Cyan) }
            },
            dismissButton = { TextButton(onClick = { reviewReceipt = null }) { Text("إلغاء", color = TextSoft) } }
        )
    }

    reversingEntry?.let { entry ->
        AlertDialog(
            onDismissRequest = { if (!busy) reversingEntry = null },
            containerColor = SurfaceDark,
            title = { Text("عكس قيد مالي", color = TextMain, fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(entry.description, color = TextSoft, fontSize = 11.sp)
                    OutlinedTextField(value = reversalReason, onValueChange = { reversalReason = it }, label = { Text("سبب العكس (مطلوب)") }, modifier = Modifier.fillMaxWidth())
                    Text("لن يُحذف القيد الأصلي؛ سيُنشأ قيد عكسي موثق.", color = TextSoft, fontSize = 10.sp)
                    error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
                }
            },
            confirmButton = {
                TextButton(enabled = !busy && reversalReason.trim().length >= 3, onClick = {
                    busy = true
                    scope.launch {
                        runCatching {
                            if (entry.type in listOf("TRANSFER_IN","TRANSFER_OUT")) {
                                api.reverseFinancialTransfer(session, entry.id, reversalReason)
                            } else {
                                api.reverseFinancialEntry(session, entry.id, reversalReason)
                            }
                        }.onSuccess {
                            reversingEntry = null
                            notice = "تم تسجيل القيد العكسي مع حفظ السجل الأصلي."
                            refresh()
                        }.onFailure { error = it.message ?: "تعذر عكس القيد" }
                        busy = false
                    }
                }) { Text(if (busy) "جارٍ..." else "تأكيد العكس", color = Color(0xFFFFB4A8)) }
            },
            dismissButton = { TextButton(onClick = { reversingEntry = null }) { Text("إلغاء", color = TextSoft) } }
        )
    }

    if (showTransfer) AlertDialog(
        onDismissRequest = { if (!busy) showTransfer = false },
        containerColor = SurfaceDark,
        title = { Text("تحويل بين الحسابات", color = TextMain, fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                Box {
                    OutlinedButton(onClick = { transferSourceExpanded = true }, modifier = Modifier.fillMaxWidth()) {
                        Text("من: ${transferSource?.name ?: "اختر الحساب"}", color = TextMain)
                    }
                    DropdownMenu(expanded = transferSourceExpanded, onDismissRequest = { transferSourceExpanded = false }) {
                        accounts.filter { it.isActive }.forEach { account ->
                            DropdownMenuItem(text = { Text(account.name) }, onClick = {
                                transferSource = account
                                if (transferDestination?.id == account.id) transferDestination = accounts.firstOrNull { it.isActive && it.id != account.id }
                                transferSourceExpanded = false
                            })
                        }
                    }
                }
                Box {
                    OutlinedButton(onClick = { transferDestinationExpanded = true }, modifier = Modifier.fillMaxWidth()) {
                        Text("إلى: ${transferDestination?.name ?: "اختر الحساب"}", color = TextMain)
                    }
                    DropdownMenu(expanded = transferDestinationExpanded, onDismissRequest = { transferDestinationExpanded = false }) {
                        accounts.filter { it.isActive && it.id != transferSource?.id }.forEach { account ->
                            DropdownMenuItem(text = { Text(account.name) }, onClick = { transferDestination = account; transferDestinationExpanded = false })
                        }
                    }
                }
                if (transferSource != null && transferDestination != null && transferSource?.currencyCode != transferDestination?.currencyCode) {
                    Text("لا يمكن التحويل بين حسابين بعملتين مختلفتين.", color = Color(0xFFFFA3A3), fontSize = 10.sp)
                }
                OutlinedTextField(value = transferAmount, onValueChange = { transferAmount = it.filter { ch -> ch.isDigit() || ch == '.' || ch == ',' } }, label = { Text("المبلغ") }, singleLine = true)
                OutlinedTextField(value = transferDescription, onValueChange = { transferDescription = it }, label = { Text("البيان") }, singleLine = true)
                Text("يُسجل التحويل بقيدين متقابلين داخل معاملة واحدة.", color = TextSoft, fontSize = 10.sp)
                error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy && transferSource != null && transferDestination != null && transferSource?.id != transferDestination?.id && transferSource?.currencyCode == transferDestination?.currencyCode && transferDescription.trim().length >= 2, onClick = {
                val source = transferSource ?: return@TextButton
                val destination = transferDestination ?: return@TextButton
                val minor = parseMinor(transferAmount, source.currencyCode)
                if (minor == null) { error = "أدخل مبلغاً صحيحاً وموجباً"; return@TextButton }
                busy = true
                scope.launch {
                    runCatching { api.postFinancialTransfer(session, source.id, destination.id, minor, transferDescription, transferRequestId) }
                        .onSuccess { showTransfer = false; notice = "تم تسجيل التحويل بقيدين متوازنين."; refresh() }
                        .onFailure { error = it.message ?: "تعذر تسجيل التحويل" }
                    busy = false
                }
            }) { Text(if (busy) "جارٍ..." else "تنفيذ التحويل", color = Cyan) }
        },
        dismissButton = { TextButton(onClick = { showTransfer = false }) { Text("إلغاء", color = TextSoft) } }
    )

    if (showMaintenance) AlertDialog(
        onDismissRequest = { if (!busy) showMaintenance = false },
        containerColor = SurfaceDark,
        title = { Text("نسبة مخصص الصيانة والتطوير", color = TextMain, fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(value = maintenancePercent, onValueChange = { maintenancePercent = it.filter { ch -> ch.isDigit() || ch == '.' || ch == ',' }.replace(',', '.') }, label = { Text("النسبة المئوية") }, singleLine = true)
                Text("النسبة قابلة للتعديل ولا يُفترض أي مقدار مسبق.", color = TextSoft, fontSize = 10.sp)
                error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy && (maintenancePercent.toBigDecimalOrNull()?.let { it >= java.math.BigDecimal.ZERO && it <= java.math.BigDecimal("100") } == true), onClick = {
                busy = true
                scope.launch {
                    runCatching { api.updateMaintenanceFundPercent(session, networkId, maintenancePercent) }
                        .onSuccess { showMaintenance = false; notice = "تم تحديث نسبة مخصص الصيانة والتطوير." }
                        .onFailure { error = it.message ?: "تعذر تحديث النسبة" }
                    busy = false
                }
            }) { Text(if (busy) "جارٍ..." else "حفظ", color = Cyan) }
        },
        dismissButton = { TextButton(onClick = { showMaintenance = false }) { Text("إلغاء", color = TextSoft) } }
    )

    openingAccount?.let { account ->
        AlertDialog(
            onDismissRequest = { if (!busy) openingAccount = null },
            containerColor = SurfaceDark,
            title = { Text("الرصيد الافتتاحي", color = TextMain, fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(account.name + " • " + account.currencyCode, color = TextSoft, fontSize = 10.sp)
                    OutlinedTextField(value = openingAmount, onValueChange = { openingAmount = it.filter { ch -> ch.isDigit() || ch == '.' || ch == ',' } }, label = { Text("المبلغ") }, singleLine = true)
                    OutlinedTextField(value = openingDescription, onValueChange = { openingDescription = it }, label = { Text("البيان") }, singleLine = true)
                    Text("يمكن تسجيل رصيد افتتاحي واحد فقط لكل حساب. التصحيح لاحقاً يكون بقيد عكسي موثق.", color = TextSoft, fontSize = 10.sp)
                    error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
                }
            },
            confirmButton = {
                TextButton(enabled = !busy && openingDescription.trim().length >= 2, onClick = {
                    val minor = parseMinor(openingAmount, account.currencyCode)
                    if (minor == null) { error = "أدخل مبلغاً صحيحاً وموجباً"; return@TextButton }
                    busy = true
                    scope.launch {
                        runCatching { api.recordOpeningBalance(session, account.id, minor, openingDescription) }
                            .onSuccess { openingAccount = null; notice = "تم تسجيل الرصيد الافتتاحي."; refresh() }
                            .onFailure { error = it.message ?: "تعذر تسجيل الرصيد الافتتاحي" }
                        busy = false
                    }
                }) { Text(if (busy) "جارٍ..." else "تسجيل الرصيد", color = Cyan) }
            },
            dismissButton = { TextButton(onClick = { openingAccount = null }) { Text("إلغاء", color = TextSoft) } }
        )
    }

    if (showAccount) AlertDialog(
        onDismissRequest = { if (!busy) showAccount = false },
        containerColor = SurfaceDark,
        title = { Text("إنشاء حساب مالي", color = TextMain, fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                OutlinedTextField(value = accountName, onValueChange = { accountName = it }, label = { Text("اسم الحساب") }, singleLine = true)
                Box {
                    OutlinedButton(onClick = { typeExpanded = true }, modifier = Modifier.fillMaxWidth()) {
                        Text(when (accountType) { "cashbox" -> "صندوق نقدي"; "bank" -> "حساب بنكي"; "network_fund" -> "صندوق الصيانة والتطوير"; else -> "حساب شخصي" }, color = TextMain)
                    }
                    DropdownMenu(expanded = typeExpanded, onDismissRequest = { typeExpanded = false }) {
                        listOf("cashbox" to "صندوق نقدي", "bank" to "حساب بنكي", "network_fund" to "صندوق الصيانة والتطوير", "personal" to "حساب شخصي").forEach { option ->
                            DropdownMenuItem(text = { Text(option.second) }, onClick = { accountType = option.first; typeExpanded = false; accountOwner = null })
                        }
                    }
                }
                if (accountType == "personal") {
                    Box {
                        OutlinedButton(onClick = { ownerExpanded = true }, modifier = Modifier.fillMaxWidth()) {
                            Text(accountOwner?.fullName ?: "اختر المستخدم مالك الحساب", color = TextMain)
                        }
                        DropdownMenu(expanded = ownerExpanded, onDismissRequest = { ownerExpanded = false }) {
                            members.forEach { member ->
                                DropdownMenuItem(text = { Text(member.fullName + " • " + member.role) }, onClick = { accountOwner = member; ownerExpanded = false })
                            }
                        }
                    }
                }
                error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy && accountName.trim().length in 2..120 && (accountType != "personal" || accountOwner != null), onClick = {
                busy = true
                scope.launch {
                    runCatching { api.createFinancialAccount(session, networkId, accountName, accountType, accountOwner?.userId ?: "") }
                        .onSuccess { showAccount = false; notice = "تم إنشاء الحساب."; refresh() }
                        .onFailure { error = it.message ?: "تعذر إنشاء الحساب" }
                    busy = false
                }
            }) { Text(if (busy) "جارٍ..." else "إنشاء", color = Cyan) }
        },
        dismissButton = { TextButton(onClick = { showAccount = false }) { Text("إلغاء", color = TextSoft) } }
    )

    if (showEntry) AlertDialog(
        onDismissRequest = { if (!busy) showEntry = false },
        containerColor = SurfaceDark,
        title = { Text("تسجيل قيد مالي", color = TextMain, fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                Box {
                    OutlinedButton(onClick = { accountExpanded = true }, modifier = Modifier.fillMaxWidth()) {
                        Text(selectedAccount?.name ?: "اختر الحساب", color = TextMain)
                    }
                    DropdownMenu(expanded = accountExpanded, onDismissRequest = { accountExpanded = false }) {
                        accounts.filter { it.isActive }.forEach { account ->
                            DropdownMenuItem(text = { Text(account.name) }, onClick = {
                                selectedAccount = account
                                entryType = if (account.type == "personal") "PERSONAL_CONTRIBUTION" else "INCOME"
                                accountExpanded = false
                            })
                        }
                    }
                }
                val personal = selectedAccount?.type == "personal"
                Row(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    listOf((if (personal) "PERSONAL_CONTRIBUTION" else "INCOME") to (if (personal) "مساهمة" else "إيراد"),
                        (if (personal) "PERSONAL_WITHDRAWAL" else "EXPENSE") to (if (personal) "سحب" else "مصروف")).forEach { option ->
                        FilterChip(selected = entryType == option.first, onClick = { entryType = option.first }, label = { Text(option.second) })
                    }
                }
                OutlinedTextField(value = amountText, onValueChange = { amountText = it.filter { ch -> ch.isDigit() || ch == '.' || ch == ',' } }, label = { Text("المبلغ") }, singleLine = true)
                Text("العملة: ${selectedAccount?.currencyCode ?: "—"}", color = TextSoft, fontSize = 10.sp)
                OutlinedTextField(value = description, onValueChange = { description = it }, label = { Text("البيان / سبب الحركة") }, singleLine = false)
                error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy && selectedAccount != null && description.trim().length >= 2, onClick = {
                val account = selectedAccount ?: return@TextButton
                val amountMinor = parseMinor(amountText, account.currencyCode)
                if (amountMinor == null) { error = "أدخل مبلغاً صحيحاً وموجباً"; return@TextButton }
                busy = true
                scope.launch {
                    runCatching {
                        api.postFinancialEntry(session, account.id, entryType, amountMinor, description, clientEntryId)
                    }.onSuccess {
                        showEntry = false
                        notice = "تم تسجيل القيد المالي."
                        refresh()
                    }.onFailure { error = it.message ?: "تعذر تسجيل القيد" }
                    busy = false
                }
            }) { Text(if (busy) "جارٍ الحفظ..." else "حفظ القيد", color = Cyan) }
        },
        dismissButton = { TextButton(onClick = { showEntry = false }) { Text("إلغاء", color = TextSoft) } }
    )
}

@Composable
private fun OrderManagementPage(
    modifier: Modifier,
    back: (String) -> Unit,
    session: com.livenet.app.data.LiveNetSession,
    networkId: String
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val auth = remember { com.livenet.app.data.SupabaseAuthRepository(context.applicationContext) }
    val scope = rememberCoroutineScope()
    var filter by remember { mutableStateOf("ALL") }
    var orders by remember { mutableStateOf<List<com.livenet.app.data.LiveNetOrder>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var actionOrder by remember { mutableStateOf<com.livenet.app.data.LiveNetOrder?>(null) }
    var rejectionReason by remember { mutableStateOf("") }
    var busyOrderId by remember { mutableStateOf<String?>(null) }

    fun refresh() {
        loading = true
        error = null
        scope.launch {
            runCatching { auth.fetchNetworkOrders(session, networkId) }
                .onSuccess { orders = it }
                .onFailure { error = it.message ?: "تعذر تحميل الطلبات" }
            loading = false
        }
    }
    LaunchedEffect(networkId) { refresh() }
    LiveNetRealtimeRefresh(networkId) { refresh() }

    val visible = when (filter) {
        "PENDING" -> orders.filter { it.status == "PENDING" }
        "APPROVED" -> orders.filter { it.status == "APPROVED" }
        "REJECTED" -> orders.filter { it.status == "REJECTED" }
        else -> orders
    }
    Column(modifier.background(Deep)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 13.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { back("home") }) { Icon(Icons.Default.ArrowForward, "رجوع", tint = TextMain) }
            Column {
                Text("طلبات البقالات", color = TextMain, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold)
                Text("طلبات محفوظة في قاعدة البيانات السحابية", color = TextSoft, fontSize = 10.sp)
            }
            Spacer(Modifier.weight(1f))
            IconButton(onClick = { refresh() }, enabled = !loading) { Icon(Icons.Default.Refresh, "تحديث", tint = Cyan) }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 13.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            listOf("ALL" to "الكل", "PENDING" to "بانتظار المراجعة", "APPROVED" to "معتمدة", "REJECTED" to "مرفوضة").forEach { (key, label) ->
                FilterChip(selected = filter == key, onClick = { filter = key }, label = { Text(label, fontSize = 9.sp) })
            }
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(15.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            item {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    SmallMetric("قيد المراجعة", orders.count { it.status == "PENDING" }.toString(), Icons.Default.PendingActions, Gold, Modifier.weight(1f))
                    SmallMetric("معتمدة", orders.count { it.status == "APPROVED" }.toString(), Icons.Default.TaskAlt, Green, Modifier.weight(1f))
                }
            }
            if (loading && orders.isEmpty()) item { Box(Modifier.fillMaxWidth().padding(25.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Cyan) } }
            error?.let { message -> item { Text(message, color = Color(0xFFFFA3A3), fontSize = 11.sp) } }
            if (!loading && visible.isEmpty() && error == null) item {
                EmptyState("لا توجد طلبات في هذا التصنيف", "لم يُعثر على طلبات مطابقة في قاعدة البيانات.")
            }
            items(visible.size) { index ->
                val order = visible[index]
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(17.dp)).background(SurfaceDark).padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(order.storeName, color = TextMain, fontSize = 13.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                        val (label, tint) = when (order.status) {
                            "APPROVED" -> "معتمد" to Green
                            "REJECTED" -> "مرفوض" to Color(0xFFFF9999)
                            else -> "بانتظار المراجعة" to Gold
                        }
                        Surface(color = tint.copy(alpha = .13f), shape = RoundedCornerShape(9.dp)) {
                            Text(label, color = tint, fontSize = 9.sp, modifier = Modifier.padding(horizontal = 8.dp, vertical = 5.dp))
                        }
                    }
                    Text(order.description, color = TextMain, fontSize = 12.sp)
                    Text("الكمية: ${order.quantity}  •  رقم الطلب: ${order.id.take(8)}", color = TextSoft, fontSize = 10.sp)
                    if (order.rejectionReason.isNotBlank()) Text("سبب الرفض: ${order.rejectionReason}", color = Color(0xFFFFB0B0), fontSize = 10.sp)
                    if (order.status == "PENDING") {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Button(
                                onClick = {
                                    busyOrderId = order.id
                                    scope.launch {
                                        runCatching { auth.reviewStoreOrder(session, order.id, true, "") }
                                            .onSuccess { refresh() }
                                            .onFailure { error = it.message ?: "تعذر اعتماد الطلب" }
                                        busyOrderId = null
                                    }
                                },
                                enabled = busyOrderId == null,
                                modifier = Modifier.weight(1f),
                                colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF167A5A))
                            ) { Text(if (busyOrderId == order.id) "جارٍ التنفيذ..." else "اعتماد") }
                            OutlinedButton(
                                onClick = { actionOrder = order; rejectionReason = "" },
                                enabled = busyOrderId == null,
                                modifier = Modifier.weight(1f)
                            ) { Text("رفض") }
                        }
                    }
                }
            }
        }
    }
    actionOrder?.let { order ->
        AlertDialog(
            onDismissRequest = { if (busyOrderId == null) actionOrder = null },
            title = { Text("رفض الطلب") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("اكتب سبب الرفض ليُحفظ في سجل الطلب.")
                    OutlinedTextField(
                        value = rejectionReason,
                        onValueChange = { rejectionReason = it },
                        label = { Text("سبب الرفض") },
                        minLines = 2
                    )
                }
            },
            confirmButton = {
                TextButton(
                    enabled = rejectionReason.isNotBlank() && busyOrderId == null,
                    onClick = {
                        busyOrderId = order.id
                        scope.launch {
                            runCatching { auth.reviewStoreOrder(session, order.id, false, rejectionReason.trim()) }
                                .onSuccess { actionOrder = null; refresh() }
                                .onFailure { error = it.message ?: "تعذر رفض الطلب" }
                            busyOrderId = null
                        }
                    }
                ) { Text("تأكيد الرفض") }
            },
            dismissButton = { TextButton(onClick = { actionOrder = null }) { Text("إلغاء") } }
        )
    }
}

@Composable
private fun StorePortalPage(
    modifier: Modifier,
    session: com.livenet.app.data.LiveNetSession,
    storeId: String,
    storeName: String,
    networkId: String,
    currencyCode: String,
    auth: com.livenet.app.data.SupabaseAuthRepository,
    onSignOut: () -> Unit
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val database = remember { com.livenet.app.data.LiveNetLocalDatabase(context.applicationContext) }
    val scope = rememberCoroutineScope()
    var orders by remember { mutableStateOf<List<com.livenet.app.data.LiveNetOrder>>(emptyList()) }
    var stock by remember { mutableStateOf<List<com.livenet.app.data.LiveNetStoreCardStock>>(emptyList()) }
    var receipts by remember { mutableStateOf<List<com.livenet.app.data.LiveNetPaymentReceipt>>(emptyList()) }
    var showSale by remember { mutableStateOf(false) }
    var saleProduct by remember { mutableStateOf<com.livenet.app.data.LiveNetStoreCardStock?>(null) }
    var saleQuantity by remember { mutableStateOf("1") }
    var saleRequestId by remember { mutableStateOf(java.util.UUID.randomUUID().toString()) }
    var showReceipt by remember { mutableStateOf(false) }
    var receiptNumber by remember { mutableStateOf("") }
    var receiptAmount by remember { mutableStateOf("") }
    var paymentMethod by remember { mutableStateOf("CASH") }
    var transferReference by remember { mutableStateOf("") }
    var receiptNote by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(true) }
    var sending by remember { mutableStateOf(false) }
    var showCreate by remember { mutableStateOf(false) }
    var description by remember { mutableStateOf("") }
    var quantity by remember { mutableStateOf("1") }
    var error by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }

    fun refresh() {
        scope.launch {
            loading = true
            runCatching {
                orders = auth.fetchStoreOrders(session, storeId)
                stock = auth.fetchStoreCardStock(session, storeId)
                receipts = auth.fetchStorePaymentReceipts(session, storeId)
                error = null
            }.onFailure { error = it.message ?: "تعذر تحميل بيانات البقالة" }
            loading = false
        }
    }
    LaunchedEffect(storeId) {
        database.cacheStore(storeId, storeName, System.currentTimeMillis())
        refresh()
        schedulePeriodicSync(context.applicationContext, networkId)
    }
    LiveNetRealtimeRefresh(networkId) { refresh() }
    DisposableEffect(database) { onDispose { database.close() } }

    Column(modifier.background(Deep).padding(16.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("LIVE NET  •  بوابة البقالة", color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                Text(storeName, color = TextMain, fontSize = 21.sp, fontWeight = FontWeight.ExtraBold)
                Text("إدارة طلباتك ومتابعة حالتها", color = TextSoft, fontSize = 11.sp)
            }
            IconButton(onClick = onSignOut) { Icon(Icons.Default.Logout, "تسجيل الخروج", tint = TextSoft) }
        }
        Spacer(Modifier.height(16.dp))
        Button(
            onClick = { description = ""; quantity = "1"; error = null; notice = null; showCreate = true },
            modifier = Modifier.fillMaxWidth().height(48.dp),
            colors = ButtonDefaults.buttonColors(containerColor = Blue),
            shape = RoundedCornerShape(14.dp)
        ) {
            Icon(Icons.Default.AddShoppingCart, null)
            Spacer(Modifier.width(8.dp))
            Text("إنشاء طلب جديد", fontWeight = FontWeight.Bold)
        }
        Row(Modifier.fillMaxWidth().padding(top = 9.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { saleProduct = stock.firstOrNull { it.quantityAvailable > 0 }; saleQuantity = "1"; saleRequestId = java.util.UUID.randomUUID().toString(); showSale = true; error = null }, enabled = stock.any { it.quantityAvailable > 0 }, modifier = Modifier.weight(1f)) {
                Icon(Icons.Default.Sell, null); Spacer(Modifier.width(4.dp)); Text("تسجيل بيع")
            }
            OutlinedButton(onClick = { receiptNumber = ""; receiptAmount = ""; paymentMethod = "CASH"; transferReference = ""; receiptNote = ""; showReceipt = true; error = null }, modifier = Modifier.weight(1f)) {
                Icon(Icons.Default.ReceiptLong, null); Spacer(Modifier.width(4.dp)); Text("سند قبض")
            }
        }
        Text("مخزون الكروت", color = TextMain, fontSize = 14.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 14.dp, bottom = 6.dp))
        if (stock.isEmpty()) Text("لا يوجد رصيد كروت مسلّم لهذه البقالة.", color = TextSoft, fontSize = 10.sp)
        else stock.forEach { item ->
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(SurfaceDark).padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(item.productName, color = TextMain, fontSize = 11.sp, modifier = Modifier.weight(1f))
                Text("المتاح: ${item.quantityAvailable}", color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
            }
        }
        Text("سندات القبض", color = TextMain, fontSize = 14.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 12.dp, bottom = 5.dp))
        if (receipts.isEmpty()) Text("لا توجد سندات قبض حتى الآن.", color = TextSoft, fontSize = 10.sp)
        else receipts.take(3).forEach { receipt ->
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(SurfaceDark).padding(9.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("سند ${receipt.receiptNumber}", color = TextMain, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                    Text(if (receipt.method == "CASH") "نقدي" else "تحويل بنكي" + if (receipt.transferReference.isNotBlank()) " • " + receipt.transferReference else "", color = TextSoft, fontSize = 9.sp)
                }
                Text(when (receipt.status) { "CONFIRMED" -> "مؤكد"; "REJECTED" -> "مرفوض"; else -> "بانتظار التأكيد" }, color = when (receipt.status) { "CONFIRMED" -> Green; "REJECTED" -> Color(0xFFFF9B9B); else -> Gold }, fontSize = 9.sp)
            }
        }
        notice?.let { Text(it, color = Green, fontSize = 11.sp, modifier = Modifier.padding(top = 9.dp)) }
        error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 11.sp, modifier = Modifier.padding(top = 9.dp)) }
        Row(Modifier.fillMaxWidth().padding(top = 18.dp, bottom = 9.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("سجل الطلبات", color = TextMain, fontSize = 15.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            IconButton(onClick = { refresh() }) { Icon(Icons.Default.Refresh, "تحديث", tint = Cyan) }
        }
        when {
            loading && orders.isEmpty() -> Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Cyan) }
            orders.isEmpty() -> Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) { EmptyState("لا توجد طلبات حتى الآن", "أنشئ طلبك الأول من الزر أعلاه.") }
            else -> LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                items(orders.size) { index ->
                    val order = orders[index]
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(15.dp)).background(SurfaceDark).padding(13.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(order.description, color = TextMain, fontSize = 13.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                            val (label, tint) = when (order.status) {
                                "APPROVED" -> "معتمد" to Green
                                "REJECTED" -> "مرفوض" to Color(0xFFFF9B9B)
                                else -> "قيد المراجعة" to Gold
                            }
                            Text(label, color = tint, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                        }
                        Text("الكمية: ${order.quantity}", color = TextSoft, fontSize = 11.sp, modifier = Modifier.padding(top = 5.dp))
                        if (order.rejectionReason.isNotBlank()) Text("سبب الرفض: ${order.rejectionReason}", color = Color(0xFFFFB0B0), fontSize = 10.sp, modifier = Modifier.padding(top = 4.dp))
                    }
                }
            }
        }
    }
    if (showSale) AlertDialog(
        onDismissRequest = { if (!sending) showSale = false }, containerColor = SurfaceDark,
        title = { Text("تسجيل بيع كروت", color = TextMain, fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                stock.forEach { item ->
                    FilterChip(selected = saleProduct?.productId == item.productId, onClick = { saleProduct = item }, label = { Text("${item.productName} • متاح ${item.quantityAvailable}") })
                }
                OutlinedTextField(value = saleQuantity, onValueChange = { saleQuantity = it.filter(Char::isDigit) }, label = { Text("الكمية") }, singleLine = true)
                Text("سيتم احتساب سعر الوحدة بالقيمة الاسمية للمنتج.", color = TextSoft, fontSize = 10.sp)
                error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
            }
        },
        confirmButton = { TextButton(enabled = !sending && saleProduct != null && (saleQuantity.toIntOrNull() ?: 0) > 0, onClick = {
            val item = saleProduct ?: return@TextButton
            val count = saleQuantity.toIntOrNull() ?: 0
            if (count > item.quantityAvailable) { error = "الكمية أكبر من الرصيد المتاح"; return@TextButton }
            sending = true
            scope.launch {
                runCatching { auth.recordStoreCardSale(session, storeId, item.productId, count, item.denominationMinor, saleRequestId) }
                    .onSuccess { showSale = false; notice = "تم تسجيل البيع وخصم الكمية من مخزون البقالة."; refresh() }
                    .onFailure { error = it.message ?: "تعذر تسجيل البيع" }
                sending = false
            }
        }) { Text(if (sending) "جارٍ..." else "تسجيل البيع", color = Cyan) } },
        dismissButton = { TextButton(onClick = { showSale = false }) { Text("إلغاء", color = TextSoft) } }
    )

    if (showReceipt) AlertDialog(
        onDismissRequest = { if (!sending) showReceipt = false }, containerColor = SurfaceDark,
        title = { Text("إرسال سند قبض", color = TextMain, fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(value = receiptNumber, onValueChange = { receiptNumber = it }, label = { Text("رقم السند") }, singleLine = true)
                OutlinedTextField(value = receiptAmount, onValueChange = { receiptAmount = it.filter { ch -> ch.isDigit() || ch == '.' || ch == ',' } }, label = { Text("المبلغ") }, singleLine = true)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(selected = paymentMethod == "CASH", onClick = { paymentMethod = "CASH" }, label = { Text("نقدي") })
                    FilterChip(selected = paymentMethod == "BANK_TRANSFER", onClick = { paymentMethod = "BANK_TRANSFER" }, label = { Text("تحويل بنكي") })
                }
                if (paymentMethod == "BANK_TRANSFER") OutlinedTextField(value = transferReference, onValueChange = { transferReference = it }, label = { Text("مرجع التحويل (مطلوب)") }, singleLine = true)
                OutlinedTextField(value = receiptNote, onValueChange = { receiptNote = it }, label = { Text("ملاحظة (اختياري)") })
                Text("يظل السند بانتظار مراجعة الإدارة قبل تسجيله كإيراد.", color = TextSoft, fontSize = 10.sp)
                error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
            }
        },
        confirmButton = { TextButton(enabled = !sending && receiptNumber.trim().length >= 2 && (paymentMethod == "CASH" || transferReference.isNotBlank()), onClick = {
            val code = currencyCode
            val digits = when (code) { "JPY","KRW","CLP","VND","ISK","UGX","XAF","XOF" -> 0; "KWD","BHD","OMR","JOD","TND","LYD","IQD" -> 3; else -> 2 }
            val minor = runCatching { java.math.BigDecimal(receiptAmount.trim().replace(',', '.')).movePointRight(digits).setScale(0, java.math.RoundingMode.UNNECESSARY).longValueExact().takeIf { it > 0 } }.getOrNull()
            if (minor == null) { error = "أدخل مبلغاً صحيحاً وموجباً"; return@TextButton }
            sending = true
            scope.launch {
                runCatching { auth.submitPaymentReceipt(session, storeId, receiptNumber, minor, paymentMethod, transferReference, receiptNote) }
                    .onSuccess { showReceipt = false; notice = "تم إرسال السند إلى الإدارة للمراجعة."; refresh() }
                    .onFailure { error = it.message ?: "تعذر إرسال السند" }
                sending = false
            }
        }) { Text(if (sending) "جارٍ..." else "إرسال السند", color = Cyan) } },
        dismissButton = { TextButton(onClick = { showReceipt = false }) { Text("إلغاء", color = TextSoft) } }
    )

    if (showCreate) AlertDialog(
        onDismissRequest = { if (!sending) showCreate = false },
        containerColor = SurfaceDark,
        title = { Text("طلب جديد", color = TextMain, fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(value = description, onValueChange = { description = it; error = null }, label = { Text("وصف الطلب") }, singleLine = false)
                OutlinedTextField(value = quantity, onValueChange = { quantity = it.filter(Char::isDigit).take(6); error = null }, label = { Text("الكمية") }, singleLine = true)
                Text("لا يتم احتساب قيمة مالية في هذه المرحلة.", color = TextSoft, fontSize = 10.sp)
                error?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 11.sp) }
            }
        },
        confirmButton = {
            TextButton(enabled = !sending && description.isNotBlank() && (quantity.toIntOrNull() ?: 0) > 0, onClick = {
                sending = true
                scope.launch {
                    runCatching {
                        database.createOrder(storeId, description.trim(), quantity.toInt(), 0L, System.currentTimeMillis())
                        scheduleImmediateSync(context.applicationContext, networkId)
                    }.onSuccess {
                        showCreate = false
                        notice = "تم حفظ الطلب وسيُرسل تلقائياً عند توفر الاتصال."
                        refresh()
                    }.onFailure { error = it.message ?: "تعذر حفظ الطلب" }
                    sending = false
                }
            }) { Text(if (sending) "جارٍ الحفظ..." else "إرسال الطلب", color = Cyan) }
        },
        dismissButton = { TextButton(enabled = !sending, onClick = { showCreate = false }) { Text("إلغاء", color = TextSoft) } }
    )
}

@Composable
private fun StoreManagementPage(modifier: Modifier, back: (String) -> Unit, networkId: String, session: com.livenet.app.data.LiveNetSession) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val database = remember { com.livenet.app.data.LiveNetLocalDatabase(context.applicationContext) }
    // State initializers must remain pure: writing another Compose state from
    // inside remember during composition can invalidate the active composition.
    var localDatabaseError by remember { mutableStateOf<String?>(null) }
    var stores by remember { mutableStateOf(emptyList<com.livenet.app.data.LiveNetLocalDatabase.StoreSummary>()) }
    var showAdd by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    var contactName by remember { mutableStateOf("") }
    var phone by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var pendingCount by remember { mutableIntStateOf(0) }
    var cloudLoading by remember { mutableStateOf(true) }
    var applications by remember { mutableStateOf<List<com.livenet.app.data.LiveNetStoreApplication>>(emptyList()) }
    var reviewingId by remember { mutableStateOf<String?>(null) }
    var rejectingApplication by remember { mutableStateOf<com.livenet.app.data.LiveNetStoreApplication?>(null) }
    var rejectionReason by remember { mutableStateOf("") }
    var applicationError by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val api = remember { com.livenet.app.data.SupabaseAuthRepository(context.applicationContext) }

    LaunchedEffect(database) {
        runCatching {
            stores = database.listActiveStores()
            pendingCount = database.pendingSyncCount()
        }.onFailure {
            localDatabaseError = it.message ?: "تعذر تهيئة قاعدة بيانات البقالات المحلية"
        }
    }

    fun refresh() {
        scope.launch {
            cloudLoading = true
            runCatching { api.fetchNetworkStores(session, networkId) }
                .onSuccess { remote ->
                    remote.forEach { store ->
                        database.upsertStoreFromServer(store.id, store.name, store.contactName, store.phone, store.archived, System.currentTimeMillis())
                    }
                    stores = database.listActiveStores()
                    localDatabaseError = null
                }
                .onFailure {
                    error = it.message ?: "تعذر تحديث البقالات من الخادم"
                    localDatabaseError = it.message ?: "تعذر الوصول إلى قاعدة بيانات البقالات المحلية"
                }
            runCatching { api.fetchNetworkStoreApplications(session, networkId) }
                .onSuccess { applications = it }
                .onFailure { applicationError = it.message ?: "تعذر تحميل طلبات الانضمام" }
            cloudLoading = false
        }
    }
    LaunchedEffect(networkId, session.userId) { refresh() }
    LiveNetRealtimeRefresh(networkId) { refresh() }

    DisposableEffect(database) { onDispose { database.close() } }

    Column(modifier.background(Deep)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 13.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { back("home") }) { Icon(Icons.Default.ArrowForward, "رجوع", tint = TextMain) }
            Text("إدارة البقالات", color = TextMain, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold)
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(17.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Brush.linearGradient(listOf(Color(0xFF1D5BA5), Deep2))).padding(19.dp)) {
                    Text("LIVE NET  •  إدارة نقاط البيع", color = Cyan, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.height(8.dp))
                    Text("البقالات المسجلة", color = Color.White, fontSize = 21.sp, fontWeight = FontWeight.ExtraBold)
                    Text("قاعدة بيانات محلية موحدة مع سجل انتظار المزامنة", color = TextSoft, fontSize = 11.sp)
                }
            }
            localDatabaseError?.let { message ->
                item {
                    Column(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp))
                            .background(Color(0xFF4A252B)).padding(12.dp)
                    ) {
                        Text("تنبيه قاعدة البيانات المحلية", color = Color(0xFFFFC2C2), fontWeight = FontWeight.Bold, fontSize = 11.sp)
                        Text(message, color = Color(0xFFFFDADA), fontSize = 10.sp)
                        Text("لم يتم حذف أي بيانات. أعد المحاولة بعد التحقق من حالة التخزين.", color = TextSoft, fontSize = 9.sp)
                    }
                }
            }
            item {
                SectionTitle("طلبات الانضمام", "طلبات البقالات الجديدة بانتظار اعتماد الإدارة")
            }
            applicationError?.let { message ->
                item { Text(message, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
            }
            if (applications.isEmpty()) {
                item { EmptyState("لا توجد طلبات انضمام معلّقة", "ستظهر هنا طلبات البقالات الجديدة.") }
            } else items(applications.size) { index ->
                val application = applications[index]
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(SurfaceDark).padding(13.dp)) {
                    Text(application.storeName, color = TextMain, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                    Text("المسؤول: ${application.contactName.ifBlank { "غير محدد" }}", color = TextSoft, fontSize = 10.sp)
                    Text("التواصل: ${application.phone.ifBlank { "غير محدد" }}", color = TextSoft, fontSize = 10.sp)
                    Row(Modifier.fillMaxWidth().padding(top = 9.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(
                            onClick = {
                                reviewingId = application.id
                                scope.launch {
                                    runCatching { api.reviewStoreApplication(session, application.id, true, "") }
                                        .onSuccess {
                                            applications = api.fetchNetworkStoreApplications(session, networkId)
                                            api.fetchNetworkStores(session, networkId).forEach { store ->
                                                database.upsertStoreFromServer(store.id, store.name, store.contactName, store.phone, store.archived, System.currentTimeMillis())
                                            }
                                            stores = database.listActiveStores()
                                        }
                                        .onFailure { applicationError = it.message ?: "تعذر اعتماد الطلب" }
                                    reviewingId = null
                                }
                            },
                            enabled = reviewingId == null,
                            colors = ButtonDefaults.buttonColors(containerColor = Green),
                            modifier = Modifier.weight(1f)
                        ) { Text(if (reviewingId == application.id) "جارٍ..." else "اعتماد", color = Deep) }
                        OutlinedButton(
                            onClick = { rejectingApplication = application; rejectionReason = ""; applicationError = null },
                            enabled = reviewingId == null,
                            modifier = Modifier.weight(1f)
                        ) { Text("رفض", color = Color(0xFFFFA3A3)) }
                    }
                }
            }
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("قائمة البقالات", color = TextMain, fontWeight = FontWeight.Bold, fontSize = 15.sp)
                        Text("العدد النشط: ${stores.size}", color = TextSoft, fontSize = 10.sp)
                        if (cloudLoading) Text("جارٍ تحديث البيانات السحابية...", color = Cyan, fontSize = 9.sp)
                    }
                    Button(onClick = { name = ""; contactName = ""; phone = ""; error = null; showAdd = true }, colors = ButtonDefaults.buttonColors(containerColor = Blue), shape = RoundedCornerShape(13.dp)) {
                        Icon(Icons.Default.Add, null, modifier = Modifier.size(17.dp))
                        Spacer(Modifier.width(5.dp))
                        Text("إضافة بقالة")
                    }
                }
            }
            if (stores.isEmpty()) item { EmptyState("لم تتم إضافة بقالات بعد", "استخدم زر إضافة بقالة لتسجيل أول نقطة بيع.") }
            else items(stores.size) { index ->
                val store = stores[index]
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(17.dp)).background(SurfaceDark).padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(42.dp).clip(RoundedCornerShape(12.dp)).background(Color(0xFF1A4776)), contentAlignment = Alignment.Center) { Icon(Icons.Default.Storefront, null, tint = Cyan) }
                    Spacer(Modifier.width(11.dp))
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(store.name, color = TextMain, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                        Text(if (store.phone.isBlank()) "لا يوجد رقم اتصال" else store.phone, color = TextSoft, fontSize = 10.sp)
                    }
                    IconButton(onClick = {
                        if (database.archiveStore(store.id, System.currentTimeMillis())) {
                            stores = database.listActiveStores()
                            pendingCount = database.pendingSyncCount()
                            scheduleImmediateSync(context.applicationContext, networkId)
                        }
                    }) { Icon(Icons.Default.Archive, "أرشفة البقالة", tint = Gold) }
                }
            }
            item {
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Color(0xFF103B3A)).padding(12.dp)) {
                    Text("حفظ محلي آمن", color = Color(0xFFB9F0DF), fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    Text("عمليات بانتظار المزامنة: $pendingCount", color = Color(0xFFB9F0DF), fontSize = 10.sp)
                    Text("تُحفظ التغييرات محلياً وتُرسل تلقائياً إلى الخادم عند توفر الاتصال. قد تبقى بعض العمليات معلّقة حتى اكتمال ربط صلاحيات الخادم.", color = TextSoft, fontSize = 10.sp)
                }
            }
        }
    }
    rejectingApplication?.let { application ->
        AlertDialog(
            onDismissRequest = { if (reviewingId == null) rejectingApplication = null },
            containerColor = SurfaceDark,
            title = { Text("رفض طلب البقالة", color = TextMain, fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                    Text(application.storeName, color = TextSoft, fontSize = 11.sp)
                    OutlinedTextField(
                        value = rejectionReason,
                        onValueChange = { rejectionReason = it },
                        label = { Text("سبب الرفض (مطلوب)") },
                        modifier = Modifier.fillMaxWidth()
                    )
                    applicationError?.let { Text(it, color = Color(0xFFFFA3A3), fontSize = 10.sp) }
                }
            },
            confirmButton = {
                TextButton(
                    enabled = rejectionReason.isNotBlank() && reviewingId == null,
                    onClick = {
                        reviewingId = application.id
                        scope.launch {
                            runCatching { api.reviewStoreApplication(session, application.id, false, rejectionReason.trim()) }
                                .onSuccess {
                                    applications = api.fetchNetworkStoreApplications(session, networkId)
                                    rejectingApplication = null
                                }
                                .onFailure { applicationError = it.message ?: "تعذر رفض الطلب" }
                            reviewingId = null
                        }
                    }
                ) { Text("تأكيد الرفض", color = Color(0xFFFFA3A3)) }
            },
            dismissButton = { TextButton(onClick = { rejectingApplication = null }) { Text("إلغاء", color = TextSoft) } }
        )
    }
    if (showAdd) AlertDialog(
        onDismissRequest = { showAdd = false }, containerColor = SurfaceDark,
        title = { Text("إضافة بقالة", color = TextMain, fontWeight = FontWeight.Bold) },
        text = { Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            OutlinedTextField(value = name, onValueChange = { name = it; error = null }, label = { Text("اسم البقالة") }, singleLine = true)
            OutlinedTextField(value = contactName, onValueChange = { contactName = it }, label = { Text("اسم المسؤول (اختياري)") }, singleLine = true)
            OutlinedTextField(value = phone, onValueChange = { phone = it }, label = { Text("رقم التواصل (اختياري)") }, singleLine = true)
            error?.let { Text(it, color = Color(0xFFFF9A9A), fontSize = 11.sp) }
        } },
        confirmButton = { TextButton(onClick = {
            if (name.isBlank()) {
                error = "يرجى إدخال اسم البقالة"
            } else {
                runCatching {
                    database.createStore(name, contactName, phone, System.currentTimeMillis())
                }.onSuccess {
                    stores = database.listActiveStores()
                    pendingCount = database.pendingSyncCount()
                    showAdd = false
                    scheduleImmediateSync(context.applicationContext, networkId)
                }.onFailure { error = it.message ?: "تعذر حفظ البقالة" }
            }
        }) { Text("حفظ", color = Cyan) } },
        dismissButton = { TextButton(onClick = { showAdd = false }) { Text("إلغاء", color = TextSoft) } }
    )
}

@Composable
private fun DataSummaryRow(title: String, value: String, note: String, icon: ImageVector) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Brush.linearGradient(listOf(Color(0xFF174A7F), SurfaceDark))).padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(43.dp).clip(RoundedCornerShape(13.dp)).background(Color(0xFF2465A4)), contentAlignment = Alignment.Center) { Icon(icon, null, tint = Cyan) }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(title, color = TextSoft, fontSize = 11.sp)
            Text(value, color = Color.White, fontSize = 25.sp, fontWeight = FontWeight.ExtraBold)
            Text(note, color = TextSoft, fontSize = 9.sp)
        }
    }
}

@Composable
private fun EmptyState(title: String, note: String) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(SurfaceDark).padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(Icons.Default.Inbox, null, tint = Color(0xFF7895B5), modifier = Modifier.size(29.dp))
        Spacer(Modifier.height(9.dp))
        Text(title, color = TextMain, fontWeight = FontWeight.Bold, fontSize = 12.sp)
        Spacer(Modifier.height(4.dp))
        Text(note, color = TextSoft, fontSize = 10.sp)
    }
}

@Composable
private fun ModuleRow(title: String, subtitle: String, icon: ImageVector, click: () -> Unit) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(17.dp)).background(SurfaceDark).clickable(onClick = click).padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(42.dp).clip(RoundedCornerShape(12.dp)).background(Color(0xFF1A4776)), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = Cyan)
        }
        Spacer(Modifier.width(11.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, color = TextMain, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            Text(subtitle, color = TextSoft, fontSize = 9.sp)
        }
        Icon(Icons.Default.ChevronLeft, null, tint = TextSoft)
    }
}
