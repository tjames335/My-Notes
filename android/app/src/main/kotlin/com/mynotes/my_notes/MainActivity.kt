package com.mynotes.my_notes

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import java.io.File
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "notes/pdf", io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            try {
                val source = File(requireNotNull(call.argument<String>("path")))
                ParcelFileDescriptor.open(source, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                    PdfRenderer(fd).use { renderer ->
                        when (call.method) {
                            "sizes" -> result.success(List(renderer.pageCount) { index ->
                                renderer.openPage(index).use { listOf(it.width, it.height) }
                            })
                            "render" -> renderer.openPage(requireNotNull(call.argument<Int>("page"))).use { page ->
                                val scale = minOf(150.0 / 72, 3200.0 / maxOf(page.width, page.height))
                                val bmp = Bitmap.createBitmap(maxOf(1, (page.width * scale).toInt()),
                                    maxOf(1, (page.height * scale).toInt()), Bitmap.Config.ARGB_8888)
                                try {
                                    bmp.eraseColor(Color.WHITE)
                                    page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                    File(requireNotNull(call.argument<String>("output"))).outputStream().use {
                                        check(bmp.compress(Bitmap.CompressFormat.PNG, 100, it))
                                    }
                                    result.success(true)
                                } finally { bmp.recycle() }
                            }
                            else -> result.notImplemented()
                        }
                    }
                }
            } catch (_: Exception) {
                result.error("pdf_error", "Could not read the PDF document", null)
            }
        }
        MethodChannel(messenger, "notes/provider-key", io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            try {
                val input = requireNotNull(call.argument<String>("value"))
                val endpoint = requireNotNull(call.argument<String>("endpoint"))
                val alias = "notes.provider.v1"
                val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                val key = store.getKey(alias, null) as? SecretKey ?: run {
                    require(call.method == "seal")
                    val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
                    generator.init(KeyGenParameterSpec.Builder(alias,
                        KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .setKeySize(256).build())
                    generator.generateKey()
                }
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                when (call.method) {
                    "seal" -> {
                        cipher.init(Cipher.ENCRYPT_MODE, key)
                        cipher.updateAAD(endpoint.toByteArray())
                        result.success(Base64.encodeToString(cipher.iv + cipher.doFinal(input.toByteArray()), Base64.NO_WRAP))
                    }
                    "open" -> {
                        val data = Base64.decode(input, Base64.NO_WRAP)
                        require(data.size >= 28)
                        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, data, 0, 12))
                        cipher.updateAAD(endpoint.toByteArray())
                        result.success(String(cipher.doFinal(data, 12, data.size - 12), Charsets.UTF_8))
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("key_unavailable", "Provider key unavailable", null)
            }
        }
    }
}
