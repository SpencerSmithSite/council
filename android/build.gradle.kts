allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// The onnxruntime plugin pins compileSdkVersion 33, but the AndroidX libraries
// the Flutter engine pulls in now require 34 or later, so the release build
// fails outright. The pin lives in the published package, not in this repo, so
// it cannot be edited — it has to be overridden here.
//
// Raising compileSdk only changes which APIs the plugin compiles against. It
// does not touch minSdk, so no device loses support, and it does not touch
// targetSdk, so no runtime behaviour changes. The alternative is pinning the
// AndroidX versions downward, which would hold back the whole app to
// accommodate one plugin.
//
// This must run before the evaluationDependsOn block below: that one forces
// projects to evaluate, and afterEvaluate cannot be registered on a project
// that has already been evaluated.
subprojects {
    afterEvaluate {
        val android = project.extensions.findByName("android")
            as? com.android.build.gradle.BaseExtension ?: return@afterEvaluate
        val current = android.compileSdkVersion?.removePrefix("android-")?.toIntOrNull()
        if (current != null && current < 34) {
            android.compileSdkVersion(34)
        }
    }
}

// The onnxruntime plugin's own libonnxruntime.so is swapped for a current,
// 16 KB-aligned build of the same runtime.
//
// The plugin (pub 1.4.1, 2024-03-27, unmaintained) bundles ONNX Runtime 1.15.1
// in its src/main/jniLibs, linked for 4 KB pages. On a 16 KB page-size device
// that one library is why Android shows "This app isn't 16 KB compatible" and
// runs Council in compatibility mode, and Google Play refuses updates that ship
// it. Alignment is fixed at link time, so the file cannot be patched; it has to
// be replaced, and the plugin has no newer release to bump to.
//
// Microsoft publishes ONNX Runtime for Android to Maven Central as an AAR, and
// 1.20.0 onward is linked for 16 KB pages. 1.24.2 is the version the Apple app
// already runs, so both apps embed queries and synthesise speech with the same
// runtime. The plugin talks to the library only through Dart FFI and the C API
// (OrtGetApiBase, then GetApi(15)); the C API is versioned and every release
// still serves older versions, so the plugin's Dart code works unchanged. The
// AAR's Java binding (libonnxruntime4j_jni.so) is not used and not shipped.
//
// The swap points the plugin's jniLibs source folder at the extracted AAR
// instead of its own, so there is exactly one libonnxruntime.so per ABI and no
// packaging rule has to pick between two. Only the ABIs the plugin always
// shipped are taken, so the APK gains no new architecture.
val onnxRuntimeAndroid: Configuration by configurations.creating
dependencies {
    onnxRuntimeAndroid("com.microsoft.onnxruntime:onnxruntime-android:1.24.2@aar")
}
val onnxRuntimeJniLibs = rootProject.layout.buildDirectory.dir("onnxruntime-jni")
val extractOnnxRuntime = tasks.register<Sync>("extractOnnxRuntime") {
    from({ zipTree(onnxRuntimeAndroid.singleFile) }) {
        include("jni/arm64-v8a/libonnxruntime.so", "jni/armeabi-v7a/libonnxruntime.so")
        eachFile { path = path.removePrefix("jni/") }
        includeEmptyDirs = false
    }
    into(onnxRuntimeJniLibs)
}
subprojects {
    if (name != "onnxruntime") return@subprojects
    // Registered before the plugin's build.gradle runs, so the source set is
    // changed while it is still open; the plugin's own android {} block never
    // touches jniLibs, so nothing sets it back.
    pluginManager.withPlugin("com.android.library") {
        val android = extensions.getByName("android") as com.android.build.gradle.BaseExtension
        android.sourceSets.getByName("main").jniLibs.setSrcDirs(listOf(onnxRuntimeJniLibs.get().asFile))
    }
    tasks.configureEach {
        if (name.startsWith("merge") && name.endsWith("JniLibFolders")) {
            dependsOn(extractOnnxRuntime)
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
