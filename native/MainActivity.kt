package online.skydpi.duskifyspace

import android.app.Activity
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.LauncherApps
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.os.Build
import android.os.UserHandle
import android.os.UserManager
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    private val CHANNEL = "online.skydpi.duskifyspace/space"
    private val REQ_PROVISION = 1001
    private var pendingProvisionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStatus" -> {
                    result.success(getSpaceStatus())
                }
                "createSpace" -> {
                    startProvisioning(result)
                }
                "openSpaceApp" -> {
                    result.success(openSelfInWorkProfile())
                }
                "getApps" -> {
                    val onlySpace = call.argument<Boolean>("onlySpace") ?: false
                    Thread {
                        val apps = loadAppsList(onlySpace)
                        runOnUiThread { result.success(apps) }
                    }.start()
                }
                "installInSpace" -> {
                    val pkg = call.argument<String>("packageName") ?: ""
                    result.success(installExistingPackageInSpace(pkg))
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
            result.error("NOT_ALLOWED", "Устройство не поддерживает создание рабочего профиля или он уже существует", null)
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

    private fun openSelfInWorkProfile(): Boolean {
        return try {
            val um = getSystemService(Context.USER_SERVICE) as UserManager
            val launcherApps = getSystemService(Context.LAUNCHER_APPS_SERVICE) as LauncherApps
            val currentUser = android.os.Process.myUserHandle()
            val workUser: UserHandle? = um.userProfiles.firstOrNull { it != currentUser }

            if (workUser != null) {
                val activities = launcherApps.getActivityList(packageName, workUser)
                if (activities.isNotEmpty()) {
                    launcherApps.startMainActivity(activities[0].componentName, workUser, null, null)
                    return true
                }
            }
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun loadAppsList(onlySpace: Boolean): List<Map<String, Any>> {
        val pm = packageManager
        val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
        val adminComponent = ComponentName(this, SpaceDeviceAdminReceiver::class.java)
        val isInsideSpace = dpm.isProfileOwnerApp(packageName)

        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            PackageManager.MATCH_UNINSTALLED_PACKAGES or PackageManager.MATCH_DISABLED_COMPONENTS
        } else {
            @Suppress("DEPRECATION")
            PackageManager.GET_UNINSTALLED_PACKAGES
        }

        val allApps = pm.getInstalledApplications(flags)
        val resultList = mutableListOf<Map<String, Any>>()

        for (appInfo in allApps) {
            if (appInfo.packageName == packageName) continue
            val isSystem = (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            if (isSystem) continue

            val isInstalledInCurrentUser = (appInfo.flags and ApplicationInfo.FLAG_INSTALLED) != 0
            val isHidden = if (isInsideSpace) {
                try {
                    dpm.isApplicationHidden(adminComponent, appInfo.packageName)
                } catch (_: Exception) {
                    false
                }
            } else {
                false
            }

            if (onlySpace && !isInstalledInCurrentUser && !isHidden) continue

            val label = pm.getApplicationLabel(appInfo)?.toString() ?: appInfo.packageName
            val iconBase64 = drawableToBase64(pm.getApplicationIcon(appInfo))

            resultList.add(
                mapOf(
                    "name" to label,
                    "packageName" to appInfo.packageName,
                    "installedInSpace" to (isInstalledInCurrentUser || isHidden),
                    "isHidden" to isHidden,
                    "icon" to iconBase64
                )
            )
        }

        return resultList.sortedBy { (it["name"] as String).lowercase() }
    }

    private fun installExistingPackageInSpace(pkg: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false
        return try {
            val dpm = getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
            val adminComponent = ComponentName(this, SpaceDeviceAdminReceiver::class.java)
            dpm.installExistingPackage(adminComponent, pkg)
        } catch (_: Exception) {
            false
        }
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

    private fun drawableToBase64(drawable: Drawable): String {
        val size = 72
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
        bitmap.compress(Bitmap.CompressFormat.PNG, 85, out)
        return Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
    }
}
