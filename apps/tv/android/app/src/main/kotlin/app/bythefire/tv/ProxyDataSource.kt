package app.bythefire.tv

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.HttpUtil
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL

/**
 * HTTP through [proxy] and never around it. ExoPlayer's own source takes
 * no proxy, and the system-wide setting may fall back to a direct
 * connection when the proxy is down.
 */
@OptIn(UnstableApi::class)
class ProxyDataSource(private val proxy: Proxy, private val headers: Map<String, String>) :
    BaseDataSource(true) {
    private var connection: HttpURLConnection? = null
    private var input: InputStream? = null
    private var remaining = C.LENGTH_UNSET.toLong()
    private var opened = false

    override fun open(dataSpec: DataSpec): Long {
        transferInitializing(dataSpec)
        try {
            val c = connect(dataSpec)
            val code = c.responseCode
            if (code !in 200..299) {
                val end = HttpUtil.getDocumentSize(c.getHeaderField("Content-Range"))
                if (code == 416 && dataSpec.position == end) {
                    remaining = 0
                    opened = true
                    transferStarted(dataSpec)
                    return if (dataSpec.length != C.LENGTH_UNSET.toLong()) dataSpec.length else 0
                }
                throw HttpDataSource.InvalidResponseCodeException(
                    code, c.responseMessage, null, responseHeaders, dataSpec, ByteArray(0),
                )
            }
            val stream = c.inputStream
            input = stream
            // A server without ranges starts again from the beginning.
            val skip = if (code == 200) dataSpec.position else 0
            skip(stream, skip)
            val length = HttpUtil.getContentLength(
                c.getHeaderField("Content-Length"), c.getHeaderField("Content-Range"),
            )
            remaining = when {
                dataSpec.length != C.LENGTH_UNSET.toLong() -> dataSpec.length
                length != C.LENGTH_UNSET.toLong() -> length - skip
                else -> C.LENGTH_UNSET.toLong()
            }
        } catch (e: HttpDataSource.HttpDataSourceException) {
            disconnect()
            throw e
        } catch (e: IOException) {
            disconnect()
            throw HttpDataSource.HttpDataSourceException.createForIOException(
                e, dataSpec, HttpDataSource.HttpDataSourceException.TYPE_OPEN,
            )
        }
        opened = true
        transferStarted(dataSpec)
        return remaining
    }

    /** Follows redirections itself: Java's stop between http and https. */
    private fun connect(dataSpec: DataSpec): HttpURLConnection {
        var url = URL(dataSpec.uri.toString())
        repeat(MAX_REDIRECTS) {
            if (url.protocol != "http" && url.protocol != "https") throw IOException("Not HTTP: ${url.protocol}")
            val c = url.openConnection(proxy) as HttpURLConnection
            connection = c
            c.connectTimeout = 15_000
            c.readTimeout = 20_000
            c.instanceFollowRedirects = false
            for ((name, value) in headers + dataSpec.httpRequestHeaders) c.setRequestProperty(name, value)
            HttpUtil.buildRangeRequestHeader(dataSpec.position, dataSpec.length)
                ?.let { c.setRequestProperty("Range", it) }
            c.setRequestProperty("Accept-Encoding", "identity")
            val location = c.getHeaderField("Location")
            if (c.responseCode !in REDIRECTS || location == null) return c
            url = URL(url, location)
            c.disconnect()
        }
        throw IOException("Too many redirects")
    }

    private fun skip(stream: InputStream, count: Long) {
        val buffer = ByteArray(8192)
        var left = count
        while (left > 0) {
            val read = stream.read(buffer, 0, minOf(left, buffer.size.toLong()).toInt())
            if (read < 0) throw EOFException()
            left -= read
        }
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (remaining == 0L) return C.RESULT_END_OF_INPUT
        val unknown = remaining == C.LENGTH_UNSET.toLong()
        val wanted = if (unknown) length else minOf(remaining, length.toLong()).toInt()
        val read = input!!.read(buffer, offset, wanted)
        if (read < 0) return C.RESULT_END_OF_INPUT
        if (!unknown) remaining -= read
        bytesTransferred(read)
        return read
    }

    /** After the redirections: the segments of a list are relative to it. */
    override fun getUri(): Uri? = connection?.url?.let { Uri.parse(it.toString()) }

    /** Java gives the status line under a null name. */
    override fun getResponseHeaders(): Map<String, List<String>> =
        connection?.headerFields.orEmpty().filterKeys { it != null }

    override fun close() {
        disconnect()
        if (opened) {
            opened = false
            transferEnded()
        }
    }

    private fun disconnect() {
        connection?.disconnect()
        connection = null
        input = null
    }

    private companion object {
        const val MAX_REDIRECTS = 20
        val REDIRECTS = setOf(300, 301, 302, 303, 307, 308)
    }
}
