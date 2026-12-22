package id.kelompok1.dosenator

import android.os.Handler
import android.os.Looper
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Text extraction for uploaded PDF modules (Konteks tab), done on the phone with
 * PDFBox-Android. Channel "dosenator/pdf":
 *   open {bytes}          -> {id, pages}
 *   text {id, from, to}   -> [text of page from..to] (1-based, inclusive)
 *   close {id}
 * The RWKV-V7 engine itself is not here: it is called from Dart via dart:ffi.
 */
class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val docs = HashMap<Int, PDDocument>()
    private var nextId = 1

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PDFBoxResourceLoader.init(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dosenator/pdf")
            .setMethodCallHandler { call, result ->
                worker.execute {
                    try {
                        val value: Any? = when (call.method) {
                            "open" -> {
                                val doc = PDDocument.load(call.argument<ByteArray>("bytes")!!)
                                val id = nextId++
                                docs[id] = doc
                                mapOf("id" to id, "pages" to doc.numberOfPages)
                            }
                            "text" -> {
                                val doc = docs[call.argument<Int>("id")!!]
                                    ?: throw IllegalStateException("dokumen sudah ditutup")
                                val stripper = PDFTextStripper()
                                (call.argument<Int>("from")!!..call.argument<Int>("to")!!).map { p ->
                                    stripper.startPage = p
                                    stripper.endPage = p
                                    stripper.getText(doc)
                                }
                            }
                            "close" -> {
                                docs.remove(call.argument<Int>("id")!!)?.close()
                                null
                            }
                            else -> {
                                main.post { result.notImplemented() }
                                return@execute
                            }
                        }
                        main.post { result.success(value) }
                    } catch (e: Throwable) {
                        main.post { result.error("pdf", e.message ?: e.javaClass.simpleName, null) }
                    }
                }
            }
    }

    override fun onDestroy() {
        worker.execute {
            docs.values.forEach { it.close() }
            docs.clear()
        }
        worker.shutdown()
        super.onDestroy()
    }
}
