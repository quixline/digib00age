package com.digib00age.digib00age

import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import me.zhanghai.android.libarchive.Archive
import me.zhanghai.android.libarchive.ArchiveEntry
import me.zhanghai.android.libarchive.ArchiveException
import java.io.BufferedOutputStream
import java.io.DataOutputStream
import java.io.IOException
import java.nio.ByteBuffer

// Where libarchive reads a CBR (v2.17 Item 4). It runs in a process of its own
// that Android gives no access to anything: not the app's files, the user's
// folders or the network. It is handed the comic as an open file and a pipe,
// and sends back down the pipe the pages it was asked for. A file crafted to
// break libarchive can reach only this.
//
// What goes down the pipe, all numbers big-endian:
//   for each page asked for, in the order the archive holds them:
//     its index; then pieces of it, each its length and its bytes; then
//     PAGE_DONE, or PAGE_UNREADABLE if it couldn't be read, or PAGE_TOO_LARGE;
//   then END, and JOB_DONE or JOB_UNREADABLE.
// Never more than one byte past a page's size is sent.
class UnpackService : Service() {
    companion object {
        const val START = 1
        const val END = -1
        const val PAGE_DONE = 0
        const val PAGE_UNREADABLE = -1
        const val PAGE_TOO_LARGE = -2
        const val JOB_DONE = 0
        const val JOB_UNREADABLE = 1
        // As in zip_reader.dart.
        const val MAX_PAGE_BYTES = 128L * 1024 * 1024
    }

    private lateinit var thread: HandlerThread
    private lateinit var messenger: Messenger

    override fun onCreate() {
        super.onCreate()
        thread = HandlerThread("unpack").apply { start() }
        messenger = Messenger(object : Handler(thread.looper) {
            override fun handleMessage(msg: Message) {
                if (msg.what != START) return
                val data = msg.data
                // One job at a time per comic; each on its own thread, so a
                // job being cancelled doesn't hold up the next.
                val source = data.fileDescriptor("source") ?: return
                val sink = data.fileDescriptor("sink")
                if (sink == null) {
                    source.close()
                    return
                }
                val ordinals = data.getIntArray("ordinals") ?: IntArray(0)
                val indices = data.getIntArray("indices") ?: IntArray(0)
                val sizes = data.getLongArray("sizes") ?: LongArray(0)
                Thread { run(source, sink, ordinals, indices, sizes) }.start()
            }
        })
    }

    override fun onBind(intent: Intent?): IBinder = messenger.binder

    override fun onDestroy() {
        thread.quitSafely()
        super.onDestroy()
    }

    private fun Bundle.fileDescriptor(key: String): ParcelFileDescriptor? =
        if (Build.VERSION.SDK_INT >= 33) {
            getParcelable(key, ParcelFileDescriptor::class.java)
        } else {
            @Suppress("DEPRECATION")
            getParcelable(key)
        }

    private fun run(
        source: ParcelFileDescriptor,
        sink: ParcelFileDescriptor,
        ordinals: IntArray,
        indices: IntArray,
        sizes: LongArray,
    ) {
        try {
            DataOutputStream(BufferedOutputStream(
                ParcelFileDescriptor.AutoCloseOutputStream(sink), 64 * 1024)).use { out ->
                val ended = try {
                    unpack(source, out, ordinals, indices, sizes)
                } catch (e: ArchiveException) {
                    // Before IOException, which it is a kind of.
                    JOB_UNREADABLE
                } catch (e: IOException) {
                    // The pipe was closed: the job was cancelled.
                    return
                } catch (e: Exception) {
                    JOB_UNREADABLE
                }
                out.writeInt(END)
                out.writeInt(ended)
            }
        } catch (e: IOException) {
            // Cancelled while ending.
        } finally {
            source.close()
        }
    }

    // JOB_DONE once every page asked for has been sent.
    private fun unpack(
        source: ParcelFileDescriptor,
        out: DataOutputStream,
        ordinals: IntArray,
        indices: IntArray,
        sizes: LongArray,
    ): Int {
        val wanted = HashMap<Int, Int>()
        for (i in ordinals.indices) wanted[ordinals[i]] = i
        var left = wanted.size
        val buffer = ByteBuffer.allocateDirect(256 * 1024)
        val bytes = ByteArray(buffer.capacity())
        val archive = Archive.readNew()
        val entry = ArchiveEntry.new2(archive)
        try {
            Archive.readSupportFormatRar(archive)
            Archive.readSupportFormatRar5(archive)
            // Without this a RAR4 with non-ASCII names can't be opened at all:
            // the library is built unable to ask Android for the character set.
            Archive.setCharset(archive, "UTF-8".toByteArray())
            Archive.readOpenFd(archive, source.fd, 64 * 1024L)

            var ordinal = 0
            while (left > 0) {
                if (!nextHeader(archive, entry)) break
                if (ArchiveEntry.filetype(entry) and 0xF000 == 0x4000) continue
                val at = wanted[ordinal++]
                if (at == null) {
                    Archive.readDataSkip(archive)
                    continue
                }
                left--
                out.writeInt(indices[at])
                out.writeInt(page(archive, buffer, bytes, out, sizes[at]))
            }
        } finally {
            ArchiveEntry.free(entry)
            try {
                Archive.free(archive)
            } catch (e: ArchiveException) {
                // Closing what was only read.
            }
        }
        // The archive ended before every page asked for was found.
        return if (left > 0) JOB_UNREADABLE else JOB_DONE
    }

    // Sends one page's bytes, stopping one byte past [size]; says how it ended.
    private fun page(
        archive: Long,
        buffer: ByteBuffer,
        bytes: ByteArray,
        out: DataOutputStream,
        size: Long,
    ): Int {
        if (size > MAX_PAGE_BYTES) {
            Archive.readDataSkip(archive)
            return PAGE_TOO_LARGE
        }
        var total = 0L
        try {
            while (total <= size) {
                buffer.clear()
                Archive.readData(archive, buffer)
                buffer.flip()
                val n = minOf(buffer.remaining().toLong(), size + 1 - total).toInt()
                if (n <= 0) break
                buffer.get(bytes, 0, n)
                out.writeInt(n)
                out.write(bytes, 0, n)
                total += n
            }
        } catch (e: ArchiveException) {
            return PAGE_UNREADABLE
        }
        return PAGE_DONE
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
}
