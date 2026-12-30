package com.aimesh.player

import android.Manifest
import android.app.ActivityManager
import android.app.PendingIntent
import android.content.ContentUris
import android.content.ContentValues
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.util.Size
import android.app.ApplicationExitInfo
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.OrientationEventListener
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 原生能力，都走一个通道 "hazel/native"（Dart 侧见 lib/native.dart）：
 * - 应用内更新：报版本号、交给系统安装器（下载和校验在 Dart 里做）
 * - 崩溃上报：系统记录的退出原因（ApplicationExitInfo）+ Java 层崩溃堆栈 + 设备信息；SharedPreferences 名字沿用旧版，
 *   从 1.3.x 覆盖升级后不会把已经报过的记录再报一遍
 * - 横竖屏、震动
 * - 本机视频：列出系统媒体库里的视频和缩略图（lib/local.dart）
 * - 从手机里删视频（lib/delete.dart）：安卓 11 起由系统弹框问一声，更早的由 App 自己问
 * - 直接播本机文件：content:// 地址的文件名、系统文件选择器（lib/openfile.dart）
 */
private const val PICK_VIDEO = 4101
private const val PICK_SUB = 4103
private const val PIP_TOGGLE = "com.aimesh.player.PIP_TOGGLE"
private const val ASK_VIDEO = 4102
private const val ASK_WRITE = 4104
private const val DELETE = 4105
private const val EXTERNAL_DOCS = "com.android.externalstorage.documents"
private const val MEDIA_DOCS = "com.android.providers.media.documents"

class MainActivity : FlutterActivity() {
    private val diagPrefs get() = getSharedPreferences("hazel_diag", Context.MODE_PRIVATE)
    private var channel: MethodChannel? = null
    private var pickResult: MethodChannel.Result? = null

    /** 别的应用「分享」过来的视频（app_links 只管「打开」）：冷启动时先攒着，Dart 准备好后用 takeOpened 取走，之后来的直接推 */
    private val sharedPending = mutableListOf<String>()
    private var dartReady = false
    private fun takeShared(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND) return
        @Suppress("DEPRECATION")
        val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM) ?: return
        // 这条已经收下了：系统重建界面时别再播一遍
        intent.action = Intent.ACTION_MAIN
        if (dartReady) channel?.invokeMethod("openFile", uri.toString()) else sharedPending.add(uri.toString())
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        takeShared(intent)
    }

    /**
     * 手机实际拿成横的还是竖的（界面本身锁定方向，所以要自己看传感器）。只在变化时通知 Dart，带回差，
     * 并且尊重系统的「自动旋转」开关。
     */
    private var physical = "portrait"
    private val orientationListener by lazy {
        object : OrientationEventListener(this) {
            override fun onOrientationChanged(deg: Int) {
                if (deg == ORIENTATION_UNKNOWN) return
                val autoRotate = try { Settings.System.getInt(contentResolver, Settings.System.ACCELEROMETER_ROTATION) == 1 } catch (_: Exception) { true }
                if (!autoRotate) return
                val next = when {
                    deg in 60..120 || deg in 240..300 -> "landscape"
                    deg <= 25 || deg >= 335 -> "portrait"
                    else -> physical
                }
                if (next != physical) {
                    physical = next
                    channel?.invokeMethod("physical", next)
                }
            }
        }
    }

    /* ── 画中画：正在放片时离开应用（回桌面 / 切到别的应用），画面缩成小窗接着放 ── */
    private var pipArmed = false
    private var pipPlaying = false
    private var pipW = 16
    private var pipH = 9
    private val pipReceiver = object : android.content.BroadcastReceiver() {
        override fun onReceive(c: Context?, i: Intent?) { channel?.invokeMethod("pipToggle", null) }
    }

    private fun pipParams(): android.app.PictureInPictureParams {
        // 系统只接受 1:2.39 到 2.39:1 之间的比例
        var w = pipW.coerceAtLeast(1); var h = pipH.coerceAtLeast(1)
        if (w * 100 > h * 239) { w = 239; h = 100 } else if (h * 100 > w * 239) { w = 100; h = 239 }
        val pi = android.app.PendingIntent.getBroadcast(this, 0, Intent(PIP_TOGGLE).setPackage(packageName), android.app.PendingIntent.FLAG_IMMUTABLE)
        val label = if (pipPlaying) "Pause" else "Play"
        val icon = android.graphics.drawable.Icon.createWithResource(this, if (pipPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play)
        val b = android.app.PictureInPictureParams.Builder()
            .setAspectRatio(android.util.Rational(w, h))
            .setActions(listOf(android.app.RemoteAction(icon, label, label, pi)))
        if (Build.VERSION.SDK_INT >= 31) b.setAutoEnterEnabled(pipArmed && pipPlaying).setSeamlessResizeEnabled(true)
        return b.build()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // 安卓 12 起由系统自己进（上面的 setAutoEnterEnabled）；更老的要在这里手动进
        if (Build.VERSION.SDK_INT in 26..30 && pipArmed && pipPlaying) {
            try {
                channel?.invokeMethod("pip", true)
                enterPictureInPictureMode(pipParams())
            } catch (_: Exception) { channel?.invokeMethod("pip", false) }
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: android.content.res.Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        channel?.invokeMethod("pip", isInPictureInPictureMode)
    }

    override fun onResume() {
        super.onResume()
        if (orientationListener.canDetectOrientation()) orientationListener.enable()
    }

    override fun onPause() {
        orientationListener.disable()
        super.onPause()
    }

    /**
     * 界面被销毁（按返回键退出、系统在后台回收界面）时，把整个进程一起结束。
     * 不这样做的话进程往往还留着：正在播的 mpv 内核没人关，它的线程接着去调 Dart 那边已经不存在的回调，
     * 结果是退出瞬间或者下次打开后一放片就原生崩溃（SIGSEGV / SIGABRT，栈里是 msg_wakeup）——“第一次进远端偶尔闪退”。
     * 要在 super.onDestroy()（它才去销毁 Flutter 引擎）之前结束，中间不留空档；halt 不跑收尾钩子，系统记成正常的自行退出。
     */
    override fun onDestroy() {
        if (!isChangingConfigurations) Runtime.getRuntime().halt(0)
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Java / Kotlin 层未捕获的异常：先把堆栈写进 files/java-crash.txt（下次打开时随崩溃报告上传），再交给系统原来的处理
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        val crashFile = File(filesDir, "java-crash.txt")
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                val sw = java.io.StringWriter()
                error.printStackTrace(java.io.PrintWriter(sw))
                crashFile.writeText("time=" + System.currentTimeMillis() + " thread=" + thread.name + "\n" + sw.toString().take(30000))
            } catch (_: Throwable) { }
            previous?.uncaughtException(thread, error)
        }
        super.onCreate(savedInstanceState)
        takeShared(intent)
        androidx.core.content.ContextCompat.registerReceiver(this, pipReceiver, android.content.IntentFilter(PIP_TOGGLE), androidx.core.content.ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, "hazel/native")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getInfo" -> {
                        val pi = packageManager.getPackageInfo(packageName, 0)
                        @Suppress("DEPRECATION")
                        val code = if (Build.VERSION.SDK_INT >= 28) pi.longVersionCode else pi.versionCode.toLong()
                        result.success(mapOf(
                            "versionCode" to code,
                            "versionName" to (pi.versionName ?: ""),
                            "updateDir" to updateDir().absolutePath,
                            "canInstall" to (Build.VERSION.SDK_INT < 26 || packageManager.canRequestPackageInstalls()),
                            "model" to (Build.MANUFACTURER + " " + Build.MODEL),
                            "android" to (Build.VERSION.RELEASE + " (API " + Build.VERSION.SDK_INT + ")"),
                        ))
                    }
                    "install" -> {
                        // 只装我们自己下载到 cache/updates 里的 apk
                        val f = File(call.argument<String>("path")!!).canonicalFile
                        if (f.parentFile != updateDir().canonicalFile || !f.name.endsWith(".apk") || !f.exists()) {
                            result.error("bad_path", "安装包路径不对", null); return@setMethodCallHandler
                        }
                        val uri = FileProvider.getUriForFile(this, "$packageName.updates", f)
                        startActivity(Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        })
                        result.success(true)
                    }
                    "share" -> {
                        val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, call.argument<String>("url")).putExtra(Intent.EXTRA_TITLE, call.argument<String>("title"))
                        startActivity(Intent.createChooser(send, null))
                        result.success(true)
                    }
                    // 用浏览器打开网页（没有能打开的应用会抛异常，下面统一回错误）
                    "openUrl" -> {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url"))).addCategory(Intent.CATEGORY_BROWSABLE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(true)
                    }
                    "openInstallSettings" -> {
                        startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                        result.success(true)
                    }
                    "exitInfo" -> result.success(exitInfo())
                    "ackExitInfo" -> {
                        val newest = (call.argument<Number>("newest") ?: 0).toLong()
                        diagPrefs.edit()
                            .putLong("acked", maxOf(newest, diagPrefs.getLong("acked", 0L)))
                            .putLong("ackedRender", System.currentTimeMillis())
                            .commit()
                        File(filesDir, "java-crash.txt").delete()
                        result.success(true)
                    }
                    "orientation" -> {
                        requestedOrientation = when (call.argument<String>("mode")) {
                            "landscape" -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                            "portrait" -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                            else -> ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                        }
                        result.success(true)
                    }
                    "localVideos" -> {
                        if (hasVideoPermission()) { queryVideos(result); return@setMethodCallHandler }
                        if (call.argument<Boolean>("ask") != true) { result.success(null); return@setMethodCallHandler }
                        videosResult?.success(null)
                        videosResult = result
                        requestPermissions(arrayOf(videoPermission), ASK_VIDEO)
                    }
                    "renameVideo" -> renameVideo(call.argument<String>("uri")!!, call.argument<String>("name")!!, result)
                    "deleteVideos" -> deleteVideos(call.argument<List<String>>("uris")!!, call.argument<Boolean>("sure") == true, result)
                    "videoThumb" -> {
                        val id = (call.argument<Number>("id") ?: 0).toLong()
                        Thread {
                            var bytes: ByteArray? = null
                            try {
                                val uri = ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id)
                                @Suppress("DEPRECATION")
                                val bmp = if (Build.VERSION.SDK_INT >= 29) contentResolver.loadThumbnail(uri, if (resources.configuration.smallestScreenWidthDp >= 600) Size(640, 360) else Size(396, 222), null)
                                    else MediaStore.Video.Thumbnails.getThumbnail(contentResolver, id, MediaStore.Video.Thumbnails.MINI_KIND, null)
                                if (bmp != null) {
                                    val out = java.io.ByteArrayOutputStream()
                                    bmp.compress(Bitmap.CompressFormat.JPEG, 80, out)
                                    bytes = out.toByteArray()
                                }
                            } catch (_: Throwable) { }
                            runOnUiThread { result.success(bytes) }
                        }.start()
                    }
                    "takeOpened" -> {
                        dartReady = true
                        result.success(sharedPending.toList())
                        sharedPending.clear()
                    }
                    "displayName" -> {
                        var name: String? = null
                        val uri = Uri.parse(call.argument<String>("uri")!!)
                        try {
                            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                                if (c.moveToFirst()) name = c.getString(0)
                            }
                        } catch (_: Exception) { }
                        result.success(name ?: uri.lastPathSegment)
                    }
                    "pickVideo" -> {
                        pickResult?.success(null)
                        pickResult = result
                        // 有的文件管理器把 mkv / ts 报成 octet-stream，所以也放行
                        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("video/*", "application/x-matroska", "application/octet-stream"))
                        }, PICK_VIDEO)
                    }
                    "setPip" -> {
                        pipArmed = call.argument<Boolean>("armed") == true
                        pipPlaying = call.argument<Boolean>("playing") == true
                        pipW = call.argument<Number>("w")?.toInt() ?: 16
                        pipH = call.argument<Number>("h")?.toInt() ?: 9
                        if (Build.VERSION.SDK_INT >= 26) try { setPictureInPictureParams(pipParams()) } catch (_: Exception) { }
                        result.success(true)
                    }
                    "pickSubtitle" -> {
                        pickResult?.success(null)
                        pickResult = result
                        // 字幕文件没有统一的类型（多半报成 octet-stream / text），不限类型
                        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }, PICK_SUB)
                    }
                    "vibrate" -> {
                        @Suppress("DEPRECATION")
                        val v = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator?
                        val ms = (call.argument<Number>("ms") ?: 20).toLong()
                        if (Build.VERSION.SDK_INT >= 26) v?.vibrate(VibrationEffect.createOneShot(ms, VibrationEffect.DEFAULT_AMPLITUDE))
                        else @Suppress("DEPRECATION") v?.vibrate(ms)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("native", e.toString(), null)
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == DELETE) {
            val go = deleteAnswered
            deleteAnswered = null
            go?.invoke(resultCode == RESULT_OK)
            return
        }
        if (requestCode == PICK_SUB) {
            val r = pickResult
            pickResult = null
            val u = if (resultCode == RESULT_OK) data?.data else null
            if (u == null) { r?.success(null); return }
            Thread {
                val path = try { copySubtitle(u) } catch (_: Exception) { null }
                runOnUiThread { if (path != null) r?.success(path) else r?.error("native", "subtitle", null) }
            }.start()
            return
        }
        if (requestCode != PICK_VIDEO) return super.onActivityResult(requestCode, resultCode, data)
        val uri = if (resultCode == RESULT_OK) data?.data else null
        // 留住读权限：下次从「看到哪了」接着放时还能打开
        if (uri != null) try { contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (_: Exception) { }
        pickResult?.success(uri?.toString())
        pickResult = null
    }

    /** 把选中的字幕文件抄到缓存目录（播放内核读不了 content:// 地址），返回路径。
     *  文字类字幕顺手转成 UTF-8：安卓上的内核不带编码识别，GBK / Big5 / Shift-JIS 的字幕直接给它会是乱码 */
    private fun copySubtitle(uri: Uri): String? {
        var name = "subtitle.srt"
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0)?.let { name = it }
            }
        } catch (_: Exception) { }
        name = name.replace(Regex("[/\\\\:*?\"<>|\\u0000-\\u001f]"), "_").takeLast(120)
        val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: return null
        if (bytes.isEmpty() || bytes.size > 64 * 1024 * 1024) return null
        val dir = File(cacheDir, "subs").apply { mkdirs() }
        dir.listFiles()?.forEach { if (System.currentTimeMillis() - it.lastModified() > 7L * 86400_000) it.delete() }
        val out = File(dir, name)
        val ext = name.substringAfterLast('.', "").lowercase()
        val text = ext in setOf("srt", "ass", "ssa", "vtt", "smi", "sami", "lrc", "txt", "sbv")
        if (!text) { out.writeBytes(bytes); return out.path }
        val utf8 = try {
            Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)); true
        } catch (_: Exception) { false }
        val bom16 = bytes.size >= 2 && ((bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte()) || (bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte()))
        if (utf8 && !bom16) { out.writeBytes(bytes); return out.path }
        val str = if (bom16) String(bytes, Charsets.UTF_16) else guessDecode(bytes)
        out.writeText(str, Charsets.UTF_8)
        return out.path
    }

    /** 不是 UTF-8 的文字：挨个编码试，能完整解出来、而且解出来的字最像人话的那个算数 */
    private fun guessDecode(bytes: ByteArray): String {
        val common = "的一是了不在有人我他这個们們來来說说時时に の は を た が で て と し ない です ます 이 다 는 에 을 가 고 하".filter { it != ' ' }.toSet()
        var best: String? = null
        var bestScore = 0.0
        for (name in listOf("GB18030", "Big5", "Shift_JIS", "EUC-KR")) {
            val t = try {
                java.nio.charset.Charset.forName(name).newDecoder()
                    .onMalformedInput(java.nio.charset.CodingErrorAction.REPORT)
                    .onUnmappableCharacter(java.nio.charset.CodingErrorAction.REPORT)
                    .decode(java.nio.ByteBuffer.wrap(bytes)).toString()
            } catch (_: Exception) { continue }
            var wide = 0; var ok = 0; var hit = 0
            for (ch in t) {
                if (ch.code < 0x80) continue
                wide++
                val c = ch.code
                if (c in 0x4E00..0x9FFF || c in 0x3000..0x30FF || c in 0xAC00..0xD7A3 || c in 0xFF00..0xFFEF) ok++
                if (ch in common) hit++
            }
            if (wide == 0) return t
            val score = ok.toDouble() / wide + 3.0 * hit / wide
            if (score > bestScore) { bestScore = score; best = t }
        }
        return if (best != null && bestScore >= 0.6) best else String(bytes, java.nio.charset.Charset.forName("windows-1252"))
    }

    private val videoPermission get() = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_VIDEO else Manifest.permission.READ_EXTERNAL_STORAGE
    private fun hasVideoPermission() = checkSelfPermission(videoPermission) == PackageManager.PERMISSION_GRANTED
    private var videosResult: MethodChannel.Result? = null

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == ASK_WRITE) {
            val go = deleteAnswered
            deleteAnswered = null
            go?.invoke(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            return
        }
        if (requestCode != ASK_VIDEO) return
        val r = videosResult ?: return
        videosResult = null
        if (hasVideoPermission()) queryVideos(r) else r.success(null)
    }

    /** 系统媒体库里的全部视频，新的在前 */
    private fun queryVideos(result: MethodChannel.Result) {
        Thread {
            val list = mutableListOf<Map<String, Any?>>()
            try {
                val cols = arrayOf(MediaStore.Video.Media._ID, MediaStore.Video.Media.DISPLAY_NAME, MediaStore.Video.Media.DURATION,
                    MediaStore.Video.Media.SIZE, MediaStore.Video.Media.BUCKET_DISPLAY_NAME)
                contentResolver.query(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, cols, null, null, MediaStore.Video.Media.DATE_MODIFIED + " DESC")?.use { c ->
                    while (c.moveToNext()) {
                        val id = c.getLong(0)
                        list.add(mapOf(
                            "id" to id,
                            "uri" to ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id).toString(),
                            "name" to (c.getString(1) ?: ""), "duration" to c.getLong(2), "size" to c.getLong(3), "folder" to (c.getString(4) ?: ""),
                        ))
                    }
                }
            } catch (_: Throwable) { }
            runOnUiThread { result.success(list) }
        }.start()
    }

    /** 系统弹的框（删除确认、改名确认 / 写权限）等回话：点了同意是 true */
    private var deleteAnswered: ((Boolean) -> Unit)? = null

    /** 让系统问一声。有的文件它不肯问（没进媒体库的）：走 no，别留下一个没人答的，害得后面的也都改不了 */
    private fun systemAsks(ask: () -> PendingIntent, no: (Throwable) -> Unit, then: (Boolean) -> Unit) {
        deleteAnswered?.invoke(false)
        deleteAnswered = null
        try {
            val sender = ask().intentSender
            deleteAnswered = then
            startIntentSenderForResult(sender, DELETE, null, 0, 0, 0)
        } catch (e: Exception) {
            deleteAnswered = null
            no(e)
        }
    }

    /**
     * 删掉这几个视频，回真的删掉了的那几个地址（在系统的框里点了取消就是空的）。
     * 系统自己不问的（安卓 10 及以前、别的应用给的文档），sure 不为真就先回 "ask"，由 Dart 那边问过再来一次。
     */
    private fun deleteVideos(uris: List<String>, sure: Boolean, result: MethodChannel.Result) {
        // 文件选择器给的是文档地址：安卓 11 起能换成媒体库里的那一条，和列表里的一样删
        val media = LinkedHashMap<String, Uri>()
        val rest = mutableListOf<String>()
        for (s in uris) {
            val u = Uri.parse(s)
            val m = if (u.authority == MediaStore.AUTHORITY) u
                else if (Build.VERSION.SDK_INT >= 30 && DocumentsContract.isDocumentUri(this, u)) try { MediaStore.getMediaUri(this, u) } catch (_: Exception) { null }
                else null
            if (m != null) media[s] = m else rest.add(s)
        }
        if (!sure && (rest.isNotEmpty() || media.isNotEmpty() && Build.VERSION.SDK_INT < 30)) { result.success("ask"); return }
        val gone = mutableListOf<String>()
        fun others() = Thread {
            for (s in rest) try {
                val u = Uri.parse(s)
                if (if (u.scheme == "file") File(u.path!!).delete() else DocumentsContract.deleteDocument(contentResolver, u)) gone.add(s)
            } catch (_: Exception) { }
            runOnUiThread { if (gone.isEmpty()) result.error("native", "delete", null) else result.success(gone) }
        }.start()
        if (media.isEmpty()) { others(); return }
        if (Build.VERSION.SDK_INT >= 30) {
            systemAsks({ MediaStore.createDeleteRequest(contentResolver, media.values.toList()) }, { result.error("native", "delete", it.toString()) }) { ok ->
                if (ok) gone.addAll(media.keys)
                if (ok) others() else result.success(gone)
            }
            return
        }
        // 安卓 10 也有「让系统问一声再删」的办法，但它只删媒体库里的记录、文件还留在盘上（模拟器上试过）：
        // 和更早的一样，要来写权限自己删（清单里的 requestLegacyExternalStorage 就是为它）
        fun go() = Thread {
            for ((s, u) in media) try {
                if (contentResolver.delete(u, null, null) > 0) gone.add(s)
            } catch (_: Exception) { }
            others()
        }.start()
        if (checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED) go()
        else {
            deleteAnswered?.invoke(false)
            deleteAnswered = { ok -> if (ok) go() else result.success(gone) }
            requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), ASK_WRITE)
        }
    }

    /**
     * 改名（name 带扩展名）：回 {uri, name}；有同名的回 {taken: true}；在系统的框里点了取消回 null。
     * 媒体库里的地址不变；别的应用给的文档，地址可能跟着变。
     */
    private fun renameVideo(uri: String, name: String, result: MethodChannel.Result) {
        val u = Uri.parse(uri)
        // 安卓 10 及以前：自己改文件（和删除一样要写权限）。先要到权限——没有它连文件在哪都问不出来
        if (Build.VERSION.SDK_INT < 30 && u.authority in setOf(MediaStore.AUTHORITY, EXTERNAL_DOCS, MEDIA_DOCS) &&
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
            deleteAnswered?.invoke(false)
            deleteAnswered = { ok -> if (ok) renameVideo(uri, name, result) else result.success(null) }
            requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), ASK_WRITE)
            return
        }
        val media = if (u.authority == MediaStore.AUTHORITY) u
            else if (!DocumentsContract.isDocumentUri(this, u)) null
            else if (Build.VERSION.SDK_INT >= 30) try { MediaStore.getMediaUri(this, u) } catch (_: Exception) { null }
            else mediaOfDocument(u)
        fun fail(e: Throwable? = null) = runOnUiThread { result.error("native", "rename", e?.toString()) }
        fun done(at: String, n: String) = runOnUiThread { result.success(mapOf("uri" to at, "name" to n)) }
        if (media == null) {
            // 安卓 10 及以前、没进媒体库的（带 .nomedia 的文件夹里）：也自己改，往后就认这个文件
            val own = if (Build.VERSION.SDK_INT < 30) fileOfDocument(u) else null
            if (own != null) {
                val new = File(own.parentFile, name)
                if (new.exists() && !name.equals(own.name, ignoreCase = true)) { result.success(mapOf("taken" to true)); return }
                Thread {
                    if (!moveTo(own, new)) fail()
                    else { moveSubtitles(own, new); done(Uri.fromFile(new).toString(), name) }
                }.start()
                return
            }
            Thread {
                try {
                    val to = DocumentsContract.renameDocument(contentResolver, u, name)
                    done((to ?: u).toString(), name)
                } catch (e: Exception) { fail(e) }
            }.start()
            return
        }
        @Suppress("DEPRECATION")
        val path = try {
            contentResolver.query(media, arrayOf(MediaStore.Video.Media.DATA), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
        } catch (_: Exception) { null }
        val from = path?.let { File(it) }
        val to = from?.parentFile?.let { File(it, name) }
        // 只改大小写时，存储卡不分大小写，「新名字」就是它自己
        if (to != null && to.exists() && !name.equals(from.name, ignoreCase = true)) { result.success(mapOf("taken" to true)); return }
        if (Build.VERSION.SDK_INT >= 30) {
            systemAsks({ MediaStore.createWriteRequest(contentResolver, listOf(media)) }, ::fail) { ok ->
                if (!ok) result.success(null)
                else Thread {
                    try {
                        fun call(n: String) = contentResolver.update(media, ContentValues().apply { put(MediaStore.Video.Media.DISPLAY_NAME, n) }, null, null)
                        // 只改大小写：媒体库当它没变、不肯改。先改成别的，再改成要的；第二步没成就改回去
                        if (from != null && name.equals(from.name, ignoreCase = true)) {
                            call(between(name))
                            try { call(name) } catch (e: Exception) { call(from.name); throw e }
                        } else call(name)
                        // 系统可能自己又添了点什么：以它记下的为准
                        val now = contentResolver.query(media, arrayOf(MediaStore.Video.Media.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
                        if (now == null || now == from?.name) fail() else done(uri, now)
                    } catch (e: Exception) { fail(e) }
                }.start()
            }
            return
        }
        // 安卓 10 及以前：自己改文件，再把媒体库里那一条改过来
        Thread {
            try {
                if (from == null || to == null || !moveTo(from, to)) fail()
                else {
                    moveSubtitles(from, to)
                    @Suppress("DEPRECATION")
                    contentResolver.update(media, ContentValues().apply {
                        put(MediaStore.Video.Media.DATA, to.path)
                        put(MediaStore.Video.Media.DISPLAY_NAME, name)
                        put(MediaStore.Video.Media.TITLE, to.nameWithoutExtension)
                    }, null, null)
                    // 选文件选来的地址里带着文件名（externalstorage 的），改完就作废了：换成媒体库里的
                    done(if (u.authority == EXTERNAL_DOCS) media.toString() else uri, name)
                }
            } catch (e: Exception) { fail(e) }
        }.start()
    }

    /**
     * 安卓 10 及以前：文件选择器给的文档地址，对应媒体库里的哪一条；不在媒体库里是 null。
     * 不走系统的 renameDocument：安卓 9 上它不是改不了（「最近」里选的），就是文件改了却报没改成、媒体库还留着旧的那条。
     */
    private fun mediaOfDocument(u: Uri): Uri? = try {
        val all = MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        val (kind, rest) = DocumentsContract.getDocumentId(u).split(":", limit = 2).let { it[0] to it.getOrElse(1) { "" } }
        when {
            u.authority == MEDIA_DOCS && kind == "video" -> ContentUris.withAppendedId(all, rest.toLong())
            else -> fileOfDocument(u)?.let { f ->
                @Suppress("DEPRECATION")
                contentResolver.query(all, arrayOf(MediaStore.Video.Media._ID), "${MediaStore.Video.Media.DATA} = ?", arrayOf(f.path), null)
                    ?.use { if (it.moveToFirst()) ContentUris.withAppendedId(all, it.getLong(0)) else null }
            }
        }
    } catch (_: Exception) { null }

    /** 文件选择器里从「内部存储」选来的：地址里就写着文件在哪。别处来的是 null */
    private fun fileOfDocument(u: Uri): File? = try {
        val id = DocumentsContract.getDocumentId(u)
        @Suppress("DEPRECATION")
        if (u.authority == EXTERNAL_DOCS && id.startsWith("primary:")) File(Environment.getExternalStorageDirectory(), id.substring(8)).takeIf { it.isFile } else null
    } catch (_: Exception) { null }

    private fun between(name: String) = name.substringBeforeLast('.') + "~" + (System.currentTimeMillis() % 100000) + "." + name.substringAfterLast('.')

    /** 只改大小写时，存储卡上直接改不起作用（回说成了，名字没变）：借一个别的名字过一下；第二步没成就改回去 */
    private fun moveTo(from: File, to: File): Boolean {
        if (!from.name.equals(to.name, ignoreCase = true)) return from.renameTo(to)
        val mid = File(from.parentFile, between(to.name))
        if (!from.renameTo(mid)) return false
        if (mid.renameTo(to)) return true
        mid.renameTo(from)
        return false
    }

    /** 旁边跟着它的字幕（片名.srt、片名.zh.ass）一起改，和电脑、iPhone 上一样（见 lib/movefile.dart）。改不动的留着 */
    private fun moveSubtitles(from: File, to: File) = try {
        val subs = setOf("srt", "ass", "ssa", "vtt", "sub", "idx", "sup", "smi", "lrc")
        val films = setOf("mp4", "m4v", "mov", "mkv", "webm", "avi", "ts", "m2ts", "mts", "wmv", "flv", "mpg", "mpeg", "3gp", "rmvb", "rm", "vob", "asf", "ogv")
        val base = from.nameWithoutExtension
        val names = from.parentFile?.list().orEmpty()
        val others = names.filter { it != from.name && it != to.name && it.substringAfterLast('.', "").lowercase() in films }.map { it.substringBeforeLast('.') }
        for (n in names) {
            if (!n.startsWith("$base.") || n.substringAfterLast('.').lowercase() !in subs) continue
            // 也是别的片子的字幕（同名不同格式、或者名字更长的那部）：不动
            if (others.any { it.length >= base.length && n.startsWith("$it.") }) continue
            val s = File(to.parentFile, to.nameWithoutExtension + n.substring(base.length))
            if (!s.exists() || s.name.equals(n, ignoreCase = true)) moveTo(File(from.parentFile, n), s)
        }
    } catch (_: Exception) { }

    private fun updateDir() = File(cacheDir, "updates").apply { mkdirs() }

    private fun reasonName(r: Int): String = when (r) {
        1 -> "EXIT_SELF"; 2 -> "SIGNALED"; 3 -> "LOW_MEMORY"; 4 -> "CRASH"; 5 -> "CRASH_NATIVE"; 6 -> "ANR"
        7 -> "INITIALIZATION_FAILURE"; 8 -> "PERMISSION_CHANGE"; 9 -> "EXCESSIVE_RESOURCE_USAGE"; 10 -> "USER_REQUESTED"
        11 -> "USER_STOPPED"; 12 -> "DEPENDENCY_DIED"; 13 -> "OTHER"; 14 -> "FREEZER"; 15 -> "PACKAGE_STATE_CHANGE"; 16 -> "PACKAGE_UPDATED"
        else -> "REASON_$r"
    }

    /** 上次上报之后新出现的、值得看的进程退出记录 + Java 崩溃堆栈 + 设备信息（字段与旧版一致，服务端不用改） */
    private fun exitInfo(): Map<String, Any?> {
        val acked = diagPrefs.getLong("acked", 0L)
        var newest = acked
        val exits = mutableListOf<Map<String, Any?>>()
        var err: String? = null
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                for (e in am.getHistoricalProcessExitReasons(packageName, 0, 16)) {
                    if (e.timestamp <= acked) continue
                    if (e.timestamp > newest) newest = e.timestamp
                    // 前台 / 可见时没的，或者本身就是崩溃类，才值得看；后台被系统回收是正常的
                    val crashy = e.reason in setOf(4, 5, 6, 7, 12)
                    val visible = e.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE
                    if (!crashy && !(visible && e.reason in setOf(2, 3, 9, 13))) continue
                    val o = mutableMapOf<String, Any?>(
                        "ts" to e.timestamp, "reason" to e.reason, "reasonName" to reasonName(e.reason),
                        "description" to (e.description ?: ""), "importance" to e.importance, "status" to e.status,
                        "pssKb" to e.pss, "rssKb" to e.rss, "process" to (e.processName ?: ""),
                    )
                    if (e.reason == ApplicationExitInfo.REASON_ANR || e.reason == ApplicationExitInfo.REASON_CRASH_NATIVE) {
                        try {
                            e.traceInputStream?.use { input ->
                                val buf = ByteArray(96 * 1024)
                                val n = input.read(buf)
                                if (n > 0) o["trace"] = if (e.reason == ApplicationExitInfo.REASON_ANR) String(buf, 0, n)
                                    else android.util.Base64.encodeToString(buf, 0, n, android.util.Base64.NO_WRAP)
                            }
                        } catch (_: Exception) { }
                    }
                    exits.add(o)
                }
            }
        } catch (e: Exception) {
            err = e.toString()
        }
        val jf = File(filesDir, "java-crash.txt")
        val dev = mutableMapOf<String, Any?>(
            "model" to (Build.MANUFACTURER + " " + Build.MODEL),
            "android" to (Build.VERSION.RELEASE + " (API " + Build.VERSION.SDK_INT + ")"),
            "ui" to "flutter",
        )
        try {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val mi = ActivityManager.MemoryInfo()
            am.getMemoryInfo(mi)
            dev["totalMemMb"] = mi.totalMem / 1048576
            dev["availMemMb"] = mi.availMem / 1048576
            dev["lowMemory"] = mi.lowMemory
            dev["memoryClassMb"] = am.memoryClass
            dev["largeMemoryClassMb"] = am.largeMemoryClass
        } catch (_: Exception) { }
        return mapOf(
            "exits" to exits, "newest" to newest, "exitInfoError" to err,
            "javaCrash" to (if (jf.isFile) jf.readText().take(32 * 1024) else null),
            "device" to dev,
        )
    }
}
