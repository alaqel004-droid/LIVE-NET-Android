plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.livenet.app"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.livenet.app"
        minSdk = 24
        targetSdk = 35
        versionCode = maxOf(4, System.getenv("LIVENET_VERSION_CODE")?.toIntOrNull() ?: System.getenv("GITHUB_RUN_NUMBER")?.toIntOrNull() ?: 4)
        versionName = "1.2.1"
        buildConfigField("String", "SUPABASE_URL", "\"https://birdirqxcoclpzsucofd.supabase.co\"")
        buildConfigField("String", "SUPABASE_PUBLISHABLE_KEY", "\"sb_publishable_4t2Tusg9RLh_-N1Xti_0ag_TXmGNaOm\"")
    }

    signingConfigs {
        create("release") {
            val keystorePath = System.getenv("LIVENET_KEYSTORE_PATH")
            storeFile = keystorePath?.let { file(it) }
            storePassword = System.getenv("LIVENET_STORE_PASSWORD")
            keyAlias = System.getenv("LIVENET_KEY_ALIAS")
            keyPassword = System.getenv("LIVENET_KEY_PASSWORD")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = false
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures {
        compose = true
        buildConfig = true
    }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(composeBom)
    androidTestImplementation(composeBom)
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("androidx.work:work-runtime-ktx:2.10.0")
    debugImplementation("androidx.compose.ui:ui-tooling")
    testImplementation("junit:junit:4.13.2")
}
