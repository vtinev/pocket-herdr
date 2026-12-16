# ML Kit (Gemini Nano) creates these by reflection; R8 dropped their constructors, so
# ML Kit failed to start and Nano always said "not supported".
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
-keep class com.google.mlkit.** { *; }

# LiteRT-LM brings WorkManager, whose Room database is created by reflection: without this,
# R8 broke it and 0.16.0/0.16.1 crashed at launch.
-keep class * extends androidx.room.RoomDatabase { <init>(); }
-keep class androidx.work.impl.** { *; }
# LiteRT-LM's Kotlin API over JNI: native code looks these up by name.
-keep class com.google.ai.edge.litertlm.** { *; }
