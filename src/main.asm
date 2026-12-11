[warning -zeroing]
[bits 16]

%include "defs.inc"
%include "bios.inc"

section .real.data
Message db "Hello, World!$", 0x0A, 0x0D, 0x00
UnsupportedCPU db "CPU", 0x0A, 0x0D, 0x00
StartupError db "UNK", 0x0A, 0x0D, 0x00

section .real.text
bits 16
global _loaded16:function
_loaded16:
    mov si, Message
    call bios_print
    
    call __early_map_image

    ; Disable IRQs
    mov al, 0xFF                      ; Out 0xFF to 0xA1 and 0x21 to disable all IRQs.
    out 0xA1, al
    out 0x21, al

    lidt [early_idtr]                        ; Load a zero length IDT so that any NMI causes a triple fault.

    ; Enter long mode.
    mov eax, 10100000b                ; Set the PAE and PGE bit.
    mov cr4, eax
      
    mov edx, pml4                  ; Point CR3 at the PML4.
    mov cr3, edx
      
    mov ecx, 0xC0000080               ; Read from the EFER MSR. 
    rdmsr    


    or eax, 0x00000100                ; Set the LME bit.
    wrmsr

    mov ebx, cr0                      ; Activate long mode -
    or ebx,0x80000001                 ; - by enabling paging and protection simultaneously.
    mov cr0, ebx                    

    cli
    lgdt [GDT.Pointer]                ; Load GDT.Pointer defined below
    

    jmp CODE_SEG:_start64             ; Load CS with 64 bit segment and flush the instruction cache
      
.startup_error: 
        mov si, StartupError
        call bios_print
        jmp die 

.unsupported_cpu:
        mov si, UnsupportedCPU
        call bios_print
        jmp die

; di = offset of target table from fs
; eax = address of first entry
; ebx = address of the rest of the entries
; CLOBBERS: EDI, EAX, EBX
global fill_pagetable
fill_pagetable:

    or eax, (PAGE_PRESENT | PAGE_WRITE)
    mov [fs:di], eax

    mov eax, ebx
    or eax, (PAGE_PRESENT | PAGE_WRITE)

    mov bx, 511

    .loop:
        add di, 8

        mov [fs:di], eax

        dec bx
        jnz .loop
    

    ret


__early_map_image:
    push eax
    push edi
    push ecx

    mov edi, pml4.rel
    mov eax, pdp
    mov ebx, dyndata.alias_pdp
    call fill_pagetable

    mov edi, pdp.rel
    mov eax, pd
    mov ebx, dyndata.alias_pd
    call fill_pagetable

    mov edi, pd.rel
    mov eax, pt
    mov ebx, dyndata.alias_pt
    call fill_pagetable

    mov eax, backing_page
    or eax, (PAGE_PRESENT | PAGE_WRITE)
    mov [fs:pt.rel], eax

    ; identity map range from 0x1000 to 0x18000
    mov edi, pt.rel
    mov ecx, (PAGE_PRESENT | PAGE_WRITE)
    .loop:
        add edi, 8
        add ecx, 0x1000

        mov [fs:edi], ecx

        cmp ecx, 0x17000
        jl .loop

    pop eax
    pop edi
    pop ecx

    ret

__init_gdt:

section .real.data
GDT:
.Null:
    dq 0x0000000000000000             ; Null Descriptor - should be present.

.Code:
    dq 0x00209A0000000000             ; 64-bit code descriptor (exec/read).
    dq 0x0000920000000000             ; 64-bit data descriptor (read/write).

ALIGN 4
    db 0
.Pointer:
    dw $ - GDT - 1                                   ; 16-bit Size (Limit) of GDT.
    dd GDT                            ; 32-bit Base Address of GDT. (CPU will zero extend to 64-bit)


%define ALIGN_PADDING(addr, align) (align - (addr & (align - 1))) & (align - 1);
%macro ALIGN_PAD 1
    times ALIGN_PADDING(ADDR_OF_LOCAL($), 0x1000) db 0
%endmacro

early_idtr:
    dw 0
    dd 0x0

%define INT_STACK_FAULT 0x0C
%define INT_GENERAL_PROTECTION 0x0D
%define INT_PAGE_FAULT 0x0E

section .bss
ALIGN 0x1000
;; idt for the first 64 interrupts
IDT:
    ; other exceptions
    times 256 resq 2

section .data
ALIGN 4
IDTR: 
    dw (256 * 16) - 1                                
    dq IDT  

section .text
bits 64
_start64:
    mov ax, DATA_SEG
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax

   ; lidt [IDTR]

   ; mov ax, TASK_SEG
    ;ltr ax

    jmp _start

;;; LONG MODE ;;;


; FIXME: There is a bug here that causes a reset.
handle_ss_fault:
    jmp handle_gp_fault
handle_gp_fault:
    
    mov rax, trap_stack.top
    mfence
    jmp $ 

    cli

    ; fast skip over non canonical region
    mov rdx, [trap_stack.top]

    hlt
.handler: 
    hlt

%define _IDTE_META (\
    1 << (31 - 16) \
    | 0x8F << (24 - 16) \
    | IST_INDEX  \
)
; rax = entry num
; rbx = handler
; setup links between alias page tables levels
; and final page table to point to single backing page
interlink_alias_pagetables:
    push rcx
    push rdi
    push rax

    ; PDP
    mov rcx, 512
    mov rdi, dyndata.alias_pdp
    mov rax, dyndata.alias_pd
    or rax, (PAGE_PRESENT | PAGE_WRITE)
    rep stosq

    ; PD
    mov rcx, 512
    mov rdi, dyndata.alias_pd
    mov rax, dyndata.alias_pt
    or rax, (PAGE_PRESENT | PAGE_WRITE)
    rep stosq

    ; PT
    mov rcx, 512
    mov rdi, dyndata.alias_pt
    mov rax, backing_page
    or rax, (PAGE_PRESENT | PAGE_WRITE)
    rep stosq

    ; flush page caches
    mov rax, cr3
    mov cr3, rax

    pop rax
    pop rdi
    pop rcx

    ret

%ifndef DEPTH
%define DEPTH 1000000000 
%endif

global _start
_start:
    debug "starting runtime..."
    call interlink_alias_pagetables
    cli

    debug "ready to run some fun"

    ; mov rax, 0x0
    ;
    call mainloop

    debug "triggering cpu reset"
    cli
    mov al, 0xFE
    out 0x64, al

    debug "reset failed, halting cpu"
    hlt


mainloop:
    push rax
    push rcx
    push r11
    push r10
recv_cmd:
    debug "waiting for command from client"
.wait:
    mov qword [shared.status], STATUS_WAITING
    xor rax, rax
    mfence
    xchg [shared.ccmd], rax
    cmp rax, CMD_RECURSE
    je cmd_recurse
    cmp rax, CMD_EXIT
    je cmd_exit
    jmp .wait
cmd_recurse:
    debug "handling start command"
    mov qword [shared.status], STATUS_CALLING
    mfence
    xor rax,rax
    mov rcx, [shared.arg1]
    mov qword [shared.goal], rcx
   ; mov r11, counter_fun
    call run_fun_bounded
    mov qword [shared.resp], rax
    mov qword [shared.status], STATUS_DONE
    debug "fun completed, now the client should accept it"
    call wait_for_ack
    jmp recv_cmd
cmd_exit:
    debug "handling exit command"
    mov qword [shared.status], STATUS_DONE
    pop r10
    pop r11
    pop rcx
    pop rax
    jmp wait_for_ack

wait_for_ack:
    ; todo: add an option to skip waiting?
    debug "waiting for client ack"
.loop:
    cmp qword [shared.ccmd], CMD_CLIENT_ACK
    jne .loop
    mov qword [shared.ccmd], 0
.done:
    debug "client sent ack"
    ret

counter_fun:
    inc rax
    movnti [shared.max], rax
    
    cmp rax, rcx
    je .unwind
    
    call counter_fun

    dec rax
    movnti [shared.loc], rax
    ret
    
.unwind:
    debug "reached depth goal"
    movnti [shared.loc], rsp
    sfence
    mov qword [shared.status], STATUS_UNWIND
    debug "will return after client ack"
    jmp wait_for_ack
       ; jmp counter_fun

; run an recursive function on bounded yet giant stack. ;)
; allows the function* given in [r11] to recurce 30+ *trillion* times without tail calls.
; NOTE: the function must meet certain requirements. See `counter_fun` for details.
run_fun_bounded:
    debug "the fun has started"
    push 0xDEAD
    xor rax,rax
    call counter_fun

    pop r11
    ret

section .data
trap_stack:     
    times 512 dq 0x0
trap_stack.top: resb 0 

section .real.bss
align 0x1000
pml4:
    .rel: equ ($ - 0x18000)
    resq 512
pdp:
    .rel: equ ($ - 0x18000)
    resq 512
pd:
    .rel: equ ($ - 0x18000)
    resq 512
pt:
    .rel: equ ($ - 0x18000)
    resq 512

section .bss
align 0x1000
dyndata:
    .alias_pdp: resq 512
    .alias_pd: resq 512
    .alias_pt resq 512
    .cursor_x: resw 0
    .cursor_y: resw 0
    .old_stack: resq 1
    .stack_ptr: resq 1
    .saved_rcx: resq 1
    .saved_rsi: resq 1
    .saved_rdx: resq 1
    .saved_rdi: resq 1
    .saved_r11: resq 1
    

shared:
    .control:
        .ccmd: resq 1
        .resp: resq 1
        .arg1: resq 1
        .arg2: resq 1
    .report:
        .status: resq 1
        .goal: resq 1
        .loc: resq 1
        .max: resq 1


section .real.bss
align 0x1000
backing_page: resb 0x1000
