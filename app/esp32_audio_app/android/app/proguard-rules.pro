# Flutter wrapper & plugin classes
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class com.example.esp32_audio_app.MainActivity$* { *; }

# MLKit & CameraX for mobile_scanner
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.** { *; }
-keep class com.google.android.libraries.barhopper.** { *; }
-keep class dev.steenbakker.mobile_scanner.** { *; }
-keep class androidx.camera.** { *; }
-keepclassmembers class * extends com.google.firebase.components.ComponentRegistrar {
    public <init>();
}
-keepclassmembers class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}

# AudioService
-keep class com.ryanheise.audioservice.** { *; }
-keep class androidx.media.** { *; }
-keep class android.support.v4.media.** { *; }

-dontwarn com.google.mlkit.**
-dontwarn androidx.camera.**
-dontwarn com.google.android.play.core.**
