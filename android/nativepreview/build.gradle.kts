import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
    id("com.google.devtools.ksp")
}

val nativeMapsProperties = Properties().apply {
    rootProject.file("native-maps.properties").takeIf { it.isFile }?.inputStream()?.use { load(it) }
}

// Only package the wrapper's launcher resources and backup exclusions in the native app.
val previewSharedResources = layout.buildDirectory.dir("generated/previewShared/res")
val preparePreviewResources = tasks.register<Sync>("preparePreviewResources") {
    from("../app/src/main/res") {
        include("drawable/ic_launcher*.xml", "mipmap-anydpi/ic_launcher*.xml",
            "drawable-nodpi/app_icon_foreground.png", "xml/data_extraction_rules.xml", "values/launcher.xml")
    }
    into(previewSharedResources)
}

// Use the existing upload key only when explicitly supplied for a release build.
val uploadStore = providers.environmentVariable("TRAVELPLANER_ANDROID_STORE_FILE").orNull

android {
    namespace = "com.travelplaner.nativepreview"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    defaultConfig {
        applicationId = "com.travelplaner.app.nativepreview"
        minSdk = 26
        targetSdk = 37
        versionCode = 1
        versionName = "1.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        manifestPlaceholders["nativeMapsApiKey"] = nativeMapsProperties.getProperty("TRIPPLOT_MAPS_API_KEY")
            ?: System.getenv("TRIPPLOT_MAPS_API_KEY") ?: ""
    }
    if (!uploadStore.isNullOrBlank()) {
        val upload = signingConfigs.create("upload") {
            storeFile = rootProject.file(uploadStore)
            storePassword = providers.environmentVariable("TRAVELPLANER_ANDROID_STORE_PASSWORD").get()
            keyAlias = providers.environmentVariable("TRAVELPLANER_ANDROID_KEY_ALIAS").get()
            keyPassword = providers.environmentVariable("TRAVELPLANER_ANDROID_KEY_PASSWORD").get()
        }
        buildTypes.getByName("release").signingConfig = upload
    }
    buildFeatures { compose = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    // Read the shared contract directly; the platform does not maintain a divergent copy.
    sourceSets {
        // Reuse the existing pastel launcher artwork; the preview keeps its own app ID and theme.
        getByName("main").res.directories.add(previewSharedResources.get().asFile.path)
        getByName("test").resources.directories.add("../../contracts/native/fixtures")
        getByName("androidTest").assets.directories.add("../../contracts/native/fixtures")
        getByName("androidTest").assets.directories.add("schemas")
    }
    packaging { resources.excludes += "/META-INF/{AL2.0,LGPL2.1}" }
}

kotlin { jvmToolchain(17) }
ksp { arg("room.schemaLocation", "$projectDir/schemas") }

// Migration fixtures must include the schema emitted by this very build.
tasks.configureEach {
    if (name == "preBuild") dependsOn(preparePreviewResources)
    if (name == "mergeDebugAndroidTestAssets") dependsOn("kspDebugKotlin")
}

dependencies {
    implementation("com.google.android.gms:play-services-maps:20.1.0")
    implementation("com.google.android.libraries.places:places:6.1.0")
    val composeBom = platform("androidx.compose:compose-bom:2026.12.00")
    implementation(composeBom)
    androidTestImplementation(composeBom)
    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.11.1")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.11.1")
    implementation("androidx.lifecycle:lifecycle-viewmodel-savedstate:2.11.1")
    implementation("androidx.navigation:navigation-compose:2.10.2")
    implementation("androidx.room:room-runtime:2.8.5")
    implementation("androidx.room:room-ktx:2.8.5")
    ksp("androidx.room:room-compiler:2.8.5")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.11.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.room:room-testing:2.8.5")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test:rules:1.7.0")
    androidTestImplementation("androidx.test.uiautomator:uiautomator:2.4.1")
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-tooling")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
