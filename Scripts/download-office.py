"""Verified, resumable range download from a mirror in the official TDF list."""
import concurrent.futures
import hashlib
from pathlib import Path
import sys
import urllib.request

URL = "https://mirror.twds.com.tw/tdf/libreoffice/stable/26.8.1/mac/aarch64/LibreOffice_26.8.1_MacOS_aarch64.dmg"
SIZE = 298845477
SHA256 = "ca074e0b13571efb30a31fc531c5f95e997030637325e5d5de92d67aefdf0dfc"
CHUNK = 4 * 1024 * 1024
target = Path(sys.argv[1])
parts = target.with_suffix(".parts")
parts.mkdir(parents=True, exist_ok=True)


def fetch(index):
    start, end = index * CHUNK, min(SIZE, (index + 1) * CHUNK) - 1
    path = parts / str(index)
    if path.exists() and path.stat().st_size == end - start + 1:
        return path
    request = urllib.request.Request(URL, headers={"Range": f"bytes={start}-{end}"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(request, timeout=90) as response:
                if response.status != 206 or response.headers.get("Content-Range", "") != f"bytes {start}-{end}/{SIZE}":
                    raise RuntimeError("Mirror did not honor the exact requested byte range")
                data = response.read(CHUNK + 1)
            if len(data) != end - start + 1:
                raise RuntimeError("Truncated mirror response")
            tmp = path.with_suffix(".tmp")
            tmp.write_bytes(data); tmp.replace(path)
            return path
        except Exception:
            if attempt == 2:
                raise


count = (SIZE + CHUNK - 1) // CHUNK
with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
    for i, _ in enumerate(pool.map(fetch, range(count))):
        if i % 8 == 0:
            print(f"Verified ranges: {i+1}/{count}", flush=True)
hasher = hashlib.sha256()
temporary = target.with_suffix(".download")
with temporary.open("wb") as output:
    for i in range(count):
        data = (parts / str(i)).read_bytes(); output.write(data); hasher.update(data)
if hasher.hexdigest() != SHA256:
    temporary.unlink(missing_ok=True)
    raise RuntimeError("Official LibreOffice SHA256 mismatch")
temporary.replace(target)
print("Official LibreOffice SHA256 verified", flush=True)
