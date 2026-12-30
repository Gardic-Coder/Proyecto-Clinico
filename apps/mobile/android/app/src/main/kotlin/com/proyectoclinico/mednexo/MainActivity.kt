package com.proyectoclinico.mednexo

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import kotlin.math.min

class MainActivity : FlutterFragmentActivity() {
    private val channelName = "mednexo/audio_decoder"
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PdfExporterChannel.channelName)
            .setMethodCallHandler(PdfExporterChannel(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AppUpdaterChannel.channelName)
            .setMethodCallHandler(AppUpdaterChannel(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AppIconChannel.channelName)
            .setMethodCallHandler(AppIconChannel(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DeviceSecurityChannel.channelName)
            .setMethodCallHandler(DeviceSecurityChannel(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "decodeToWav16kMono") {
                    val inputPath = call.argument<String>("inputPath")
                    val outputPath = call.argument<String>("outputPath")
                    if (inputPath.isNullOrEmpty() || outputPath.isNullOrEmpty()) {
                        result.error("invalid_args", "inputPath y outputPath requeridos", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            decodeAudioToWav16kMono(inputPath, outputPath)
                            mainHandler.post { result.success(outputPath) }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error("decode_error", e.message ?: "Error al decodificar audio", null)
                            }
                        }
                    }
                } else {
                    result.notImplemented()
                }
            }
    }

    /**
     * Decodifica cualquier formato de audio soportado por Android (mp3, m4a, ogg, opus,
     * aac, flac, wav, 3gp) a PCM 16-bit mono 16 kHz en formato WAV usando MediaExtractor
     * y MediaCodec nativos sin dependencias externas.
     */
    private fun decodeAudioToWav16kMono(inputPath: String, outputPath: String) {
        val extractor = MediaExtractor()
        extractor.setDataSource(inputPath)

        var audioTrack = -1
        var format: MediaFormat? = null
        for (i in 0 until extractor.trackCount) {
            val f = extractor.getTrackFormat(i)
            val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith("audio/")) {
                audioTrack = i
                format = f
                break
            }
        }
        if (audioTrack < 0 || format == null) {
            extractor.release()
            throw IllegalArgumentException("El archivo no contiene una pista de audio válida")
        }

        extractor.selectTrack(audioTrack)
        val mime = format.getString(MediaFormat.KEY_MIME)!!
        var sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channelCount = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)

        val codec = MediaCodec.createDecoderByType(mime)
        codec.configure(format, null, null, 0)
        codec.start()

        val pcmOut = ByteArrayOutputStream()
        val info = MediaCodec.BufferInfo()
        var sawInputEOS = false
        var sawOutputEOS = false

        try {
            while (!sawOutputEOS) {
                if (!sawInputEOS) {
                    val inIdx = codec.dequeueInputBuffer(10_000)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx)!!
                        val sampleSize = extractor.readSampleData(inBuf, 0)
                        if (sampleSize < 0) {
                            codec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            sawInputEOS = true
                        } else {
                            codec.queueInputBuffer(inIdx, 0, sampleSize, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(info, 10_000)
                if (outIdx >= 0) {
                    val outBuf = codec.getOutputBuffer(outIdx)
                    if (outBuf != null && info.size > 0) {
                        val chunk = ByteArray(info.size)
                        outBuf.position(info.offset)
                        outBuf.limit(info.offset + info.size)
                        outBuf.get(chunk)
                        pcmOut.write(chunk)
                    }
                    codec.releaseOutputBuffer(outIdx, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        sawOutputEOS = true
                    }
                } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val outFmt = codec.outputFormat
                    if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                        sampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    }
                    if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                        channelCount = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    }
                }
            }
        } finally {
            codec.stop()
            codec.release()
            extractor.release()
        }

        val rawBytes = pcmOut.toByteArray()
        val shortCount = rawBytes.size / 2
        val shorts = ShortArray(shortCount)
        ByteBuffer.wrap(rawBytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(shorts)

        // Downmix a mono
        val monoFrames = shortCount / channelCount.coerceAtLeast(1)
        val mono = ShortArray(monoFrames)
        if (channelCount <= 1) {
            System.arraycopy(shorts, 0, mono, 0, monoFrames)
        } else {
            for (i in 0 until monoFrames) {
                var sum = 0
                val base = i * channelCount
                for (c in 0 until channelCount) {
                    sum += shorts[base + c].toInt()
                }
                mono[i] = (sum / channelCount).toShort()
            }
        }

        // Resampling lineal a 16 kHz
        val targetRate = 16000
        val resampled = if (sampleRate == targetRate || mono.isEmpty()) {
            mono
        } else {
            val outLen = ((mono.size.toLong() * targetRate) / sampleRate).toInt().coerceAtLeast(1)
            val ratio = sampleRate.toDouble() / targetRate.toDouble()
            ShortArray(outLen) { i ->
                val srcPos = i * ratio
                val idx0 = srcPos.toInt().coerceIn(0, mono.size - 1)
                val idx1 = min(idx0 + 1, mono.size - 1)
                val frac = srcPos - idx0
                val sample = mono[idx0] * (1.0 - frac) + mono[idx1] * frac
                sample.toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
            }
        }

        writeWavFile(File(outputPath), resampled, targetRate)
    }

    private fun writeWavFile(file: File, pcm: ShortArray, sampleRate: Int) {
        val dataSize = pcm.size * 2
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray(Charsets.US_ASCII))
        header.putInt(36 + dataSize)
        header.put("WAVE".toByteArray(Charsets.US_ASCII))
        header.put("fmt ".toByteArray(Charsets.US_ASCII))
        header.putInt(16) // PCM chunk size
        header.putShort(1) // PCM format
        header.putShort(1) // mono
        header.putInt(sampleRate)
        header.putInt(sampleRate * 2) // byte rate
        header.putShort(2) // block align
        header.putShort(16) // bits per sample
        header.put("data".toByteArray(Charsets.US_ASCII))
        header.putInt(dataSize)

        val pcmBytes = ByteBuffer.allocate(dataSize).order(ByteOrder.LITTLE_ENDIAN)
        pcmBytes.asShortBuffer().put(pcm)

        FileOutputStream(file).use { out ->
            out.write(header.array())
            out.write(pcmBytes.array())
        }
    }

    override fun onResume() {
        super.onResume()
        PdfExporterChannel.cleanupExportsDir(this, maxAgeMs = 5 * 60 * 1000L)
        AppUpdaterChannel.cleanupUpdatesDir(this)
    }

    override fun onDestroy() {
        PdfExporterChannel.cleanupExportsDir(this, maxAgeMs = 0L)
        super.onDestroy()
    }
}
