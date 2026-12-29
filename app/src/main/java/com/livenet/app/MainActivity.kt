package com.livenet.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.Image
import androidx.compose.foundation.Canvas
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
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

private val Navy = Color(0xFF081A33)
private val Navy2 = Color(0xFF102B50)
private val Blue = Color(0xFF2463D3)
private val Cyan = Color(0xFF35C6E8)
private val Gold = Color(0xFFE7B85C)
private val Page = Color(0xFFF4F7FC)
private val Ink = Color(0xFF152943)
private val Muted = Color(0xFF78879B)
private val Line = Color(0xFFE8EDF5)
private val Green = Color(0xFF1EAA83)

private data class Destination(val key: String, val title: String, val icon: ImageVector)
private val tabs = listOf(
    Destination("home", "الرئيسية", Icons.Default.Home),
    Destination("stores", "البقالات", Icons.Default.Storefront),
    Destination("finance", "المالية", Icons.Default.AccountBalanceWallet),
    Destination("more", "المزيد", Icons.Default.GridView)
)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { LiveNetApp() }
    }
}

@Composable
fun LiveNetApp() {
    var page by remember { mutableStateOf("home") }
    val isTab = tabs.any { it.key == page }
    MaterialTheme(
        colorScheme = lightColorScheme(primary = Blue, secondary = Cyan, background = Page, surface = Color.White),
        typography = Typography(
            headlineLarge = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.ExtraBold, fontSize = 28.sp),
            headlineMedium = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Bold, fontSize = 22.sp),
            titleLarge = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Bold, fontSize = 18.sp),
            titleMedium = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.SemiBold, fontSize = 15.sp),
            bodyLarge = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.SansSerif, fontSize = 14.sp),
            bodyMedium = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.SansSerif, fontSize = 13.sp),
            labelSmall = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.SansSerif, fontSize = 11.sp)
        )
    ) {
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
            Scaffold(
                containerColor = Page,
                bottomBar = {
                    NavigationBar(containerColor = Color.White, tonalElevation = 10.dp, windowInsets = WindowInsets.navigationBars) {
                        tabs.forEach { item ->
                            NavigationBarItem(
                                selected = page == item.key || (!isTab && item.key == parentTab(page)),
                                onClick = { page = item.key },
                                icon = { Icon(item.icon, null, modifier = Modifier.size(22.dp)) },
                                label = { Text(item.title, fontSize = 11.sp, fontWeight = FontWeight.SemiBold) },
                                colors = NavigationBarItemDefaults.colors(selectedIconColor = Blue, selectedTextColor = Blue, indicatorColor = Color(0xFFEAF1FF), unselectedIconColor = Muted, unselectedTextColor = Muted)
                            )
                        }
                    }
                }
            ) { insets ->
                if (page == "home") HomeScreen(Modifier.fillMaxSize().padding(insets), { page = it })
                else ModuleScreen(page, Modifier.fillMaxSize().padding(insets), { page = parentTab(page) }, { page = it })
            }
        }
    }
}

private fun parentTab(page: String) = when (page) {
    "cards", "orders" -> "stores"
    "devices", "reports", "settings" -> "more"
    else -> "home"
}

@Composable
private fun HomeScreen(modifier: Modifier, navigate: (String) -> Unit) {
    LazyColumn(
        modifier = modifier,
        contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 16.dp, bottom = 26.dp),
        verticalArrangement = Arrangement.spacedBy(19.dp)
    ) {
        item { BrandHeader() }
        item { GreetingRow() }
        item { FinancialOverview(navigate) }
        item { SectionHeading("نظرة عامة", "ملخص الحسابات") }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                MetricCard("الإيرادات", "—", "خلال الفترة", Icons.Default.TrendingUp, Color(0xFFE8F7F2), Green, Modifier.weight(1f))
                MetricCard("المصروفات", "—", "خلال الفترة", Icons.Default.TrendingDown, Color(0xFFFFF1EC), Color(0xFFE78362), Modifier.weight(1f))
            }
        }
        item { ChartCard() }
        item { SectionHeading("الوصول السريع", "إدارة العمليات اليومية") }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(11.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                    ActionTile("مبيعات الكروت", "إدارة البيع للبقالات", Icons.Default.PointOfSale, Modifier.weight(1f)) { navigate("cards") }
                    ActionTile("طلبات البقالات", "مراجعة واعتماد الطلبات", Icons.Default.ReceiptLong, Modifier.weight(1f)) { navigate("orders") }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                    ActionTile("الحسابات والصناديق", "الأرصدة والحركة المالية", Icons.Default.AccountBalanceWallet, Modifier.weight(1f)) { navigate("finance") }
                    ActionTile("الأجهزة والشبكة", "الأجهزة وحالة الاتصال", Icons.Default.Router, Modifier.weight(1f)) { navigate("devices") }
                }
            }
        }
        item { ActivityCard() }
        item { SyncStatus() }
    }
}

@Composable
private fun BrandHeader() {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(26.dp))
            .background(Brush.linearGradient(listOf(Navy2, Navy, Color(0xFF102F59))))
            .padding(horizontal = 18.dp, vertical = 18.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(
            Modifier.size(58.dp).clip(RoundedCornerShape(19.dp))
                .background(Brush.linearGradient(listOf(Cyan, Blue))),
            contentAlignment = Alignment.Center
        ) {
            Image(painter = painterResource(com.livenet.app.R.drawable.ic_livenet_logo), contentDescription = "LIVE NET Wi-Fi 5G", modifier = Modifier.fillMaxSize().padding(3.dp))
        }
        Spacer(Modifier.width(13.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text("LIVE NET", color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.Black, letterSpacing = 1.5.sp)
            Text("تقنيات ذكية .. لشبكة أقوى", color = Color(0xFFB9D5ED), fontSize = 12.sp, fontWeight = FontWeight.Medium)
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text("5G", color = Cyan, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold)
            Box(Modifier.width(27.dp).height(2.dp).clip(CircleShape).background(Gold))
        }
    }
}

@Composable
private fun GreetingRow() {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("لوحة التحكم", color = Ink, fontSize = 22.sp, fontWeight = FontWeight.ExtraBold)
            Text("متابعة أعمال الشبكة في مكان واحد", color = Muted, fontSize = 12.sp)
        }
        Surface(color = Color.White, shape = CircleShape, shadowElevation = 2.dp) {
            IconButton(onClick = { }) { Icon(Icons.Default.NotificationsNone, "الإشعارات", tint = Ink) }
        }
    }
}

@Composable
private fun FinancialOverview(navigate: (String) -> Unit) {
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(25.dp))
            .background(Brush.linearGradient(listOf(Color(0xFF2367C8), Navy2)))
            .clickable { navigate("finance") }.padding(19.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("المركز المالي", color = Color(0xFFD6E8FA), fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            Surface(color = Color(0x26FFFFFF), shape = RoundedCornerShape(10.dp)) {
                Icon(Icons.Default.AccountBalanceWallet, null, tint = Gold, modifier = Modifier.padding(9.dp).size(19.dp))
            }
        }
        Spacer(Modifier.height(15.dp))
        Text("إجمالي الأرصدة", color = Color(0xFFBBD5EE), fontSize = 12.sp)
        Spacer(Modifier.height(3.dp))
        Text("—", color = Color.White, fontSize = 35.sp, fontWeight = FontWeight.ExtraBold)
        Text("لا توجد بيانات مالية مسجلة بعد", color = Color(0xFFBBD5EE), fontSize = 11.sp)
        Spacer(Modifier.height(18.dp))
        HorizontalDivider(color = Color.White.copy(alpha = .18f))
        Spacer(Modifier.height(13.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            OverviewValue("الإيرادات", "—", Modifier.weight(1f))
            Box(Modifier.width(1.dp).height(31.dp).background(Color.White.copy(alpha = .2f)))
            OverviewValue("المصروفات", "—", Modifier.weight(1f))
            Box(Modifier.width(1.dp).height(31.dp).background(Color.White.copy(alpha = .2f)))
            OverviewValue("صافي الحركة", "—", Modifier.weight(1f))
        }
    }
}

@Composable
private fun OverviewValue(label: String, value: String, modifier: Modifier) {
    Column(modifier, horizontalAlignment = Alignment.Start, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(label, color = Color(0xFFBBD5EE), fontSize = 10.sp)
        Text(value, color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun SectionHeading(title: String, subtitle: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, color = Ink, fontSize = 17.sp, fontWeight = FontWeight.ExtraBold)
            Text(subtitle, color = Muted, fontSize = 11.sp)
        }
        Box(Modifier.width(4.dp).height(31.dp).clip(CircleShape).background(Brush.verticalGradient(listOf(Cyan, Blue))))
    }
}

@Composable
private fun MetricCard(title: String, value: String, note: String, icon: ImageVector, iconBg: Color, iconTint: Color, modifier: Modifier) {
    Column(modifier.clip(RoundedCornerShape(20.dp)).background(Color.White).padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, color = Muted, fontSize = 12.sp, modifier = Modifier.weight(1f))
            Box(Modifier.size(34.dp).clip(RoundedCornerShape(11.dp)).background(iconBg), contentAlignment = Alignment.Center) {
                Icon(icon, null, tint = iconTint, modifier = Modifier.size(19.dp))
            }
        }
        Text(value, color = Ink, fontSize = 24.sp, fontWeight = FontWeight.ExtraBold)
        Text(note, color = Muted, fontSize = 10.sp)
    }
}

@Composable
private fun ChartCard() {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(17.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text("الحركة المالية", color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                Text("الإيرادات مقابل المصروفات", color = Muted, fontSize = 11.sp)
            }
            Surface(color = Color(0xFFF0F5FD), shape = RoundedCornerShape(9.dp)) {
                Text("شهري", color = Blue, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 11.dp, vertical = 7.dp))
            }
        }
        Spacer(Modifier.height(12.dp))
        Box(Modifier.fillMaxWidth().height(118.dp), contentAlignment = Alignment.Center) {
            Canvas(Modifier.fillMaxSize()) {
                val gap = size.height / 4
                for (i in 0..3) {
                    val y = gap * i + 7f
                    drawLine(Line, androidx.compose.ui.geometry.Offset(0f, y), androidx.compose.ui.geometry.Offset(size.width, y), 1.dp.toPx())
                }
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Icon(Icons.Default.InsertChartOutlined, null, tint = Color(0xFFB7C5D8), modifier = Modifier.size(27.dp))
                Text("سيظهر الرسم البياني بعد تسجيل الحركات", color = Muted, fontSize = 10.sp)
            }
        }
        Spacer(Modifier.height(7.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(18.dp), verticalAlignment = Alignment.CenterVertically) {
            LegendDot(Cyan, "الإيرادات")
            LegendDot(Gold, "المصروفات")
        }
    }
}

@Composable
private fun LegendDot(color: Color, label: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(Modifier.size(7.dp).clip(CircleShape).background(color))
        Text(label, color = Muted, fontSize = 10.sp)
    }
}

@Composable
private fun ActionTile(title: String, subtitle: String, icon: ImageVector, modifier: Modifier, onClick: () -> Unit) {
    Column(
        modifier.height(112.dp).clip(RoundedCornerShape(19.dp)).background(Color.White)
            .clickable(onClick = onClick).padding(14.dp),
        verticalArrangement = Arrangement.SpaceBetween
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
            Box(Modifier.size(39.dp).clip(RoundedCornerShape(13.dp)).background(Color(0xFFEAF2FF)), contentAlignment = Alignment.Center) {
                Icon(icon, null, tint = Blue, modifier = Modifier.size(21.dp))
            }
            Spacer(Modifier.weight(1f))
            Icon(Icons.Default.ArrowOutward, null, tint = Color(0xFFB2BECE), modifier = Modifier.size(16.dp))
        }
        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, color = Ink, fontSize = 13.sp, fontWeight = FontWeight.Bold)
            Text(subtitle, color = Muted, fontSize = 9.sp)
        }
    }
}

@Composable
private fun ActivityCard() {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(21.dp)).background(Color.White).padding(17.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("آخر العمليات", color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text("السجل", color = Blue, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
        }
        Spacer(Modifier.height(15.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(40.dp).clip(RoundedCornerShape(13.dp)).background(Color(0xFFF0F5FD)), contentAlignment = Alignment.Center) {
                Icon(Icons.Default.History, null, tint = Blue)
            }
            Spacer(Modifier.width(11.dp))
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text("لا توجد عمليات حتى الآن", color = Ink, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                Text("ستظهر هنا أحدث المبيعات والطلبات والحركات", color = Muted, fontSize = 10.sp)
            }
        }
    }
}

@Composable
private fun SyncStatus() {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Color(0xFFEAF7F5)).padding(horizontal = 13.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(Icons.Default.CloudQueue, null, tint = Green, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text("جاهز للعمل دون اتصال — المزامنة السحابية قيد الإعداد", color = Color(0xFF277D69), fontSize = 10.sp, modifier = Modifier.weight(1f))
        Box(Modifier.size(7.dp).clip(CircleShape).background(Green))
    }
}

@Composable
private fun ModuleScreen(page: String, modifier: Modifier, back: () -> Unit, navigate: (String) -> Unit) {
    val dest = when (page) {
        "stores" -> Destination(page, "إدارة البقالات", Icons.Default.Storefront)
        "cards" -> Destination(page, "مبيعات الكروت", Icons.Default.PointOfSale)
        "orders" -> Destination(page, "طلبات البقالات", Icons.Default.ReceiptLong)
        "finance" -> Destination(page, "الحسابات والصناديق", Icons.Default.AccountBalanceWallet)
        "devices" -> Destination(page, "الأجهزة والشبكة", Icons.Default.Router)
        "reports" -> Destination(page, "التقارير والتحليلات", Icons.Default.Analytics)
        "settings" -> Destination(page, "الإعدادات", Icons.Default.Settings)
        else -> Destination(page, "المزيد", Icons.Default.GridView)
    }
    Column(modifier.background(Page)) {
        Row(Modifier.fillMaxWidth().background(Color.White).padding(horizontal = 13.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = back) { Icon(Icons.Default.ArrowForward, "رجوع", tint = Ink) }
            Spacer(Modifier.width(5.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(dest.title, color = Ink, fontSize = 18.sp, fontWeight = FontWeight.ExtraBold)
                Text("LIVE NET  •  لوحة الإدارة", color = Muted, fontSize = 10.sp)
            }
            IconButton(onClick = { }) { Icon(Icons.Default.MoreVert, "المزيد", tint = Muted) }
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Brush.linearGradient(listOf(Navy2, Navy))).padding(19.dp)) {
                    Icon(dest.icon, null, tint = Cyan, modifier = Modifier.size(29.dp))
                    Spacer(Modifier.height(12.dp))
                    Text(dest.title, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold)
                    Text("إدارة ومتابعة جميع تفاصيل هذا القسم", color = Color(0xFFB9D5ED), fontSize = 11.sp)
                }
            }
            when (page) {
                "stores" -> {
                    item { ModuleRow("طلبات البقالات", "مراجعة الطلبات واعتمادها أو رفضها", Icons.Default.ReceiptLong) { navigate("orders") } }
                    item { ModuleRow("مبيعات الكروت", "عمليات البيع والتسليم للبقالات", Icons.Default.PointOfSale) { navigate("cards") } }
                }
                "more" -> {
                    item { ModuleRow("الأجهزة والشبكة", "الأجهزة وحالة الاتصال", Icons.Default.Router) { navigate("devices") } }
                    item { ModuleRow("التقارير والتحليلات", "المؤشرات والرسوم البيانية", Icons.Default.Analytics) { navigate("reports") } }
                    item { ModuleRow("الإعدادات", "إعدادات التطبيق والهوية", Icons.Default.Settings) { navigate("settings") } }
                }
                "finance" -> {
                    item { ModuleRow("الصناديق والحسابات", "الأرصدة والحسابات الشخصية", Icons.Default.AccountBalanceWallet) { } }
                    item { ModuleRow("الإيرادات والمصروفات", "تسجيل ومراجعة الحركات المالية", Icons.Default.SwapVert) { } }
                    item { ModuleRow("حركة الأرصدة", "التحويلات والتسويات والديون", Icons.Default.CompareArrows) { } }
                }
                "orders" -> item { EmptyState("لا توجد طلبات معروضة", "ستظهر الطلبات الجديدة هنا بعد تفعيل الربط بالبيانات.", Icons.Default.Inbox) }
                "cards" -> item { EmptyState("سجل المبيعات فارغ", "ستظهر عمليات بيع الكروت للبقالات بعد تسجيلها.", Icons.Default.PointOfSale) }
                "devices" -> item { EmptyState("لا توجد أجهزة معروضة", "ستظهر الأجهزة وحالة اتصالها عند ربط الشبكة.", Icons.Default.Router) }
                "reports" -> item { EmptyState("التقارير بانتظار البيانات", "لن نعرض رسوماً أو أرقاماً افتراضية؛ ستُبنى المؤشرات من الحركات الفعلية.", Icons.Default.InsertChart) }
                else -> item { ModuleRow("إعدادات الهوية", "اسم التطبيق والمظهر وتفضيلات العرض", Icons.Default.Palette) { } }
            }
        }
    }
}

@Composable
private fun ModuleRow(title: String, subtitle: String, icon: ImageVector, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(17.dp)).background(Color.White).clickable(onClick = onClick).padding(15.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(43.dp).clip(RoundedCornerShape(13.dp)).background(Color(0xFFEAF2FF)), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = Blue, modifier = Modifier.size(22.dp))
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(title, color = Ink, fontSize = 13.sp, fontWeight = FontWeight.Bold)
            Text(subtitle, color = Muted, fontSize = 10.sp)
        }
        Icon(Icons.Default.ChevronLeft, null, tint = Color(0xFF9BAABD))
    }
}

@Composable
private fun EmptyState(title: String, description: String, icon: ImageVector) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(19.dp)).background(Color.White).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(9.dp)) {
        Box(Modifier.size(54.dp).clip(CircleShape).background(Color(0xFFEAF2FF)), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = Blue, modifier = Modifier.size(26.dp))
        }
        Text(title, color = Ink, fontSize = 14.sp, fontWeight = FontWeight.Bold)
        Text(description, color = Muted, fontSize = 11.sp)
    }
}
