import java.net.URI
import java.util.Properties

plugins {
    id("com.android.application")
    kotlin("android")
    kotlin("plugin.serialization")
    id("org.jetbrains.kotlin.plugin.compose")
}
val localConfig = Properties().apply {
    val file = rootProject.file("local.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}
val debugApiUrl = providers.gradleProperty("MASTERAPP_DEBUG_API_URL")
    .orElse(localConfig.getProperty("MASTERAPP_DEBUG_API_URL", "https://masterapp-staging.onrender.com/v1")).get()
require(!debugApiUrl.contains('"') && !debugApiUrl.contains('\n') && !debugApiUrl.contains('\\'))
require(debugApiUrl.startsWith("https://")) { "MASTERAPP_DEBUG_API_URL must be an HTTPS URL ending in /v1." }
// Environments: debug builds use dev (staging), release and prod builds use production.
val productionApiUrl = "https://api.jazu.me/v1"
// Booking links (/book/<slug>) for production go to the public site; debug derives them from its API host.
val productionBookingUrl = "https://jazu.me"
val publicApiUrl = providers.gradleProperty("MASTERAPP_API_URL").orElse(productionApiUrl).get()
// Firebase Cloud Messaging without google-services.json: the values of the Firebase project and of each
// Android app in it (me.jazu.app, .debug, .prod) come from Gradle properties or local.properties.
// Without them the build has no push; everything else works.
fun firebaseValue(name: String): String = providers.gradleProperty(name).orElse(localConfig.getProperty(name, "")).get().also {
    require(it.matches(Regex("^[A-Za-z0-9:._-]*$"))) { "$name has unexpected characters." }
}
val firebaseProjectId = firebaseValue("MASTERAPP_FIREBASE_PROJECT_ID")
val firebaseSenderId = firebaseValue("MASTERAPP_FIREBASE_SENDER_ID")
val firebaseApiKey = firebaseValue("MASTERAPP_FIREBASE_API_KEY")
val firebaseAppId = firebaseValue("MASTERAPP_FIREBASE_APP_ID")
val firebaseDebugAppId = firebaseValue("MASTERAPP_FIREBASE_APP_ID_DEBUG")
val firebaseProdAppId = firebaseValue("MASTERAPP_FIREBASE_APP_ID_PROD")
// Google Play upload key: a keystore kept outside git (see android/README.md), named in local.properties or with -P.
// Without it the release build is unsigned and Google Play refuses it; debug and prod builds do not need it.
fun signingValue(name: String): String = providers.gradleProperty(name).orElse(localConfig.getProperty(name, "")).get()
val uploadStoreFile = signingValue("MASTERAPP_UPLOAD_STORE_FILE")
// Google Play needs a higher version code for every upload.
val versionCodeOverride = signingValue("MASTERAPP_VERSION_CODE").takeIf { it.isNotBlank() }?.let {
    requireNotNull(it.toIntOrNull()?.takeIf { code -> code > 0 }) { "MASTERAPP_VERSION_CODE must be a positive whole number." }
}
// The release workflow sets the version from the branch name (release/1.2.0 → 1.2.0).
val versionNameOverride = signingValue("MASTERAPP_VERSION_NAME").takeIf { it.isNotBlank() }?.also {
    require(it.matches(Regex("^[0-9]+\\.[0-9]+(\\.[0-9]+)?$"))) { "MASTERAPP_VERSION_NAME must look like 1.2 or 1.2.3." }
}
val parsedApiUrl = runCatching { URI(publicApiUrl) }.getOrNull()
require((parsedApiUrl != null && parsedApiUrl.scheme == "https" &&
    !parsedApiUrl.host.isNullOrBlank() && parsedApiUrl.userInfo == null && parsedApiUrl.query == null &&
    parsedApiUrl.fragment == null && parsedApiUrl.path.trimEnd('/') == "/v1")) {
    "MASTERAPP_API_URL must be an HTTPS URL ending in /v1, without credentials, query or fragment."
}
android {
    namespace = "kz.masterapp.android"
    compileSdk = 36
    defaultConfig {
        applicationId = "me.jazu.app"
        minSdk = 26
        targetSdk = 36
        versionCode = versionCodeOverride ?: 1
        versionName = versionNameOverride ?: "1.0.0"
        buildConfigField("String", "API_URL", "\"$publicApiUrl\"")
        buildConfigField("String", "BOOKING_URL", "\"$productionBookingUrl\"")
        buildConfigField("String", "FIREBASE_PROJECT_ID", "\"$firebaseProjectId\"")
        buildConfigField("String", "FIREBASE_SENDER_ID", "\"$firebaseSenderId\"")
        buildConfigField("String", "FIREBASE_API_KEY", "\"$firebaseApiKey\"")
        buildConfigField("String", "FIREBASE_APP_ID", "\"$firebaseAppId\"")
    }
    signingConfigs {
        if (uploadStoreFile.isNotBlank()) create("upload") {
            storeFile = file(uploadStoreFile)
            storePassword = signingValue("MASTERAPP_UPLOAD_STORE_PASSWORD")
            keyAlias = signingValue("MASTERAPP_UPLOAD_KEY_ALIAS")
            keyPassword = signingValue("MASTERAPP_UPLOAD_KEY_PASSWORD")
        }
    }
    buildTypes {
        debug { buildConfigField("String", "API_URL", "\"$debugApiUrl\""); buildConfigField("String", "BOOKING_URL", "\"\""); applicationIdSuffix = ".debug"; versionNameSuffix = "-debug"
            buildConfigField("String", "FIREBASE_APP_ID", "\"$firebaseDebugAppId\"") }
        release {
            isMinifyEnabled = true; proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("upload")
        }
        // A release build against production, signed with the debug key so it installs from
        // Android Studio next to the debug app. Not debuggable: no traffic log, no test hints.
        create("prod") {
            initWith(getByName("release"))
            signingConfig = signingConfigs.getByName("debug")
            applicationIdSuffix = ".prod"
            versionNameSuffix = "-prod"
            buildConfigField("String", "FIREBASE_APP_ID", "\"$firebaseProdAppId\"")
        }
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
    testOptions { unitTests.isIncludeAndroidResources = true }
    lint {
        // Google Play Billing brings androidx.fragment 1.1.0 through play-services-base. The check guards against
        // FragmentActivity before 1.3.0 mishandling activity results; MainActivity is a ComponentActivity and no
        // FragmentActivity of ours asks for results, so it does not apply. Without this the release bundle fails lint.
        disable += "InvalidFragmentVersionForActivityResult"
    }
    buildFeatures { compose = true; buildConfig = true }
    sourceSets["main"].assets.srcDir(layout.buildDirectory.dir("generated/sharedAssets"))
}
val sharedStrings by tasks.registering(Copy::class) {
    from("../../localization/strings.json", "../../localization/locations.json")
    into(layout.buildDirectory.dir("generated/sharedAssets"))
}
tasks.named("preBuild").configure { dependsOn(sharedStrings) }
dependencies {
    implementation(project(":core"))
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation(platform("androidx.compose:compose-bom:2025.03.01"))
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.ui:ui-tooling-preview")
    debugImplementation("androidx.compose.ui:ui-tooling")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.7.3")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("com.google.zxing:core:3.5.3")
    implementation("androidx.exifinterface:exifinterface:1.3.7")
    // Jazu Premium subscriptions through Google Play.
    implementation("com.android.billingclient:billing-ktx:8.0.0")
    implementation(platform("com.google.firebase:firebase-bom:33.7.0"))
    implementation("com.google.firebase:firebase-messaging")
    constraints {
        // play-services-basement (via Billing and Firebase) still pulls fragment 1.1.0,
        // which Google Play Console flags as outdated. Raise it; the app has no fragments.
        implementation("androidx.fragment:fragment:1.8.9")
    }
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.14.1")
    testImplementation("androidx.test:core-ktx:1.6.1")
    testImplementation("androidx.compose.ui:ui-test-junit4")
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
