import mmap
import struct
import time
import os
import sys
import atexit

HIDE_CURSOR = "\033[?25l"
SHOW_CURSOR = "\033[?25h"

sys.stdout.write(HIDE_CURSOR)
sys.stdout.flush()
atexit.register(lambda: (sys.stdout.write(SHOW_CURSOR), sys.stdout.flush()))

frames = 0
last_frames = 0
last_time = time.perf_counter()


with open("/dev/shm/guestram", "rb") as f:
	with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as mm:
		# start = time.process_time();
		last_time = time.perf_counter()
		while True:
				# watched = time.process_time() - start
				rsp = struct.unpack_from("<Q", mm, 0x6008)[0]
				top = 0xFFF if rsp < 0x1000 else (2**64 - 1)
				frames = (top - rsp) // 8
				if top != 0x1000:
					frames += 0x1000 // 8				
				#print(f"time watched: {watched:.4f}, rsp: {hex(rsp)}, frames: {frames}")

				now = time.perf_counter()
				elapsed = now - last_time
				if elapsed >= 1.0:
					fps = (frames - last_frames) / elapsed
					sys.stdout.write(
					    f"\rPointer: {hex(rsp)} | Depth: {int(frames):,} ({fps:,.0f} frames/s) {16*' '}"
					)
					sys.stdout.flush()
					
					last_frames = frames
					last_time = now


