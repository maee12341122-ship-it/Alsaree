plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace 'com.umrahmanager.app'
    compileSdk flutter.compileSdkVersion
    ndkVersion flutter.ndkVersion

    compileOptions {
        sourceCompatibility JavaVersion.VERSION_17
        targetCompatibility JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId 'com.umrahmanager.app'
        minSdk 23
        targetSdk flutter.targetSdkVersion
        versionCode flutter.versionCode
        versionName flutter.versionName
    }

    buildTypes {
        release {
            // Replace with a production signing configuration before Play Store release.
            signingConfig signingConfigs.debug
            minifyEnabled false
            shrinkResources false
        }
    }
}

flutter {
    source '../..'
}

// Flutter may look for the APK in outputs/flutter-apk while AGP writes it
// to outputs/apk/release. Copy the generated APK to Flutter's expected path.
def copyReleaseApkToFlutterOutput = tasks.register('copyReleaseApkToFlutterOutput') {
    doLast {
        def sourceDirectory = layout.buildDirectory.dir('outputs/apk/release').get().asFile
        def apkFiles = fileTree(sourceDirectory) { include '*.apk' }.files

        if (apkFiles.isEmpty()) {
            throw new GradleException(
                "No release APK was found in ${sourceDirectory}. " +
                'Check the assembleRelease task output for the original build error.'
            )
        }

        def destinationDirectory = layout.buildDirectory.dir('outputs/flutter-apk').get().asFile
        destinationDirectory.mkdirs()

        apkFiles.each { apkFile ->
            copy {
                from apkFile
                into destinationDirectory
            }
            println "[Umrah Manager] APK copied to: ${new File(destinationDirectory, apkFile.name)}"
        }
    }
}

// Use configureEach rather than tasks.named(): AGP may register assembleRelease
// after this script is evaluated, so eager lookup can fail with "Task not found".
tasks.configureEach { task ->
    if (task.name == 'assembleRelease') {
        task.finalizedBy(copyReleaseApkToFlutterOutput)
    }
}
