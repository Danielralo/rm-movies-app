package com.casa.rm_movies

import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import java.io.File
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Mientras las fotos privadas están abiertas: sin capturas y sin vista previa en recientes.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rm/secure").setMethodCallHandler { call, result ->
            if (call.method == "set") {
                if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                result.success(null)
            } else result.notImplemented()
        }
        // Reproductor: brillo (solo de esta ventana) y volumen con gestos.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rm/screen").setMethodCallHandler { call, result ->
            val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
            when (call.method) {
                "getBrightness" -> {
                    val own = window.attributes.screenBrightness
                    val v = if (own >= 0f) own.toDouble() else try {
                        Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS) / 255.0
                    } catch (e: Exception) { 0.5 }
                    result.success(v.coerceIn(0.0, 1.0))
                }
                "setBrightness" -> {
                    // -1 = volver al brillo normal del teléfono
                    val v = (call.arguments as Number).toFloat()
                    val lp = window.attributes
                    lp.screenBrightness = if (v < 0f) WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE else v.coerceIn(0.01f, 1f)
                    window.attributes = lp
                    result.success(null)
                }
                "getVolume" -> result.success(audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max)
                "setVolume" -> {
                    val v = (call.arguments as Number).toDouble().coerceIn(0.0, 1.0)
                    audio.setStreamVolume(AudioManager.STREAM_MUSIC, Math.round(v * max).toInt(), 0)
                    result.success(null)
                }
                // Hacia qué lado está girada la pantalla (para el candado de orientación).
                "getRotation" -> {
                    @Suppress("DEPRECATION")
                    val d = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display else windowManager.defaultDisplay
                    result.success(d?.rotation ?: 0)
                }
                else -> result.notImplemented()
            }
        }
        // Actualización: abre el instalador de Android con el APK descargado.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rm/install").setMethodCallHandler { call, result ->
            if (call.method != "install") return@setMethodCallHandler result.notImplemented()
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                    // Primero hay que permitir "instalar apps desconocidas" para RM Movies.
                    startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                    return@setMethodCallHandler result.success("permission")
                }
                val file = File(call.arguments as String)
                val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(intent)
                result.success("ok")
            } catch (e: Exception) {
                result.error("install", e.message, null)
            }
        }
    }
}
