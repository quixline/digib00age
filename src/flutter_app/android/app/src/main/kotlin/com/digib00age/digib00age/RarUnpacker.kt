package com.digib00age.digib00age

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.system.ErrnoException
import android.system.OsConstants
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import me.zhanghai.android.libarchive.Archive
import me.zhanghai.android.libarchive.ArchiveEntry
import me.zhanghai.android.libarchive.ArchiveException
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.zip.CRC32

// Unpacks pages of a CBR into files for the reader (v2.9 Item 4), with
// libarchive. The app reads the list of files itself (rar_reader.dart) and asks
// for pages by their place among the files that are not folders, in the order
// stored, with the size and CRC-32 each must come to. A page that doesn't is
// refused, not shown. Reports to Dart as it goes; never touches the archive but
// to read it.
class RarUnpacker(
    private val context: Context,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "digib00age/rar_unpacker")
    private val main = Handler(Looper.getMainLooper())
    private val running = ConcurrentHashMap<Int, AtomicBoolean>()

    private class Item(val ordinal: Int, val index: Int, val crc32: Long, val size: Long)

    private companion object {
        // The largest page unpacked, as in zip_reader.dart (v2.17 Item 3). The
        // app never asks for a bigger one; this holds whatever it is asked.
        const val MAX_PAGE_BYTES = 128L * 1024 * 1024
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val arguments = requireNotNull(call.arguments as? Map<*, *>)
                    val job = (arguments["job"] as Number).toInt()
                    val cancel = AtomicBoolean(false)
                    running[job] = cancel
                    val items = (arguments["items"] as List<*>).map {
                        val m = it as Map<*, *>
                        Item(
                            (m["ordinal"] as Number).toInt(),
                            (m["index"] as Number).toInt(),
                            (m["crc32"] as Number).toLong(),
                            (m["size"] as Number).toLong(),
                        )
                    }
                    val source = arguments["source"] as String
                    val folder = File(arguments["folder"] as String)
                    Thread {
                        val error = try {
                            unpack(job, source, folder, items, cancel)
                        } catch (e: Exception) {
                            if (isFull(e)) "noSpace" else "unreadable"
                        }
                        running.remove(job)
                        say("done", job, error = error)
                    }.start()
                    result.success(null)
                }
                "cancel" -> {
                    running[(call.arguments as Number).toInt()]?.set(true)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    // Tells Dart, on the main thread.
    private fun say(method: String, job: Int, index: Int? = null, error: String? = null) {
        val arguments = HashMap<String, Any?>()
        arguments["job"] = job
        if (index != null) arguments["index"] = index
        if (error != null) arguments["error"] = error
        main.post { channel.invokeMethod(method, arguments) }
    }

    private fun open(source: String): ParcelFileDescriptor =
        if (source.startsWith("content://")) {
            requireNotNull(context.contentResolver.openFileDescriptor(Uri.parse(source), "r")) {
                "Unable to open the file"
            }
        } else {
            ParcelFileDescriptor.open(File(source), ParcelFileDescriptor.MODE_READ_ONLY)
        }

    // The reason the job ended early, or null if it did everything asked.
    private fun unpack(
        job: Int,
        source: String,
        folder: File,
        items: List<Item>,
        cancel: AtomicBoolean,
    ): String? {
        val wanted = items.associateBy { it.ordinal }
        var left = wanted.size
        val buffer = ByteBuffer.allocateDirect(256 * 1024)
        open(source).use { file ->
            val archive = Archive.readNew()
            val entry = ArchiveEntry.new2(archive)
            try {
                Archive.readSupportFormatRar(archive)
                Archive.readSupportFormatRar5(archive)
                // Without this a RAR4 with non-ASCII names can't be opened at all:
                // the library is built unable to ask Android for the character set.
                Archive.setCharset(archive, "UTF-8".toByteArray())
                Archive.readOpenFd(archive, file.fd, 64 * 1024L)

                var ordinal = 0
                while (left > 0) {
                    if (cancel.get()) return "cancelled"
                    if (!nextHeader(archive, entry)) break
                    if (ArchiveEntry.filetype(entry) and 0xF000 == 0x4000) continue
                    val item = wanted[ordinal++]
                    if (item == null) {
                        Archive.readDataSkip(archive)
                        continue
                    }
                    left--
                    val outcome = page(archive, buffer, folder, item, cancel)
                    say("page", job, item.index, outcome)
                    if (outcome == "noSpace") return "noSpace"
                    if (outcome == "cancelled") return "cancelled"
                }
            } finally {
                ArchiveEntry.free(entry)
                try {
                    Archive.free(archive)
                } catch (e: ArchiveException) {
                    // Closing what was only read.
                }
            }
        }
        // The archive ended before every page asked for was found.
        return if (left > 0) "unreadable" else null
    }

    // The wrapper throws on a warning too, and then the entry is still filled
    // in: it is kept if it has a name.
    private fun nextHeader(archive: Long, entry: Long): Boolean {
        try {
            return Archive.readNextHeader2(archive, entry) != 0L
        } catch (e: ArchiveException) {
            if (ArchiveEntry.pathname(entry) == null && ArchiveEntry.pathnameUtf8(entry) == null) {
                throw e
            }
            return true
        }
    }

    // One page into <index>, by way of <index>.part; null if it came out right,
    // otherwise why not. Never writes more than the page's size.
    private fun page(
        archive: Long,
        buffer: ByteBuffer,
        folder: File,
        item: Item,
        cancel: AtomicBoolean,
    ): String? {
        if (item.size > MAX_PAGE_BYTES) {
            Archive.readDataSkip(archive)
            return "tooLarge"
        }
        val part = File(folder, "${item.index}.part")
        val crc = CRC32()
        var total = 0L
        try {
            FileOutputStream(part).use { out ->
                while (true) {
                    if (cancel.get()) {
                        part.delete()
                        return "cancelled"
                    }
                    buffer.clear()
                    Archive.readData(archive, buffer)
                    buffer.flip()
                    if (!buffer.hasRemaining()) break
                    total += buffer.remaining()
                    // More than the page should be: nothing past its size is
                    // written.
                    if (total > item.size) break
                    crc.update(buffer.duplicate())
                    while (buffer.hasRemaining()) out.channel.write(buffer)
                }
            }
        } catch (e: ArchiveException) {
            part.delete()
            return "unreadable"
        } catch (e: IOException) {
            part.delete()
            return if (isFull(e)) "noSpace" else "unreadable"
        }
        if (total != item.size || crc.value != item.crc32) {
            part.delete()
            return "mismatch"
        }
        val done = File(folder, "${item.index}")
        if (!part.renameTo(done)) {
            part.delete()
            return "unreadable"
        }
        return null
    }

    private fun isFull(e: Throwable): Boolean {
        var cause: Throwable? = e
        while (cause != null) {
            if (cause is ErrnoException && cause.errno == OsConstants.ENOSPC) return true
            if (cause.message?.contains("ENOSPC") == true ||
                cause.message?.contains("No space left") == true
            ) {
                return true
            }
            cause = cause.cause
        }
        return false
    }
}
