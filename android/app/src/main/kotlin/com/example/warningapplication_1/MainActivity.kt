package com.example.train_fans_family

import android.Manifest
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.View
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.sqrt
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import com.example.train_fans_family.overlay.OverlayService

class MainActivity : FlutterActivity() {
    private val overlayChannel = "com.example.train_fans_family/overlay"
    private val ttsChannel = "com.example.train_fans_family/tts"
    private val imageChannel = "com.example.train_fans_family/native_images"
    private val locationStreamChannel = "com.example.train_fans_family/location_stream"
    private val motionStreamChannel = "com.example.train_fans_family/motion_stream"
    private val openFileChannel = "com.example.train_fans_family/open_file"
    private val apkInstallChannel = "com.example.train_fans_family/install_apk"
    private val takePhotoRequestCode = 8102
    private val imagePermissionRequestCode = 8103
    private val cameraPermissionRequestCode = 8104

    // 「用其他应用打开」传入的文件通道与冷启动挂起路径
    private var openFileMethodChannel: MethodChannel? = null
    private var pendingOpenFilePath: String? = null

    // 实时位置流
    private var streamLocationManager: LocationManager? = null
    private var streamLocationListener: LocationListener? = null
    private var streamEventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    // 加速度传感器流（用于行程速度异常点剔除）
    private var streamSensorManager: SensorManager? = null
    private var streamMotionListener: SensorEventListener? = null
    private var motionEventSink: EventChannel.EventSink? = null
    private val gravityVector = FloatArray(3)
    private var gravityReady = false

    // 音频拼接播放队列
    private var audioQueue: MutableList<String> = mutableListOf()
    private var audioPlayer: MediaPlayer? = null
    private var beepPlayer: MediaPlayer? = null

    // 图片权限请求的挂起结果
    private var pendingImagePermissionResult: MethodChannel.Result? = null
    private var pendingCameraPermissionResult: MethodChannel.Result? = null

    // 拍照的挂起结果和文件路径
    private var pendingTakePhotoResult: MethodChannel.Result? = null
    private var pendingPhotoPath: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        window.setFlags(
            WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
            WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED
        )
        super.onCreate(savedInstanceState)
        window.decorView.setLayerType(View.LAYER_TYPE_HARDWARE, null)
    }

    override fun onPostResume() {
        super.onPostResume()
        window.decorView.setLayerType(View.LAYER_TYPE_HARDWARE, null)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        setupOverlayChannel(flutterEngine)
        setupTtsChannel(flutterEngine)
        setupImageChannel(flutterEngine)
        setupLocationStreamChannel(flutterEngine)
        setupMotionStreamChannel(flutterEngine)
        setupOpenFileChannel(flutterEngine)
        setupApkInstallChannel(flutterEngine)
        // 冷启动：应用被「用其他应用打开」唤起
        pendingOpenFilePath = extractIncomingFile(intent)
    }

    // region 外部文件打开通道

    private fun setupOpenFileChannel(flutterEngine: FlutterEngine) {
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            openFileChannel
        )
        openFileMethodChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getLaunchFile" -> {
                    val path = pendingOpenFilePath
                    pendingOpenFilePath = null
                    result.success(path)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val path = extractIncomingFile(intent) ?: return
        openFileMethodChannel?.invokeMethod("openFile", path)
    }

    /// 从 ACTION_VIEW / ACTION_SEND 意图中取出文件并复制到缓存目录。
    private fun extractIncomingFile(intent: Intent?): String? {
        if (intent == null) return null
        val uri: Uri? = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
            }
            else -> null
        } ?: return null
        return copyIncomingToCache(uri!!)
    }

    private fun copyIncomingToCache(uri: Uri): String? {
        return try {
            val name = getDisplayName(uri).ifBlank {
                "shared_${System.currentTimeMillis()}.tff0047"
            }.replace(Regex("[^A-Za-z0-9._\\u4e00-\\u9fa5-]"), "_")
            val dir = File(cacheDir, "incoming").apply { mkdirs() }
            val dest = File(dir, name)
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(dest).use { output -> input.copyTo(output) }
            } ?: return null
            dest.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    // endregion

    // region APK 安装通道

    private fun setupApkInstallChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, apkInstallChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("INVALID_PATH", "安装包路径为空", null)
                        } else {
                            installApk(path, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// 把下载好的 APK 复制到 FileProvider 授权目录，然后唤起系统安装界面。
    /// 复制放到后台线程，避免 60MB 文件拷贝卡住主线程。
    private fun installApk(path: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            try {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName")
                    )
                )
            } catch (_: Exception) {
            }
            result.error("PERMISSION_DENIED", "请先允许本应用安装未知来源应用", null)
            return
        }

        Thread {
            try {
                val source = File(path)
                if (!source.exists() || source.length() == 0L) {
                    runOnUiThread {
                        result.error("FILE_MISSING", "安装包不存在或已损坏", null)
                    }
                    return@Thread
                }
                val dir = File(filesDir, "ota_update").apply { mkdirs() }
                val apk = File(dir, "tff_update.apk")
                if (apk.exists()) apk.delete()
                source.inputStream().use { input ->
                    FileOutputStream(apk).use { output -> input.copyTo(output) }
                }
                val uri = FileProvider.getUriForFile(
                    this,
                    "${packageName}.fileprovider",
                    apk
                )
                runOnUiThread {
                    try {
                        startActivity(
                            Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(
                                    uri,
                                    "application/vnd.android.package-archive"
                                )
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("INSTALL_FAILED", e.message ?: "无法唤起安装", null)
                    }
                }
            } catch (e: Exception) {
                runOnUiThread {
                    result.error("INSTALL_FAILED", e.message ?: "安装失败", null)
                }
            }
        }.start()
    }

    // endregion

    // region Overlay 通道

    private fun setupOverlayChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, overlayChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "showOverlay" -> {
                        val title = call.argument<String>("title") ?: ""
                        val content = call.argument<String>("content") ?: ""
                        val trainNo = call.argument<String>("trainNo") ?: ""
                        val intent = Intent(this, OverlayService::class.java).apply {
                            action = OverlayService.ACTION_SHOW
                            putExtra(OverlayService.EXTRA_TITLE, title)
                            putExtra(OverlayService.EXTRA_CONTENT, content)
                            putExtra(OverlayService.EXTRA_TRAIN_NO, trainNo)
                        }
                        startOverlayService(intent)
                        result.success(null)
                    }
                    "updateOverlay" -> {
                        val title = call.argument<String>("title") ?: ""
                        val content = call.argument<String>("content") ?: ""
                        val trainNo = call.argument<String>("trainNo") ?: ""
                        val intent = Intent(this, OverlayService::class.java).apply {
                            action = OverlayService.ACTION_UPDATE
                            putExtra(OverlayService.EXTRA_TITLE, title)
                            putExtra(OverlayService.EXTRA_CONTENT, content)
                            putExtra(OverlayService.EXTRA_TRAIN_NO, trainNo)
                        }
                        startOverlayService(intent)
                        result.success(null)
                    }
                    "hideOverlay" -> {
                        val intent = Intent(this, OverlayService::class.java).apply {
                            action = OverlayService.ACTION_HIDE
                        }
                        startService(intent)
                        result.success(null)
                    }
                    "canDrawOverlays" -> {
                        result.success(
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                Settings.canDrawOverlays(this)
                            } else true
                        )
                    }
                    "openOverlaySettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                    Uri.parse("package:$packageName")
                                )
                            )
                        }
                        result.success(null)
                    }
                    "isIgnoringBatteryOptimizations" -> {
                        result.success(isIgnoringBatteryOptimizations())
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        requestIgnoreBatteryOptimizations()
                        result.success(null)
                    }
                    "getCurrentLocation" -> {
                        val location = getCurrentLocation()
                        if (location == null) {
                            result.success(null)
                        } else {
                            result.success(
                                mapOf(
                                    "latitude" to location.latitude,
                                    "longitude" to location.longitude
                                )
                            )
                        }
                    }
                    "startTripForeground" -> {
                        val tripName = call.argument<String>("tripName") ?: "行程记录"
                        startTripForeground(tripName)
                        result.success(null)
                    }
                    "stopTripForeground" -> {
                        stopTripForeground()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // endregion

    // region 音频拼接通道

    private fun setupTtsChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ttsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "speakWarning" -> {
                        val direction = call.argument<String>("direction") ?: ""
                        val trainNo = call.argument<String>("trainNo") ?: ""
                        speakWarning(direction, trainNo)
                        result.success(null)
                    }
                    "stopSpeak" -> {
                        stopSpeak()
                        result.success(null)
                    }
                    "vibrateWarning" -> {
                        vibrateWarning()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// 播放嘟嘟嘟蜂鸣音，然后按顺序拼接播放：方向 → 列车 → 接近。
    /// 上行=男声(male_*)，下行=女声(female_*)。
    /// 使用 setNextMediaPlayer 实现音频间无缝衔接。
    private fun speakWarning(direction: String, trainNo: String) {
        stopSpeak()

        // 构建播放队列（蜂鸣音作为队列首个元素）
        val isUp = direction.trim() == "上" || direction.trim() == "上行"
        val isDown = direction.trim() == "下" || direction.trim() == "下行"
        val prefix = if (isUp) "male_" else if (isDown) "female_" else "male_"

        audioQueue.clear()
        audioQueue.add("beep_warning")
        if (isUp) audioQueue.add("male_up")
        else if (isDown) audioQueue.add("female_down")
        audioQueue.add("${prefix}train")
        audioQueue.add("${prefix}approach")

        playAudioQueue()
    }

    /// 创建并 prepare 一个 MediaPlayer。
    /// 使用闹钟音频流，手机静音/振动模式下仍能播报预警语音。
    private fun createPlayer(resId: Int): MediaPlayer? {
        return try {
            val afd = resources.openRawResourceFd(resId)
            val player = MediaPlayer()
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            player.setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
            afd.close()
            player.prepare()
            player
        } catch (_: Exception) {
            null
        }
    }

    /// 播放音频队列首个资源，并通过 setNextMediaPlayer 预加载下一个实现无缝衔接。
    private fun playAudioQueue() {
        if (audioQueue.isEmpty()) return
        val resName = audioQueue.removeAt(0)
        val resId = resources.getIdentifier(resName, "raw", packageName)
        if (resId == 0) {
            playAudioQueue()
            return
        }
        val player = createPlayer(resId)
        if (player == null) {
            playAudioQueue()
            return
        }
        audioPlayer = player
        linkNextPlayer(player)
        player.start()
    }

    /// 为当前播放器预加载下一个音频并链接，实现无缝衔接。
    private fun linkNextPlayer(current: MediaPlayer) {
        while (audioQueue.isNotEmpty()) {
            val resName = audioQueue.removeAt(0)
            val resId = resources.getIdentifier(resName, "raw", packageName)
            if (resId == 0) continue
            val next = createPlayer(resId)
            if (next == null) continue
            current.setNextMediaPlayer(next)
            current.setOnCompletionListener { mp ->
                mp.release()
                audioPlayer = next
                linkNextPlayer(next)
            }
            current.setOnErrorListener { mp, _, _ ->
                mp.release()
                next.release()
                audioPlayer = null
                playAudioQueue()
                true
            }
            return
        }
        // 队列已空，最后一个播放器播完即结束
        current.setOnCompletionListener { mp ->
            mp.release()
            audioPlayer = null
        }
        current.setOnErrorListener { mp, _, _ ->
            mp.release()
            audioPlayer = null
            true
        }
    }

    private fun stopSpeak() {
        try {
            beepPlayer?.let { mp ->
                if (mp.isPlaying) { try { mp.stop() } catch (_: Exception) {} }
                mp.release()
            }
        } catch (_: Exception) {}
        beepPlayer = null

        try {
            audioPlayer?.let { mp ->
                if (mp.isPlaying) { try { mp.stop() } catch (_: Exception) {} }
                mp.release()
            }
        } catch (_: Exception) {}
        audioPlayer = null
        audioQueue.clear()
    }

    /// 预警震动：两短一长，提示收到来车预警。
    private fun vibrateWarning() {
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(VIBRATOR_SERVICE) as? Vibrator
        } ?: return
        if (!vibrator.hasVibrator()) return

        val pattern = longArrayOf(0, 300, 150, 300, 150, 500)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(pattern, -1)
            }
        } catch (_: Exception) {
        }
    }

    // endregion

    // region Image 通道

    private fun setupImageChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, imageChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestImagePermission" -> handleImagePermission(result)
                    "requestCameraPermission" -> handleCameraPermission(result)
                    "listGalleryImages" -> {
                        val limit = call.argument<Int>("limit") ?: 500
                        val offset = call.argument<Int>("offset") ?: 0
                        result.success(listGalleryImages(limit, offset))
                    }
                    "copyImageToAppData" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val path = copyImageToAppData(uri)
                        if (path != null) {
                            result.success(path)
                        } else {
                            result.error("COPY_FAILED", "无法复制图片到应用数据", null)
                        }
                    }
                    "takePhotoToAppData" -> takePhotoToAppData(result)
                    "getThumbnailPath" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        result.success(getThumbnailPath(uri))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// 请求相册读取权限时要申请的权限列表。
    /// Android 14+ 同时申请 READ_MEDIA_VISUAL_USER_SELECTED，用户选「部分照片」时才算授权成功。
    private fun imagePermissions(): Array<String> = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE -> arrayOf(
            Manifest.permission.READ_MEDIA_IMAGES,
            Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED
        )
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU ->
            arrayOf(Manifest.permission.READ_MEDIA_IMAGES)
        else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
    }

    /// 是否已能读取相册。
    /// Android 14+ 用户只选「部分照片」时只有 READ_MEDIA_VISUAL_USER_SELECTED 被授予，
    /// 这时 READ_MEDIA_IMAGES 仍是 denied，但相册是可读的，不能判成无权限。
    private fun hasImageReadPermission(): Boolean {
        fun granted(permission: String) =
            ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

        return when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE ->
                granted(Manifest.permission.READ_MEDIA_IMAGES) ||
                    granted(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU ->
                granted(Manifest.permission.READ_MEDIA_IMAGES)
            else -> granted(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
    }

    private fun handleImagePermission(result: MethodChannel.Result) {
        if (hasImageReadPermission()) {
            result.success(true)
            return
        }
        pendingImagePermissionResult = result
        ActivityCompat.requestPermissions(this, imagePermissions(), imagePermissionRequestCode)
    }

    private fun handleCameraPermission(result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        pendingCameraPermissionResult = result
        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.CAMERA), cameraPermissionRequestCode)
    }

    private fun listGalleryImages(limit: Int, offset: Int): List<Map<String, Any?>> {
        val images = mutableListOf<Map<String, Any?>>()
        val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
        } else {
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        }
        val projection = arrayOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.DATA,
            MediaStore.Images.Media.DATE_ADDED,
            MediaStore.Images.Media.SIZE,
            MediaStore.Images.Media.WIDTH,
            MediaStore.Images.Media.HEIGHT
        )
        val sortOrder = "${MediaStore.Images.Media.DATE_ADDED} DESC LIMIT $limit OFFSET $offset"
        try {
            contentResolver.query(collection, projection, null, null, sortOrder)?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
                val nameCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DISPLAY_NAME)
                val dataCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DATA)
                val dateCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_ADDED)
                val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.SIZE)
                val widthCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.WIDTH)
                val heightCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.HEIGHT)
                while (cursor.moveToNext()) {
                    val id = cursor.getLong(idCol)
                    val uri = ContentUris.withAppendedId(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id
                    ).toString()
                    val path = cursor.getString(dataCol) ?: ""
                    images.add(mapOf(
                        "id" to id.toString(),
                        "uri" to uri,
                        "path" to path,
                        "name" to (cursor.getString(nameCol) ?: ""),
                        "dateAdded" to cursor.getLong(dateCol),
                        "size" to cursor.getLong(sizeCol),
                        "width" to cursor.getInt(widthCol),
                        "height" to cursor.getInt(heightCol)
                    ))
                }
            }
        } catch (_: Exception) {}
        return images
    }

    private fun copyImageToAppData(uriString: String): String? {
        return try {
            val uri = Uri.parse(uriString)
            val dir = File(filesDir, "camera_positions").apply { mkdirs() }
            val displayName = getDisplayName(uri)
            val safeName = displayName.ifBlank { "image_${System.currentTimeMillis()}" }
                .replace(Regex("[^A-Za-z0-9._\\u4e00-\\u9fa5-]"), "_")
            val dest = File(dir, safeName)
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(dest).use { output -> input.copyTo(output) }
            } ?: return null
            dest.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun getThumbnailPath(uriString: String): String? {
        return try {
            val uri = Uri.parse(uriString)
            val thumbDir = File(cacheDir, "thumbnails").apply { mkdirs() }
            val cacheKey = uri.lastPathSegment ?: uri.toString().hashCode().toString()
            val thumbFile = File(thumbDir, "${cacheKey}_thumb.jpg")
            if (thumbFile.exists() && thumbFile.length() > 0) return thumbFile.absolutePath

            val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                contentResolver.loadThumbnail(uri, android.util.Size(256, 256), null)
            } else {
                val id = ContentUris.parseId(uri)
                MediaStore.Images.Thumbnails.getThumbnail(
                    contentResolver, id,
                    MediaStore.Images.Thumbnails.MINI_KIND, null
                )
            } ?: return null

            FileOutputStream(thumbFile).use { out ->
                bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG, 80, out)
            }
            thumbFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun takePhotoToAppData(result: MethodChannel.Result) {
        if (pendingTakePhotoResult != null) {
            result.error("CAMERA_BUSY", "正在拍照，请先完成当前操作", null)
            return
        }
        try {
            val dir = File(filesDir, "camera_positions").apply { mkdirs() }
            val timeStamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.CHINA).format(Date())
            val photoFile = File(dir, "photo_$timeStamp.jpg")
            val photoUri = FileProvider.getUriForFile(
                this,
                "${packageName}.fileprovider",
                photoFile
            )
            pendingTakePhotoResult = result
            pendingPhotoPath = photoFile.absolutePath
            val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                putExtra(MediaStore.EXTRA_OUTPUT, photoUri)
                addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            }
            startActivityForResult(intent, takePhotoRequestCode)
        } catch (e: Exception) {
            pendingTakePhotoResult = null
            pendingPhotoPath = null
            result.error("CAMERA_FAILED", e.message, null)
        }
    }

    // endregion

    // region 电池优化

    private fun isIgnoringBatteryOptimizations(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val powerManager = getSystemService(POWER_SERVICE) as PowerManager
        return powerManager.isIgnoringBatteryOptimizations(packageName)
    }

    private fun requestIgnoreBatteryOptimizations() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        if (isIgnoringBatteryOptimizations()) return
        try {
            startActivity(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                    data = Uri.parse("package:$packageName")
                }
            )
        } catch (_: Exception) {
            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
        }
    }

    // endregion

    // region Overlay 服务

    private fun startOverlayService(intent: Intent) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    // endregion

    // region 行程前台服务

    private fun startTripForeground(tripName: String) {
        val intent = Intent(this, TripForegroundService::class.java).apply {
            action = TripForegroundService.ACTION_START
            putExtra(TripForegroundService.EXTRA_TRIP_NAME, tripName)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun stopTripForeground() {
        val intent = Intent(this, TripForegroundService::class.java).apply {
            action = TripForegroundService.ACTION_STOP
        }
        startService(intent)
    }

    // endregion

    // region 定位

    private fun getCurrentLocation(): Location? {
        val fineGranted = ContextCompat.checkSelfPermission(
            this, Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        val coarseGranted = ContextCompat.checkSelfPermission(
            this, Manifest.permission.ACCESS_COARSE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        if (!fineGranted && !coarseGranted) return null

        val locationManager = getSystemService(LOCATION_SERVICE) as LocationManager
        val providers = listOf(
            LocationManager.GPS_PROVIDER,
            LocationManager.NETWORK_PROVIDER,
            LocationManager.PASSIVE_PROVIDER
        )
        return providers.mapNotNull { provider ->
            try {
                if (locationManager.isProviderEnabled(provider)) {
                    locationManager.getLastKnownLocation(provider)
                } else null
            } catch (_: Exception) { null }
        }.maxByOrNull { it.time }
    }

    // endregion

    // region 实时位置流

    private fun setupLocationStreamChannel(flutterEngine: FlutterEngine) {
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, locationStreamChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    streamEventSink = events
                    startStreamLocationUpdates()
                }

                override fun onCancel(arguments: Any?) {
                    stopStreamLocationUpdates()
                    streamEventSink = null
                }
            })
    }

    private fun startStreamLocationUpdates() {
        val fineGranted = ContextCompat.checkSelfPermission(
            this, Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        val coarseGranted = ContextCompat.checkSelfPermission(
            this, Manifest.permission.ACCESS_COARSE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        if (!fineGranted && !coarseGranted) {
            mainHandler.post {
                streamEventSink?.error("PERMISSION_DENIED", "定位权限未授予", null)
            }
            return
        }

        stopStreamLocationUpdates()

        streamLocationManager = getSystemService(LOCATION_SERVICE) as LocationManager

        // 立即发送上次已知位置，避免长时间转圈等待 GPS 首次定位
        sendLastKnownLocation()

        streamLocationListener = LocationListener { location ->
            val speedKmh = if (location.hasSpeed()) location.speed * 3.6 else 0.0
            // 使用系统当前时间而非 GPS fix 时间，确保时间戳单调递增
            val now = System.currentTimeMillis()
            mainHandler.post {
                streamEventSink?.success(
                    mapOf(
                        "latitude" to location.latitude,
                        "longitude" to location.longitude,
                        "speed" to speedKmh,
                        "timestamp" to now,
                        "stale" to false
                    )
                )
            }
        }

        try {
            // 同时监听 GPS 和 NETWORK 提供者：
            // NETWORK 通过基站/WiFi 快速定位（1-3 秒），
            // GPS 提供精确位置但冷启动慢（30 秒+）。
            var anyProviderStarted = false
            if (fineGranted &&
                streamLocationManager?.isProviderEnabled(LocationManager.GPS_PROVIDER) == true
            ) {
                try {
                    streamLocationManager?.requestLocationUpdates(
                        LocationManager.GPS_PROVIDER,
                        1000L,
                        0f,
                        streamLocationListener!!
                    )
                    anyProviderStarted = true
                } catch (e: SecurityException) {
                    android.util.Log.w("MainActivity", "GPS location permission unavailable", e)
                }
            }
            if (streamLocationManager?.isProviderEnabled(LocationManager.NETWORK_PROVIDER) == true) {
                try {
                    streamLocationManager?.requestLocationUpdates(
                        LocationManager.NETWORK_PROVIDER,
                        1000L,
                        0f,
                        streamLocationListener!!
                    )
                    anyProviderStarted = true
                } catch (e: SecurityException) {
                    android.util.Log.w("MainActivity", "Network location permission unavailable", e)
                }
            }
            if (!anyProviderStarted) {
                mainHandler.post {
                    streamEventSink?.error("NO_PROVIDER", "GPS 和网络定位均不可用，请检查设置", null)
                }
            }
        } catch (e: SecurityException) {
            mainHandler.post {
                streamEventSink?.error("SECURITY_EXCEPTION", e.message, null)
            }
        }
    }

    /// 立即获取并发送上次已知位置，让地图快速显示初始坐标。
    private fun sendLastKnownLocation() {
        val providers = listOf(
            LocationManager.GPS_PROVIDER,
            LocationManager.NETWORK_PROVIDER,
            LocationManager.PASSIVE_PROVIDER
        )
        val lastKnown = providers.mapNotNull { provider ->
            try {
                if (streamLocationManager?.isProviderEnabled(provider) == true) {
                    streamLocationManager?.getLastKnownLocation(provider)
                } else null
            } catch (_: Exception) { null }
        }.maxByOrNull { it.time }

        if (lastKnown != null) {
            val speedKmh = if (lastKnown.hasSpeed()) lastKnown.speed * 3.6 else 0.0
            val now = System.currentTimeMillis()
            mainHandler.post {
                streamEventSink?.success(
                    mapOf(
                        "latitude" to lastKnown.latitude,
                        "longitude" to lastKnown.longitude,
                        "speed" to speedKmh,
                        "timestamp" to now,
                        "stale" to true
                    )
                )
            }
        }
    }

    private fun stopStreamLocationUpdates() {
        streamLocationListener?.let { listener ->
            try {
                streamLocationManager?.removeUpdates(listener)
            } catch (_: Exception) {}
        }
        streamLocationListener = null
        streamLocationManager = null
    }

    // endregion

    // region 加速度传感器流

    private fun setupMotionStreamChannel(flutterEngine: FlutterEngine) {
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, motionStreamChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    motionEventSink = events
                    startMotionUpdates()
                }

                override fun onCancel(arguments: Any?) {
                    stopMotionUpdates()
                    motionEventSink = null
                }
            })
    }

    /// 订阅加速度传感器，输出已扣除重力的加速度模值（m/s²）。
    /// 优先使用线性加速度传感器；设备没有时用低通滤波估算重力后扣除。
    private fun startMotionUpdates() {
        stopMotionUpdates()
        val manager = getSystemService(SENSOR_SERVICE) as? SensorManager ?: return
        val sensor = manager.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION)
            ?: manager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
            ?: return

        streamSensorManager = manager
        gravityReady = false
        gravityVector.fill(0f)

        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) {
                val x: Float
                val y: Float
                val z: Float
                if (event.sensor.type == Sensor.TYPE_LINEAR_ACCELERATION) {
                    x = event.values[0]
                    y = event.values[1]
                    z = event.values[2]
                } else {
                    if (!gravityReady) {
                        System.arraycopy(event.values, 0, gravityVector, 0, 3)
                        gravityReady = true
                    } else {
                        for (i in 0..2) {
                            gravityVector[i] += 0.8f * (event.values[i] - gravityVector[i])
                        }
                    }
                    x = event.values[0] - gravityVector[0]
                    y = event.values[1] - gravityVector[1]
                    z = event.values[2] - gravityVector[2]
                }
                val magnitude = sqrt(
                    (x * x + y * y + z * z).toDouble()
                ).toFloat()
                // 与位置流一致，使用系统当前时间，便于按时间区间对齐
                val now = System.currentTimeMillis()
                mainHandler.post {
                    motionEventSink?.success(
                        mapOf(
                            "magnitude" to magnitude,
                            "timestamp" to now
                        )
                    )
                }
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        }

        streamMotionListener = listener
        // 50ms（20Hz）采样，足以积分校验每秒一次的位置更新
        manager.registerListener(listener, sensor, 50_000)
    }

    private fun stopMotionUpdates() {
        streamMotionListener?.let { listener ->
            try {
                streamSensorManager?.unregisterListener(listener)
            } catch (_: Exception) {}
        }
        streamMotionListener = null
        streamSensorManager = null
        gravityReady = false
    }

    // endregion

    // region Activity Result

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            takePhotoRequestCode -> handleTakePhotoResult(resultCode)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        when (requestCode) {
            imagePermissionRequestCode -> {
                // 用实际权限状态判断，兼容 Android 14+ 「部分照片」授权
                pendingImagePermissionResult?.success(hasImageReadPermission())
                pendingImagePermissionResult = null
            }
            cameraPermissionRequestCode -> {
                val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
                pendingCameraPermissionResult?.success(granted)
                pendingCameraPermissionResult = null
            }
        }
    }

    private fun handleTakePhotoResult(resultCode: Int) {
        val result = pendingTakePhotoResult ?: return
        val path = pendingPhotoPath
        pendingTakePhotoResult = null
        pendingPhotoPath = null
        if (resultCode != RESULT_OK || path == null) {
            result.success(null)
            return
        }
        val file = File(path)
        if (file.exists() && file.length() > 0) {
            result.success(path)
        } else {
            result.success(null)
        }
    }

    // endregion

    // region 工具方法

    private fun getDisplayName(uri: Uri): String {
        return try {
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameIndex >= 0 && cursor.moveToFirst()) {
                    cursor.getString(nameIndex) ?: "自定义提示音"
                } else "自定义提示音"
            } ?: "自定义提示音"
        } catch (_: Exception) { "自定义提示音" }
    }

    // endregion

    override fun onDestroy() {
        stopSpeak()
        stopStreamLocationUpdates()
        stopMotionUpdates()
        stopTripForeground()
        streamEventSink = null
        motionEventSink = null
        super.onDestroy()
    }
}
