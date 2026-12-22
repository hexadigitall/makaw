# ML Kit text recognition (google_mlkit_text_recognition): the plugin's
# TextRecognizer initializer references every script recognizer (Latin,
# Chinese, Japanese, Korean, Devanagari), but only the Latin classes are
# bundled with the default dependency. Makaw only ever instantiates the
# Latin recognizer, so suppress R8 missing-class errors for the optional
# script variants and keep the Latin API surface intact.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-keep class com.google.mlkit.vision.text.** { *; }
