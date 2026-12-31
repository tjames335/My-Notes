# OcrService uses Latin text recognition + Digital Ink Recognition.
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions

# Entry points and reflection-instantiated components required under R8 full mode.
-keep class com.mynotes.my_notes.MainActivity { *; }
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    <init>(...);
    *;
}
-keep class * extends androidx.room.RoomDatabase {
    <init>(...);
    *;
}
-keep class * extends androidx.startup.Initializer {
    <init>(...);
    *;
}
-keep class * extends androidx.work.Worker {
    <init>(...);
}
-keep class * extends androidx.work.ListenableWorker {
    <init>(...);
}
-keep class * extends androidx.work.InputMerger {
    <init>(...);
}
-keep class * implements androidx.versionedparcelable.VersionedParcelable {
    <init>(...);
}
-keep class androidx.versionedparcelable.ParcelImpl {
    *;
}
-keep class com.google.android.datatransport.runtime.backends.BackendFactory { *; }
-keep class * implements com.google.android.datatransport.runtime.backends.BackendFactory {
    <init>(...);
    *;
}

-keep class com.google.mlkit.vision.digitalink.** { *; }
-keep class com.google.mlkit.vision.text.** { *; }
-keep class com.google.mlkit.vision.common.** { *; }
-keep class com.google.mlkit.common.** { *; }
-keep class com.github.dart_lang.jni.** { *; }
-keep class com.github.dart_lang.jni_flutter.** { *; }
