# --- Google ML Kit Document Scanner & Play Services ---
-keep class com.google.mlkit.** { *; }
-keep interface com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-keep class com.google.android.gms.common.** { *; }
-keep class com.google.firebase.components.** { *; }
-keep class com.google_mlkit_document_scanner.** { *; }
-keep class com.google_mlkit_text_recognition.** { *; }

# --- ML Kit Text Recognition: escrituras no latinas (#111) ---
# google_mlkit_text_recognition 1.0.3 referencia los reconocedores de
# chinese/devanagari/japanese/korean en TextRecognizer.initialize(), pero los
# declara como compileOnly: no están en el classpath del APK. La app solo usa
# TextRecognitionScript.latin (lib/ai/local_ocr_service.dart), así que esas
# ramas nunca se ejecutan. Sin estas reglas R8 aborta el build release con
# "Missing classes detected while running R8".
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# --- Sherpa ONNX / FFI native bindings ---
-keep class com.k2fsa.sherpa.onnx.** { *; }
-keepclassmembers class * {
    native <methods>;
}

# --- Preservar metadatos usados por reflexión ---
-keepattributes Signature, RuntimeVisibleAnnotations, AnnotationDefault, InnerClasses, EnclosingMethod
