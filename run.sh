qemu-system-x86_64 -drive file=build/stkmaxing.bin,format=raw \
	-object memory-backend-file,id=guestram,share=on,mem-path=/dev/shm/guestram,size=256M -m 256M \
	-machine pc,memory-backend=guestram -display none $* &

python3 ./watch.py
