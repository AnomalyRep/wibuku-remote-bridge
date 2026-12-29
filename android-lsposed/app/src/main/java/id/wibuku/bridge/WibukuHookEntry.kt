package id.wibuku.bridge

import android.app.Application
import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import de.robv.android.xposed.IXposedHookLoadPackage
import de.robv.android.xposed.XC_MethodHook
import de.robv.android.xposed.XposedBridge
import de.robv.android.xposed.XposedHelpers
import de.robv.android.xposed.callbacks.XC_LoadPackage
import java.net.HttpURLConnection
import java.net.URLConnection
import java.util.concurrent.atomic.AtomicBoolean

class WibukuHookEntry : IXposedHookLoadPackage {

    companion object {
        private const val TARGET_PACKAGE = "wibuku.app.wibuku"
        private const val BRIDGE_PORT = 8787
        private const val NSD_SERVICE_TYPE = "_wibuku-bridge._tcp."
        private const val NSD_SERVICE_NAME = "WibukuBridge"

        private val serverStarted = AtomicBoolean(false)
        private val httpServer = BridgeHttpServer(BRIDGE_PORT)
    }

    override fun handleLoadPackage(lpparam: XC_LoadPackage.LoadPackageParam) {
        if (lpparam.packageName != TARGET_PACKAGE) return

        XposedBridge.log("[WibukuBridge] Loaded in ${lpparam.packageName} (process=${lpparam.processName})")

        hookApplicationOnCreate()
        hookHttpUrlConnection(lpparam.classLoader)
    }

    private fun hookApplicationOnCreate() {
        XposedHelpers.findAndHookMethod(
            Application::class.java,
            "onCreate",
            object : XC_MethodHook() {
                override fun afterHookedMethod(param: MethodHookParam) {
                    val app = param.thisObject as? Application ?: return
                    if (!serverStarted.compareAndSet(false, true)) return

                    XposedBridge.log("[WibukuBridge] Starting HTTP Bridge Server on port $BRIDGE_PORT")
                    httpServer.start()
                    registerNsdService(app.applicationContext)
                }
            }
        )
    }

    private fun registerNsdService(context: Context) {
        try {
            val nsdManager = context.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
            val serviceInfo = NsdServiceInfo().apply {
                serviceName = NSD_SERVICE_NAME
                serviceType = NSD_SERVICE_TYPE
                port = BRIDGE_PORT
            }

            nsdManager.registerService(
                serviceInfo,
                NsdManager.PROTOCOL_DNS_SD,
                object : NsdManager.RegistrationListener {
                    override fun onServiceRegistered(info: NsdServiceInfo) {
                        httpServer.setNsdRegistered(true)
                        XposedBridge.log("[WibukuBridge] mDNS/NSD registered: ${info.serviceName} (${info.serviceType})")
                    }

                    override fun onRegistrationFailed(info: NsdServiceInfo, errorCode: Int) {
                        httpServer.setNsdRegistered(false)
                        XposedBridge.log("[WibukuBridge] mDNS/NSD registration failed: $errorCode")
                    }

                    override fun onServiceUnregistered(info: NsdServiceInfo) {
                        httpServer.setNsdRegistered(false)
                    }

                    override fun onUnregistrationFailed(info: NsdServiceInfo, errorCode: Int) {
                    }
                }
            )
        } catch (e: Exception) {
            XposedBridge.log("[WibukuBridge] NSD error: ${e.message}")
        }
    }

    private fun hookHttpUrlConnection(classLoader: ClassLoader) {
        val targetClasses = listOf(
            "java.net.URLConnection",
            "com.android.okhttp.internal.huc.HttpURLConnectionImpl",
            "com.android.okhttp.internal.huc.DelegatingHttpsURLConnection"
        )

        val setPropHook = object : XC_MethodHook() {
            override fun beforeHookedMethod(param: MethodHookParam) {
                if (BridgeHttpServer.isBridgeInternalRequest.get() == true) return
                val key = param.args.getOrNull(0) as? String
                val value = param.args.getOrNull(1) as? String
                SessionStore.recordHeader(key, value)
            }
        }

        val inputStreamHook = object : XC_MethodHook() {
            override fun beforeHookedMethod(param: MethodHookParam) {
                if (BridgeHttpServer.isBridgeInternalRequest.get() == true) return
                val conn = param.thisObject as? HttpURLConnection ?: return
                val url = conn.url?.toString()
                val method = conn.requestMethod
                SessionStore.recordApiCall(method, url)
            }
        }

        for (className in targetClasses) {
            try {
                val clazz = XposedHelpers.findClass(className, classLoader)
                XposedBridge.hookAllMethods(clazz, "setRequestProperty", setPropHook)
                XposedBridge.hookAllMethods(clazz, "addRequestProperty", setPropHook)

                if (HttpURLConnection::class.java.isAssignableFrom(clazz)) {
                    XposedBridge.hookAllMethods(clazz, "getInputStream", inputStreamHook)
                }
            } catch (_: Throwable) {
                // Class may not exist on all Android versions; continue with others
            }
        }

        // Also hook URLConnection.getInputStream as a safety fallback
        try {
            XposedBridge.hookAllMethods(URLConnection::class.java, "getInputStream", inputStreamHook)
        } catch (_: Throwable) {
        }
    }
}
