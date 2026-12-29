package com.tingreader.client

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/**
 * Decodes a time window of a local audio file into 16 kHz mono Float32 PCM
 * using Android's built-in MediaExtractor + MediaCodec.
 */
class AudioPcmDecoder {
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "decodeWindow" -> {
                val path = call.argument<String>("path")
                val startSeconds = call.argument<Double>("startSeconds") ?: 0.0
                val durationSeconds = call.argument<Double>("durationSeconds") ?: 20.0
                if (path.isNullOrBlank()) {
                    result.error("invalid_args", "Audio path is required", null)
                    return
                }
                executor.execute {
                    try {
                        val decoded = decodeWindow(path, max(0.0, startSeconds), max(0.5, durationSeconds))
                        mainHandler.post { result.success(decoded) }
                    } catch (err: Throwable) {
                        mainHandler.post {
                            result.error(
                                "decode_failed",
                                err.message ?: err.javaClass.simpleName,
                                null
                            )
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun dispose() {
        executor.shutdownNow()
    }

    private fun decodeWindow(
        path: String,
        startSeconds: Double,
        durationSeconds: Double
    ): Map<String, Any> {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(path)
            var audioTrackIndex = -1
            var trackFormat: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    trackFormat = format
                    break
                }
            }
            if (audioTrackIndex < 0 || trackFormat == null) {
                throw IllegalStateException("No audio track found in $path")
            }

            extractor.selectTrack(audioTrackIndex)
            val mime = trackFormat.getString(MediaFormat.KEY_MIME)
                ?: throw IllegalStateException("Missing audio MIME type")
            val totalDurationUs = if (trackFormat.containsKey(MediaFormat.KEY_DURATION)) {
                trackFormat.getLong(MediaFormat.KEY_DURATION)
            } else {
                -1L
            }

            val startUs = (startSeconds * 1_000_000.0).toLong()
            val endUs = ((startSeconds + durationSeconds) * 1_000_000.0).toLong()
            val feedStopUs = endUs + 350_000L

            if (totalDurationUs > 0 && startUs >= totalDurationUs) {
                return mapOf(
                    "pcmBytes" to ByteArray(0),
                    "sampleRate" to TARGET_SAMPLE_RATE,
                    "reachedEnd" to true,
                    "actualStartSeconds" to startSeconds,
                    "durationSeconds" to 0.0
                )
            }

            if (startUs > 0) {
                extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            }

            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(trackFormat, null, null, 0)
            codec.start()

            var sampleRate = trackFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channelCount = trackFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT

            val monoAccumulator = FloatAccumulator()
            val bufferInfo = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var reachedEndOfStream = false
            var firstAcceptedUs: Long? = null

            while (!outputDone) {
                if (!inputDone) {
                    val inputIndex = codec.dequeueInputBuffer(TIMEOUT_US)
                    if (inputIndex >= 0) {
                        val inputBuffer = codec.getInputBuffer(inputIndex)
                        if (inputBuffer != null) {
                            val sampleSize = extractor.readSampleData(inputBuffer, 0)
                            val sampleTimeUs = extractor.sampleTime
                            if (sampleSize < 0 || sampleTimeUs < 0) {
                                codec.queueInputBuffer(
                                    inputIndex,
                                    0,
                                    0,
                                    0,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                inputDone = true
                                reachedEndOfStream = true
                            } else if (sampleTimeUs > feedStopUs) {
                                codec.queueInputBuffer(
                                    inputIndex,
                                    0,
                                    0,
                                    sampleTimeUs,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                inputDone = true
                            } else {
                                codec.queueInputBuffer(
                                    inputIndex,
                                    0,
                                    sampleSize,
                                    sampleTimeUs,
                                    0
                                )
                                extractor.advance()
                            }
                        }
                    }
                }

                val outputIndex = codec.dequeueOutputBuffer(bufferInfo, TIMEOUT_US)
                when {
                    outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFormat = codec.outputFormat
                        if (outFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            sampleRate = outFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        }
                        if (outFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            channelCount = max(1, outFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                            outFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)
                        ) {
                            pcmEncoding = outFormat.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        }
                    }
                    outputIndex >= 0 -> {
                        val outBuffer = codec.getOutputBuffer(outputIndex)
                        if (outBuffer != null && bufferInfo.size > 0) {
                            outBuffer.position(bufferInfo.offset)
                            outBuffer.limit(bufferInfo.offset + bufferInfo.size)
                            val bytesPerSample = when (pcmEncoding) {
                                AudioFormat.ENCODING_PCM_FLOAT -> 4
                                AudioFormat.ENCODING_PCM_8BIT -> 1
                                else -> 2
                            }
                            val frameBytes = bytesPerSample * channelCount
                            val totalFrames = bufferInfo.size / max(1, frameBytes)
                            if (totalFrames > 0 && sampleRate > 0) {
                                val frameStartUs = bufferInfo.presentationTimeUs
                                val frameDurationUs = (totalFrames * 1_000_000L) / sampleRate
                                val frameEndUs = frameStartUs + frameDurationUs

                                if (frameEndUs > startUs && frameStartUs < endUs) {
                                    val skipFrames = if (frameStartUs < startUs) {
                                        (((startUs - frameStartUs) * sampleRate) / 1_000_000L)
                                            .toInt()
                                            .coerceIn(0, totalFrames)
                                    } else {
                                        0
                                    }
                                    val maxFramesToTake = if (frameEndUs > endUs) {
                                        (((endUs - frameStartUs) * sampleRate) / 1_000_000L)
                                            .toInt()
                                            .coerceIn(skipFrames, totalFrames)
                                    } else {
                                        totalFrames
                                    }
                                    val takeFrames = maxFramesToTake - skipFrames
                                    if (takeFrames > 0) {
                                        if (firstAcceptedUs == null) {
                                            firstAcceptedUs =
                                                frameStartUs + (skipFrames * 1_000_000L) / sampleRate
                                        }
                                        appendMonoFrames(
                                            outBuffer,
                                            bufferInfo.offset + skipFrames * frameBytes,
                                            takeFrames,
                                            channelCount,
                                            pcmEncoding,
                                            monoAccumulator
                                        )
                                    }
                                }
                                if (frameEndUs >= endUs) {
                                    outputDone = true
                                }
                            }
                        }
                        codec.releaseOutputBuffer(outputIndex, false)
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            outputDone = true
                        }
                    }
                }
            }

            val monoSamples = monoAccumulator.toArray()
            val resampled = resampleLinear(monoSamples, sampleRate, TARGET_SAMPLE_RATE)
            val byteBuffer = ByteBuffer.allocate(resampled.size * 4).order(ByteOrder.LITTLE_ENDIAN)
            for (sample in resampled) {
                byteBuffer.putFloat(sample)
            }
            val actualStartSec = (firstAcceptedUs ?: startUs) / 1_000_000.0
            val actualDurationSec = resampled.size.toDouble() / TARGET_SAMPLE_RATE.toDouble()
            val reachedEnd = reachedEndOfStream ||
                (totalDurationUs > 0 && endUs >= totalDurationUs - 100_000L)

            return mapOf(
                "pcmBytes" to byteBuffer.array(),
                "sampleRate" to TARGET_SAMPLE_RATE,
                "reachedEnd" to reachedEnd,
                "actualStartSeconds" to actualStartSec,
                "durationSeconds" to actualDurationSec
            )
        } finally {
            try {
                codec?.stop()
            } catch (_: Throwable) {
            }
            try {
                codec?.release()
            } catch (_: Throwable) {
            }
            try {
                extractor.release()
            } catch (_: Throwable) {
            }
        }
    }

    private fun appendMonoFrames(
        buffer: ByteBuffer,
        startOffset: Int,
        frameCount: Int,
        channelCount: Int,
        pcmEncoding: Int,
        out: FloatAccumulator
    ) {
        val dup = buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        dup.position(startOffset)
        val invChannels = 1.0f / channelCount.toFloat()
        when (pcmEncoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> {
                for (i in 0 until frameCount) {
                    var sum = 0f
                    for (ch in 0 until channelCount) {
                        sum += dup.float
                    }
                    out.add((sum * invChannels).coerceIn(-1.0f, 1.0f))
                }
            }
            AudioFormat.ENCODING_PCM_8BIT -> {
                for (i in 0 until frameCount) {
                    var sum = 0f
                    for (ch in 0 until channelCount) {
                        val unsigned = dup.get().toInt() and 0xFF
                        sum += (unsigned - 128) / 128.0f
                    }
                    out.add((sum * invChannels).coerceIn(-1.0f, 1.0f))
                }
            }
            else -> {
                for (i in 0 until frameCount) {
                    var sum = 0f
                    for (ch in 0 until channelCount) {
                        sum += dup.short.toFloat() / 32768.0f
                    }
                    out.add((sum * invChannels).coerceIn(-1.0f, 1.0f))
                }
            }
        }
    }

    private fun resampleLinear(
        input: FloatArray,
        srcRate: Int,
        dstRate: Int
    ): FloatArray {
        if (input.isEmpty() || srcRate <= 0 || srcRate == dstRate) return input
        val ratio = srcRate.toDouble() / dstRate.toDouble()
        val outLength = max(1, ceil(input.size / ratio).toInt())
        val output = FloatArray(outLength)
        val lastIndex = input.size - 1
        for (i in 0 until outLength) {
            val srcPos = i * ratio
            val idx = floor(srcPos).toInt().coerceIn(0, lastIndex)
            val nextIdx = min(idx + 1, lastIndex)
            val frac = (srcPos - idx).toFloat()
            output[i] = input[idx] * (1f - frac) + input[nextIdx] * frac
        }
        return output
    }

    private class FloatAccumulator {
        private var data = FloatArray(16000)
        private var size = 0

        fun add(value: Float) {
            if (size >= data.size) {
                data = data.copyOf(data.size * 2)
            }
            data[size++] = value
        }

        fun toArray(): FloatArray = data.copyOf(size)
    }

    companion object {
        private const val TARGET_SAMPLE_RATE = 16000
        private const val TIMEOUT_US = 10_000L
    }
}
