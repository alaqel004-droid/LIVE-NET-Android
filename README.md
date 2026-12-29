# LIVE NET — Android

تطبيق جديد لإدارة شبكة LIVE NET، يُبنى من الصفر باستخدام Kotlin وJetpack Compose.

## الحالة الحالية
- تأسيس مشروع Android مستقل.
- واجهة عربية RTL أولية للوحة الإدارة.
- إعداد بناء APK تلقائي عبر GitHub Actions.
- ربط Supabase والمزامنة المباشرة وإدارة الصلاحيات ستُضاف على مراحل بعد تثبيت أساس التطبيق وإعداد أسرار الاتصال بأمان.

## بناء APK
يعمل سير GitHub Actions عند كل Push إلى main أو عند تشغيله يدوياً، وينشئ APK تجريبياً من نوع Debug.

## التقنية
- Kotlin
- Jetpack Compose + Material 3
- Android Gradle Plugin
- Java 17

> البيانات الظاهرة في لوحة البداية بيانات توضيحية وليست بيانات مالية حقيقية.
