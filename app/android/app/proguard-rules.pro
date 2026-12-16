# ML Kit (Gemini Nano) creates these by reflection; R8 dropped their constructors, so
# ML Kit failed to start and Nano always said "not supported".
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
-keep class com.google.mlkit.** { *; }
