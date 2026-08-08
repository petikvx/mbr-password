#!/usr/bin/env bash

# Si l'utilisateur lance "sh compile.sh", reprendre immediatement avec Bash.
if [ -z "${BASH_VERSION:-}" ]; then
    exec bash "$0" "$@"
fi

set -Eeuo pipefail

# Chargeur BIOS pour l'installation Ubuntu GPT de cette VM.
#
# Organisation retenue sur /dev/sda :
#   LBA 0  : 440 octets de boot.bin ; le MBR GPT restant est preserve
#   LBA 1  : en-tete GPT primaire, ne jamais modifier
#   LBA 2-33 : table GPT primaire, ne jamais modifier
#   LBA 34 : stage2.bin
#   LBA 35 : copie exacte du MBR GRUB original
#   LBA 2048 : debut actuel de la premiere partition (BIOS boot)
#
# Sans argument, ce script compile seulement les deux ASM.
# Il n'ecrit sur un disque qu'avec --install et une confirmation interactive.

readonly STAGE2_LBA=34
readonly GRUB_MBR_BACKUP_LBA=35
readonly BOOT_CODE_SIZE=440
readonly STAGE2_SIZE=512

usage() {
    cat <<'EOF'
Utilisation :
  ./compile.sh
      Compile boot.asm et stage2.asm uniquement.

  sudo ./compile.sh --install /dev/sda
      Compile, verifie le disque, sauvegarde ses 36 premiers secteurs,
      puis installe le chargeur sur le disque indique.

Conditions obligatoires pour --install :
  - VM demarree en mode BIOS, pas UEFI ;
  - disque GPT avec secteurs logiques de 512 octets ;
  - aucune partition avant le LBA 36 ;
  - snapshot VirtualBox effectue avant l'installation.

Le mot de passe se trouve dans boot.asm (actuellement : test123).
EOF
}

die() {
    printf 'ERREUR: %s\n' "$*" >&2
    exit 1
}

need_command() {
    command -v "$1" >/dev/null 2>&1 || die "commande manquante: $1"
}

compile_loader() {
    need_command nasm
    need_command stat

    local nasm_major
    local -a nasm_flags
    nasm_major=$(nasm -v | awk '{ split($3, version, "."); print version[1] }')
    nasm_flags=(-Wall -Werror)

    # NASM 3 signale les references absolues 16 bits combinees a ORG 0x7C00.
    # Elles sont intentionnelles dans ce binaire plat de secteur d'amorcage.
    # NASM 2 ne connait pas encore le nom de cet avertissement.
    if [[ "$nasm_major" =~ ^[0-9]+$ ]] && (( nasm_major >= 3 )); then
        nasm_flags+=(-w-reloc-abs-word)
    fi

    nasm "${nasm_flags[@]}" -f bin boot.asm -o boot.bin
    nasm "${nasm_flags[@]}" -f bin stage2.asm -o stage2.bin

    local boot_size stage2_size
    boot_size=$(stat -c '%s' boot.bin)
    stage2_size=$(stat -c '%s' stage2.bin)

    [[ "$boot_size" -eq "$BOOT_CODE_SIZE" ]] || \
        die "boot.bin fait $boot_size octets au lieu de $BOOT_CODE_SIZE"
    [[ "$stage2_size" -eq "$STAGE2_SIZE" ]] || \
        die "stage2.bin fait $stage2_size octets au lieu de $STAGE2_SIZE"

    printf 'Compilation valide : boot.bin=%s octets, stage2.bin=%s octets.\n' \
        "$boot_size" "$stage2_size"
}

install_loader() {
    local device=${1:-}
    [[ -n "$device" ]] || die 'indiquez le disque, par exemple /dev/sda'
    [[ "$EUID" -eq 0 ]] || die "relancez avec: sudo $0 --install $device"

    need_command blockdev
    need_command dd
    need_command findmnt
    need_command lsblk
    need_command sync

    [[ -b "$device" ]] || die "$device n'est pas un peripherique bloc"
    [[ $(lsblk -dn -o TYPE "$device" | tr -d '[:space:]') == disk ]] || \
        die "$device n'est pas un disque entier"

    [[ ! -d /sys/firmware/efi ]] || \
        die 'la VM a demarre en UEFI ; ce chargeur exige le mode BIOS'

    local sector_size partition_table min_partition_start root_source
    sector_size=$(blockdev --getss "$device")
    [[ "$sector_size" -eq 512 ]] || \
        die "taille de secteur non prise en charge: $sector_size"

    partition_table=$(lsblk -dn -o PTTYPE "$device" | tr -d '[:space:]')
    [[ "$partition_table" == gpt ]] || \
        die "$device n'utilise pas une table GPT"

    min_partition_start=$(
        lsblk -nr -o TYPE,START "$device" |
        awk '$1 == "part" && (minimum == "" || $2 < minimum) { minimum=$2 }
             END { print minimum }'
    )
    [[ "$min_partition_start" =~ ^[0-9]+$ ]] || \
        die "impossible de determiner le debut des partitions de $device"
    (( min_partition_start > GRUB_MBR_BACKUP_LBA )) || \
        die "une partition occupe deja les LBA $STAGE2_LBA ou $GRUB_MBR_BACKUP_LBA"

    root_source=$(findmnt -no SOURCE / 2>/dev/null || true)

    printf '\nATTENTION\n'
    printf '  Disque cible       : %s\n' "$device"
    printf '  Systeme racine     : %s\n' "${root_source:-inconnu}"
    printf '  Premiere partition : LBA %s\n' "$min_partition_start"
    printf '  Stage 2            : LBA %s\n' "$STAGE2_LBA"
    printf '  Sauvegarde GRUB    : LBA %s\n' "$GRUB_MBR_BACKUP_LBA"
    printf 'Une erreur de cible peut rendre la VM non amorcable.\n'
    printf 'Prenez un snapshot VirtualBox avant de continuer.\n\n'

    local confirmation expected
    expected="INSTALLER $device"
    read -r -p "Tapez exactement '$expected' : " confirmation
    [[ "$confirmation" == "$expected" ]] || die 'installation annulee'

    local backup_dir backup_file timestamp
    backup_dir='./mbr-backups'
    timestamp=$(date '+%Y%m%d-%H%M%S')
    backup_file="$backup_dir/first-36-sectors-${device##*/}-$timestamp.img"
    mkdir -p "$backup_dir"

    # Sauvegarde recuperable du MBR, du GPT primaire et des LBA 34-35.
    dd if="$device" of="$backup_file" bs=512 count=36 status=progress
    [[ $(stat -c '%s' "$backup_file") -eq $((36 * 512)) ]] || \
        die 'la sauvegarde des secteurs est incomplete ; aucune installation effectuee'

    # L'ordre est volontaire : le nouveau code MBR est ecrit en dernier.
    dd if="$backup_file" of="$device" bs=512 count=1 seek="$GRUB_MBR_BACKUP_LBA" \
        conv=notrunc status=progress
    dd if=stage2.bin of="$device" bs=512 count=1 seek="$STAGE2_LBA" \
        conv=notrunc status=progress
    sync
    dd if=boot.bin of="$device" bs="$BOOT_CODE_SIZE" count=1 \
        conv=notrunc,fsync status=progress

    printf '\nInstallation terminee. Ne supprimez pas cette sauvegarde :\n  %s\n' \
        "$backup_file"
    printf 'Redemarrez la VM pour tester. Mot de passe actuel : test123\n'
    printf '\nPour restaurer depuis un environnement live, utilisez avec prudence :\n'
    printf '  sudo dd if=%q of=%q bs=512 count=36 conv=notrunc,fsync\n' \
        "$backup_file" "$device"
}

case ${1:---build} in
    --build)
        [[ $# -eq 0 || $# -eq 1 ]] || die 'arguments inattendus'
        compile_loader
        ;;
    --install)
        [[ $# -eq 2 ]] || die 'utilisation: sudo ./compile.sh --install /dev/sda'
        compile_loader
        install_loader "$2"
        ;;
    --help|-h)
        usage
        ;;
    *)
        usage >&2
        exit 1
        ;;
esac
