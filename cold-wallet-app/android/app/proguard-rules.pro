# ML Kit creates its ComponentRegistrar classes through their no-arg constructor
# by reflection. R8 drops that constructor, and the QR scanner then fails with
# genericError in release builds only.
-keepclassmembers class * implements com.google.firebase.components.ComponentRegistrar {
    <init>();
}
