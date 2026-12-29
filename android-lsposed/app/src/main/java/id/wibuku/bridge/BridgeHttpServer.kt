package id.wibuku.bridge

import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URL
import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class BridgeHttpServer(private val port: Int = 8787) {

    companion object {
        const val AUTH_TOKEN = "wibuku-secret-token"
        private const val BUFFER_SIZE = 16 * 1024
        val isBridgeInternalRequest = ThreadLocal.withInitial { false }
    }

    private val running = AtomicBoolean(false)
    private val nsdRegistered = AtomicBoolean(false)
    private val executor = Executors.newCachedThreadPool()
    private var serverSocket: ServerSocket? = null

    fun setNsdRegistered(registered: Boolean) {
        nsdRegistered.set(registered)
    }

    fun start() {
        if (!running.compareAndSet(false, true)) return

        val acceptThread = Thread({
            try {
                val socket = ServerSocket().apply {
                    reuseAddress = true
                    bind(InetSocketAddress("0.0.0.0", port))
                }
                serverSocket = socket
                while (running.get()) {
                    try {
                        val client = socket.accept()
                        executor.execute { handleClient(client) }
                    } catch (_: Exception) {
                        if (!running.get()) break
                    }
                }
            } catch (e: Exception) {
                running.set(false)
                e.printStackTrace()
            }
        }, "WibukuBridgeHttpAccept")
        acceptThread.isDaemon = true
        acceptThread.start()
    }

    fun stop() {
        running.set(false)
        try {
            serverSocket?.close()
        } catch (_: Exception) {
        }
    }

    private fun handleClient(socket: Socket) {
        socket.use { client ->
            client.soTimeout = 30_000
            val input = BufferedInputStream(client.getInputStream())
            val output = client.getOutputStream()

            val requestLine = readLine(input) ?: return
            val parts = requestLine.split(" ")
            if (parts.size < 2) {
                writeJsonError(output, 400, "Malformed request line")
                return
            }

            val method = parts[0].uppercase(Locale.US)
            val fullTarget = parts[1]
            val qIndex = fullTarget.indexOf('?')
            val path = if (qIndex >= 0) fullTarget.substring(0, qIndex) else fullTarget
            val query = if (qIndex >= 0) fullTarget.substring(qIndex + 1) else ""

            val headers = LinkedHashMap<String, String>()
            while (true) {
                val line = readLine(input) ?: break
                if (line.isEmpty()) break
                val colon = line.indexOf(':')
                if (colon > 0) {
                    val key = line.substring(0, colon).trim().lowercase(Locale.US)
                    val value = line.substring(colon + 1).trim()
                    headers[key] = value
                }
            }

            val contentLength = headers["content-length"]?.toIntOrNull() ?: 0
            val bodyBytes = if (contentLength > 0) readExactBytes(input, contentLength) else ByteArray(0)

            try {
                when {
                    method == "GET" && path == "/health" -> {
                        val json = SessionStore.toHealthJson(port, nsdRegistered.get())
                        writeJsonResponse(output, 200, json.toString())
                    }

                    method == "GET" && path == "/logs" -> {
                        val json = SessionStore.toLogsJson()
                        writeJsonResponse(output, 200, json.toString())
                    }

                    method == "GET" && path == "/session" -> {
                        val json = SessionStore.toSessionJson()
                        writeJsonResponse(output, 200, json.toString())
                    }

                    method == "POST" && path == "/api/request" -> {
                        if (!isAuthorized(headers)) {
                            writeJsonError(output, 401, "Unauthorized: invalid or missing Bearer token")
                            return
                        }
                        handleApiRequest(bodyBytes, output)
                    }

                    method == "GET" && path == "/proxy" -> {
                        handleProxyRequest(query, headers, output)
                    }

                    else -> {
                        writeJsonError(output, 404, "Not found: $method $path")
                    }
                }
            } catch (e: Exception) {
                writeJsonError(output, 500, "Bridge error: ${e.message ?: "unknown"}")
            }
        }
    }

    private fun isAuthorized(headers: Map<String, String>): Boolean {
        val auth = headers["authorization"] ?: return false
        return auth == "Bearer $AUTH_TOKEN"
    }

    private fun handleApiRequest(bodyBytes: ByteArray, output: OutputStream) {
        val rawBody = String(bodyBytes, StandardCharsets.UTF_8)
        val reqJson = try {
            JSONObject(rawBody)
        } catch (_: Exception) {
            writeJsonError(output, 400, "Invalid JSON body")
            return
        }

        val targetMethod = reqJson.optString("method", "GET").uppercase(Locale.US)
        val explicitUrl = reqJson.optString("url", "").trim()
        val relativePath = reqJson.optString("path", "").trim()

        val targetUrl = when {
            explicitUrl.isNotEmpty() -> explicitUrl
            relativePath.isNotEmpty() -> {
                val base = SessionStore.getDetectedBaseUrl()
                if (base.isNullOrEmpty()) {
                    writeJsonError(output, 400, "No detectedBaseUrl yet; open Wibuku or provide full url")
                    return
                }
                val cleanBase = base.trimEnd('/')
                val cleanPath = if (relativePath.startsWith("/")) relativePath else "/$relativePath"
                "$cleanBase$cleanPath"
            }
            else -> {
                writeJsonError(output, 400, "Either 'url' or 'path' is required")
                return
            }
        }

        val customHeaders = reqJson.optJSONObject("headers")
        val forwardBody = if (reqJson.has("body") && !reqJson.isNull("body")) {
            reqJson.optString("body", "")
        } else {
            null
        }

        isBridgeInternalRequest.set(true)
        try {
            val conn = (URL(targetUrl).openConnection() as HttpURLConnection).apply {
                requestMethod = targetMethod
                connectTimeout = 20_000
                readTimeout = 25_000
                instanceFollowRedirects = true
            }

            // Apply captured session headers first
            for ((k, v) in SessionStore.getForwardableHeaders()) {
                conn.setRequestProperty(k, v)
            }

            // Overlay any explicit headers from the iOS client
            if (customHeaders != null) {
                val keys = customHeaders.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    conn.setRequestProperty(key, customHeaders.optString(key, ""))
                }
            }

            if (forwardBody != null && (targetMethod == "POST" || targetMethod == "PUT" || targetMethod == "PATCH")) {
                conn.doOutput = true
                val outBytes = forwardBody.toByteArray(StandardCharsets.UTF_8)
                conn.outputStream.use { it.write(outBytes) }
            }

            val upstreamStatus = conn.responseCode
            val upstreamContentType = conn.contentType ?: "application/octet-stream"
            val stream = if (upstreamStatus in 200..399) conn.inputStream else (conn.errorStream ?: conn.inputStream)
            val responseBytes = stream?.use { it.readBytes() } ?: ByteArray(0)
            val responseText = String(responseBytes, StandardCharsets.UTF_8)

            val resultJson = JSONObject().apply {
                put("statusCode", upstreamStatus)
                put("url", targetUrl)
                put("contentType", upstreamContentType)
                put("body", responseText)
            }
            writeJsonResponse(output, 200, resultJson.toString())
        } finally {
            isBridgeInternalRequest.set(false)
        }
    }

    private fun handleProxyRequest(query: String, clientHeaders: Map<String, String>, output: OutputStream) {
        val params = parseQueryParams(query)
        val targetUrl = params["url"]
        if (targetUrl.isNullOrBlank()) {
            writeJsonError(output, 400, "Missing 'url' query parameter")
            return
        }

        isBridgeInternalRequest.set(true)
        try {
            val conn = (URL(targetUrl).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 20_000
                readTimeout = 30_000
                instanceFollowRedirects = true
            }

            for ((k, v) in SessionStore.getForwardableHeaders()) {
                conn.setRequestProperty(k, v)
            }

            // Forward Range header if AVPlayer / client requests byte-range seeking
            clientHeaders["range"]?.let { range ->
                conn.setRequestProperty("Range", range)
            }

            val status = conn.responseCode
            val contentType = conn.contentType ?: "application/octet-stream"
            val contentLength = conn.contentLengthLong
            val contentRange = conn.getHeaderField("Content-Range")
            val acceptRanges = conn.getHeaderField("Accept-Ranges")

            val headerBuilder = StringBuilder()
            headerBuilder.append("HTTP/1.1 $status ${statusReason(status)}\r\n")
            headerBuilder.append("Content-Type: $contentType\r\n")
            if (contentLength >= 0) {
                headerBuilder.append("Content-Length: $contentLength\r\n")
            }
            if (!contentRange.isNullOrBlank()) {
                headerBuilder.append("Content-Range: $contentRange\r\n")
            }
            if (!acceptRanges.isNullOrBlank()) {
                headerBuilder.append("Accept-Ranges: $acceptRanges\r\n")
            }
            headerBuilder.append("Access-Control-Allow-Origin: *\r\n")
            headerBuilder.append("Connection: close\r\n\r\n")

            output.write(headerBuilder.toString().toByteArray(StandardCharsets.US_ASCII))

            val stream = if (status in 200..399) conn.inputStream else conn.errorStream
            if (stream != null) {
                stream.use { inputStream ->
                    val buffer = ByteArray(BUFFER_SIZE)
                    while (true) {
                        val read = inputStream.read(buffer)
                        if (read <= 0) break
                        output.write(buffer, 0, read)
                    }
                }
            }
            output.flush()
        } finally {
            isBridgeInternalRequest.set(false)
        }
    }

    private fun parseQueryParams(query: String): Map<String, String> {
        val map = LinkedHashMap<String, String>()
        if (query.isBlank()) return map
        for (pair in query.split("&")) {
            val idx = pair.indexOf('=')
            if (idx > 0) {
                val key = URLDecoder.decode(pair.substring(0, idx), "UTF-8")
                val value = URLDecoder.decode(pair.substring(idx + 1), "UTF-8")
                map[key] = value
            }
        }
        return map
    }

    private fun writeJsonResponse(output: OutputStream, status: Int, jsonBody: String) {
        val bytes = jsonBody.toByteArray(StandardCharsets.UTF_8)
        val headers = buildString {
            append("HTTP/1.1 $status ${statusReason(status)}\r\n")
            append("Content-Type: application/json; charset=utf-8\r\n")
            append("Content-Length: ${bytes.size}\r\n")
            append("Access-Control-Allow-Origin: *\r\n")
            append("Connection: close\r\n\r\n")
        }
        output.write(headers.toByteArray(StandardCharsets.US_ASCII))
        output.write(bytes)
        output.flush()
    }

    private fun writeJsonError(output: OutputStream, status: Int, message: String) {
        val json = JSONObject().apply {
            put("error", message)
            put("status", status)
        }
        writeJsonResponse(output, status, json.toString())
    }

    private fun statusReason(code: Int): String = when (code) {
        200 -> "OK"
        206 -> "Partial Content"
        400 -> "Bad Request"
        401 -> "Unauthorized"
        404 -> "Not Found"
        500 -> "Internal Server Error"
        else -> "HTTP"
    }

    private fun readLine(input: InputStream): String? {
        val buffer = ByteArrayOutputStream()
        var b = input.read()
        if (b == -1) return null
        while (b != -1) {
            if (b == '\n'.code) break
            if (b != '\r'.code) {
                buffer.write(b)
            }
            b = input.read()
        }
        return buffer.toString(StandardCharsets.US_ASCII.name())
    }

    private fun readExactBytes(input: InputStream, length: Int): ByteArray {
        val result = ByteArray(length)
        var offset = 0
        while (offset < length) {
            val read = input.read(result, offset, length - offset)
            if (read <= 0) break
            offset += read
        }
        return if (offset == length) result else result.copyOf(offset)
    }
}
