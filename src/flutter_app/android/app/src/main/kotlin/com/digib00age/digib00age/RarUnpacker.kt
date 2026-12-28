package com.digib00age.digib00age

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import android.os.RemoteException
import android.system.ErrnoException
import android.system.OsConstants
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.DataInputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.zip.CRC32

// Unpacks pages of a CBR into files for the reader (v2.9 Item 4), with
// libarchive, which runs in UnpackService's own process (v2.17 Item 4). The app
// reads the list of files itself (rar_reader.dart) and asks for pages by their
// place among the files that are not folders, in the order stored, with the
// size and CRC-32 each must come to. A page that doesn't is refused, not shown.
// Reports to Dart as it goes; never touches the archive but to read it.
class RarUnpacker(
    private val context: Context,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "digib00age/rar_unpacker")
    private val main = Handler(Looper.getMainLooper())
    private val running = ConcurrentHashMap<Int, AtomicBoolean>()
    // The pipe each job's pages come down, closed to cancel it.
    private val pipes = ConcurrentHashMap<Int, ParcelFileDescriptor>()

    private class Item(val ordinal: Int, val index: Int, val crc32: Long, val size: Long)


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
                    val job = (call.arguments as Number).toInt()
                    running[job]?.set(true)
                    try {
                        pipes.remove(job)?.close()
                    } catch (e: IOException) {
                        // Closed already.
                    }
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

    // The unpacking service, once bound (v2.17 Item 4). Jobs wait for it.
    private val lock = Object()
    private var service: Messenger? = null
    private var binding = false
    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            synchronized(lock) {
                service = binder?.let(::Messenger)
                lock.notifyAll()
            }
        }

        // It stopped, perhaps on a bad file; Android starts it again.
        override fun onServiceDisconnected(name: ComponentName?) {
            synchronized(lock) { service = null }
        }

        override fun onBindingDied(name: ComponentName?) {
            synchronized(lock) {
                service = null
                binding = false
            }
            try {
                context.unbindService(this)
            } catch (e: IllegalArgumentException) {
                // Already gone.
            }
        }
    }

    // The service, binding it first if need be; null if it can't be reached.
    private fun connected(): Messenger? {
        synchronized(lock) {
            if (!binding) {
                binding = context.bindService(
                    Intent(context, UnpackService::class.java), connection, Context.BIND_AUTO_CREATE)
                if (!binding) return null
            }
            val until = System.currentTimeMillis() + 10_000
            while (service == null) {
                val wait = until - System.currentTimeMillis()
                if (wait <= 0) return null
                lock.wait(wait)
            }
            return service
        }
    }

    // The reason the job ended early, or null if it did everything asked. The
    // archive is read by UnpackService, in a process of its own with no access
    // to anything (v2.17 Item 4); here its pages are checked and written.
    private fun unpack(
        job: Int,
        source: String,
        folder: File,
        items: List<Item>,
        cancel: AtomicBoolean,
    ): String? {
        val messenger = connected() ?: return "unreadable"
        val pipe = ParcelFileDescriptor.createPipe()
        val read = pipe[0]
        val write = pipe[1]
        pipes[job] = read
        try {
            open(source).use { file ->
                val message = Message.obtain(null, UnpackService.START)
                message.data = Bundle().apply {
                    putParcelable("source", file)
                    putParcelable("sink", write)
                    putIntArray("ordinals", items.map { it.ordinal }.toIntArray())
                    putIntArray("indices", items.map { it.index }.toIntArray())
                    putLongArray("sizes", items.map { it.size }.toLongArray())
                }
                try {
                    messenger.send(message)
                } catch (e: RemoteException) {
                    return "unreadable"
                }
            }
        } finally {
            // The service has its own copies.
            write.close()
        }
        val byIndex = items.associateBy { it.index }
        var left = items.size
        try {
            DataInputStream(BufferedInputStream(
                ParcelFileDescriptor.AutoCloseInputStream(read), 64 * 1024)).use { input ->
                while (true) {
                    if (cancel.get()) return "cancelled"
                    val index = input.readInt()
                    if (index == UnpackService.END) {
                        val ended = input.readInt()
                        return if (ended == UnpackService.JOB_DONE && left == 0) null else "unreadable"
                    }
                    val item = byIndex[index] ?: return "unreadable"
                    left--
                    val outcome = page(input, folder, item, cancel)
                    say("page", job, item.index, outcome)
                    // Closing the pipe stops the service.
                    if (outcome == "noSpace") return "noSpace"
                    if (outcome == "cancelled") return "cancelled"
                }
            }
            // Not reached: the loop only leaves by returning.
            return "unreadable"
        } catch (e: IOException) {
            // Cut short: cancelled, or the service stopped.
            return if (cancel.get()) "cancelled" else "unreadable"
        } finally {
            pipes.remove(job)
            read.close()
        }
    }

    // One page into <index>, by way of <index>.part, from what the service sends;
    // null if it came out right, otherwise why not. Never writes more than the
    // page's size.
    private fun page(
        input: DataInputStream,
        folder: File,
        item: Item,
        cancel: AtomicBoolean,
    ): String? {
        val part = File(folder, "${item.index}.part")
        val crc = CRC32()
        val chunk = ByteArray(256 * 1024)
        var total = 0L
        var outcome: String? = null
        var out: FileOutputStream? = null
        try {
            out = FileOutputStream(part)
        } catch (e: IOException) {
            outcome = if (isFull(e)) "noSpace" else "unreadable"
        }
        var ended = UnpackService.PAGE_DONE
        try {
            while (true) {
                val n = input.readInt()
                if (n <= 0) {
                    ended = n
                    break
                }
                if (n > chunk.size) throw IOException("Not a piece of a page")
                input.readFully(chunk, 0, n)
                if (cancel.get()) {
                    outcome = "cancelled"
                    break
                }
                // What can't be kept is still read, to reach the next page.
                if (outcome != null) continue
                total += n
                if (total > item.size) {
                    outcome = "mismatch"
                    continue
                }
                crc.update(chunk, 0, n)
                try {
                    out!!.write(chunk, 0, n)
                } catch (e: IOException) {
                    outcome = if (isFull(e)) "noSpace" else "unreadable"
                }
            }
        } finally {
            try {
                out?.close()
            } catch (e: IOException) {
                if (outcome == null) outcome = if (isFull(e)) "noSpace" else "unreadable"
            }
            if (outcome == "cancelled") part.delete()
        }
        if (outcome == null) {
            outcome = when (ended) {
                UnpackService.PAGE_TOO_LARGE -> "tooLarge"
                UnpackService.PAGE_UNREADABLE -> "unreadable"
                else -> if (total != item.size || crc.value != item.crc32) "mismatch" else null
            }
        }
        if (outcome != null) {
            part.delete()
            return outcome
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
