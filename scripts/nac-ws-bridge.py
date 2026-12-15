#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
# Temporary helper: minimal WebSocket (RFC 6455) to TCP bridge for the
# NAC relay workflow. Python stdlib only; one upstream connection per client.
import base64
import hashlib
import socket
import struct
import sys
import threading

LISTEN_HOST = "127.0.0.1"
LISTEN_PORT = 19900
UPSTREAM_HOST = "127.0.0.1"
UPSTREAM_PORT = 19836
GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


class Buffered:
    def __init__(self, sock):
        self.sock = sock
        self.buf = b""

    def read_until(self, marker):
        while marker not in self.buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                return None
            self.buf += chunk
            if len(self.buf) > 65536:
                return None
        head, rest = self.buf.split(marker, 1)
        self.buf = rest
        return head

    def read_exact(self, n):
        while len(self.buf) < n:
            chunk = self.sock.recv(max(4096, n - len(self.buf)))
            if not chunk:
                return None
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out


def recv_frame(br):
    head = br.read_exact(2)
    if head is None:
        return None
    b0, b1 = head[0], head[1]
    opcode = b0 & 0x0F
    masked = bool(b1 & 0x80)
    ln = b1 & 0x7F
    if ln == 126:
        ext = br.read_exact(2)
        if ext is None:
            return None
        ln = struct.unpack(">H", ext)[0]
    elif ln == 127:
        ext = br.read_exact(8)
        if ext is None:
            return None
        ln = struct.unpack(">Q", ext)[0]
    if ln > 4 * 1024 * 1024:
        return None
    mask = br.read_exact(4) if masked else None
    payload = br.read_exact(ln) if ln else b""
    if payload is None:
        return None
    if masked:
        payload = bytes(b ^ mask[i & 3] for i, b in enumerate(payload))
    return opcode, payload


def send_frame(sock, opcode, payload):
    head = bytes([0x80 | opcode])
    n = len(payload)
    if n < 126:
        head += bytes([n])
    elif n < 65536:
        head += bytes([126]) + struct.pack(">H", n)
    else:
        head += bytes([127]) + struct.pack(">Q", n)
    sock.sendall(head + payload)


def handle(conn):
    try:
        br = Buffered(conn)
        head = br.read_until(b"\r\n\r\n")
        if head is None:
            return
        lines = head.decode("latin1").split("\r\n")
        headers = {}
        for line in lines[1:]:
            if ":" in line:
                k, v = line.split(":", 1)
                headers[k.strip().lower()] = v.strip()
        key = headers.get("sec-websocket-key")
        if not key or "websocket" not in headers.get("upgrade", "").lower():
            conn.sendall(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n")
            return
        accept = base64.b64encode(hashlib.sha1((key + GUID).encode()).digest()).decode()
        conn.sendall(
            (
                "HTTP/1.1 101 Switching Protocols\r\n"
                "Upgrade: websocket\r\n"
                "Connection: Upgrade\r\n"
                "Sec-WebSocket-Accept: %s\r\n\r\n" % accept
            ).encode()
        )
        up = socket.create_connection((UPSTREAM_HOST, UPSTREAM_PORT), timeout=10)
        up.settimeout(None)

        def pump_up():
            try:
                while True:
                    data = up.recv(65536)
                    if not data:
                        break
                    send_frame(conn, 2, data)
            except OSError:
                pass
            finally:
                try:
                    send_frame(conn, 8, b"")
                except OSError:
                    pass
                try:
                    up.close()
                except OSError:
                    pass

        threading.Thread(target=pump_up, daemon=True).start()
        while True:
            frame = recv_frame(br)
            if frame is None:
                break
            opcode, payload = frame
            if opcode in (0, 1, 2):
                if payload:
                    up.sendall(payload)
            elif opcode == 8:
                break
            elif opcode == 9:
                send_frame(conn, 10, payload)
            # opcode 10 (pong) ignored
    except OSError:
        pass
    finally:
        try:
            conn.close()
        except OSError:
            pass


def main():
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((LISTEN_HOST, LISTEN_PORT))
    srv.listen(16)
    sys.stderr.write("nac-ws-bridge listening on %s:%d -> %s:%d\n" % (LISTEN_HOST, LISTEN_PORT, UPSTREAM_HOST, UPSTREAM_PORT))
    sys.stderr.flush()
    while True:
        conn, _ = srv.accept()
        conn.settimeout(30)
        threading.Thread(target=handle, args=(conn,), daemon=True).start()


if __name__ == "__main__":
    main()
