"""RMobl's own push-to-talk code (native/ptt_bridge.c) as a peer on TCP."""

import ctypes
import socket
import threading
import time

SEND, PEER, LINKED, UNLINKED, PAYLOAD, INCOMING, PEER_HERE, PEER_LEFT = range(1, 9)
_CAPACITY, _HDLC_PACKET, _HDLC_ENCODED = 500, 4160, 2 * 4160 + 2


def load(path):
    lib = ctypes.CDLL(path)
    ptr, size, u64 = ctypes.c_void_p, ctypes.c_size_t, ctypes.c_uint64
    out = ctypes.c_char_p
    signatures = {
        "rmobl_ptt_create": (ptr, [out, ctypes.c_uint32]),
        "rmobl_ptt_free": (None, [ptr]),
        "rmobl_ptt_stamp_material": (ctypes.c_int, [ptr, out]),
        "rmobl_stamp_find": (ctypes.c_int, [out, ctypes.c_double, ctypes.c_uint32, out]),
        "rmobl_ptt_set_stamp": (ctypes.c_int, [ptr, out]),
        "rmobl_ptt_destination": (ctypes.c_int, [ptr, out]),
        "rmobl_ptt_announce": (ctypes.c_int, [ptr, u64, u64]),
        "rmobl_ptt_tell": (ctypes.c_int, [ptr, out, ctypes.c_int, u64, u64]),
        "rmobl_ptt_call": (ctypes.c_int, [ptr, out, u64, u64]),
        "rmobl_ptt_hang_up": (ctypes.c_int, [ptr, u64, u64]),
        "rmobl_ptt_send": (ctypes.c_int, [ptr, out, size, u64, u64]),
        "rmobl_ptt_input": (ctypes.c_int, [ptr, out, size, u64, u64]),
        "rmobl_ptt_tick": (ctypes.c_int, [ptr, u64, u64]),
        "rmobl_ptt_next": (ctypes.c_int, [ptr, out, size, ctypes.POINTER(size)]),
        "rmobl_hdlc_decoder_create": (ptr, []),
        "rmobl_hdlc_decoder_free": (None, [ptr]),
        "rmobl_hdlc_frame": (size, [out, size, out, size]),
        "rmobl_hdlc_read": (size, [ptr, out, size, ctypes.POINTER(size), out, size]),
    }
    for name, (result, arguments) in signatures.items():
        function = getattr(lib, name)
        function.restype, function.argtypes = result, arguments
    return lib


def _times():
    return int(time.time()), int(time.monotonic() * 1000)


class CPeer:
    def __init__(self, library, port):
        self.lib = load(library)
        self.node = self.lib.rmobl_ptt_create(None, 0)
        assert self.node
        out = ctypes.create_string_buffer(16)
        assert self.lib.rmobl_ptt_destination(self.node, out)
        self.destination = out.raw
        self._stamp()
        self.decoder = self.lib.rmobl_hdlc_decoder_create()
        self.socket = socket.create_connection(("127.0.0.1", port), 5)
        self.socket.settimeout(0.05)
        self.lock = threading.RLock()
        self.arrived = threading.Condition(self.lock)
        self.events = []
        self.open = True
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()

    # As the app does: Reticulum 1.6.2 drops announces without a stamp.
    def _stamp(self):
        material = ctypes.create_string_buffer(90)
        stamp = ctypes.create_string_buffer(14)
        assert self.lib.rmobl_ptt_stamp_material(self.node, material)
        assert self.lib.rmobl_stamp_find(material.raw, 25.0, 0xFFFFFFFF, stamp)
        assert self.lib.rmobl_ptt_set_stamp(self.node, stamp.raw)

    def close(self):
        self.open = False
        self.thread.join(5)
        self.socket.close()
        self.lib.rmobl_ptt_free(self.node)
        self.lib.rmobl_hdlc_decoder_free(self.decoder)

    def _run(self):
        while self.open:
            try:
                data = self.socket.recv(4096)
                if not data:
                    return
                self._input(data)
            except socket.timeout:
                pass
            except OSError:
                return
            with self.lock:
                self.lib.rmobl_ptt_tick(self.node, *_times())
                self._drain()

    def _input(self, data):
        packet = ctypes.create_string_buffer(_HDLC_PACKET)
        used = ctypes.c_size_t()
        while data:
            length = self.lib.rmobl_hdlc_read(
                self.decoder, data, len(data), ctypes.byref(used), packet, _HDLC_PACKET
            )
            data = data[used.value :]
            if length:
                with self.lock:
                    self.lib.rmobl_ptt_input(self.node, packet.raw[:length], length, *_times())
                    self._drain()

    def _drain(self):
        data = ctypes.create_string_buffer(_CAPACITY)
        length = ctypes.c_size_t()
        while kind := self.lib.rmobl_ptt_next(self.node, data, _CAPACITY, ctypes.byref(length)):
            value = data.raw[: length.value]
            if kind == SEND:
                framed = ctypes.create_string_buffer(_HDLC_ENCODED)
                size = self.lib.rmobl_hdlc_frame(value, len(value), framed, _HDLC_ENCODED)
                self.socket.sendall(framed.raw[:size])
            else:
                self.events.append((kind, value))
                self.arrived.notify_all()

    def _call(self, function, *arguments):
        with self.lock:
            result = function(self.node, *arguments, *_times())
            self._drain()
            return result

    def announce(self):
        return self._call(self.lib.rmobl_ptt_announce)

    def tell(self, destination, kind):
        return self._call(self.lib.rmobl_ptt_tell, destination, kind)

    def call(self, destination):
        return self._call(self.lib.rmobl_ptt_call, destination)

    def hang_up(self):
        return self._call(self.lib.rmobl_ptt_hang_up)

    def send(self, payload):
        return self._call(self.lib.rmobl_ptt_send, payload, len(payload))

    def wait(self, kind, timeout=10, match=None):
        """The data of the next event of a kind, which is then forgotten."""
        end = time.monotonic() + timeout
        with self.arrived:
            while True:
                for i, (got, value) in enumerate(self.events):
                    if got == kind and (match is None or value == match):
                        del self.events[i]
                        return value
                left = end - time.monotonic()
                if left <= 0:
                    return None
                self.arrived.wait(left)
