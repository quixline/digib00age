package com.digib00age.digib00age

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.Collections

// Handles local CBZ picking natively instead of via file_selector, which loads
// the entire picked document into a single Java byte array before returning
// it to Dart — comic archives commonly run 300+ MB and blow past Android's
// default 256 MB per-app heap ceiling (BUG-020). The picked document is not
// copied: the app is given its link, and reads it where it is through a file
// descriptor (v2.7 Item 5). One that can't be read that way is copied into the
// app's storage in fixed-size chunks, so memory use stays flat regardless of
// file size. Uses a broad "*/*" filter rather than a
// cbz-specific MIME type — Android's MIME mapping for .cbz has drifted across
// files depending on when each was indexed (some application/x-cbz, some
// application/vnd.comicbook+zip), and filtering on either one silently hides
// files with the other from being selectable (also BUG-020). The app's own
// zip reading validates the picked file's actual content afterward.
class MainActivity : FlutterActivity() {
    private val channelName = "digib00age/local_file_picker"
    // The app's copies of files that can't be read where they are. Kept until
    // taken off the list, and left out of Android's backup, which has little
    // room.
    private val copiesDir get() = File(noBackupFilesDir, "added")
    private val pickCbzRequestCode = 4242
    private var pendingResult: MethodChannel.Result? = null
    private val pickFolderRequestCode = 4243
    private var pendingFolderResult: MethodChannel.Result? = null
    // The files this app has written into folders since it started: the only
    // ones it will rename or delete there.
    private val made = Collections.synchronizedSet(mutableSetOf<String>())
    // Read and write: Move to a folder writes into an added folder.
    private val folderAccess =
        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION

    // BUG-017: FlutterActivity's default behavior auto-forwards any
    // ACTION_VIEW intent's data as a raw route push (Navigator.pushNamed on
    // the URI's path) before app_links' own uriLinkStream/getInitialLink
    // ever sees it — since a literal file path like
    // "/storage/emulated/0/Download/foo.cbz" isn't a registered route, that
    // crashes with "Could not find a generator for route" and swallows the
    // intent entirely. Disabling it lets app_links (see main.dart
    // _handleLink) be the single path that receives incoming intents.
    override fun shouldHandleDeeplinking(): Boolean = false

    // Unpacks the pages of a CBR for the reader (v2.9 Item 4).
    private var rarUnpacker: RarUnpacker? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        rarUnpacker = RarUnpacker(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            // Every call but the two pickers is about one link or path.
            fun uri() = Uri.parse(requireNotNull(call.arguments as? String) { "No URI provided" })
            // A named value of a call that takes several.
            fun named(key: String) =
                requireNotNull(call.argument<String>(key)) { "No $key provided" }
            when (call.method) {
                "pickCbz" -> {
                    pendingResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        type = "*/*"
                        addCategory(Intent.CATEGORY_OPENABLE)
                    }
                    startActivityForResult(intent, pickCbzRequestCode)
                }
                // The descriptor is detached: the app reads it and closes it.
                "openForReading" -> inBackground(result, "OPEN_FAILED") {
                    requireNotNull(contentResolver.openFileDescriptor(uri(), "r")) {
                        "Unable to open the file"
                    }.detachFd()
                }
                "copyToApp" -> inBackground(result, "COPY_FAILED") { copyToApp(uri()) }
                "deleteCopy" -> inBackground(result, "DELETE_FAILED") {
                    deleteCopy(requireNotNull(call.arguments as? String) { "No path provided" })
                    null
                }
                "releaseAccess" -> inBackground(result, "RELEASE_FAILED") {
                    try {
                        contentResolver.releasePersistableUriPermission(
                            uri(), Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    } catch (e: SecurityException) {
                        // It was never held.
                    }
                    null
                }
                // BUG-017: a .cbz opened from outside the app (file manager
                // "Open With") arrives as a content:// URI via the intent
                // filter in AndroidManifest.xml. It is described like a picked
                // file; access to it often can't be made lasting.
                "resolveSharedUri" -> inBackground(result, "RESOLVE_SHARED_URI_FAILED") {
                    describe(uri())
                }
                // v2.8 Item 3: folders added on the tablet.
                "pickFolder" -> {
                    pendingFolderResult = result
                    startActivityForResult(
                        Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), pickFolderRequestCode)
                }
                "listFolder" -> inBackground(result, "LIST_FAILED") { listFolder(uri()) }
                "releaseFolder" -> inBackground(result, "RELEASE_FAILED") {
                    try {
                        contentResolver.releasePersistableUriPermission(uri(), folderAccess)
                    } catch (e: SecurityException) {
                        // It was never held.
                    }
                    null
                }
                // v2.8 Item 6: Move to a folder.
                "copyIntoFolder" -> inBackground(result, "COPY_FAILED") {
                    copyIntoFolder(
                        File(named("source")),
                        folderIn(Uri.parse(named("tree")), Uri.parse(named("folder"))))
                }
                "namesInFolder" -> inBackground(result, "LIST_FAILED") {
                    namesIn(Uri.parse(named("tree")), Uri.parse(named("folder")))
                }
                "renameMade" -> inBackground(result, "RENAME_FAILED") {
                    renameMade(named("uri"), named("name"))
                }
                "deleteMade" -> inBackground(result, "DELETE_FAILED") {
                    deleteMade(requireNotNull(call.arguments as? String) { "No URI provided" })
                    null
                }
                else -> result.notImplemented()
            }
        }
    }

    // Reading a file's details can be slow, so none of it holds up the screen.
    private fun inBackground(result: MethodChannel.Result, errorCode: String, work: () -> Any?) {
        Thread {
            try {
                val value = work()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                runOnUiThread { result.error(errorCode, e.message, null) }
            }
        }.start()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == pickFolderRequestCode) {
            folderPicked(resultCode, data?.data)
            return
        }
        if (requestCode != pickCbzRequestCode) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pendingResult
        pendingResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result?.success(null)
            return
        }
        if (result == null) return
        inBackground(result, "PICK_CBZ_FAILED") { describe(uri) }
    }

    // Null if nothing was picked, or Android won't make access lasting.
    private fun folderPicked(resultCode: Int, tree: Uri?) {
        val result = pendingFolderResult ?: return
        pendingFolderResult = null
        if (resultCode != Activity.RESULT_OK || tree == null) {
            result.success(null)
            return
        }
        try {
            contentResolver.takePersistableUriPermission(tree, folderAccess)
        } catch (e: SecurityException) {
            result.success(null)
            return
        }
        inBackground(result, "PICK_FOLDER_FAILED") {
            val top = DocumentsContract.buildDocumentUriUsingTree(
                tree, DocumentsContract.getTreeDocumentId(tree))
            val name = try {
                queryDisplayName(top)
            } catch (e: Exception) {
                null
            }
            mapOf("uri" to tree.toString(), "name" to (name ?: "Folder"))
        }
    }

    // Every comic in a folder and its subfolders: names, sizes and dates only,
    // no file is opened. Fails if the folder itself can't be listed; a
    // subfolder that can't be is left out.
    private fun listFolder(tree: Uri): List<Map<String, Any?>> {
        val columns = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
        val found = mutableListOf<Map<String, Any?>>()
        // Folders still to be listed: their id, and their path from the top.
        val waiting = ArrayDeque<Pair<String, String>>()
        val seen = mutableSetOf<String>()
        waiting.add(DocumentsContract.getTreeDocumentId(tree) to "")
        while (waiting.isNotEmpty()) {
            val (id, path) = waiting.removeFirst()
            if (!seen.add(id)) continue
            try {
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
                val cursor = requireNotNull(
                    contentResolver.query(children, columns, null, null, null)
                ) { "Unable to list the folder" }
                cursor.use {
                    while (it.moveToNext()) {
                        val childId = it.getString(0) ?: continue
                        val name = it.getString(1) ?: continue
                        if (name.startsWith(".")) continue
                        if (it.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                            if (name != "__MACOSX") {
                                waiting.add(childId to if (path.isEmpty()) name else "$path/$name")
                            }
                        } else if (name.endsWith(".cbz", true) || name.endsWith(".cbr", true)) {
                            found.add(
                                mapOf(
                                    "uri" to DocumentsContract
                                        .buildDocumentUriUsingTree(tree, childId).toString(),
                                    "name" to name,
                                    "path" to path,
                                    "size" to it.getLong(3),
                                    "modified" to it.getLong(4),
                                )
                            )
                        }
                    }
                }
            } catch (e: Exception) {
                if (path.isEmpty()) throw e
            }
        }
        return found
    }

    // The picked folder, reached through the added folder that is or holds it,
    // so that what is written there has the link a listing gives.
    private fun folderIn(tree: Uri, folder: Uri): Uri =
        DocumentsContract.buildDocumentUriUsingTree(
            tree, DocumentsContract.getTreeDocumentId(folder))

    // A copy under a hidden name, which listings leave out until it is renamed.
    // Nothing is left behind if it can't be written whole.
    private fun copyIntoFolder(source: File, folder: Uri): String {
        val copy = requireNotNull(
            DocumentsContract.createDocument(
                contentResolver, folder, "application/octet-stream",
                ".digib00age-${System.currentTimeMillis()}.part")
        ) { "Unable to create a file in the folder" }
        made.add(copy.toString())
        try {
            source.inputStream().use { input ->
                requireNotNull(contentResolver.openFileDescriptor(copy, "w")) {
                    "Unable to write the copy"
                }.use { descriptor ->
                    FileOutputStream(descriptor.fileDescriptor).use { output ->
                        input.copyTo(output, 64 * 1024)
                        output.flush()
                        // On storage before the app's own copy is deleted.
                        descriptor.fileDescriptor.sync()
                    }
                }
            }
        } catch (e: Exception) {
            try {
                deleteMade(copy.toString())
            } catch (deleting: Exception) {
                // Hidden, so it does no harm.
            }
            throw e
        }
        return copy.toString()
    }

    private fun namesIn(tree: Uri, folder: Uri): List<String> {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(
            tree, DocumentsContract.getTreeDocumentId(folder))
        val cursor = requireNotNull(
            contentResolver.query(
                children, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null, null, null)
        ) { "Unable to list the folder" }
        val names = mutableListOf<String>()
        cursor.use {
            while (it.moveToNext()) {
                it.getString(0)?.let(names::add)
            }
        }
        return names
    }

    private fun renameMade(link: String, name: String): String {
        check(made.contains(link)) { "Not a file this app made" }
        // No new link means the old one still holds.
        val renamed = DocumentsContract
            .renameDocument(contentResolver, Uri.parse(link), name)
            ?.toString() ?: link
        made.remove(link)
        made.add(renamed)
        return renamed
    }

    private fun deleteMade(link: String) {
        check(made.contains(link)) { "Not a file this app made" }
        check(DocumentsContract.deleteDocument(contentResolver, Uri.parse(link))) {
            "Unable to delete the copy"
        }
        made.remove(link)
    }

    // What the app needs to read a picked or shared file where it is. Access is made
    // lasting where Android allows, so that it can be opened again later.
    private fun describe(uri: Uri): Map<String, Any?> {
        val lasting = try {
            contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            true
        } catch (e: SecurityException) {
            false
        }
        val displayName = queryDisplayName(uri)
        return mapOf(
            "uri" to uri.toString(),
            "name" to (displayName ?: "Comic"),
            "lasting" to lasting,
            // Where this file's copy was kept before files were read in place.
            "oldPath" to displayName?.let { File(cacheDir, it).absolutePath },
            "provider" to providerName(uri),
        )
    }

    // The name of the app providing a link, where Android says.
    private fun providerName(uri: Uri): String? {
        val authority = uri.authority ?: return null
        val provider = packageManager.resolveContentProvider(authority, 0) ?: return null
        return provider.loadLabel(packageManager).toString()
    }

    private fun copyToApp(uri: Uri): String {
        val name = queryDisplayName(uri)?.replace('/', '_')
            ?.takeUnless { it == "." || it == ".." }
            ?: "picked_${System.currentTimeMillis()}.cbz"
        // A folder for each source, so that two files of one name don't
        // overwrite each other, and picking one again replaces its own copy.
        val source = MessageDigest.getInstance("SHA-256")
            .digest(uri.toString().toByteArray())
            .joinToString("") { "%02x".format(it) }
        val folder = File(copiesDir, source)
        folder.mkdirs()
        val outFile = File(folder, name)
        // Written to one side, so that a failure leaves an earlier copy whole.
        val part = File(folder, ".part")
        try {
            contentResolver.openInputStream(uri).use { input ->
                requireNotNull(input) { "Unable to open input stream for $uri" }
                FileOutputStream(part).use { output ->
                    val buffer = ByteArray(64 * 1024)
                    var read: Int
                    while (input.read(buffer).also { read = it } != -1) {
                        output.write(buffer, 0, read)
                    }
                }
            }
            check(part.renameTo(outFile)) { "Unable to keep the copy of $uri" }
        } finally {
            part.delete()
            // Only goes if nothing was kept in it.
            folder.delete()
        }
        return outFile.absolutePath
    }

    // Deletes only a copy the app made: any other path is the user's own file.
    private fun deleteCopy(path: String) {
        val file = File(path).canonicalFile
        val folder = file.parentFile ?: return
        if (folder.parentFile != copiesDir.canonicalFile) return
        file.delete()
        folder.delete()
    }

    private fun queryDisplayName(uri: Uri): String? {
        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (idx >= 0 && cursor.moveToFirst()) {
                return cursor.getString(idx)
            }
        }
        return null
    }
}
