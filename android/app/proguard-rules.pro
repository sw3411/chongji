# flutter_local_notifications：Gson TypeToken 泛型签名不能被 R8 剥掉，
# 否则 release 下调度/恢复通知即崩（TypeToken must be created with a type argument）。
-keep class com.dexterous.** { *; }
-keep class com.google.gson.** { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keep class * implements com.google.gson.TypeAdapterFactory
-keep class * implements com.google.gson.JsonSerializer
-keep class * implements com.google.gson.JsonDeserializer
-keepattributes Signature
-keepattributes *Annotation*
