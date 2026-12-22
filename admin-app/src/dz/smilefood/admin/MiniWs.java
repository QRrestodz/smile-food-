package dz.smilefood.admin;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.Collections;

import javax.net.ssl.SNIHostName;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;

/**
 * Tiny WebSocket client (RFC 6455) over TLS — no third-party libraries.
 * Only what the order watcher needs: connect, send text frames, read text frames,
 * answer pings and honour close. The socket receive timeout guards against dead
 * connections (the service sends a heartbeat every 25 s, so data keeps flowing).
 */
public class MiniWs {

    private final String urlStr;
    private final SecureRandom rnd = new SecureRandom();
    private Socket socket;
    private InputStream in;
    private OutputStream out;
    private volatile boolean closed;

    public MiniWs(String urlStr) {
        this.urlStr = urlStr;
    }

    public void connect(int connectTimeoutMs, int readTimeoutMs) throws IOException {
        String u2 = urlStr;
        if (u2.startsWith("wss://")) u2 = "https://" + u2.substring(6);
        else if (u2.startsWith("ws://")) u2 = "http://" + u2.substring(5);
        URL u = new URL(u2);
        String host = u.getHost();
        boolean tls = "https".equalsIgnoreCase(u.getProtocol());
        int port = u.getPort() == -1 ? (tls ? 443 : 80) : u.getPort();
        String path = u.getFile();
        if (path == null || path.isEmpty()) path = "/";

        Socket s;
        if (tls) {
            SSLSocket ss = (SSLSocket) SSLSocketFactory.getDefault().createSocket();
            ss.connect(new InetSocketAddress(host, port), connectTimeoutMs);
            ss.setSoTimeout(readTimeoutMs);
            SSLParameters params = ss.getSSLParameters();
            try {
                params.setServerNames(Collections.singletonList(new SNIHostName(host)));
            } catch (Exception ignore) {
            }
            ss.setSSLParameters(params);
            ss.startHandshake();
            s = ss;
        } else {
            s = new Socket();
            s.connect(new InetSocketAddress(host, port), connectTimeoutMs);
            s.setSoTimeout(readTimeoutMs);
        }
        s.setTcpNoDelay(true);
        socket = s;
        in = new BufferedInputStream(s.getInputStream());
        out = s.getOutputStream();

        byte[] keyBytes = new byte[16];
        rnd.nextBytes(keyBytes);
        String hostHeader = host + ((port == 443 || port == 80) ? "" : ":" + port);
        String req = "GET " + path + " HTTP/1.1\r\n" +
                "Host: " + hostHeader + "\r\n" +
                "Upgrade: websocket\r\n" +
                "Connection: Upgrade\r\n" +
                "Sec-WebSocket-Key: " + b64(keyBytes) + "\r\n" +
                "Sec-WebSocket-Version: 13\r\n" +
                "\r\n";
        out.write(req.getBytes(StandardCharsets.US_ASCII));
        out.flush();

        // read the HTTP upgrade response headers
        StringBuilder sb = new StringBuilder();
        while (true) {
            int b = in.read();
            if (b == -1) throw new EOFException("connection closed during handshake");
            sb.append((char) b);
            int n = sb.length();
            if (n > 16384) throw new IOException("handshake response too large");
            if (n >= 4 && sb.charAt(n - 4) == '\r' && sb.charAt(n - 3) == '\n'
                    && sb.charAt(n - 2) == '\r' && sb.charAt(n - 1) == '\n') break;
        }
        String head = sb.toString();
        String first = head.contains("\r\n") ? head.substring(0, head.indexOf("\r\n")) : head;
        if (first.indexOf(" 101") == -1) throw new IOException("websocket handshake failed: " + first);
    }

    /** Sends one text message as a single unfragmented, masked client frame. */
    public synchronized void sendText(String text) throws IOException {
        if (closed || out == null) throw new IOException("socket closed");
        writeFrame(0x1, text.getBytes(StandardCharsets.UTF_8));
    }

    private synchronized void sendControl(int opcode, byte[] payload) throws IOException {
        if (closed || out == null) return;
        writeFrame(opcode, payload);
    }

    /**
     * Blocks until the next complete text message arrives, answering pings on the way.
     * Returns null when the server closes the connection.
     */
    public String readText() throws IOException {
        ByteArrayOutputStream frag = null;
        while (true) {
            int b0 = in.read();
            if (b0 == -1) return null;
            int b1 = readByte();
            boolean fin = (b0 & 0x80) != 0;
            int opcode = b0 & 0x0F;
            boolean masked = (b1 & 0x80) != 0;
            long len = b1 & 0x7F;
            if (len == 126) {
                len = ((long) readByte() << 8) | readByte();
            } else if (len == 127) {
                len = 0;
                for (int i = 0; i < 8; i++) len = (len << 8) | readByte();
            }
            if (len < 0 || len > 4L * 1024 * 1024) throw new IOException("frame too large");
            byte[] mask = null;
            if (masked) {
                mask = new byte[4];
                readFully(mask);
            }
            byte[] payload = new byte[(int) len];
            readFully(payload);
            if (masked) {
                for (int i = 0; i < payload.length; i++) payload[i] ^= mask[i & 3];
            }

            if (opcode == 0x8) { // close
                try {
                    byte[] code = payload.length >= 2 ? new byte[]{payload[0], payload[1]} : new byte[0];
                    sendControl(0x8, code);
                } catch (Exception ignore) {
                }
                close();
                return null;
            } else if (opcode == 0x9) { // ping -> pong
                try {
                    sendControl(0xA, payload);
                } catch (Exception ignore) {
                }
            } else if (opcode == 0xA) { // pong -> ignore
                // nothing to do
            } else if (opcode == 0x1) { // text (possibly start of a fragmented message)
                frag = new ByteArrayOutputStream();
                frag.write(payload);
                if (fin) return new String(frag.toByteArray(), StandardCharsets.UTF_8);
            } else if (opcode == 0x0) { // continuation
                if (frag != null) {
                    frag.write(payload);
                    if (fin) return new String(frag.toByteArray(), StandardCharsets.UTF_8);
                }
            } else if (opcode == 0x2) { // binary -> not used, ignore
                frag = null;
            }
        }
    }

    /** Closes the socket (safe to call from any thread, unblocks readText). */
    public synchronized void close() {
        if (closed) {
            closeQuietly();
            return;
        }
        closed = true;
        try {
            if (out != null) writeFrame(0x8, new byte[0]);
        } catch (Exception ignore) {
        }
        closeQuietly();
    }

    private void closeQuietly() {
        try {
            if (socket != null) socket.close();
        } catch (Exception ignore) {
        }
    }

    private int readByte() throws IOException {
        int b = in.read();
        if (b == -1) throw new EOFException("socket closed");
        return b;
    }

    private void readFully(byte[] buf) throws IOException {
        int off = 0;
        while (off < buf.length) {
            int r = in.read(buf, off, buf.length - off);
            if (r == -1) throw new EOFException("socket closed");
            off += r;
        }
    }

    private void writeFrame(int opcode, byte[] payload) throws IOException {
        int len = payload.length;
        ByteArrayOutputStream f = new ByteArrayOutputStream(len + 14);
        f.write(0x80 | opcode);
        if (len < 126) {
            f.write(0x80 | len);
        } else if (len < 65536) {
            f.write(0x80 | 126);
            f.write((len >> 8) & 0xFF);
            f.write(len & 0xFF);
        } else {
            f.write(0x80 | 127);
            for (int i = 7; i >= 0; i--) f.write((int) (((long) len >> (8 * i)) & 0xFF));
        }
        byte[] mask = new byte[4];
        rnd.nextBytes(mask);
        f.write(mask, 0, 4);
        for (int i = 0; i < len; i++) f.write((payload[i] ^ mask[i & 3]) & 0xFF);
        out.write(f.toByteArray());
        out.flush();
    }

    private static String b64(byte[] d) {
        final char[] T = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".toCharArray();
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < d.length; i += 3) {
            int b0 = d[i] & 0xFF;
            int b1 = i + 1 < d.length ? d[i + 1] & 0xFF : 0;
            int b2 = i + 2 < d.length ? d[i + 2] & 0xFF : 0;
            sb.append(T[b0 >> 2]);
            sb.append(T[((b0 & 3) << 4) | (b1 >> 4)]);
            sb.append(i + 1 < d.length ? T[((b1 & 15) << 2) | (b2 >> 6)] : '=');
            sb.append(i + 2 < d.length ? T[b2 & 63] : '=');
        }
        return sb.toString();
    }
}
