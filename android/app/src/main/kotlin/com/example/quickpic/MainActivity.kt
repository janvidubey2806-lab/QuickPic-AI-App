package com.example.quickpic

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.media.ExifInterface
import android.media.FaceDetector as AndroidFaceDetector
import android.media.MediaMetadataRetriever
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min

class MainActivity : FlutterActivity() {
    private val methodChannelName = "com.quickpic.smartphoto/video_encoder"
    private val progressChannelName = "com.quickpic.smartphoto/video_progress"
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var progressSink: EventChannel.EventSink? = null
    @Volatile
    private var cancelRequested = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, progressChannelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    progressSink = events
                }

                override fun onCancel(arguments: Any?) {
                    progressSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "generateVideo" -> {
                        @Suppress("UNCHECKED_CAST")
                        val photoPaths = call.argument<List<String>>("photoPaths") ?: emptyList()
                        val title = call.argument<String>("title") ?: "QuickPic Memories"
                        val caption = call.argument<String>("caption") ?: ""
                        val dateText = call.argument<String>("dateText") ?: ""
                        val template = call.argument<String>("template") ?: "slideshow"
                        val transition = call.argument<String>("transition") ?: "fade"
                        val durationSec = call.argument<Double>("durationSec") ?: 3.0
                        val audioPath = call.argument<String>("audioPath")
                        val outputPath = call.argument<String>("outputPath") ?: ""
                        val videoWidth = (call.argument<Int>("width") ?: 720).coerceIn(360, 1080)
                        val videoHeight = (call.argument<Int>("height") ?: 1280).coerceIn(640, 1920)

                        if (photoPaths.isEmpty() || outputPath.isEmpty()) {
                            result.error("INVALID_ARGS", "Photo paths and output path are required.", null)
                            return@setMethodCallHandler
                        }
                        val outDir = File(outputPath).parentFile ?: filesDir
                        if (!outDir.exists()) outDir.mkdirs()
                        val stat = android.os.StatFs(outDir.absolutePath)
                        val freeMb = stat.availableBytes / (1024L * 1024L)
                        if (freeMb < 100L) {
                            result.error(
                                "LOW_STORAGE",
                                "Insufficient storage ($freeMb MB free). At least 100 MB free space is required to render video.",
                                null
                            )
                            return@setMethodCallHandler
                        }
                        cancelRequested = false
                        executor.execute {
                            try {
                                val generated = encodeSlideshowMp4(
                                    photoPaths = photoPaths,
                                    title = title,
                                    caption = caption,
                                    dateText = dateText,
                                    template = template,
                                    transition = transition,
                                    durationSec = durationSec,
                                    audioPath = audioPath,
                                    outputPath = outputPath,
                                    videoWidth = videoWidth,
                                    videoHeight = videoHeight
                                )
                                mainHandler.post { result.success(generated) }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error("ENCODE_FAILED", e.message ?: "Video encoding failed", null)
                                }
                            }
                        }
                    }

                    "cancelVideo" -> {
                        cancelRequested = true
                        result.success(true)
                    }

                    "normalizeImage" -> {
                        val sourcePath = call.argument<String>("sourcePath") ?: ""
                        val destPath = call.argument<String>("destPath") ?: ""
                        val maxDim = call.argument<Int>("maxDim") ?: 1600
                        if (sourcePath.isEmpty() || destPath.isEmpty()) {
                            result.error("INVALID_ARGS", "sourcePath and destPath required", null)
                            return@setMethodCallHandler
                        }
                        executor.execute {
                            try {
                                val bmp = loadScaledBitmap(sourcePath, maxDim, maxDim)
                                    ?: throw IllegalStateException("Unsupported or unreadable image format")
                                val outFile = File(destPath)
                                outFile.parentFile?.mkdirs()
                                outFile.outputStream().use { out ->
                                    bmp.compress(Bitmap.CompressFormat.JPEG, 90, out)
                                }
                                val w = bmp.width
                                val h = bmp.height
                                bmp.recycle()
                                mainHandler.post {
                                    result.success(mapOf("width" to w, "height" to h, "path" to destPath))
                                }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error("IMAGE_DECODE_FAILED", e.message ?: "Failed to decode image", null)
                                }
                            }
                        }
                    }

                    "detectFaces" -> {
                        val imagePath = call.argument<String>("imagePath") ?: ""
                        val maxFaces = call.argument<Int>("maxFaces") ?: 10
                        if (imagePath.isEmpty()) {
                            result.error("INVALID_ARGS", "imagePath is required", null)
                            return@setMethodCallHandler
                        }
                        executor.execute {
                            try {
                                val detected = detectFacesNative(imagePath, maxFaces)
                                mainHandler.post { result.success(detected) }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error("NATIVE_FACE_DETECT_FAILED", e.message ?: "Face detection failed", null)
                                }
                            }
                        }
                    }

                    "extractVideoFrames" -> {
                        val videoPath = call.argument<String>("videoPath") ?: ""
                        val outputDir = call.argument<String>("outputDir") ?: ""
                        val maxFrames = call.argument<Int>("maxFrames") ?: 24
                        val maxDim = call.argument<Int>("maxDim") ?: 960
                        if (videoPath.isEmpty() || outputDir.isEmpty()) {
                            result.error("INVALID_ARGS", "videoPath and outputDir are required", null)
                            return@setMethodCallHandler
                        }
                        executor.execute {
                            try {
                                val out = extractVideoFramesNative(videoPath, outputDir, maxFrames, maxDim)
                                mainHandler.post { result.success(out) }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error("VIDEO_FRAME_EXTRACT_FAILED", e.message ?: "Frame extraction failed", null)
                                }
                            }
                        }
                    }

                    "trimVideoClip" -> {
                        val videoPath = call.argument<String>("videoPath") ?: ""
                        val outputPath = call.argument<String>("outputPath") ?: ""
                        val startMs = (call.argument<Number>("startMs") ?: 0).toLong()
                        val endMs = (call.argument<Number>("endMs") ?: 0).toLong()
                        if (videoPath.isEmpty() || outputPath.isEmpty() || endMs <= startMs) {
                            result.error("INVALID_ARGS", "videoPath, outputPath, and valid startMs < endMs are required", null)
                            return@setMethodCallHandler
                        }
                        executor.execute {
                            try {
                                val out = trimVideoClipNative(videoPath, outputPath, startMs, endMs)
                                mainHandler.post { result.success(out) }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error("VIDEO_TRIM_FAILED", e.message ?: "Video clip trim failed", null)
                                }
                            }
                        }
                    }

                    "openExternalUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        if (url.isEmpty()) {
                            result.error("INVALID_ARGS", "url is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("OPEN_URL_FAILED", e.message ?: "Could not open URL", null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun emitProgress(progress: Double) {
        mainHandler.post {
            progressSink?.success(progress.coerceIn(0.0, 1.0))
        }
    }

    private fun encodeSlideshowMp4(
        photoPaths: List<String>,
        title: String,
        caption: String,
        dateText: String,
        template: String,
        transition: String,
        durationSec: Double,
        audioPath: String?,
        outputPath: String,
        videoWidth: Int = 720,
        videoHeight: Int = 1280
    ): String {
        val width = if (videoWidth % 2 == 0) videoWidth else videoWidth - 1
        val height = if (videoHeight % 2 == 0) videoHeight else videoHeight - 1
        val fps = 24
        val framesPerPhoto = max(12, (durationSec * fps).toInt())
        val transFrames = min(10, framesPerPhoto / 3)
        val totalFrames = photoPaths.size * framesPerPhoto
        val totalDurationUs = (totalFrames.toLong() * 1_000_000L) / fps

        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()
        if (outFile.exists()) outFile.delete()

        val hasAudio = audioPath != null && File(audioPath).exists() && File(audioPath).length() > 44

        val videoFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, 2_800_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }

        val videoEncoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        videoEncoder.configure(videoFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val inputSurface = videoEncoder.createInputSurface()
        videoEncoder.start()

        val muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var videoTrackIndex = -1
        var audioTrackIndex = -1
        var muxerStarted = false

        var audioEncoder: MediaCodec? = null
        val sampleRate = 22050
        if (hasAudio) {
            val audioFormat = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, sampleRate, 1).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, 64_000)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384)
            }
            audioEncoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            audioEncoder.configure(audioFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            audioEncoder.start()
        }

        val bufferInfo = MediaCodec.BufferInfo()
        val accentColors = templateColors(template)
        val titlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = 44f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            setShadowLayer(8f, 0f, 3f, Color.argb(170, 0, 0, 0))
        }
        val subPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(235, 240, 244, 255)
            textSize = 27f
            setShadowLayer(6f, 0f, 2f, Color.argb(160, 0, 0, 0))
        }
        val tagPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = accentColors.first
            style = Paint.Style.FILL
        }
        val tagTextPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = 22f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }

        var currentBmp: Bitmap? = null
        var nextBmp: Bitmap? = null

        try {
            currentBmp = loadScaledBitmap(photoPaths[0], width, height)
            var frameIndex = 0

            for (photoIdx in photoPaths.indices) {
                if (cancelRequested) throw IllegalStateException("Video generation cancelled")
                if (photoIdx + 1 < photoPaths.size) {
                    nextBmp = loadScaledBitmap(photoPaths[photoIdx + 1], width, height)
                } else {
                    nextBmp = null
                }

                for (localFrame in 0 until framesPerPhoto) {
                    if (cancelRequested) throw IllegalStateException("Video generation cancelled")

                    val canvas = inputSurface.lockCanvas(null)
                    try {
                        renderFrame(
                            canvas = canvas,
                            width = width,
                            height = height,
                            current = currentBmp,
                            next = nextBmp,
                            localFrame = localFrame,
                            framesPerPhoto = framesPerPhoto,
                            transFrames = transFrames,
                            transition = transition,
                            title = title,
                            caption = caption,
                            dateText = dateText,
                            templateLabel = templateLabel(template),
                            accentColors = accentColors,
                            titlePaint = titlePaint,
                            subPaint = subPaint,
                            tagPaint = tagPaint,
                            tagTextPaint = tagTextPaint,
                            isFirstPhoto = photoIdx == 0
                        )
                    } finally {
                        inputSurface.unlockCanvasAndPost(canvas)
                    }

                    // Drain video encoder
                    while (true) {
                        val outIdx = videoEncoder.dequeueOutputBuffer(bufferInfo, 2000)
                        if (outIdx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                            break
                        } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                            if (videoTrackIndex == -1) {
                                videoTrackIndex = muxer.addTrack(videoEncoder.outputFormat)
                                if (!hasAudio || audioTrackIndex != -1) {
                                    muxer.start()
                                    muxerStarted = true
                                }
                            }
                        } else if (outIdx >= 0) {
                            val encoded = videoEncoder.getOutputBuffer(outIdx)
                            if (encoded != null && (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0 && bufferInfo.size > 0) {
                                if (!muxerStarted) {
                                    // Wait briefly if audio track is pending
                                    if (hasAudio && audioTrackIndex == -1 && audioEncoder != null) {
                                        audioTrackIndex = primeAudioFormat(audioEncoder, muxer)
                                    }
                                    if (!muxerStarted && videoTrackIndex != -1 && (!hasAudio || audioTrackIndex != -1)) {
                                        muxer.start()
                                        muxerStarted = true
                                    }
                                }
                                if (muxerStarted) {
                                    encoded.position(bufferInfo.offset)
                                    encoded.limit(bufferInfo.offset + bufferInfo.size)
                                    bufferInfo.presentationTimeUs = (frameIndex.toLong() * 1_000_000L) / fps
                                    muxer.writeSampleData(videoTrackIndex, encoded, bufferInfo)
                                }
                            }
                            videoEncoder.releaseOutputBuffer(outIdx, false)
                        }
                    }

                    frameIndex++
                    if (frameIndex % 4 == 0) {
                        emitProgress(0.82 * (frameIndex.toDouble() / totalFrames.toDouble()))
                    }
                }

                currentBmp?.recycle()
                currentBmp = nextBmp
                nextBmp = null
            }

            videoEncoder.signalEndOfInputStream()
            drainVideoEnd(videoEncoder, muxer, videoTrackIndex, muxerStarted, bufferInfo, totalFrames, fps)

            if (hasAudio && audioEncoder != null) {
                encodeAndMuxWavAudio(
                    wavPath = audioPath!!,
                    audioEncoder = audioEncoder,
                    muxer = muxer,
                    audioTrackIndexInitial = audioTrackIndex,
                    muxerStarted = muxerStarted,
                    totalDurationUs = totalDurationUs,
                    sampleRate = sampleRate
                )
            }
            emitProgress(1.0)
        } finally {
            currentBmp?.recycle()
            nextBmp?.recycle()
            try { videoEncoder.stop() } catch (_: Exception) {}
            try { videoEncoder.release() } catch (_: Exception) {}
            try { inputSurface.release() } catch (_: Exception) {}
            try { audioEncoder?.stop() } catch (_: Exception) {}
            try { audioEncoder?.release() } catch (_: Exception) {}
            try { if (muxerStarted) muxer.stop() } catch (_: Exception) {}
            try { muxer.release() } catch (_: Exception) {}
        }

        return outputPath
    }

    private fun primeAudioFormat(audioEncoder: MediaCodec, muxer: MediaMuxer): Int {
        val info = MediaCodec.BufferInfo()
        val inIdx = audioEncoder.dequeueInputBuffer(5000)
        if (inIdx >= 0) {
            val buf = audioEncoder.getInputBuffer(inIdx)
            buf?.clear()
            val zeros = ByteArray(2048)
            buf?.put(zeros)
            audioEncoder.queueInputBuffer(inIdx, 0, zeros.size, 0, 0)
        }
        for (i in 0..10) {
            val outIdx = audioEncoder.dequeueOutputBuffer(info, 5000)
            if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                return muxer.addTrack(audioEncoder.outputFormat)
            } else if (outIdx >= 0) {
                audioEncoder.releaseOutputBuffer(outIdx, false)
            }
        }
        return -1
    }

    private fun drainVideoEnd(
        encoder: MediaCodec,
        muxer: MediaMuxer,
        trackIndex: Int,
        muxerStarted: Boolean,
        info: MediaCodec.BufferInfo,
        totalFrames: Int,
        fps: Int
    ) {
        var guard = 0
        while (guard < 120) {
            guard++
            val outIdx = encoder.dequeueOutputBuffer(info, 5000)
            if (outIdx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                break
            } else if (outIdx >= 0) {
                val buf = encoder.getOutputBuffer(outIdx)
                if (muxerStarted && trackIndex != -1 && buf != null && (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0 && info.size > 0) {
                    buf.position(info.offset)
                    buf.limit(info.offset + info.size)
                    if (info.presentationTimeUs <= 0) {
                        info.presentationTimeUs = (totalFrames.toLong() * 1_000_000L) / fps
                    }
                    muxer.writeSampleData(trackIndex, buf, info)
                }
                val eos = (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                encoder.releaseOutputBuffer(outIdx, false)
                if (eos) break
            }
        }
    }

    private fun encodeAndMuxWavAudio(
        wavPath: String,
        audioEncoder: MediaCodec,
        muxer: MediaMuxer,
        audioTrackIndexInitial: Int,
        muxerStarted: Boolean,
        totalDurationUs: Long,
        sampleRate: Int
    ) {
        var audioTrack = audioTrackIndexInitial
        val file = RandomAccessFile(wavPath, "r")
        val fileLen = file.length()
        val dataStart = 44L
        if (fileLen <= dataStart) {
            file.close()
            return
        }

        val info = MediaCodec.BufferInfo()
        val chunk = ByteArray(2048)
        var bytesWritten = 0L
        var inputDone = false
        var outputDone = false
        var pos = dataStart

        while (!outputDone) {
            if (!inputDone) {
                val inIdx = audioEncoder.dequeueInputBuffer(5000)
                if (inIdx >= 0) {
                    val ptsUs = (bytesWritten * 1_000_000L) / (sampleRate * 2L)
                    if (ptsUs >= totalDurationUs) {
                        audioEncoder.queueInputBuffer(inIdx, 0, 0, ptsUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        file.seek(pos)
                        var read = file.read(chunk)
                        if (read <= 0) {
                            pos = dataStart
                            file.seek(pos)
                            read = file.read(chunk)
                        }
                        if (read > 0) {
                            pos += read
                            if (pos >= fileLen) pos = dataStart
                            val inBuf = audioEncoder.getInputBuffer(inIdx)
                            inBuf?.clear()
                            inBuf?.put(chunk, 0, read)
                            audioEncoder.queueInputBuffer(inIdx, 0, read, ptsUs, 0)
                            bytesWritten += read
                        }
                    }
                }
            }

            val outIdx = audioEncoder.dequeueOutputBuffer(info, 5000)
            if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                if (audioTrack == -1) {
                    audioTrack = muxer.addTrack(audioEncoder.outputFormat)
                }
            } else if (outIdx >= 0) {
                val outBuf = audioEncoder.getOutputBuffer(outIdx)
                if (muxerStarted && audioTrack != -1 && outBuf != null && (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0 && info.size > 0) {
                    outBuf.position(info.offset)
                    outBuf.limit(info.offset + info.size)
                    muxer.writeSampleData(audioTrack, outBuf, info)
                }
                if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                    outputDone = true
                }
                audioEncoder.releaseOutputBuffer(outIdx, false)
            }
        }
        file.close()
        emitProgress(0.96)
    }

    private fun renderFrame(
        canvas: Canvas,
        width: Int,
        height: Int,
        current: Bitmap?,
        next: Bitmap?,
        localFrame: Int,
        framesPerPhoto: Int,
        transFrames: Int,
        transition: String,
        title: String,
        caption: String,
        dateText: String,
        templateLabel: String,
        accentColors: Pair<Int, Int>,
        titlePaint: Paint,
        subPaint: Paint,
        tagPaint: Paint,
        tagTextPaint: Paint,
        isFirstPhoto: Boolean
    ) {
        canvas.drawColor(Color.rgb(10, 15, 30))

        val progress = localFrame.toFloat() / max(1, framesPerPhoto - 1).toFloat()
        val zoom = if (transition == "zoom") 1.0f + 0.08f * progress else 1.02f + 0.03f * progress

        if (current != null) {
            drawBitmapCenterCrop(canvas, current, width, height, zoom, 255, 0f)
        }

        val inTransition = next != null && localFrame >= framesPerPhoto - transFrames
        if (inTransition && next != null) {
            val t = (localFrame - (framesPerPhoto - transFrames)).toFloat() / max(1, transFrames).toFloat()
            when (transition) {
                "slide" -> {
                    val offsetX = width * (1f - t)
                    drawBitmapCenterCrop(canvas, next, width, height, 1.02f, 255, offsetX)
                }
                else -> {
                    val alpha = (t * 255).toInt().coerceIn(0, 255)
                    drawBitmapCenterCrop(canvas, next, width, height, 1.02f, alpha, 0f)
                }
            }
        }

        // Bottom scrim for readable text
        val scrimPaint = Paint().apply {
            shader = LinearGradient(
                0f, height * 0.58f, 0f, height.toFloat(),
                intArrayOf(Color.TRANSPARENT, Color.argb(215, 8, 12, 26)),
                null,
                Shader.TileMode.CLAMP
            )
        }
        canvas.drawRect(0f, height * 0.58f, width.toFloat(), height.toFloat(), scrimPaint)

        // Occasion pill badge
        val pillRect = RectF(44f, 64f, 44f + tagTextPaint.measureText(templateLabel) + 42f, 114f)
        canvas.drawRoundRect(pillRect, 25f, 25f, tagPaint)
        canvas.drawText(templateLabel, 65f, 97f, tagTextPaint)

        // Title & caption lower-third
        val bottomBase = height - 110f
        if (isFirstPhoto || caption.isEmpty()) {
            canvas.drawText(title.take(32), 44f, bottomBase - 46f, titlePaint)
        }
        val secondary = if (caption.isNotEmpty()) caption else dateText
        if (secondary.isNotEmpty()) {
            canvas.drawText(secondary.take(46), 44f, bottomBase, subPaint)
        }
        if (dateText.isNotEmpty() && caption.isNotEmpty()) {
            canvas.drawText(dateText.take(36), 44f, bottomBase + 38f, subPaint)
        }
    }

    private fun drawBitmapCenterCrop(
        canvas: Canvas,
        bmp: Bitmap,
        targetW: Int,
        targetH: Int,
        zoom: Float,
        alpha: Int,
        offsetX: Float
    ) {
        val bw = bmp.width.toFloat()
        val bh = bmp.height.toFloat()
        val baseScale = max(targetW / bw, targetH / bh) * zoom
        val drawW = bw * baseScale
        val drawH = bh * baseScale
        val left = (targetW - drawW) / 2f + offsetX
        val top = (targetH - drawH) / 2f
        val dst = RectF(left, top, left + drawW, top + drawH)
        val paint = Paint(Paint.FILTER_BITMAP_FLAG).apply { this.alpha = alpha }
        canvas.drawBitmap(bmp, Rect(0, 0, bmp.width, bmp.height), dst, paint)
    }

    private fun loadScaledBitmap(path: String, reqW: Int, reqH: Int): Bitmap? {
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, opts)
        var inSample = 1
        while (opts.outWidth / inSample > reqW * 2 || opts.outHeight / inSample > reqH * 2) {
            inSample *= 2
        }
        val decodeOpts = BitmapFactory.Options().apply { inSampleSize = inSample }
        val bmp = BitmapFactory.decodeFile(path, decodeOpts) ?: return null
        return applyExifOrientation(path, bmp)
    }

    private fun applyExifOrientation(path: String, bmp: Bitmap): Bitmap {
        return try {
            val exif = ExifInterface(path)
            val orientation = exif.getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL
            )
            val matrix = Matrix()
            when (orientation) {
                ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
                ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
                ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.preScale(-1f, 1f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.preScale(1f, -1f)
                else -> return bmp
            }
            val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, matrix, true)
            if (rotated != bmp) bmp.recycle()
            rotated
        } catch (_: Exception) {
            bmp
        }
    }

    private fun detectFacesNative(imagePath: String, maxFaces: Int): List<Map<String, Double>> {
        val raw = BitmapFactory.decodeFile(imagePath)
            ?: throw IllegalStateException("Could not decode image for face detection")
        val oriented = applyExifOrientation(imagePath, raw)
        val origW = oriented.width
        val origH = oriented.height

        // Scale down only if huge so Android FaceDetector runs fast, keeping scale factor
        val maxDim = 1024
        val scale = if (origW > maxDim || origH > maxDim) {
            maxDim.toFloat() / max(origW, origH).toFloat()
        } else {
            1.0f
        }
        val targetW = ((origW * scale).toInt() and -2).coerceAtLeast(2)
        val targetH = (origH * scale).toInt().coerceAtLeast(2)

        val scaled = if (targetW != origW || targetH != origH) {
            Bitmap.createScaledBitmap(oriented, targetW, targetH, true).also {
                if (oriented != it) oriented.recycle()
            }
        } else {
            oriented
        }

        val rgb565 = if (scaled.config == Bitmap.Config.RGB_565) {
            scaled
        } else {
            scaled.copy(Bitmap.Config.RGB_565, false).also {
                scaled.recycle()
            }
        }

        val found = Array<AndroidFaceDetector.Face?>(maxFaces) { null }
        val count = AndroidFaceDetector(rgb565.width, rgb565.height, maxFaces).findFaces(rgb565, found)
        val invScaleX = origW.toDouble() / rgb565.width.toDouble()
        val invScaleY = origH.toDouble() / rgb565.height.toDouble()
        rgb565.recycle()

        val out = ArrayList<Map<String, Double>>(count)
        val mid = android.graphics.PointF()
        for (i in 0 until count) {
            val f = found[i] ?: continue
            f.getMidPoint(mid)
            val eyeDist = f.eyesDistance()
            if (eyeDist <= 1f) continue
            val fw = eyeDist * 2.4
            val fh = eyeDist * 2.8
            val left = ((mid.x - fw / 2.0) * invScaleX).coerceIn(0.0, origW.toDouble())
            val top = ((mid.y - fh * 0.42) * invScaleY).coerceIn(0.0, origH.toDouble())
            val width = (fw * invScaleX).coerceAtMost(origW.toDouble() - left)
            val height = (fh * invScaleY).coerceAtMost(origH.toDouble() - top)
            out.add(
                mapOf(
                    "left" to left,
                    "top" to top,
                    "width" to width,
                    "height" to height,
                    "confidence" to f.confidence().toDouble()
                )
            )
        }
        return out
    }

    private fun extractVideoFramesNative(
        videoPath: String,
        outputDir: String,
        maxFrames: Int,
        maxDim: Int
    ): Map<String, Any> {
        val outDirFile = File(outputDir)
        if (!outDirFile.exists()) outDirFile.mkdirs()

        val retriever = MediaMetadataRetriever()
        val framePaths = ArrayList<String>()
        val timestampsMs = ArrayList<Long>()
        var durationMs = 0L
        var videoW = 0
        var videoH = 0
        var thumbnailPath = ""

        try {
            retriever.setDataSource(videoPath)
            durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L
            videoW = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                ?.toIntOrNull() ?: 0
            videoH = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                ?.toIntOrNull() ?: 0

            // Sample roughly 1 frame per second up to maxFrames so brief appearances are captured.
            val targetByDuration = if (durationMs > 0L) ((durationMs / 1000L).toInt() + 1) else 1
            val count = max(1, min(maxFrames, targetByDuration))
            val timestampsUs = ArrayList<Long>(count)
            if (durationMs <= 500L) {
                timestampsUs.add(0L)
            } else {
                val startUs = 200_000L.coerceAtMost((durationMs * 1000L) / 10L)
                val endUs = max(startUs, (durationMs * 1000L) - 200_000L)
                val step = if (count > 1) (endUs - startUs) / (count - 1) else 0L
                for (i in 0 until count) {
                    timestampsUs.add(startUs + i * step)
                }
            }

            for ((idx, tsUs) in timestampsUs.withIndex()) {
                val bmp = retriever.getFrameAtTime(tsUs, MediaMetadataRetriever.OPTION_CLOSEST)
                    ?: retriever.getFrameAtTime(tsUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    ?: continue
                val scale = if (bmp.width > maxDim || bmp.height > maxDim) {
                    maxDim.toFloat() / max(bmp.width, bmp.height).toFloat()
                } else {
                    1.0f
                }
                val scaled = if (scale < 1.0f) {
                    Bitmap.createScaledBitmap(
                        bmp,
                        max(1, (bmp.width * scale).toInt()),
                        max(1, (bmp.height * scale).toInt()),
                        true
                    ).also { if (it != bmp) bmp.recycle() }
                } else {
                    bmp
                }
                if (videoW == 0) videoW = scaled.width
                if (videoH == 0) videoH = scaled.height

                val frameFile = File(outDirFile, "frame_${idx}.jpg")
                frameFile.outputStream().use { out ->
                    scaled.compress(Bitmap.CompressFormat.JPEG, 88, out)
                }
                if (thumbnailPath.isEmpty()) {
                    val thumbFile = File(outDirFile, "thumb.jpg")
                    thumbFile.outputStream().use { out ->
                        scaled.compress(Bitmap.CompressFormat.JPEG, 82, out)
                    }
                    thumbnailPath = thumbFile.absolutePath
                }
                framePaths.add(frameFile.absolutePath)
                timestampsMs.add(tsUs / 1000L)
                scaled.recycle()
            }
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {}
        }

        return mapOf(
            "durationMs" to durationMs,
            "width" to videoW,
            "height" to videoH,
            "thumbnailPath" to thumbnailPath,
            "framePaths" to framePaths,
            "timestampsMs" to timestampsMs
        )
    }

    private fun trimVideoClipNative(
        videoPath: String,
        outputPath: String,
        startMs: Long,
        endMs: Long
    ): String {
        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()
        if (outFile.exists()) outFile.delete()

        val retriever = MediaMetadataRetriever()
        var rotationDegrees = 0
        try {
            retriever.setDataSource(videoPath)
            rotationDegrees = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                ?.toIntOrNull() ?: 0
        } catch (_: Exception) {
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {}
        }

        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        var muxerStarted = false
        try {
            extractor.setDataSource(videoPath)
            val trackCount = extractor.trackCount
            val muxerLocal = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = muxerLocal
            if (rotationDegrees != 0) {
                muxerLocal.setOrientationHint(rotationDegrees)
            }

            val trackIndexMap = HashMap<Int, Int>()
            var maxBufferSize = 1024 * 1024
            for (i in 0 until trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/") || mime.startsWith("audio/")) {
                    extractor.selectTrack(i)
                    val dstIndex = muxerLocal.addTrack(format)
                    trackIndexMap[i] = dstIndex
                    if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                        val size = format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
                        if (size > maxBufferSize) maxBufferSize = size
                    }
                }
            }

            if (trackIndexMap.isEmpty()) {
                throw IllegalStateException("No audio or video tracks found in $videoPath")
            }

            val startUs = max(0L, startMs * 1000L)
            val endUs = max(startUs + 500_000L, endMs * 1000L)

            muxerLocal.start()
            muxerStarted = true

            extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val buffer = ByteBuffer.allocate(maxBufferSize)
            val bufferInfo = MediaCodec.BufferInfo()
            var baseUs: Long? = null
            val lastPtsByTrack = HashMap<Int, Long>()

            while (true) {
                bufferInfo.offset = 0
                bufferInfo.size = extractor.readSampleData(buffer, 0)
                if (bufferInfo.size < 0) break

                val sampleTimeUs = extractor.sampleTime
                if (sampleTimeUs < 0) break
                if (sampleTimeUs > endUs + 500_000L) break

                val srcTrack = extractor.sampleTrackIndex
                val dstTrack = trackIndexMap[srcTrack]
                if (dstTrack != null && sampleTimeUs <= endUs) {
                    if (baseUs == null) baseUs = sampleTimeUs
                    var pts = max(0L, sampleTimeUs - baseUs)
                    val prev = lastPtsByTrack[dstTrack]
                    if (prev != null && pts <= prev) {
                        pts = prev + 1L
                    }
                    lastPtsByTrack[dstTrack] = pts
                    bufferInfo.presentationTimeUs = pts
                    bufferInfo.flags = extractor.sampleFlags
                    muxerLocal.writeSampleData(dstTrack, buffer, bufferInfo)
                }
                extractor.advance()
            }
        } finally {
            try {
                if (muxerStarted) muxer?.stop()
            } catch (_: Exception) {}
            try {
                muxer?.release()
            } catch (_: Exception) {}
            try {
                extractor.release()
            } catch (_: Exception) {}
        }

        return outputPath
    }

    private fun templateColors(template: String): Pair<Int, Int> {
        return when (template.lowercase()) {
            "birthday" -> Pair(Color.rgb(236, 72, 153), Color.rgb(124, 58, 237))
            "anniversary" -> Pair(Color.rgb(225, 29, 72), Color.rgb(217, 119, 6))
            "wedding" -> Pair(Color.rgb(217, 119, 6), Color.rgb(225, 29, 72))
            "travel" -> Pair(Color.rgb(14, 165, 233), Color.rgb(37, 99, 235))
            "family" -> Pair(Color.rgb(16, 185, 129), Color.rgb(37, 99, 235))
            else -> Pair(Color.rgb(37, 99, 235), Color.rgb(124, 58, 237))
        }
    }

    private fun templateLabel(template: String): String {
        return when (template.lowercase()) {
            "birthday" -> "BIRTHDAY MEMORIES"
            "anniversary" -> "ANNIVERSARY MEMORIES"
            "wedding" -> "WEDDING MEMORIES"
            "travel" -> "TRAVEL ADVENTURES"
            "family" -> "FAMILY MOMENTS"
            else -> "QUICKPIC MEMORIES"
        }
    }
}
