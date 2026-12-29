package id.wibuku.bridge

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedDeque
import java.util.concurrent.atomic.AtomicReference

data class ApiLogEntry(
    val timestamp: String,
    val method: String,
    val url: String,
    val statusCode: Int
)

object SessionStore {
    private const val MAX_LOGS = 50

    // Canonical lowercase key -> Pair(OriginalHeaderName, HeaderValue)
    private val headers = ConcurrentHashMap<String, Pair<String, String>>()
    private val logs = ConcurrentLinkedDeque<ApiLogEntry>()
    private val detectedBaseUrlRef = AtomicReference<String?>(null)

    private val ignoredTelemetryHosts = setOf(
        "googleapis.com",
        "firebaseinstallations.googleapis.com",
        "firebaseremoteconfig.googleapis.com",
        "app-measurement.com",
        "crashlytics.com",
        "google-analytics.com",
        "gstatic.com",
        "google.com",
        "doubleclick.net"
    )

    private val hopByHopHeaders = setOf(
        "host",
        "content-length",
        "connection",
        "keep-alive",
        "transfer-encoding",
        "te",
        "trailer",
        "upgrade",
        "proxy-authorization",
        "proxy-authenticate",
        "accept-encoding"
    )

    fun recordHeader(name: String?, value: String?) {
        if (name.isNullOrBlank() || value == null) return
        val lower = name.trim().lowercase(Locale.US)
        headers[lower] = Pair(name.trim(), value)
    }

    fun recordApiCall(method: String?, url: String?, statusCode: Int = -1) {
        if (url.isNullOrBlank()) return
        val cleanMethod = (method ?: "GET").uppercase(Locale.US)
        val entry = ApiLogEntry(
            timestamp = currentIsoTimestamp(),
            method = cleanMethod,
            url = url,
            statusCode = statusCode
        )
        logs.addFirst(entry)
        while (logs.size > MAX_LOGS) {
            logs.pollLast()
        }

        maybeUpdateBaseUrl(url)
    }

    private fun maybeUpdateBaseUrl(url: String) {
        try {
            val uri = URI(url)
            val scheme = uri.scheme?.lowercase(Locale.US) ?: return
            val host = uri.host?.lowercase(Locale.US) ?: return
            if (scheme != "http" && scheme != "https") return
            if (host == "127.0.0.1" || host == "localhost") return

            val isTelemetry = ignoredTelemetryHosts.any { host == it || host.endsWith(".$it") }
            if (isTelemetry) return

            val portPart = if (uri.port != -1 && uri.port != 80 && uri.port != 443) ":${uri.port}" else ""
            val origin = "$scheme://$host$portPart"
            detectedBaseUrlRef.set(origin)
        } catch (_: Exception) {
            // Ignore malformed URLs
        }
    }

    fun getDetectedBaseUrl(): String? = detectedBaseUrlRef.get()

    fun getCapturedHeadersSnapshot(): Map<String, String> {
        val result = LinkedHashMap<String, String>()
        for ((_, pair) in headers) {
            result[pair.first] = pair.second
        }
        return result
    }

    fun getForwardableHeaders(): Map<String, String> {
        val result = LinkedHashMap<String, String>()
        for ((lower, pair) in headers) {
            if (!hopByHopHeaders.contains(lower)) {
                result[pair.first] = pair.second
            }
        }
        return result
    }

    fun getHeadersCount(): Int = headers.size

    fun getLogsSnapshot(): List<ApiLogEntry> = logs.toList()

    fun toHealthJson(port: Int, nsdRegistered: Boolean): JSONObject {
        return JSONObject().apply {
            put("status", "ok")
            put("service", "wibuku-bridge")
            put("port", port)
            put("nsdRegistered", nsdRegistered)
            put("capturedHeadersCount", headers.size)
            put("detectedBaseUrl", detectedBaseUrlRef.get() ?: JSONObject.NULL)
            put("logsCount", logs.size)
        }
    }

    fun toLogsJson(): JSONObject {
        val array = JSONArray()
        for (entry in logs) {
            array.put(JSONObject().apply {
                put("timestamp", entry.timestamp)
                put("method", entry.method)
                put("url", entry.url)
                put("statusCode", entry.statusCode)
            })
        }
        return JSONObject().apply {
            put("count", array.length())
            put("logs", array)
        }
    }

    fun toSessionJson(): JSONObject {
        val headersObj = JSONObject()
        for ((_, pair) in headers) {
            headersObj.put(pair.first, pair.second)
        }
        return JSONObject().apply {
            put("detectedBaseUrl", detectedBaseUrlRef.get() ?: JSONObject.NULL)
            put("capturedHeadersCount", headers.size)
            put("capturedHeaders", headersObj)
        }
    }

    private fun currentIsoTimestamp(): String {
        val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        sdf.timeZone = TimeZone.getTimeZone("UTC")
        return sdf.format(Date())
    }
}
