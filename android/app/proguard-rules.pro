# ============================================================
# QuickPic AI – ProGuard / R8 keep rules
# ============================================================

# ---------- Flutter / Dart ----------
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn io.flutter.**

# ---------- Google ML Kit (all modules) ----------
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.vision.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_face_internal.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_label_bundled.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_common.** { *; }
-keep class com.google.android.gms.internal.vision.** { *; }
-keep class com.google.android.gms.internal.** { *; }
-keep interface com.google.mlkit.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.gms.vision.**

# ML Kit InputImageConverter uses reflection – must keep ALL members
-keepclassmembers class com.google.mlkit.vision.common.InputImage { *; }
-keepclassmembers class com.google.mlkit.vision.common.internal.** { *; }
-keepclassmembers class com.google.mlkit.vision.face.** { *; }
-keepclassmembers class com.google.mlkit.vision.label.** { *; }

# Keep all classes that have a no-arg constructor (used by ML Kit via reflection)
-keepclassmembers class * {
    <init>();
}

# Flutter ML Kit plugin classes
-keep class com.google_mlkit_face_detection.** { *; }
-keep class com.google_mlkit_image_labeling.** { *; }
-keep class com.google_mlkit_commons.** { *; }
-dontwarn com.google_mlkit_face_detection.**
-dontwarn com.google_mlkit_image_labeling.**
-dontwarn com.google_mlkit_commons.**

# ML Kit internal InputImageConverter (uses reflection)
-keepclassmembers class * {
    @com.google.android.gms.common.annotation.KeepName *;
}
-keepnames class * {
    @com.google.android.gms.common.annotation.KeepName *;
}

# Prevent R8 from removing/renaming anything referenced via getClass() at runtime
-keepattributes Signature
-keepattributes *Annotation*
-keepattributes EnclosingMethod
-keepattributes InnerClasses

# ---------- ONNX Runtime ----------
-keep class ai.onnxruntime.** { *; }
-keep class com.microsoft.onnxruntime.** { *; }
-keep class com.gtbluesky.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**
-dontwarn com.microsoft.onnxruntime.**

# ---------- SQLite / sqflite ----------
-keep class com.tekartik.sqflite.** { *; }
-dontwarn com.tekartik.sqflite.**

# ---------- Flutter Secure Storage ----------
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-dontwarn com.it_nomads.fluttersecurestorage.**

# ---------- Image Picker ----------
-keep class io.flutter.plugins.imagepicker.** { *; }
-dontwarn io.flutter.plugins.imagepicker.**

# ---------- File Picker ----------
-keep class com.mr.flutter.plugin.filepicker.** { *; }
-dontwarn com.mr.flutter.plugin.filepicker.**

# ---------- Camera ----------
-keep class io.flutter.plugins.camera.** { *; }
-dontwarn io.flutter.plugins.camera.**

# ---------- Path Provider ----------
-keep class io.flutter.plugins.pathprovider.** { *; }
-dontwarn io.flutter.plugins.pathprovider.**

# ---------- Kotlin & Coroutines ----------
-keep class kotlin.** { *; }
-keep class kotlinx.coroutines.** { *; }
-dontwarn kotlin.**
-dontwarn kotlinx.coroutines.**

# ---------- Suppress common harmless warnings ----------
-dontwarn javax.annotation.**
-dontwarn org.conscrypt.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**
