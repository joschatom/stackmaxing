#!/usr/bin/env python3

import mmap
import struct
import time
import os
import sys
import atexit
import signal
import io 
import argparse
import threading
import alive_progress
import subprocess, shlex

HIDE_CURSOR = "\033[?25l"
SHOW_CURSOR = "\033[?25h"

STATUS_UNKNOWN = 0x0
STATUS_WAITING = 0x1
STATUS_CALLING = 0x2
STATUS_UNWIND  = 0x3
STATUS_DONE    = 0x4
STATUS_EXITING = 0x5
STATUS_ERROR   = 0x6

CMD_EXIT       = 0x1
CMD_RECURSE    = 0x2
CMD_CLIENT_ACK = 0x3



map = {}

def addressof(symbol):
	if symbol in map:
		return map[symbol]
	
	with open("./build/stkmaxing.map", "r") as m:
		for line in m.read().split('\n'):
			parts = line.split()
			if len(parts) == 3 and parts[2] == symbol:
				addr = int(parts[0], base=16)
				map[symbol] = addr
				return addr
			
	raise KeyError(symbol)


class Connection:
		def __init__(self, path):
			self.file = open(path, "r+b")
			self.mmap = mmap.mmap(self.file.fileno(), 0)
			self.path = path

		def __enter__(self):
			return self

		def __exit__(self, exc_type, exc_val, exc_tb):
			self.send(CMD_CLIENT_ACK)
			time.sleep(1)
			self.send(CMD_CLIENT_ACK)
			self.mmap.close()
			self.file.close()

		def _read_shared(self, name):
			addr = addressof(f"shared.{name}")
			val = struct.unpack_from("<Q", self.mmap, addr)[0]
			#print("read", hex(addr), name, val)
			return val
			
		def _write_shared(self, name, value):
			#print("write", name, value)
			struct.pack_into("<Q", self.mmap, addressof(f"shared.{name}"), value)

		def wait(self, until=None, unless=None):
			while True:
				status = self.status()
				if status != STATUS_UNKNOWN and (until is None or status == until) and (unless is None or status != unless):
					break
				#print(status)
	
				
		def status(self):
			return self._read_shared('status')

		def depth(self, live=True):
			return self._read_shared('loc') if live else self._read_shared('max')

		def goal(self):
			return self._read_shared('goal') 

		def send(self, cmd, arg1 = 0, arg2 = 0):
			self._write_shared('arg1', arg1)
			self._write_shared('arg2', arg2)
			self._write_shared('ccmd', cmd)
			self.mmap.flush()

		def exec(self, cmd, arg1 = 0, arg2 = 0):
			self.send(cmd, arg1, arg2)

			while self._read_shared('ccmd') != 0:
				time.sleep(0.1)

			return self._read_shared('resp')

def qemu(path, kvm, bg=False):
	MEMORY = 256

	args = ["/usr/bin/qemu-system-x86_64"]
	
	args.extend([
		"-drive", "file=build/stkmaxing.bin,format=raw", "-no-reboot",
		"-display", "none", "-debugcon", "file:qemu.log", "-machine", "memory-backend=qmem",
		"-object", f"memory-backend-file,id=qmem,share=on,mem-path={path},size={MEMORY}M,readonly=off",
	])

	if kvm:
		args.extend(["-enable-kvm", "-cpu host"])

	#qinput = open("monitor", "w+")

	proc =  subprocess.Popen(args, stdout=sys.stdout, stderr=sys.stderr)

	if not bg:
		threading.Thread(target=proc.wait).start()

	print(f"guest process pid is {proc.pid}")
	
	return proc

def watch(con, args):
	fast = False
	done = False
	prev_depth = 0
	delta = 0
	goal = con.goal()

	print("deep recursion started with depth goal of", args.depth, ";)")

	bar_style = {}

	if args.progress == "none":
		bar_style['disable'] = True
	elif args.progress == "classic":
		bar_style['theme'] = 'classic'
	elif args.progress == "plain":
		bar_style['bar'] = None
		bar_style['spinner'] = None

	if not args.no_scale:
		bar_style['scale'] = 'SI'

	with alive_progress.alive_bar(goal, title="call", **bar_style) as bar:
		bar.text("doing the fun part")
		while True:
			status = con.status()
			depth = con.depth(False)
			delta = depth - prev_depth
			prev_depth = depth

			bar(delta)
			
			if done:
				break

			if status == STATUS_UNWIND:
				done = True
			elif status == STATUS_DONE:
				done = True
				fast = True
			elif status == STATUS_CALLING:
				pass
			else:
				raise Exception(f"unexpected status code {status}")

			time.sleep(0.05)

	con.send(CMD_CLIENT_ACK)
	
	prev_retcount = 0
	with alive_progress.alive_bar(goal, title="ret ", **bar_style) as bar:
		bar.text("unwinding recursive calls")
		while True:
			if fast:
				bar.text("return was pratically instant fast live")
				bar(goal, skipped=True)
				break
			
			status = con.status()
			retcount = goal - con.depth(True)
			delta = retcount - prev_retcount
			prev_retcount = retcount

			bar(delta)

			if status == STATUS_DONE:
				break
			elif status != STATUS_UNWIND:
				raise Exception(f"unexpected status code {status}")

			time.sleep(0.05)

		con.send(CMD_CLIENT_ACK)

		bar(goal - bar.current)

def main():
	parser = argparse.ArgumentParser()
	parser.add_argument("-d", "--depth", help="recursion depth", type=int, default=1_000_000_000)
	parser.add_argument("--progress", help="change how progress is displayed", choices=["none",  "plain", "classic", "alive"], default="alive")
	parser.add_argument("-a", "--attach", help="attach to existing instance", action="store_true")
	parser.add_argument("-m", "--memory", help="shared memory file location", type=str, default="/dev/shm/guestram")
	parser.add_argument("-f", "--follow", help="follow along", action="store_true")
	parser.add_argument("-b", "--background", help="run guest in background", action="store_true")
	parser.add_argument("--no-scale", help="do not use si prefixes in frame counter", action="store_true")
	
	args = parser.parse_args()

	if not args.attach:
		open(args.memory, "w").close()
		os.truncate(args.memory, 256 * 1024 * 1024)

	vm = qemu(args.memory, False, bg=args.background) if not args.attach else None


	if args.background:
		return
	
	with Connection(args.memory) as c:
		try:
			if not args.follow:
				print("waiting for guest runtime...")
				c.wait(until=STATUS_WAITING)
				print("sending start command...")
				c.exec(CMD_RECURSE, args.depth)
				c.wait(until=STATUS_CALLING)
			else:
				print("waiting for fun to start...")
				c.wait(unless=STATUS_WAITING)

			watch(c, args)
		except Exception as e:
			print("error:", e)
		finally:		
			if vm is not None:
				vm.kill()
	
if  __name__ == "__main__":
	main()
	exit(0)
