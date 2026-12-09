import mmap
import struct
import time
import os
import sys
import atexit
import signal

HIDE_CURSOR = "\033[?25l"
SHOW_CURSOR = "\033[?25h"

sys.stdout.write(HIDE_CURSOR)
sys.stdout.flush()
atexit.register(lambda: (sys.stdout.write(SHOW_CURSOR), sys.stdout.flush()))

frames = 0
max_frames = 0
last_frames = 0
last_time = time.perf_counter()
rsp = 0x1000
fps = 0
recorded = False

def sigHandler(signo, frame):
	sys.stdout.write(
		f"\rPointer: {hex(rsp)} | Depth: {int(frames):,} ({fps:,.0f} frames/s) {16*' '}\n"
	)
	sys.stdout.flush()
	sys.exit(0)

signal.signal(signal.SIGTERM, sigHandler)

with open("/dev/shm/guestram", "rb") as f:
	with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as mm:
		start = time.time();
		last_time = time.perf_counter()
		while True:
				watched = time.time() - start
				rsp = struct.unpack_from("<Q", mm, 0x5008)[0]
				top = 0x1000 if rsp <= 0x1000 else (2**64 - 1)
				frames = (top - rsp) // 8
				if top != 0x1000:
					frames += 0x1000 // 8				
				#print(f"time watched: {watched:.4f}, rsp: {hex(rsp)}, frames: {frames}")
				if frames > max_frames:
					max_frames = frames

				now = time.perf_counter()
				elapsed = now - last_time
				if elapsed >= 1.0:
					fps = (frames - last_frames) / elapsed
					dir = "call" if fps > 0 else "ret";
					if ((rsp % 0x1000000000 == 0) and rsp != 0) or (fps < 0 and not recorded):
						sys.stdout.write("\n")
						recorded = True
						
					total = f"{int(max_frames):,}" if frames != max_frames else "unknown"
					sys.stdout.write(
					    f"\r({watched:.4f}) RSP: {hex(rsp)} | Depth: {int(frames):,}/{total} | Speed: {abs(fps):,.0f}/s ({dir}) {16*' '}"
					)
					sys.stdout.flush()

				
					
					last_frames = frames
					last_time = now


				time.sleep(0.1)
