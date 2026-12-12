#!/usr/bin/env python3
"""Exercise the real local streaming worker and verify it uses the Core ML prefill."""

import argparse
import base64
import json
from pathlib import Path
import selectors
import statistics
import subprocess
import time


ROOT = Path(__file__).resolve().parents[1]
SAMPLE = "はい、聞こえます。"


def test_voice(voice_root, role):
    begin = time.monotonic()
    command = [
        str(voice_root / ".venv-s2s/bin/python"), "-u",
        str(ROOT / "Resources/RuntimeBridge/companion_character_tts.py"),
        "--voice-root", str(voice_root), "--character", role,
    ]
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0) as process:
        try:
            with selectors.DefaultSelector() as selector:
                selector.register(process.stdout, selectors.EVENT_READ)
                buffer = bytearray()

                def event(timeout=30):
                    deadline = time.monotonic() + timeout
                    while b"\n" not in buffer:
                        if not selector.select(max(0, deadline - time.monotonic())):
                            raise TimeoutError(f"{role} stopped producing worker messages")
                        chunk = process.stdout.read(65_536)
                        if not chunk:
                            raise RuntimeError(f"{role} worker exited unexpectedly ({process.poll()})")
                        buffer.extend(chunk)
                    end = buffer.index(10)
                    value = json.loads(buffer[:end])
                    del buffer[:end + 1]
                    if value["event"] == "error":
                        raise RuntimeError(value["message"])
                    return value

                def command(value):
                    process.stdin.write((json.dumps(value) + "\n").encode())

                assert event()["event"] == "ready"
                ready_ms = (time.monotonic() - begin) * 1000
                warm_deadline = time.monotonic() + 30
                warm = []
                torch = []
                sequence = 0
                while len(warm) < 6 and time.monotonic() < warm_deadline:
                    identifier = f"voice-{sequence}"
                    sequence += 1
                    started = time.monotonic()
                    command(dict(op="synthesize", id=identifier, text=SAMPLE))
                    first_ms = None
                    while True:
                        packet = event()
                        assert packet["id"] == identifier
                        if packet["event"] == "done":
                            break
                        assert packet["event"] == "pcm" and packet["sample_rate"] == 32_000
                        audio = base64.b64decode(packet["data"])
                        if first_ms is None and any(audio):
                            first_ms = (time.monotonic() - started) * 1000
                    assert first_ms is not None
                    backend = packet["prefill_backend"]
                    assert backend in {"coreml", "pytorch"}, backend
                    (warm if backend == "coreml" else torch).append(first_ms)

                assert len(warm) == 6, f"{role} never entered Core ML synthesis"
                identifier = "interrupt"
                command(dict(op="synthesize", id=identifier, text=SAMPLE * 12))
                assert event()["event"] == "pcm"
                command(dict(op="cancel", id=identifier))
                while True:
                    packet = event()
                    assert packet["id"] == identifier
                    if packet["event"] == "cancelled":
                        break
                    assert packet["event"] == "pcm"

                return {
                    "role": role, "workerReadyMS": ready_ms, "pytorchFirstNonzeroPacketMS": torch,
                    "coremlFirstNonzeroPacketMS": warm, "coremlMedianMS": statistics.median(warm),
                    "cancelled": True,
                }
        finally:
            process.stdin.close()
            try:
                process.wait(timeout=4)
            except subprocess.TimeoutExpired:
                process.kill()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--voice-root", type=Path, default=Path.home() / "AmadeusYukino/voice")
    parser.add_argument("--role", action="append", choices=("iroha", "yukino", "yui"))
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    results = []
    for role in (args.role or ("iroha", "yukino", "yui")):
        result = test_voice(args.voice_root.resolve(strict=True), role)
        results.append(result)
        print(json.dumps(result), flush=True)
    if args.report:
        args.report.write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    main()
