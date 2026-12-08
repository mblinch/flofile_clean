package com.example.caption_writer_flutter

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var pendingPick: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "caption_writer/cloud_folder",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> pickFolder(result)
                "savedName" -> result.success(prefs().getString(KEY_NAME, null))
                "clear" -> {
                    prefs().edit().remove(KEY_URI).remove(KEY_NAME).apply()
                    result.success(null)
                }
                "copyFiles" -> {
                    val subfolder = call.argument<String>("subfolder") ?: ""
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    Thread {
                        val out = CloudFolderCopier(this).copy(savedTreeUri(), subfolder, paths)
                        runOnUiThread { result.success(out) }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun prefs() = getSharedPreferences("flofile_cloud_folder", Context.MODE_PRIVATE)

    private fun savedTreeUri(): Uri? = prefs().getString(KEY_URI, null)?.let(Uri::parse)

    private fun pickFolder(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("already_picking", "Picker already open", null)
            return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
        }
        try {
            startActivityForResult(intent, REQUEST_PICK)
        } catch (e: Exception) {
            pendingPick = null
            result.error("no_picker", e.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_PICK) return
        val result = pendingPick ?: return
        pendingPick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        try {
            contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        } catch (_: Exception) {
        }
        val name = CloudFolderCopier(this).displayName(uri)
        prefs().edit().putString(KEY_URI, uri.toString()).putString(KEY_NAME, name).apply()
        result.success(name)
    }

    companion object {
        private const val REQUEST_PICK = 4711
        private const val KEY_URI = "tree_uri"
        private const val KEY_NAME = "name"
    }
}

/// Writes local files into a Storage Access Framework folder tree.
private class CloudFolderCopier(private val context: Context) {
    private val resolver = context.contentResolver

    fun displayName(tree: Uri): String {
        val docId = DocumentsContract.getTreeDocumentId(tree)
        val docUri = DocumentsContract.buildDocumentUriUsingTree(tree, docId)
        val name = queryString(docUri, DocumentsContract.Document.COLUMN_DISPLAY_NAME) ?: docId
        val authority = tree.authority?.lowercase() ?: ""
        val provider = when {
            authority.contains("dropbox") -> "Dropbox"
            authority.contains("google") -> "Google Drive"
            else -> null
        }
        return if (provider != null && !name.contains(provider)) "$provider › $name" else name
    }

    fun copy(tree: Uri?, subfolder: String, paths: List<String>): List<Map<String, Any>> {
        if (tree == null) {
            return paths.map { mapOf("path" to it, "ok" to false, "error" to "Choose the cloud folder again") }
        }
        val dir: Uri = try {
            var current = DocumentsContract.buildDocumentUriUsingTree(
                tree,
                DocumentsContract.getTreeDocumentId(tree),
            )
            for (part in subfolder.split('/').filter { it.isNotEmpty() }) {
                current = findChild(tree, current, part)?.first
                    ?: DocumentsContract.createDocument(
                        resolver,
                        current,
                        DocumentsContract.Document.MIME_TYPE_DIR,
                        part,
                    )
                    ?: throw IllegalStateException("Could not create $part")
            }
            current
        } catch (e: Exception) {
            return paths.map { mapOf("path" to it, "ok" to false, "error" to "Folder: ${e.message}") }
        }

        return paths.map { path ->
            try {
                val source = File(path)
                val existing = findChild(tree, dir, source.name)
                if (existing != null && existing.second == source.length()) {
                    mapOf("path" to path, "ok" to true)
                } else {
                    existing?.let { DocumentsContract.deleteDocument(resolver, it.first) }
                    val target = DocumentsContract.createDocument(resolver, dir, mimeFor(source.name), source.name)
                        ?: throw IllegalStateException("Could not create ${source.name}")
                    resolver.openOutputStream(target, "w").use { out ->
                        requireNotNull(out) { "Could not open ${source.name}" }
                        source.inputStream().use { it.copyTo(out) }
                    }
                    mapOf("path" to path, "ok" to true)
                }
            } catch (e: Exception) {
                mapOf("path" to path, "ok" to false, "error" to (e.message ?: "Copy failed"))
            }
        }
    }

    /// (uri, size) of the child named [name] under [parent], or null.
    private fun findChild(tree: Uri, parent: Uri, name: String): Pair<Uri, Long>? {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(
            tree,
            DocumentsContract.getDocumentId(parent),
        )
        resolver.query(
            children,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_SIZE,
            ),
            null,
            null,
            null,
        )?.use { c ->
            while (c.moveToNext()) {
                if (c.getString(1) == name) {
                    val uri = DocumentsContract.buildDocumentUriUsingTree(tree, c.getString(0))
                    val size = if (c.isNull(2)) -1L else c.getLong(2)
                    return uri to size
                }
            }
        }
        return null
    }

    private fun queryString(uri: Uri, column: String): String? = try {
        resolver.query(uri, arrayOf(column), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }
    } catch (_: Exception) {
        null
    }

    private fun mimeFor(name: String): String = when (name.substringAfterLast('.', "").lowercase()) {
        "jpg", "jpeg" -> "image/jpeg"
        "png" -> "image/png"
        "tif", "tiff" -> "image/tiff"
        else -> "application/octet-stream"
    }
}
