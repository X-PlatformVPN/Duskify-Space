package online.skydpi.duskifyspace

import android.app.Activity
import android.app.PendingIntent
import android.app.admin.DevicePolicyManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.CrossProfileApps
import android.content.pm.LauncherApps
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.Build
import android.os.UserHandle
import android.os.UserManager
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File

open class MainActivity: FlutterActivity() {
    private val CHANNEL = "online.skydpi.duskifyspace/space"
    private val REQ_PROVISION = 1001
    private val CLIP_MARKER = "DUSKIFY_APPS_SYNC:"
    private val UNINSTALL_MARKER = "DUSKIFY_UNINSTALL:"
    private var pendingProvisionResult: MethodChannel.Result? = null

    override fun onResume() {
        super.onResume()
        checkPendingPersonalUninstall()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        unlockProfileRestrictions()

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStatus" -> result.success(getSpaceStatus())
                "createSpace" -> startProvisioning(result)
                "wipeSpace" -> result.success(wipeWorkProfile())
                "getFoldersData" -> {
                    val raw = getSharedPreferences("space_cache", Context.MODE_PRIVATE).getString("folders_json", "") ?: ""
                    result.success(raw)
                }
                "saveFoldersData" -> {
                    val raw = call.argument<String>("json") ?: ""
                    getSharedPreferences("space_cache", Context.MODE_PRIVATE).edit().putString("folders_json", raw).apply()
                    result.success(true)
                }
                "openSpaceApp" -> {
                    Thread {
                        val ok = syncAndOpenWorkProfile()
                        runOnUiThread { result.success(ok) }
                    }.start()
                }
                "getApps" -> {
                    Thread {
                        val apps = loadMergedAppsList()
                        runOnUiThread { result.success(apps) }
                    }.start()
                }
                "installInSpace" -> {
                    val pkg = call.argument<String>("packageName") ?: ""
                    Thread {
                        val ok = installPackageInSpace(pkg)
                        runOnUiThread { result.success(ok) }
                    }.start()
                }
                "uninstallOriginal" -> {
                    val pkg = call.argument<String>("packageName") ?: ""
                    result.success(triggerPersonalUninstall(pkg))
                }
                "uninstallFromSpace" -> {
                    val pkg = call.argument<String>("packageName") ?: ""
                    result.success(uninstallFromCurrentProfile(pkg))
                }
                "launchApp" -> {
                    val pkg = call.argument<String>("packageName") ?: ""
                    result.success(launchPackage(pkg))
                }
                "setAppHidden" -> {
                    val pkg = call.argument<String>("packageName") ?: ""
                    val hidden = call.argument<Boolean>("hidden") ?: false
                    result.success(setPackageHidden(pkg, hidden))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun unlockProfileRestrictions() {
        try {
            val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
            if (dpm.isProfileOwnerApp(packageName)) {
                val adminComponent = ComponentName(this, SpaceDeviceAdminReceiver::class.java)
                dpm.clearUserRestriction(adminComponent, UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    dpm.clearUserRestriction(adminComponent, UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES_GLOBALLY)
                }
                dpm.clearUserRestriction(adminComponent, UserManager.DISALLOW_INSTALL_APPS)
                dpm.setPermittedInputMethods(adminComponent, null)
                packageManager.setComponentEnabledSetting(
                    ComponentName(this, MainActivity::class.java),
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                    PackageManager.DONT_KILL_APP
                )
                val systemJunk = listOf(
                    "com.android.contacts",
                    "com.huawei.contacts",
                    "com.hihonor.contacts",
                    "com.android.documentsui",
                    "com.google.android.documentsui",
                    "com.huawei.android.thememanager",
                    "com.hihonor.android.thememanager",
                    "com.android.gallery3d",
                    "com.huawei.photos",
                    "com.hihonor.photos"
                )
                for (sysPkg in systemJunk) {
                    try { dpm.setApplicationHidden(adminComponent, sysPkg, true) } catch (_: Exception) {}
                }
                                val googleCore = listOf(
                    "com.google.android.gms",
                    "com.google.android.gsf",
                    "com.android.vending"
                )
                for (gPkg in googleCore) {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            dpm.installExistingPackage(adminComponent, gPkg)
                        }
                    } catch (_: Exception) {}
                }
            }
        } catch (_: Exception) {}
    }

    private fun wipeWorkProfile(): Boolean {
        return try {
            val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
            if (dpm.isProfileOwnerApp(packageName)) {
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        dpm.wipeData(DevicePolicyManager.WIPE_SILENTLY)
                    } else {
                        dpm.wipeData(0)
                    }
                } catch (_: Exception) {
                    try {
                        dpm.wipeData(0)
                    } catch (_: Exception) {}
                }

                // Резервный переход в настройки профилей для Honor/Huawei, если система не удалила профиль автоматически
                window?.decorView?.postDelayed({
                    try {
                        val um = getSystemService(Context.USER_SERVICE) as UserManager
                        if (um.userProfiles.size > 1) {
                            val intent = Intent(android.provider.Settings.ACTION_SYNC_SETTINGS).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                        }
                    } catch (_: Exception) {}
                }, 600)
                true
            } else {
                false
            }
        } catch (_: Exception) {
            false
        }
    }


    private fun checkPendingPersonalUninstall() {
        window?.decorView?.postDelayed({
            try {
                val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
                if (dpm.isProfileOwnerApp(packageName)) return@postDelayed
                val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                val text = clipboard.primaryClip?.getItemAt(0)?.text?.toString() ?: return@postDelayed
                if (text.startsWith(UNINSTALL_MARKER)) {
                    val pkg = text.removePrefix(UNINSTALL_MARKER).trim()
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        clipboard.clearPrimaryClip()
                    }
                    if (pkg.isNotEmpty()) {
                        uninstallFromCurrentProfile(pkg)
                    }
                }
            } catch (_: Exception) {}
        }, 450)
    }


    private fun triggerPersonalUninstall(pkg: String): Boolean {
        return try {
            val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            clipboard.setPrimaryClip(ClipData.newPlainText("duskify_del", UNINSTALL_MARKER + pkg))
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val cpa = getSystemService(CrossProfileApps::class.java)
                val personalUser = cpa?.targetUserProfiles?.firstOrNull()
                if (cpa != null && personalUser != null) {
                    cpa.startMainActivity(componentName, personalUser)
                    return true
                }
            }
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun uninstallFromCurrentProfile(pkg: String): Boolean {
        return try {
            val intent = Intent(this, InstallReceiver::class.java)
            val pendingIntent = PendingIntent.getBroadcast(
                this,
                pkg.hashCode(),
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            )
            packageManager.packageInstaller.uninstall(pkg, pendingIntent.intentSender)
            true
        } catch (_: Exception) {
            try {
                val del = Intent(Intent.ACTION_UNINSTALL_PACKAGE, Uri.parse("package:$pkg")).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(del)
                true
            } catch (_: Exception) {
                false
            }
        }
    }
    private fun getSpaceStatus(): Map<String, Any> {
        val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
        val um = getSystemService(Context.USER_SERVICE) as UserManager
        val isInsideSpace = dpm.isProfileOwnerApp(packageName)
        val hasWorkProfile = um.userProfiles.size > 1 || isInsideSpace

        return mapOf(
            "isInsideSpace" to isInsideSpace,
            "hasWorkProfile" to hasWorkProfile,
            "sdkInt" to Build.VERSION.SDK_INT
        )
    }

    private fun startProvisioning(result: MethodChannel.Result) {
        val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
        if (!dpm.isProvisioningAllowed(DevicePolicyManager.ACTION_PROVISION_MANAGED_PROFILE)) {
            result.error("NOT_ALLOWED", "Пространство уже создано или не поддерживается", null)
            return
        }

        val adminComponent = ComponentName(this, SpaceDeviceAdminReceiver::class.java)
        val intent = Intent(DevicePolicyManager.ACTION_PROVISION_MANAGED_PROFILE).apply {
            putExtra(DevicePolicyManager.EXTRA_PROVISIONING_DEVICE_ADMIN_COMPONENT_NAME, adminComponent)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                putExtra(DevicePolicyManager.EXTRA_PROVISIONING_SKIP_ENCRYPTION, true)
            }
        }

        pendingProvisionResult = result
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQ_PROVISION)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PROVISION) {
            pendingProvisionResult?.success(resultCode == Activity.RESULT_OK)
            pendingProvisionResult = null
        }
    }

    private fun collectPersonalAppsJson(): String {
        val pm = packageManager
        val arr = JSONArray()
        for (app in pm.getInstalledApplications(PackageManager.GET_META_DATA)) {
            if (app.packageName == packageName) continue
            val isSystem = (app.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            val isUpdatedSystem = (app.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
            if (isSystem && !isUpdatedSystem) continue
            if (pm.getLaunchIntentForPackage(app.packageName) == null) continue

            val obj = JSONObject()
            obj.put("name", pm.getApplicationLabel(app)?.toString() ?: app.packageName)
            obj.put("packageName", app.packageName)
            obj.put("apkPath", app.sourceDir ?: "")
            obj.put("icon", drawableToBase64(pm.getApplicationIcon(app), 48))
            arr.put(obj)
        }
        return arr.toString()
    }

    private fun syncAndOpenWorkProfile(): Boolean {
        return try {
            val payload = CLIP_MARKER + collectPersonalAppsJson()
            runOnUiThread {
                val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                clipboard.setPrimaryClip(ClipData.newPlainText("duskify_sync", payload))
            }
            Thread.sleep(120)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val cpa = getSystemService(CrossProfileApps::class.java)
                val targetUser = cpa?.targetUserProfiles?.firstOrNull()
                if (cpa != null && targetUser != null) {
                    cpa.startMainActivity(componentName, targetUser)
                    return true
                }
            }

                       val um = getSystemService(Context.USER_SERVICE) as UserManager
            val launcherApps = getSystemService(Context.LAUNCHER_APPS_SERVICE) as LauncherApps
            val currentUser = android.os.Process.myUserHandle()
            val workUser: UserHandle? = um.userProfiles.firstOrNull { it != currentUser }

            if (workUser != null) {
                launcherApps.startMainActivity(componentName, workUser, null, null)
                return true
            }
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun readClipboardSyncIfPresent() {
        try {
            val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            val text = clipboard.primaryClip?.getItemAt(0)?.text?.toString() ?: return
            if (text.startsWith(CLIP_MARKER)) {
                val json = text.removePrefix(CLIP_MARKER)
                getSharedPreferences("space_cache", Context.MODE_PRIVATE)
                    .edit()
                    .putString("apps_json", json)
                    .apply()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    clipboard.clearPrimaryClip()
                }
            }
        } catch (_: Exception) {}
    }

    private fun loadMergedAppsList(): List<Map<String, Any>> {
        readClipboardSyncIfPresent()

        val pm = packageManager
        val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
        val adminComponent = ComponentName(this, SpaceDeviceAdminReceiver::class.java)
        val isInsideSpace = dpm.isProfileOwnerApp(packageName)

        val allMap = mutableMapOf<String, MutableMap<String, Any>>()

        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            PackageManager.MATCH_UNINSTALLED_PACKAGES or PackageManager.MATCH_DISABLED_COMPONENTS
        } else {
            @Suppress("DEPRECATION")
            PackageManager.GET_UNINSTALLED_PACKAGES
        }

        for (info in pm.getInstalledApplications(flags)) {
            if (info.packageName == packageName) continue
            val isSystem = (info.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            if (isSystem) continue

            val isInstalledHere = (info.flags and ApplicationInfo.FLAG_INSTALLED) != 0
            val isHidden = if (isInsideSpace) {
                try { dpm.isApplicationHidden(adminComponent, info.packageName) } catch (_: Exception) { false }
            } else false

            if (isInstalledHere || isHidden) {
                allMap[info.packageName] = mutableMapOf(
                    "name" to (pm.getApplicationLabel(info)?.toString() ?: info.packageName),
                    "packageName" to info.packageName,
                    "installedInSpace" to true,
                    "isHidden" to isHidden,
                    "icon" to drawableToBase64(pm.getApplicationIcon(info), 64)
                )
            }
        }

        val cached = getSharedPreferences("space_cache", Context.MODE_PRIVATE).getString("apps_json", "") ?: ""
        if (cached.isNotEmpty()) {
            try {
                val arr = JSONArray(cached)
                for (i in 0 until arr.length()) {
                    val obj = arr.getJSONObject(i)
                    val pkg = obj.getString("packageName")
                    if (!allMap.containsKey(pkg)) {
                        allMap[pkg] = mutableMapOf(
                            "name" to obj.getString("name"),
                            "packageName" to pkg,
                            "installedInSpace" to false,
                            "isHidden" to false,
                            "icon" to obj.optString("icon", "")
                        )
                    }
                }
            } catch (_: Exception) {}
        }

        return allMap.values.sortedBy { (it["name"] as String).lowercase() }
    }

    private fun getCachedApkPath(pkg: String): String {
        val cached = getSharedPreferences("space_cache", Context.MODE_PRIVATE).getString("apps_json", "") ?: ""
        if (cached.isEmpty()) return ""
        return try {
            val arr = JSONArray(cached)
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                if (obj.getString("packageName") == pkg) {
                    return obj.optString("apkPath", "")
                }
            }
            ""
        } catch (_: Exception) { "" }
    }

    private fun installPackageInSpace(pkg: String): Boolean {
        val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
        val adminComponent = ComponentName(this, SpaceDeviceAdminReceiver::class.java)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                if (dpm.installExistingPackage(adminComponent, pkg)) {
                    return true
                }
            } catch (_: Exception) {}
        }

        val apkPath = getCachedApkPath(pkg)
        if (apkPath.isNotEmpty()) {
            val apkFile = File(apkPath)
            if (apkFile.exists() && apkFile.canRead()) {
                return try {
                    val installer = packageManager.packageInstaller
                    val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
                    params.setAppPackageName(pkg)
                    val sessionId = installer.createSession(params)
                    val session = installer.openSession(sessionId)
                    apkFile.inputStream().use { input ->
                        session.openWrite("base.apk", 0, apkFile.length()).use { output ->
                            input.copyTo(output)
                            session.fsync(output)
                        }
                    }
                    val intent = Intent(this, InstallReceiver::class.java)
                    val pendingIntent = PendingIntent.getBroadcast(
                        this,
                        sessionId,
                        intent,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
                    )
                    session.commit(pendingIntent.intentSender)
                    session.close()
                    true
                } catch (_: Exception) {
                    false
                }
            }
        }
        return false
    }

    private fun launchPackage(pkg: String): Boolean {
        return try {
            val intent = packageManager.getLaunchIntentForPackage(pkg)
            if (intent != null) {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                true
            } else {
                false
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun setPackageHidden(pkg: String, hidden: Boolean): Boolean {
        return try {
            val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
            val adminComponent = ComponentName(this, SpaceDeviceAdminReceiver::class.java)
            dpm.setApplicationHidden(adminComponent, pkg, hidden)
        } catch (_: Exception) {
            false
        }
    }

    private fun drawableToBase64(drawable: Drawable, size: Int = 56): String {
        val bitmap = if (drawable is BitmapDrawable && drawable.bitmap != null) {
            Bitmap.createScaledBitmap(drawable.bitmap, size, size, true)
        } else {
            val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            drawable.setBounds(0, 0, canvas.width, canvas.height)
            drawable.draw(canvas)
            bmp
        }
        val out = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.PNG, 75, out)
        return Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
    }
}
