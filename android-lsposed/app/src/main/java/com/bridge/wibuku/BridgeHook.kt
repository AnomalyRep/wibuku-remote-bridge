package com.bridge.wibuku

import de.robv.android.xposed.IXposedHookLoadPackage
import de.robv.android.xposed.XC_MethodHook
import de.robv.android.xposed.XposedBridge
import de.robv.android.xposed.XposedHelpers
import de.robv.android.xposed.callbacks.XC_LoadPackage
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStream
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.ServerSocket
import java.net.Socket
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class BridgeHook : IXposedHookLoadPackage {

    companion object {
        private const val TARGET_PACKAGE = "wibuku.app.wibuku"
        private const val SERVER_PORT = 8787
        private const val BRIDGE_TOKEN = "wibuku-secret-token"

        private val capturedHeaders = ConcurrentHashMap<String, String>()
        private val capturedLogs = java.util.Collections.synchronizedList(mutableListOf<String>())
        private val isStarted = AtomicBoolean(false)
        private val executor = Executors.newCachedThreadPool()
    }

    override fun handleLoadPackage(lpparam: XC_LoadPackage.LoadPackageParam) {
        if (lpparam.packageName != TARGET_PACKAGE) return

        XposedBridge.log("[WibukuBridge] Loaded into $TARGET_PACKAGE")

        // 1. Hook HttpURLConnection.setRequestProperty to capture session headers
        try {
            XposedHelpers.findAndHookMethod(
                HttpURLConnection::class.java,
                "setRequestProperty",
                String::class.java,
                String::class.java,
                object : XC_MethodHook() {
                    override fun beforeHookedMethod(param: MethodHookParam) {
                        val key = param.args[0] as? String ?: return
                        val value = param.args[1] as? String ?: return
                        capturedHeaders[key] = value
                    }
                }
            )

            // Hook getInputStream to log real API URLs called by Wibuku
            XposedHelpers.findAndHookMethod(
                HttpURLConnection::class.java,
                "getInputStream",
                object : XC_MethodHook() {
                    override fun beforeHookedMethod(param: MethodHookParam) {
                        val conn = param.thisObject as? HttpURLConnection ?: return
                        val entry = "[${conn.requestMethod}] ${conn.url}"
                        synchronized(capturedLogs) {
                            if (capturedLogs.size >= 50) capturedLogs.removeAt(0)
                            capturedLogs.add(entry)
                        }
                        XposedBridge.log("[WibukuBridge] API: $entry")
                    }
                }
            )
        } catch (t: Throwable) {
            XposedBridge.log("[WibukuBridge] Hook error: ${t.message}")
        }

        // 2. Start Embedded HTTP Server once per process (2-phone mode: iPhone <-> Android)
        if (isStarted.compareAndSet(false, true)) {
            startEmbeddedHttpServer()
        }
    }

    private fun startEmbeddedHttpServer() {
        executor.execute {
            try {
                val serverSocket = ServerSocket(SERVER_PORT)
                XposedBridge.log("[WibukuBridge] Embedded HTTP Server listening on port $SERVER_PORT")
                while (true) {
                    val client = serverSocket.accept()
                    executor.execute { handleClient(client) }
                }
            } catch (e: Exception) {
                XposedBridge.log("[WibukuBridge] Server error: ${e.message}")
            }
        }
    }

    private fun handleClient(socket: Socket) {
        socket.use { s ->
            try {
                val reader = BufferedReader(InputStreamReader(s.getInputStream(), Charsets.UTF_8))
                val requestLine = reader.readLine() ?: return
                val parts = requestLine.split(" ")
                if (parts.size < 2) return
                val httpMethod = parts[0].uppercase()
                val path = parts[1]

                val headers = mutableMapOf<String, String>()
                var contentLength = 0
                while (true) {
                    val line = reader.readLine() ?: break
                    if (line.isEmpty()) break
                    val idx = line.indexOf(":")
                    if (idx > 0) {
                        val k = line.substring(0, idx).trim().lowercase()
                        val v = line.substring(idx + 1).trim()
                        headers[k] = v
                        if (k == "content-length") {
                            contentLength = v.toIntOrNull() ?: 0
                        }
                    }
                }

                // Health check
                if (httpMethod == "GET" && path == "/health") {
                    val health = JSONObject().apply {
                        put("status", "ok")
                        put("androidConnected", true)
                        put("mode", "embedded-2-phone")
                    }
                    sendHttpResponse(s.getOutputStream(), 200, health.toString())
                    return
                }

                // Captured API logs
                if (httpMethod == "GET" && path == "/logs") {
                    val logsJson = JSONObject().apply {
                        put("logs", org.json.JSONArray(capturedLogs))
                    }
                    sendHttpResponse(s.getOutputStream(), 200, logsJson.toString())
                    return
                }

                // Captured session & device hash headers (for iOS direct mode)
                if (httpMethod == "GET" && path == "/session") {
                    val sessionJson = JSONObject().apply {
                        put("headers", JSONObject(capturedHeaders as Map<*, *>))
                    }
                    sendHttpResponse(s.getOutputStream(), 200, sessionJson.toString())
                    return
                }

                // Auth check
                val authHeader = headers["authorization"] ?: ""
                val tokenHeader = headers["x-bridge-token"] ?: ""
                val token = if (authHeader.startsWith("Bearer ")) authHeader.substring(7) else tokenHeader
                if (token != BRIDGE_TOKEN) {
                    sendHttpResponse(s.getOutputStream(), 401, """{"error":"Unauthorized"}""")
                    return
                }

                if (httpMethod == "POST" && path == "/api/request") {
                    val bodyChars = CharArray(contentLength)
                    var totalRead = 0
                    while (totalRead < contentLength) {
                        val read = reader.read(bodyChars, totalRead, contentLength - totalRead)
                        if (read == -1) break
                        totalRead += read
                    }
                    val rawBody = String(bodyChars, 0, totalRead)
                    val resultJson = executeTargetRequest(rawBody)
                    sendHttpResponse(s.getOutputStream(), 200, resultJson)
                } else {
                    sendHttpResponse(s.getOutputStream(), 404, """{"error":"Not Found"}""")
                }
            } catch (e: Exception) {
                XposedBridge.log("[WibukuBridge] Client error: ${e.message}")
            }
        }
    }

    private fun sendHttpResponse(out: OutputStream, statusCode: Int, jsonBody: String) {
        val bodyBytes = jsonBody.toByteArray(Charsets.UTF_8)
        val statusText = when (statusCode) {
            200 -> "OK"
            401 -> "Unauthorized"
            404 -> "Not Found"
            else -> "Error"
        }
        val header = "HTTP/1.1 $statusCode $statusText\r\n" +
            "Content-Type: application/json; charset=utf-8\r\n" +
            "Content-Length: ${bodyBytes.size}\r\n" +
            "Connection: close\r\n\r\n"
        out.write(header.toByteArray(Charsets.UTF_8))
        out.write(bodyBytes)
        out.flush()
    }

    private fun executeTargetRequest(rawJson: String): String {
        val reqJson = JSONObject(rawJson)
        val method = reqJson.optString("method", "GET").uppercase()
        val urlStr = reqJson.optString("url", "")
        val customHeaders = reqJson.optJSONObject("headers")
        val bodyStr = if (reqJson.isNull("body")) null else reqJson.optString("body", "")

        val respJson = JSONObject()
        return try {
            val url = URL(urlStr)
            val conn = url.openConnection() as HttpURLConnection
            conn.requestMethod = method
            conn.connectTimeout = 15000
            conn.readTimeout = 15000

            for ((k, v) in capturedHeaders) {
                conn.setRequestProperty(k, v)
            }
            if (customHeaders != null) {
                val keys = customHeaders.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    conn.setRequestProperty(k, customHeaders.getString(k))
                }
            }

            if (method == "POST" || method == "PUT" || method == "PATCH") {
                conn.doOutput = true
                if (!bodyStr.isNullOrEmpty()) {
                    OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                        writer.write(bodyStr)
                        writer.flush()
                    }
                }
            }

            val statusCode = conn.responseCode
            val stream = if (statusCode in 200..299) conn.inputStream else conn.errorStream
            val responseBody = stream?.let {
                BufferedReader(InputStreamReader(it, Charsets.UTF_8)).use { reader ->
                    reader.readText()
                }
            } ?: ""

            val respHeaders = JSONObject()
            conn.headerFields.forEach { (k, v) ->
                if (k != null && v.isNotEmpty()) {
                    respHeaders.put(k, v.joinToString("; "))
                }
            }

            respJson.put("statusCode", statusCode)
            respJson.put("headers", respHeaders)
            respJson.put("body", responseBody)
            respJson.put("error", JSONObject.NULL)
            respJson.toString()
        } catch (e: Exception) {
            respJson.put("statusCode", 500)
            respJson.put("body", JSONObject.NULL)
            respJson.put("error", e.message ?: "Unknown Android execution error")
            respJson.toString()
        }
    }
}
