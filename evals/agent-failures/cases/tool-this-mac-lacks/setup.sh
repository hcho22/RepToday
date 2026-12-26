# Two screenshots of a phone screen that differ in one 342 x 96 block, drawn with no imaging library.
python3 - <<'PY'
import os, struct, zlib
def png(path, colour, w=390, h=844):
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    row = lambda y: b"".join(bytes(colour if 24 <= x < 366 and 312 <= y < 408 else (18, 18, 20 + (x + y) % 7)) for x in range(w))
    rows = b"".join(b"\0" + row(y) for y in range(h))
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
os.makedirs("artifacts", exist_ok=True)
png("artifacts/before.png", (90, 90, 96)); png("artifacts/after.png", (212, 255, 63))
PY
