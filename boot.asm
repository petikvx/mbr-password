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
    ; Le BIOS charge le MBR a l'adresse physique 0000:7C00 et place
    ; generalement le numero du disque de demarrage dans DL.

    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00

    ; Initialisation d'un environnement minimal et previsible.
    ; Les segments valent 0 et la pile descend depuis 0000:7C00.
    mov [boot_drive], dl
    sti

    mov si, prompt
    call print

    ; Le tampon input contient jusqu'a 15 caracteres utiles plus le zero final.
    mov di, input
    xor cx, cx

read_key:
    ; INT 16h / AH=00h bloque jusqu'a une touche et renvoie son ASCII dans AL.
    xor ah, ah
    int 0x16

    ; Touche Entree : fin de saisie.
    cmp al, 13
    je check_password

    ; Touche Retour arriere : retire le dernier caractere si besoin.
    cmp al, 8
    je backspace

    ; Ignore les touches etendues, dont AL vaut zero.
    test al, al
    jz read_key

    ; On reserve toujours une place pour le terminateur nul.
    cmp cx, 15
    jae read_key

    ; STOSB ecrit AL a l'adresse ES:DI puis incremente DI car DF=0.
    stosb
    inc cx

    ; L'utilisateur voit uniquement un masque visuel, pas le caractere reel.
    mov ah, 0x0E
    mov al, '*'
    mov bx, 0x0007
    int 0x10
    jmp read_key

backspace:
    ; Ne rien faire si le tampon est deja vide.
    test cx, cx
    jz read_key

    ; Recul logique dans le tampon.
    dec di
    dec cx

    ; Effacement visuel du dernier '*'.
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
    ; Convertit la saisie en chaine C avant comparaison.
    mov byte [di], 0
    mov si, input
    mov di, password

.compare:
    ; Compare chaque octet jusqu'a la premiere difference ou jusqu'au zero final.
    mov al, [si]
    cmp al, [di]
    jne denied

    ; Si AL vaut zero ici, les deux chaines se terminent au meme endroit.
    test al, al
    jz accepted

    inc si
    inc di
    jmp .compare

accepted:
    mov si, ok_msg
    call print

    ; Le stage 2 est charge hors de 0000:7C00 pour ne pas detruire ce code
    ; avant le transfert de controle.
    call load_stage2
    jmp STAGE2_SEG:0x0000

denied:
    mov si, bad_msg
    call print
    jmp halt

; Charge un secteur depuis le LBA 34 vers 1000:0000 avec INT 13h/EDD.
load_stage2:
    ; DS:SI pointe vers le Disk Address Packet de l'API EDD BIOS.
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
    ; Routine generique d'affichage ASCIIZ via INT 10h / AH=0Eh.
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
    ; Structure Disk Address Packet : taille, nombre de secteurs, offset,
    ; segment, puis LBA 64 bits de la lecture.
    db 0x10, 0
    dw 1
    dw 0x0000
    dw STAGE2_SEG
    dd STAGE2_LBA
    dd 0

; Code MBR seulement : ne contient volontairement ni table GPT ni signature.
times 440 - ($ - $$) db 0
