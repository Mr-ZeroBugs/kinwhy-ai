package ai.kinwhy.app

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.os.Build
import android.util.Base64
import androidx.exifinterface.media.ExifInterface
import com.getcapacitor.JSObject
import com.getcapacitor.Plugin
import com.getcapacitor.PluginCall
import com.getcapacitor.PluginMethod
import com.getcapacitor.annotation.CapacitorPlugin
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.Collections
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

@CapacitorPlugin(name = "KinWhyONNX")
class KinWhyONNXPlugin : Plugin() {

    private data class ModelMeta(
        val file: String,
        val version: String,
        val classes: List<String>,
        val input: Int,
        val outputStride: Int,
        val mean: FloatArray,
        val std: FloatArray,
    )

    private class NormTables(mean: FloatArray, std: FloatArray) {
        val r = FloatArray(256)
        val g = FloatArray(256)
        val b = FloatArray(256)

        init {
            val mr = if (mean.isNotEmpty()) mean[0] else 0.485f
            val mg = if (mean.size > 1) mean[1] else 0.456f
            val mb = if (mean.size > 2) mean[2] else 0.406f
            val sr = if (std.isNotEmpty()) std[0] else 0.229f
            val sg = if (std.size > 1) std[1] else 0.224f
            val sb = if (std.size > 2) std[2] else 0.225f
            for (i in 0 until 256) {
                val f = i / 255.0f
                r[i] = (f - mr) / sr
                g[i] = (f - mg) / sg
                b[i] = (f - mb) / sb
            }
        }
    }

    private companion object {
        const val SPECK_THRESHOLD = 0.003

        // Matches web/src/lib/segment.ts GROUP_RGB
        val GROUP_COLORS: Map<String, Int> = mapOf(
            "rice" to Color.argb(255, 217, 119, 6),
            "other_starch" to Color.argb(255, 217, 119, 6),
            "sweets" to Color.argb(255, 217, 119, 6),
            "animal_protein" to Color.argb(255, 225, 29, 72),
            "egg" to Color.argb(255, 225, 29, 72),
            "plant_protein" to Color.argb(255, 225, 29, 72),
            "vegetable" to Color.argb(255, 16, 185, 129),
            "fruit" to Color.argb(255, 124, 58, 237),
            "mixed_dish" to Color.argb(255, 176, 112, 40),
            "liquid" to Color.argb(255, 60, 140, 203),
        )
    }

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val env: OrtEnvironment by lazy { OrtEnvironment.getEnvironment() }

    private var session: OrtSession? = null
    private var meta: ModelMeta? = null
    private var normTables: NormTables? = null
    private var activeProvider: String = "cpu"

    // Preallocated inference buffers reused on the single-threaded executor
    private var cachedInputSize: Int = 0
    private var cachedChw: FloatArray? = null
    private var cachedInputBuffer: FloatBuffer? = null
    private var cachedLogits: FloatArray? = null

    @PluginMethod
    fun warmup(call: PluginCall) {
        executor.execute {
            try {
                val (_, loadedMeta, _) = loadIfNeeded()
                val ret = JSObject()
                ret.put("version", loadedMeta.version)
                ret.put("provider", activeProvider)
                call.resolve(ret)
            } catch (t: Throwable) {
                call.reject("ไม่สามารถโหลดโมเดลออฟไลน์ได้: ${t.message}", t as? Exception)
            }
        }
    }

    @PluginMethod
    fun analyze(call: PluginCall) {
        val rawBase64 = call.getString("imageBase64")?.trim()
        if (rawBase64.isNullOrEmpty()) {
            call.reject("imageBase64 is required")
            return
        }

        executor.execute {
            try {
                val cleanBase64 = rawBase64.substringAfter("base64,", rawBase64)
                val bytes = Base64.decode(cleanBase64, Base64.DEFAULT)
                val result = runSync(bytes)
                call.resolve(result)
            } catch (t: Throwable) {
                call.reject("วิเคราะห์ภาพออฟไลน์ไม่สำเร็จ: ${t.message}", t as? Exception)
            }
        }
    }

    override fun handleOnDestroy() {
        executor.execute {
            try {
                session?.close()
            } catch (_: Throwable) {
            } finally {
                session = null
                cachedChw = null
                cachedInputBuffer = null
                cachedLogits = null
                cachedInputSize = 0
            }
        }
        executor.shutdown()
        super.handleOnDestroy()
    }

    private fun loadIfNeeded(): Triple<OrtSession, ModelMeta, NormTables> {
        val curSession = session
        val curMeta = meta
        val curTables = normTables
        if (curSession != null && curMeta != null && curTables != null) {
            return Triple(curSession, curMeta, curTables)
        }

        val ctx = context ?: throw IllegalStateException("Android context unavailable")
        val loadedMeta = readMeta(ctx)
        val modelFile = ensureModelExtracted(ctx, loadedMeta.file)
        val createdSession = createSession(modelFile.absolutePath)
        val tables = NormTables(loadedMeta.mean, loadedMeta.std)

        session = createdSession
        meta = loadedMeta
        normTables = tables
        return Triple(createdSession, loadedMeta, tables)
    }

    private fun readMeta(ctx: Context): ModelMeta {
        val jsonText = ctx.assets.open("models/model.json").bufferedReader().use { it.readText() }
        val obj = JSONObject(jsonText)
        val classesArr = obj.getJSONArray("classes")
        val classes = ArrayList<String>(classesArr.length())
        for (i in 0 until classesArr.length()) {
            classes.add(classesArr.getString(i))
        }
        val meanArr = obj.optJSONArray("mean")
        val stdArr = obj.optJSONArray("std")
        val mean = FloatArray(3) { idx ->
            meanArr?.optDouble(idx, if (idx == 0) 0.485 else if (idx == 1) 0.456 else 0.406)?.toFloat()
                ?: if (idx == 0) 0.485f else if (idx == 1) 0.456f else 0.406f
        }
        val std = FloatArray(3) { idx ->
            stdArr?.optDouble(idx, if (idx == 0) 0.229 else if (idx == 1) 0.224 else 0.225)?.toFloat()
                ?: if (idx == 0) 0.229f else if (idx == 1) 0.224f else 0.225f
        }
        return ModelMeta(
            file = obj.optString("file", "segformer_v8_fp16.onnx").ifBlank { "segformer_v8_fp16.onnx" },
            version = obj.optString("version", "v8").ifBlank { "v8" },
            classes = classes,
            input = obj.optInt("input", 512),
            outputStride = obj.optInt("output_stride", 4),
            mean = mean,
            std = std,
        )
    }

    private fun getApkLastUpdateTime(ctx: Context): Long {
        return try {
            val pm = ctx.packageManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(ctx.packageName, PackageManager.PackageInfoFlags.of(0)).lastUpdateTime
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(ctx.packageName, 0).lastUpdateTime
            }
        } catch (_: Throwable) {
            0L
        }
    }

    private fun ensureModelExtracted(ctx: Context, fileName: String): File {
        val assetPath = "models/$fileName"
        val outDir = File(ctx.filesDir, "models")
        if (!outDir.exists()) {
            outDir.mkdirs()
        }
        val outFile = File(outDir, fileName)

        // Prune stale model versions or leftover temp files from previous updates
        outDir.listFiles()?.forEach { child ->
            if (child.name != fileName && (child.name.endsWith(".onnx") || child.name.endsWith(".tmp"))) {
                child.delete()
            }
        }

        val expectedSize = try {
            ctx.assets.openFd(assetPath).use { it.length }
        } catch (_: Throwable) {
            -1L
        }
        val apkUpdateTime = getApkLastUpdateTime(ctx)

        val isFresh = outFile.exists() &&
            outFile.length() > 0L &&
            (expectedSize <= 0L || outFile.length() == expectedSize) &&
            (apkUpdateTime <= 0L || outFile.lastModified() >= apkUpdateTime)

        if (isFresh) {
            return outFile
        }

        val tmpFile = File(outDir, "$fileName.tmp")
        ctx.assets.open(assetPath).use { input ->
            FileOutputStream(tmpFile).use { output ->
                val buf = ByteArray(64 * 1024)
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    output.write(buf, 0, n)
                }
                output.fd.sync()
            }
        }
        if (outFile.exists()) {
            outFile.delete()
        }
        if (!tmpFile.renameTo(outFile)) {
            tmpFile.copyTo(outFile, overwrite = true)
            tmpFile.delete()
        }
        return outFile
    }

    private fun createSession(modelPath: String): OrtSession {
        val threads = min(4, max(1, Runtime.getRuntime().availableProcessors()))

        val nnapiOpts = OrtSession.SessionOptions()
        try {
            nnapiOpts.setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            nnapiOpts.setIntraOpNumThreads(threads)
            nnapiOpts.addNnapi()
            val created = env.createSession(modelPath, nnapiOpts)
            activeProvider = "nnapi"
            return created
        } catch (_: Throwable) {
            // Fall back cleanly to CPU when NNAPI rejects fp16/subgraphs on a device SoC
        } finally {
            try {
                nnapiOpts.close()
            } catch (_: Throwable) {
            }
        }

        val cpuOpts = OrtSession.SessionOptions()
        try {
            cpuOpts.setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            cpuOpts.setIntraOpNumThreads(threads)
            val created = env.createSession(modelPath, cpuOpts)
            activeProvider = "cpu"
            return created
        } finally {
            try {
                cpuOpts.close()
            } catch (_: Throwable) {
            }
        }
    }

    private fun decodeOrientedBitmap(bytes: ByteArray, targetSize: Int): Bitmap {
        val orientation = try {
            ExifInterface(ByteArrayInputStream(bytes)).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        } catch (_: Throwable) {
            ExifInterface.ORIENTATION_NORMAL
        }

        val boundsOpts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, boundsOpts)
        var inSampleSize = 1
        if (boundsOpts.outHeight > targetSize && boundsOpts.outWidth > targetSize) {
            val halfH = boundsOpts.outHeight / 2
            val halfW = boundsOpts.outWidth / 2
            while ((halfH / inSampleSize) >= targetSize && (halfW / inSampleSize) >= targetSize) {
                inSampleSize *= 2
            }
        }

        val decodeOpts = BitmapFactory.Options().apply { this.inSampleSize = inSampleSize }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts)
            ?: throw IllegalArgumentException("ไม่สามารถถอดรหัสไฟล์ภาพได้")

        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> {
                matrix.setRotate(180f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.setRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.setRotate(-90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(-90f)
            else -> return decoded
        }

        val rotated = Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true)
        if (rotated !== decoded) {
            decoded.recycle()
        }
        return rotated
    }

    private fun getInputBuffers(inputSize: Int): Pair<FloatArray, FloatBuffer> {
        val needed = 3 * inputSize * inputSize
        var chw = cachedChw
        var buf = cachedInputBuffer
        if (cachedInputSize != inputSize || chw == null || buf == null || chw.size != needed) {
            chw = FloatArray(needed)
            buf = ByteBuffer.allocateDirect(needed * 4)
                .order(ByteOrder.nativeOrder())
                .asFloatBuffer()
            cachedInputSize = inputSize
            cachedChw = chw
            cachedInputBuffer = buf
        }
        return Pair(chw, buf)
    }

    private fun getLogitsBuffer(size: Int): FloatArray {
        val cur = cachedLogits
        if (cur != null && cur.size == size) {
            return cur
        }
        val created = FloatArray(size)
        cachedLogits = created
        return created
    }

    private fun runSync(imageBytes: ByteArray): JSObject {
        val t0 = System.nanoTime()
        val (ortSession, modelMeta, tables) = loadIfNeeded()

        val s = modelMeta.input
        val stride = modelMeta.outputStride

        var oriented: Bitmap? = null
        var resized: Bitmap? = null
        val nw: Int
        val nh: Int
        val pixels: IntArray

        try {
            oriented = decodeOrientedBitmap(imageBytes, s)
            val origW = oriented.width
            val origH = oriented.height
            if (origW <= 0 || origH <= 0) {
                throw IllegalArgumentException("ขนาดภาพไม่ถูกต้อง")
            }

            val scale = s.toDouble() / max(origW, origH).toDouble()
            nw = max(16, (origW * scale).roundToInt())
            nh = max(16, (origH * scale).roundToInt())

            resized = if (origW == nw && origH == nh) {
                oriented
            } else {
                Bitmap.createScaledBitmap(oriented, nw, nh, true)
            }
            pixels = IntArray(nw * nh)
            resized.getPixels(pixels, 0, nw, 0, 0, nw, nh)
        } finally {
            if (resized != null && resized !== oriented) {
                resized.recycle()
            }
            oriented?.recycle()
        }

        val planeSize = s * s
        val (chw, inputBuffer) = getInputBuffers(s)
        val lutR = tables.r
        val lutG = tables.g
        val lutB = tables.b

        for (y in 0 until s) {
            val sy = min(y, nh - 1)
            val rowOff = y * s
            val srcRowOff = sy * nw
            for (x in 0 until s) {
                val sx = min(x, nw - 1)
                val argb = pixels[srcRowOff + sx]
                val dst = rowOff + x
                chw[dst] = lutR[(argb ushr 16) and 0xFF]
                chw[planeSize + dst] = lutG[(argb ushr 8) and 0xFF]
                chw[2 * planeSize + dst] = lutB[argb and 0xFF]
            }
        }

        inputBuffer.clear()
        inputBuffer.put(chw)
        inputBuffer.rewind()

        val logits: FloatArray
        val gridH: Int
        val gridW: Int
        val numClasses: Int
        var foodLogit = 0f

        OnnxTensor.createTensor(
            env,
            inputBuffer,
            longArrayOf(1L, 3L, s.toLong(), s.toLong()),
        ).use { inputTensor ->
            ortSession.run(Collections.singletonMap("pixel_values", inputTensor)).use { result ->
                var segTensor: OnnxTensor? = null
                var foodTensor: OnnxTensor? = null
                for (entry in result) {
                    when (entry.key) {
                        "seg_logits" -> segTensor = entry.value as? OnnxTensor
                        "food_logit" -> foodTensor = entry.value as? OnnxTensor
                    }
                }
                val seg = segTensor ?: throw IllegalStateException("Missing seg_logits output")
                val shape = seg.info.shape
                if (shape.size != 4) {
                    throw IllegalStateException("Unexpected seg_logits shape")
                }
                numClasses = shape[1].toInt()
                gridH = shape[2].toInt()
                gridW = shape[3].toInt()
                val segBuf = seg.floatBuffer
                val segCount = segBuf.remaining()
                if (numClasses != modelMeta.classes.size || segCount != numClasses * gridH * gridW) {
                    throw IllegalStateException("Model output dimensions do not match model.json")
                }
                logits = getLogitsBuffer(segCount)
                segBuf.get(logits)

                if (foodTensor != null) {
                    val foodBuf = foodTensor.floatBuffer
                    if (foodBuf.remaining() > 0) {
                        foodLogit = foodBuf.get(0)
                    }
                }
            }
        }

        val cw = max(1, (nw.toDouble() / stride.toDouble()).roundToInt()).coerceAtMost(gridW)
        val ch = max(1, (nh.toDouble() / stride.toDouble()).roundToInt()).coerceAtMost(gridH)
        val mapArea = cw * ch
        val labels = IntArray(mapArea)
        val counts = IntArray(numClasses)
        val channelStride = gridH * gridW

        for (y in 0 until ch) {
            for (x in 0 until cw) {
                val gridIdx = y * gridW + x
                var bestC = 0
                var bestVal = logits[gridIdx]
                for (c in 1 until numClasses) {
                    val v = logits[c * channelStride + gridIdx]
                    if (v > bestVal) {
                        bestVal = v
                        bestC = c
                    }
                }
                labels[y * cw + x] = bestC
                counts[bestC] += 1
            }
        }

        // Drop specks (< 0.3% of cropped output map becomes background)
        val speckLimit = SPECK_THRESHOLD * mapArea.toDouble()
        var foodPixels = 0
        for (c in 1 until numClasses) {
            if (counts[c] > 0 && counts[c].toDouble() < speckLimit) {
                for (i in 0 until mapArea) {
                    if (labels[i] == c) {
                        labels[i] = 0
                    }
                }
                counts[0] += counts[c]
                counts[c] = 0
            } else {
                foodPixels += counts[c]
            }
        }

        val classAreas = JSObject()
        for (c in 0 until numClasses) {
            if (counts[c] > 0) {
                val frac = Math.round((counts[c].toDouble() / mapArea.toDouble()) * 1e4) / 1e4
                if (frac > 0.0) {
                    classAreas.put(modelMeta.classes[c], frac)
                }
            }
        }

        val foodProb = 1.0 / (1.0 + exp(-foodLogit.toDouble()))
        val overlayPngBase64 = if (foodPixels > 0) {
            renderOverlayPngBase64(labels, cw, ch, modelMeta.classes)
        } else {
            ""
        }
        val elapsedMs = ((System.nanoTime() - t0) / 1_000_000L).toInt()

        val out = JSObject()
        out.put("classAreas", classAreas)
        out.put("foodProb", foodProb)
        out.put("overlayPngBase64", overlayPngBase64)
        out.put("modelVersion", modelMeta.version)
        out.put("provider", activeProvider)
        out.put("ms", elapsedMs)
        return out
    }

    private fun renderOverlayPngBase64(
        labels: IntArray,
        width: Int,
        height: Int,
        classes: List<String>,
    ): String {
        val rgba = IntArray(width * height)
        for (i in labels.indices) {
            val clsIdx = labels[i]
            if (clsIdx <= 0 || clsIdx >= classes.size) continue
            val color = GROUP_COLORS[classes[clsIdx]] ?: continue
            rgba[i] = color
        }

        val small = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        var big: Bitmap? = null
        try {
            small.setPixels(rgba, 0, width, 0, 0, width, height)
            val bigW = width * 4
            val bigH = height * 4
            big = Bitmap.createBitmap(bigW, bigH, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(big)
            val paint = Paint(Paint.FILTER_BITMAP_FLAG)
            canvas.drawBitmap(small, Rect(0, 0, width, height), Rect(0, 0, bigW, bigH), paint)

            val baos = ByteArrayOutputStream()
            big.compress(Bitmap.CompressFormat.PNG, 100, baos)
            return Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
        } finally {
            small.recycle()
            big?.recycle()
        }
    }
}
