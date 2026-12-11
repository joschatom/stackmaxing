
%define ADDR_OF_LOCAL(sym) ((sym - $$) + 0x7C00)
%define DEBUG_PORT 0xe9

%macro live_eval 1
%warning %hex(%[(%eval(%1)])
%endmacro

%define PAGE_PRESENT            (1 << 0)
%define PAGE_WRITE              (1 << 1)
%define PAGE_WRITE_THROUGH      (1 << 3)

%define CODE_SEG     0x0008
%define DATA_SEG     0x0010
%define TASK_SEG     0x0016

%define STATUS_UNKNOWN  0x0
%define STATUS_WAITING  0x1
%define STATUS_CALLING  0x2
%define STATUS_UNWIND   0x3
%define STATUS_DONE     0x4
%define STATUS_EXITING  0x5
%define STATUS_ERROR    0x6

%define CMD_EXIT        0x1
%define CMD_RECURSE     0x2
%define CMD_CLIENT_ACK  0x3

;ta
extern die

%macro save_reg 1
    mov qword [dyndata.saved_%1], %1
%endmacro

%macro restore_reg 1
    mov %1, [dyndata.saved_%1]
%endmacro

%define DEBUG_IOPORT 0xe9

; simple debug logging
%macro debug 1
    ; IMPORTANT: This macro MUST NOT use the stack or override registers.

    ; log message string
    [section .data]
    %%msg: db %1, 0x0A
    %%endmsg:

    __?SECT?__
    
    ;  save registers (without stack)
    save_reg rsi
    save_reg rdx
    save_reg rcx

    ; setup registers
    mov rcx, %%endmsg - %%msg
    mov rsi, %%msg

    ; debug ioport address (qemu debugcon)
    mov dx, DEBUG_PORT

    ; write string to debug port
    rep outsb

    ; restore registers
    restore_reg rcx
    restore_reg rdx
    restore_reg rsi
%endmacro

