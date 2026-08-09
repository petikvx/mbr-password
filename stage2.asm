; stage2.asm
; NASM - x86 real mode 16 bits
;
; Charge au LBA 35 la copie du MBR GRUB original, la replace a 0000:7C00,
; puis lui rend le controle sur le meme disque BIOS.

bits 16
org 0x0000

GRUB_MBR_LBA equ 35

start:
    cli
    cld
    ; Ce second etage est charge a 1000:0000 par boot.asm puis execute
    ; avec un saut lointain. Son role est de relancer le MBR GRUB d'origine.

    mov ax, cs
    mov ds, ax
    mov es, ax
    mov [boot_drive], dl

    sti

    mov si, message
    call print

    ; En cas de succes, cette routine ne revient jamais car elle saute dans GRUB.
    call chainload_grub

    mov si, disk_error_msg
    call print
    jmp halt

; Recharge la sauvegarde exacte du MBR GRUB a son adresse BIOS normale.
chainload_grub:
    ; Le DAP decrit une lecture d'un secteur vers 0000:7C00.
    mov si, dap
    mov dl, [boot_drive]
    mov ah, 0x42
    int 0x13
    jc .error

    ; Controle rapide : un MBR valide se termine par la signature 55AAh.
    xor ax, ax
    mov es, ax
    cmp word [es:0x7DFE], 0xAA55
    jne invalid_mbr

    ; Le MBR GRUB retrouve le meme disque dans DL.
    mov dl, [boot_drive]
    mov ds, ax
    mov es, ax
    ; Saut lointain vers le MBR restaure, comme si le BIOS venait de le
    ; charger lui-meme.
    jmp 0x0000:0x7C00

.error:
    ret

invalid_mbr:
    mov si, invalid_mbr_msg
    call print
    jmp halt

print:
    ; LODSB lit DS:SI puis incremente SI ; la boucle s'arrete sur le zero final.
    lodsb
    test al, al
    jz .done

    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    jmp print

.done:
    ret

halt:
    cli
    hlt
    jmp halt

message:
    db 13, 10, 'Mot de passe valide. Demarrage de GRUB...', 13, 10, 0

disk_error_msg:
    db 13, 10, 'Impossible de charger le MBR GRUB.', 13, 10, 0

invalid_mbr_msg:
    db 13, 10, 'Sauvegarde du MBR GRUB invalide.', 13, 10, 0

boot_drive:
    db 0

align 4
dap:
    ; Lecture d'un secteur au LBA 35 directement a l'adresse attendue par un MBR.
    db 0x10, 0
    dw 1
    dw 0x7C00
    dw 0x0000
    dd GRUB_MBR_LBA
    dd 0

times 512 - ($ - $$) db 0
