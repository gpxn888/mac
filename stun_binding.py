"""IPv4 STUN Binding only. Runs in memory for the lifetime of the SSH session."""
import os
import select
import socket
import struct
import time


def binding(packet, address):
    if len(packet) < 20 or packet[:2] != b'\x00\x01' or packet[4:8] != b'\x21\x12\xa4\x42':
        return None
    if int.from_bytes(packet[2:4], 'big') != len(packet)-20:
        return None
    ip, port = address
    mapped = int.from_bytes(socket.inet_aton(ip), 'big') ^ 0x2112a442
    return b'\x01\x01\x00\x0c'+packet[4:20]+struct.pack('!HHHHI', 32, 8, 1, port ^ 0x2112, mapped)


def serve():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.bind(('', 18996))
    except OSError:
        sock.close()
        sock = None
    # A broken network path may leave the SSH session open long after the
    # original Mac disappeared. UDP traffic must never extend this lease.
    inputs = [0, sock] if sock else [0]
    expires = time.monotonic()+45
    deadline = 0
    while True:
        remaining = expires-time.monotonic()
        if remaining <= 0:
            return
        readable = select.select(inputs, [], [], remaining)[0]
        if not readable:
            return
        if 0 in readable:
            if not os.read(0, 128):
                return
            expires = time.monotonic()+45
        if sock not in readable:
            continue
        packet, address = sock.recvfrom(512)
        now = time.monotonic()
        if now >= deadline:
            left, deadline = 20, now+1
        if left:
            reply = binding(packet, address)
            if reply:
                left -= 1
                try:
                    sock.sendto(reply, address)
                except OSError:
                    pass


if __name__ == '__main__':
    serve()
