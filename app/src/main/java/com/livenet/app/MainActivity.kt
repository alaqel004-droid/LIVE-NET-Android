package com.livenet.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccountBalanceWallet
import androidx.compose.material.icons.filled.Analytics
import androidx.compose.material.icons.filled.Devices
import androidx.compose.material.icons.filled.Inventory2
import androidx.compose.material.icons.filled.PointOfSale
import androidx.compose.material.icons.filled.Storefront
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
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

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { LiveNetApp() }
    }
}

@Composable
fun LiveNetApp() {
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
                bottomBar = { NavigationBar(containerColor = Color.White) {
                    NavigationBarItem(selected = true, onClick = {}, icon = { Icon(Icons.Default.Analytics, null) }, label = { Text("الرئيسية") })
                    NavigationBarItem(selected = false, onClick = {}, icon = { Icon(Icons.Default.Storefront, null) }, label = { Text("البقالات") })
                    NavigationBarItem(selected = false, onClick = {}, icon = { Icon(Icons.Default.AccountBalanceWallet, null) }, label = { Text("المالية") })
                    NavigationBarItem(selected = false, onClick = {}, icon = { Icon(Icons.Default.Inventory2, null) }, label = { Text("المزيد") })
                } }
            ) { padding ->
                LazyColumn(
                    modifier = Modifier.fillMaxSize().padding(padding),
                    contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 18.dp, bottom = 24.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp)
                ) {
                    item { Header() }
                    item { FinanceCard() }
                    item {
                        Text("الوصول السريع", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = Ink)
                        Spacer(Modifier.height(10.dp))
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                QuickAction("مبيعات الكروت", Icons.Default.PointOfSale, Modifier.weight(1f))
                                QuickAction("طلبات البقالات", Icons.Default.Storefront, Modifier.weight(1f))
                            }
                            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                QuickAction("الحسابات والصناديق", Icons.Default.AccountBalanceWallet, Modifier.weight(1f))
                                QuickAction("الأجهزة والشبكة", Icons.Default.Devices, Modifier.weight(1f))
                            }
                        }
                    }
                    item { RecentActivity() }
                    item {
                        Text("واجهة أولية — الأرقام المعروضة تجريبية حتى ربط قاعدة البيانات.", color = Muted, fontSize = 11.sp)
                    }
                }
            }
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
private fun FinanceCard() {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(22.dp),
        colors = CardDefaults.cardColors(containerColor = Color.Transparent)
    ) {
        Column(
            modifier = Modifier.background(Brush.linearGradient(listOf(Blue, Navy))).padding(20.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("الملخص المالي", color = Color.White.copy(alpha = .85f), modifier = Modifier.weight(1f))
                Icon(Icons.Default.AccountBalanceWallet, null, tint = Gold)
            }
            Spacer(Modifier.height(12.dp))
            Text("إجمالي الرصيد", color = Color(0xFFB9D4EE), fontSize = 12.sp)
            Text("—", color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.Bold)
            Text("سيظهر الرصيد بعد تهيئة الحسابات وربط البيانات", color = Color(0xFFB9D4EE), fontSize = 11.sp)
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
private fun QuickAction(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector, modifier: Modifier) {
    Card(modifier = modifier.height(104.dp), shape = RoundedCornerShape(18.dp), colors = CardDefaults.cardColors(containerColor = Color.White)) {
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
                    Text("ستظهر العمليات هنا", color = Ink, fontWeight = FontWeight.Medium)
                    Text("بعد تفعيل النظام وإدخال البيانات", color = Muted, fontSize = 11.sp)
                }
            }
        }
    }
}
