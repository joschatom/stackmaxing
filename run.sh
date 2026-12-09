

taskset -c 2 qemu-system-x86_64 -drive file=build/stkmaxing.bin,format=raw -display none -no-reboot $* \
	-object memory-backend-file,id=guestram,share=on,mem-path=/dev/shm/guestram,size=256M,prealloc=on -m 256M \
	-machine memory-backend=guestram \
	

#kill $WATCHER_PID
echo Done
