; boot.asm
; NASM - x86 real mode 16 bits
;
; Ce fichier produit exactement 440 octets de code MBR. La table GPT
; protectrice (octets 446..509) et la signature BIOS existante doivent rester
; intactes sur le disque. Le stage 2 est lu au LBA 34 du meme disque.

bits 16
org 0x7C00

STAGE2_SEG equ 0x1000
STAGE2_LBA equ 34

start:
    cli
    cld

    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00

    mov [boot_drive], dl
    sti

    mov si, prompt
    call print

    mov di, input
    xor cx, cx

read_key:
    xor ah, ah
    int 0x16

    cmp al, 13
    je check_password

    cmp al, 8
    je backspace

    ; Ignore les touches etendues, dont AL vaut zero.
    test al, al
    jz read_key

    cmp cx, 15
    jae read_key

    stosb
    inc cx

    mov ah, 0x0E
    mov al, '*'
    mov bx, 0x0007
    int 0x10
    jmp read_key

backspace:
    test cx, cx
    jz read_key

    dec di
    dec cx

    mov ah, 0x0E
    mov bx, 0x0007
    mov al, 8
    int 0x10
    mov al, ' '
    int 0x10
    mov al, 8
    int 0x10
    jmp read_key

check_password:
    mov byte [di], 0
    mov si, input
    mov di, password

.compare:
    mov al, [si]
    cmp al, [di]
    jne denied

    test al, al
    jz accepted

    inc si
    inc di
    jmp .compare

accepted:
    mov si, ok_msg
    call print

    call load_stage2
    jmp STAGE2_SEG:0x0000

denied:
    mov si, bad_msg
    call print
    jmp halt

; Charge un secteur depuis le LBA 34 vers 1000:0000 avec INT 13h/EDD.
load_stage2:
    mov si, dap
    mov dl, [boot_drive]
    mov ah, 0x42
    int 0x13
    jc disk_error
    ret

disk_error:
    mov si, disk_error_msg
    call print

halt:
    cli
    hlt
    jmp halt

print:
    lodsb
    test al, al
    jz .done

    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    jmp print

.done:
    ret

prompt:
    db 13, 10, 'Mot de passe: ', 0

ok_msg:
    db 13, 10, 'Acces autorise.', 13, 10, 0

bad_msg:
    db 13, 10, 'Acces refuse.', 13, 10, 0

disk_error_msg:
    db 13, 10, 'Erreur de lecture du stage 2.', 13, 10, 0

password:
    db 'test123', 0

boot_drive:
    db 0

input:
    times 16 db 0

align 4
dap:
    db 0x10, 0
    dw 1
    dw 0x0000
    dw STAGE2_SEG
    dd STAGE2_LBA
    dd 0

; Code MBR seulement : ne contient volontairement ni table GPT ni signature.
times 440 - ($ - $$) db 0
