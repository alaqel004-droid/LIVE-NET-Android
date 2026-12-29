package com.livenet.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccountBalanceWallet
import androidx.compose.material.icons.filled.Analytics
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material.icons.filled.Devices
import androidx.compose.material.icons.filled.Inventory2
import androidx.compose.material.icons.filled.PointOfSale
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Storefront
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

private val Navy = Color(0xFF071A35)
private val Blue = Color(0xFF1457A6)
private val Cyan = Color(0xFF38C5E8)
private val Gold = Color(0xFFE7B85C)
private val Canvas = Color(0xFFF3F6FA)
private val Ink = Color(0xFF172B45)
private val Muted = Color(0xFF718096)

private data class AppDestination(val key: String, val title: String, val icon: ImageVector)

private val bottomDestinations = listOf(
    AppDestination("home", "الرئيسية", Icons.Default.Analytics),
    AppDestination("stores", "البقالات", Icons.Default.Storefront),
    AppDestination("finance", "المالية", Icons.Default.AccountBalanceWallet),
    AppDestination("more", "المزيد", Icons.Default.Inventory2)
)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { LiveNetApp() }
    }
}

@Composable
fun LiveNetApp() {
    var currentPage by remember { mutableStateOf("home") }
    val isMainPage = bottomDestinations.any { it.key == currentPage }

    MaterialTheme(
        colorScheme = lightColorScheme(
            primary = Blue,
            secondary = Cyan,
            background = Canvas,
            surface = Color.White,
            onSurface = Ink
        )
    ) {
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
            Scaffold(
                containerColor = Canvas,
                bottomBar = {
                    NavigationBar(containerColor = Color.White) {
                        bottomDestinations.forEach { destination ->
                            NavigationBarItem(
                                selected = currentPage == destination.key ||
                                    (!isMainPage && destination.key == parentTab(currentPage)),
                                onClick = { currentPage = destination.key },
                                icon = { Icon(destination.icon, contentDescription = destination.title) },
                                label = { Text(destination.title) }
                            )
                        }
                    }
                }
            ) { padding ->
                if (currentPage == "home") {
                    HomePage(
                        modifier = Modifier.fillMaxSize().padding(padding),
                        onNavigate = { currentPage = it }
                    )
                } else {
                    ModulePage(
                        page = currentPage,
                        modifier = Modifier.fillMaxSize().padding(padding),
                        onBack = { currentPage = parentTab(currentPage) },
                        onNavigate = { currentPage = it }
                    )
                }
            }
        }
    }
}

private fun parentTab(page: String): String = when (page) {
    "cards", "orders" -> "stores"
    "devices", "reports", "settings" -> "more"
    else -> "home"
}

@Composable
private fun HomePage(modifier: Modifier = Modifier, onNavigate: (String) -> Unit) {
    LazyColumn(
        modifier = modifier,
        contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 18.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        item { Header() }
        item { FinanceCard(onNavigate) }
        item {
            Text("الوصول السريع", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = Ink)
            Spacer(Modifier.height(10.dp))
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    QuickAction("مبيعات الكروت", Icons.Default.PointOfSale, Modifier.weight(1f)) { onNavigate("cards") }
                    QuickAction("طلبات البقالات", Icons.Default.Storefront, Modifier.weight(1f)) { onNavigate("orders") }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    QuickAction("الحسابات والصناديق", Icons.Default.AccountBalanceWallet, Modifier.weight(1f)) { onNavigate("finance") }
                    QuickAction("الأجهزة والشبكة", Icons.Default.Devices, Modifier.weight(1f)) { onNavigate("devices") }
                }
            }
        }
        item { RecentActivity() }
        item {
            Text(
                "البيانات المالية والعمليات ستظهر بعد ربط قاعدة البيانات وإدخال بيانات فعلية.",
                color = Muted,
                fontSize = 11.sp
            )
        }
    }
}

@Composable
private fun Header() {
    Row(
        modifier = Modifier.fillMaxWidth().background(Navy, RoundedCornerShape(24.dp)).padding(18.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(
            modifier = Modifier.size(52.dp).background(
                Brush.linearGradient(listOf(Cyan, Blue)), RoundedCornerShape(17.dp)
            ),
            contentAlignment = Alignment.Center
        ) {
            Icon(Icons.Default.Wifi, contentDescription = "LIVE NET", tint = Color.White, modifier = Modifier.size(31.dp))
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text("LIVE NET", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.ExtraBold, letterSpacing = 1.sp)
            Text("تقنيات ذكية .. لشبكة أقوى", color = Color(0xFFB8D7EA), fontSize = 11.sp)
        }
        Surface(color = Color(0x332FC4E8), shape = RoundedCornerShape(12.dp)) {
            Text("5G", color = Cyan, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp))
        }
    }
}

@Composable
private fun FinanceCard(onNavigate: (String) -> Unit) {
    Card(
        modifier = Modifier.fillMaxWidth().clickable { onNavigate("finance") },
        shape = RoundedCornerShape(22.dp),
        colors = CardDefaults.cardColors(containerColor = Color.Transparent)
    ) {
        Column(modifier = Modifier.background(Brush.linearGradient(listOf(Blue, Navy))).padding(20.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("الملخص المالي", color = Color.White.copy(alpha = .85f), modifier = Modifier.weight(1f))
                Icon(Icons.Default.AccountBalanceWallet, null, tint = Gold)
            }
            Spacer(Modifier.height(12.dp))
            Text("إجمالي الرصيد", color = Color(0xFFB9D4EE), fontSize = 12.sp)
            Text("—", color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.Bold)
            Text("اضغط لفتح الحسابات المالية", color = Color(0xFFB9D4EE), fontSize = 11.sp)
            Spacer(Modifier.height(18.dp))
            HorizontalDivider(color = Color.White.copy(alpha = .18f))
            Spacer(Modifier.height(14.dp))
            Row {
                FinanceMetric("الإيرادات", "—", Modifier.weight(1f))
                FinanceMetric("المصروفات", "—", Modifier.weight(1f))
                FinanceMetric("الصافي", "—", Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun FinanceMetric(label: String, value: String, modifier: Modifier) {
    Column(modifier) {
        Text(label, color = Color(0xFFB9D4EE), fontSize = 11.sp)
        Text(value, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp)
    }
}

@Composable
private fun QuickAction(title: String, icon: ImageVector, modifier: Modifier, onClick: () -> Unit) {
    Card(
        modifier = modifier.height(104.dp).clickable(onClick = onClick),
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.cardColors(containerColor = Color.White)
    ) {
        Column(Modifier.fillMaxSize().padding(14.dp), verticalArrangement = Arrangement.SpaceBetween) {
            Icon(icon, contentDescription = null, tint = Blue, modifier = Modifier.size(25.dp))
            Text(title, color = Ink, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        }
    }
}

@Composable
private fun RecentActivity() {
    Card(shape = RoundedCornerShape(20.dp), colors = CardDefaults.cardColors(containerColor = Color.White)) {
        Column(Modifier.fillMaxWidth().padding(18.dp)) {
            Text("آخر العمليات", color = Ink, fontWeight = FontWeight.Bold, fontSize = 17.sp)
            Spacer(Modifier.height(14.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Surface(color = Color(0xFFEAF4FF), shape = RoundedCornerShape(12.dp)) {
                    Icon(Icons.Default.PointOfSale, null, tint = Blue, modifier = Modifier.padding(10.dp))
                }
                Spacer(Modifier.width(12.dp))
                Column {
                    Text("لا توجد عمليات مسجلة", color = Ink, fontWeight = FontWeight.Medium)
                    Text("سيظهر سجل الحركة بعد تفعيل قاعدة البيانات", color = Muted, fontSize = 11.sp)
                }
            }
        }
    }
}

@Composable
private fun ModulePage(
    page: String,
    modifier: Modifier = Modifier,
    onBack: () -> Unit,
    onNavigate: (String) -> Unit
) {
    val destination = when (page) {
        "stores" -> AppDestination("stores", "إدارة البقالات", Icons.Default.Storefront)
        "cards" -> AppDestination("cards", "مبيعات الكروت", Icons.Default.PointOfSale)
        "orders" -> AppDestination("orders", "طلبات البقالات", Icons.Default.Storefront)
        "finance" -> AppDestination("finance", "الحسابات والصناديق", Icons.Default.AccountBalanceWallet)
        "devices" -> AppDestination("devices", "الأجهزة والشبكة", Icons.Default.Devices)
        "reports" -> AppDestination("reports", "التقارير", Icons.Default.Analytics)
        "settings" -> AppDestination("settings", "الإعدادات", Icons.Default.Settings)
        else -> AppDestination("more", "المزيد", Icons.Default.Inventory2)
    }
    Column(modifier.background(Canvas)) {
        Row(
            modifier = Modifier.fillMaxWidth().background(Color.White).padding(horizontal = 18.dp, vertical = 16.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowBack, contentDescription = "رجوع", tint = Ink) }
            Spacer(Modifier.width(8.dp))
            Text(destination.title, color = Ink, fontSize = 19.sp, fontWeight = FontWeight.Bold)
        }
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(18.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            item {
                Card(shape = RoundedCornerShape(20.dp), colors = CardDefaults.cardColors(containerColor = Color.White)) {
                    Column(Modifier.fillMaxWidth().padding(20.dp)) {
                        Icon(destination.icon, contentDescription = null, tint = Blue, modifier = Modifier.size(32.dp))
                        Spacer(Modifier.height(12.dp))
                        Text(destination.title, color = Ink, fontWeight = FontWeight.Bold, fontSize = 18.sp)
                        Spacer(Modifier.height(6.dp))
                        Text("هذه الوحدة جاهزة لاستكمال وظائفها وربطها بالبيانات السحابية.", color = Muted, fontSize = 13.sp)
                        Spacer(Modifier.height(14.dp))
                        Text("لا توجد بيانات فعلية معروضة حالياً.", color = Blue, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
            when (page) {
                "stores" -> {
                    item { ModuleLink("طلبات البقالات", "مراجعة الطلبات واعتمادها أو رفضها", Icons.Default.Storefront) { onNavigate("orders") } }
                    item { ModuleLink("مبيعات الكروت", "متابعة عمليات بيع الكروت للبقالات", Icons.Default.PointOfSale) { onNavigate("cards") } }
                }
                "more" -> {
                    item { ModuleLink("الأجهزة والشبكة", "إدارة الأجهزة وحالة الشبكة", Icons.Default.Devices) { onNavigate("devices") } }
                    item { ModuleLink("التقارير", "ملخصات وتقارير الأداء", Icons.Default.Analytics) { onNavigate("reports") } }
                    item { ModuleLink("الإعدادات", "إعدادات التطبيق والهوية", Icons.Default.Settings) { onNavigate("settings") } }
                }
                "finance" -> {
                    item { ModuleLink("الصناديق والحسابات", "عرض الحسابات والأرصدة والحركة", Icons.Default.AccountBalanceWallet) { } }
                    item { ModuleLink("المصروفات والإيرادات", "تسجيل ومراجعة الحركات المالية", Icons.Default.Analytics) { } }
                }
                "orders" -> {
                    item { ModuleLink("حالة الطلبات", "ستظهر الطلبات الجديدة هنا بعد المزامنة", Icons.Default.Storefront) { } }
                }
                "cards" -> {
                    item { ModuleLink("سجل المبيعات", "ستظهر عمليات البيع المسجلة هنا", Icons.Default.PointOfSale) { } }
                }
                "devices" -> {
                    item { ModuleLink("حالة الاتصال", "سيتم عرض حالة المزامنة والاتصال هنا", Icons.Default.Wifi) { } }
                }
                "reports" -> {
                    item { ModuleLink("التقارير المالية والتشغيلية", "ستتوفر بعد إدخال البيانات الفعلية", Icons.Default.Analytics) { } }
                }
                else -> {
                    item { ModuleLink("إعدادات الهوية", "تخصيص اسم التطبيق ومظهره", Icons.Default.Settings) { } }
                }
            }
        }
    }
}

@Composable
private fun ModuleLink(title: String, description: String, icon: ImageVector, onClick: () -> Unit) {
    Card(
        modifier = Modifier.fillMaxWidth().clickable(onClick = onClick),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = Color.White)
    ) {
        Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            Surface(color = Color(0xFFEAF4FF), shape = RoundedCornerShape(12.dp)) {
                Icon(icon, contentDescription = null, tint = Blue, modifier = Modifier.padding(11.dp))
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(title, color = Ink, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                Text(description, color = Muted, fontSize = 11.sp)
            }
        }
    }
}
