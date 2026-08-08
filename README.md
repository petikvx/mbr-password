# MBR Password Gate pour Ubuntu BIOS/GPT

Ce projet ajoute une demande de mot de passe avant le lancement de GRUB et
d'Ubuntu dans une machine virtuelle démarrée en mode BIOS.

> [!CAUTION]
> Le mode d'installation écrit directement dans les premiers secteurs du
> disque. Une mauvaise cible peut rendre le système non amorçable. Prenez
> impérativement un snapshot VirtualBox avant toute installation.

## Configuration prévue

Cette version a été conçue pour la configuration suivante :

- machine virtuelle VirtualBox ;
- démarrage BIOS, et non UEFI ;
- Ubuntu 26.04 LTS ;
- disque système `/dev/sda` utilisant GPT ;
- secteurs logiques de 512 octets ;
- première partition commençant au LBA 2048 ;
- partition BIOS boot contenant les composants GRUB.

Vérification indicative :

```bash
if [ -d /sys/firmware/efi ]; then echo UEFI; else echo BIOS; fi
lsblk -o NAME,PATH,SIZE,TYPE,PTTYPE,FSTYPE,MOUNTPOINTS
sudo fdisk -l /dev/sda
```

N'utilisez pas le mode d'installation sur une autre disposition de disque sans
adapter et auditer les ASM.

## Fonctionnement

Le démarrage suit cette séquence :

1. Le BIOS charge le secteur MBR à l'adresse `0000:7C00`.
2. `boot.asm` demande le mot de passe.
3. Si le mot de passe est correct, le premier étage charge `stage2` depuis le
   LBA 34 vers `1000:0000`.
4. `stage2.asm` recharge depuis le LBA 35 une copie du MBR GRUB original.
5. Le MBR GRUB est replacé à `0000:7C00` et exécuté.
6. GRUB démarre Ubuntu normalement.

Disposition utilisée :

| Emplacement | Contenu |
|---|---|
| LBA 0, octets 0–439 | `boot.bin` |
| LBA 0, octets 440–511 | Données MBR/GPT et signature préservées |
| LBA 1 | En-tête GPT primaire, jamais modifié |
| LBA 2–33 | Table GPT primaire, jamais modifiée |
| LBA 34 | `stage2.bin` |
| LBA 35 | Copie du MBR GRUB original |
| LBA 2048 et suivants | Première partition existante |

Les LBA 34 et 35 se trouvent dans l'espace non partitionné précédant la
première partition de la VM. Il ne faut pas créer ultérieurement une partition
qui les recouvrirait.

## Fichiers

- `boot.asm` : saisie et vérification du mot de passe, puis chargement du second
  étage ;
- `stage2.asm` : restauration en mémoire et exécution du MBR GRUB original ;
- `compile.sh` : compilation, contrôles, sauvegarde et installation explicite.

## Prérequis

Installer NASM si nécessaire :

```bash
sudo apt update
sudo apt install nasm
```

Le script utilise également les outils système habituels : `bash`, `awk`,
`blockdev`, `dd`, `findmnt`, `lsblk` et `stat`.

## Modifier le mot de passe

Le mot de passe actuel est défini dans `boot.asm` :

```asm
password:
    db 'test123', 0
```

La saisie est limitée à 15 caractères. Après modification, recompilez puis
réinstallez le chargeur.

Le mot de passe est stocké en clair dans le secteur d'amorçage. Ce projet est
un verrou pédagogique, pas un mécanisme de chiffrement ou de sécurité forte.

## Compiler sans installer

Cette commande ne touche pas au disque :

```bash
sh compile.sh
```

Résultat attendu :

```text
Compilation valide : boot.bin=440 octets, stage2.bin=512 octets.
```

Le script accepte aussi :

```bash
./compile.sh
```

`boot.bin` fait volontairement 440 octets afin que l'installation préserve la
fin du MBR existant. `stage2.bin` fait exactement 512 octets. Il ne faut pas les
concaténer avec `cat` pour cette version.

## Installer dans la VM

1. Prenez un snapshot VirtualBox de la VM.
2. Vérifiez une dernière fois que `/dev/sda` est bien le disque décrit plus
   haut.
3. Lancez :

```bash
sudo bash compile.sh --install /dev/sda
```

Le script :

- recompile les deux ASM ;
- vérifie le mode BIOS, GPT, la taille des secteurs et le début des partitions ;
- affiche la cible et les LBA utilisés ;
- exige la confirmation exacte `INSTALLER /dev/sda` ;
- sauvegarde les 36 premiers secteurs dans `mbr-backups/` ;
- copie le MBR GRUB original au LBA 35 ;
- écrit `stage2.bin` au LBA 34 ;
- écrit seulement les 440 premiers octets du MBR personnalisé au LBA 0.

Une invocation sans `sudo` s'arrête avant toute écriture disque.

Après une installation réussie, conservez la sauvegarde affichée par le script
et copiez-la idéalement hors de la VM avant de redémarrer.

## Premier redémarrage

Redémarrez la VM. Le message suivant doit apparaître :

```text
Mot de passe:
```

Le mot de passe par défaut est `test123`. Après validation, le chargeur affiche
le démarrage de GRUB, puis Ubuntu doit se lancer normalement.

En cas d'échec, restaurez le snapshot VirtualBox. C'est la méthode de
récupération recommandée.

## Restauration manuelle

Le script indique à la fin de l'installation le chemin exact de la sauvegarde.
Depuis un environnement live, après avoir identifié avec certitude le disque,
la restauration des 36 premiers secteurs suit cette forme :

```bash
sudo dd if=/chemin/vers/first-36-sectors-sda-DATE.img \
    of=/dev/sda bs=512 count=36 conv=notrunc,fsync
```

Cette commande est elle-même destructive si le fichier ou le disque cible est
incorrect. Préférez toujours restaurer le snapshot VirtualBox.

## Limites

- BIOS uniquement ; aucun démarrage UEFI natif.
- Disposition GPT spécifique avec les LBA 34 et 35 libres.
- Dépend de la copie du MBR GRUB placée au LBA 35.
- Mot de passe extractible et modifiable par une personne ayant accès au disque.
- Aucun chiffrement des données Ubuntu.
- Une réinstallation de GRUB ou une modification du partitionnement peut
  nécessiter de restaurer puis de réinstaller ce chargeur.
