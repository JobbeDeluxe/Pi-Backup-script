#!/bin/bash

# Überprüfen, ob das Skript als root ausgeführt wird
if [ "$(id -u)" -ne 0 ]; then
    echo "Dieses Skript muss als root ausgeführt werden."
    exit 1
fi

set -euo pipefail

DEFAULT_BACKUP_PFAD="/home/jobbe/Fertig/backup_pi"
MOUNTPOINT_BOOT="/mnt/restore_boot"
MOUNTPOINT_ROOT="/mnt/restore_root"

cleanup() {
    if mountpoint -q "${MOUNTPOINT_BOOT}"; then
        umount "${MOUNTPOINT_BOOT}"
    fi
    if mountpoint -q "${MOUNTPOINT_ROOT}"; then
        umount "${MOUNTPOINT_ROOT}"
    fi
    rmdir "${MOUNTPOINT_BOOT}" 2>/dev/null || true
    rmdir "${MOUNTPOINT_ROOT}" 2>/dev/null || true
}

trap cleanup EXIT

read_backup_path() {
    local input
    while true; do
        read -rp "Bitte geben Sie den Pfad zu den Backups ein [${DEFAULT_BACKUP_PFAD}]: " input
        if [ -z "${input}" ]; then
            input="${DEFAULT_BACKUP_PFAD}"
        fi
        if [ -d "${input}" ]; then
            BACKUP_PFAD="${input%/}"
            break
        else
            echo "Pfad '${input}' existiert nicht."
        fi
    done
}

select_backup() {
    while true; do
        mapfile -t BACKUPS < <(find "${BACKUP_PFAD}" -maxdepth 1 -mindepth 1 -type d -printf "%f\n" | sort)
        if [ "${#BACKUPS[@]}" -eq 0 ]; then
            echo "Keine Backups im angegebenen Pfad gefunden."
            read_backup_path
            continue
        fi

        echo "Verfügbare Backups:"
        local i
        for i in "${!BACKUPS[@]}"; do
            printf "%2d) %s\n" $((i + 1)) "${BACKUPS[$i]}"
        done

        read -rp "Bitte wählen Sie ein Backup: " selection
        if [[ "${selection}" =~ ^[0-9]+$ ]] && [ "${selection}" -ge 1 ] && [ "${selection}" -le "${#BACKUPS[@]}" ]; then
            BACKUP_DIR="${BACKUP_PFAD}/${BACKUPS[$((selection - 1))]}"
            break
        else
            echo "Ungültige Auswahl."
        fi
    done
}

select_target_device() {
    mapfile -t DISKS < <(lsblk -dn -o NAME,SIZE,TYPE | awk '$3=="disk" {print $1":"$2}')
    if [ "${#DISKS[@]}" -eq 0 ]; then
        echo "Keine geeigneten Laufwerke gefunden."
        exit 1
    fi

    echo "Verfügbare Ziellaufwerke:"
    local i name size model
    for i in "${!DISKS[@]}"; do
        name="${DISKS[$i]%:*}"
        size="${DISKS[$i]#*:}"
        model=$(lsblk -dn -o MODEL "/dev/${name}" 2>/dev/null)
        printf "%2d) /dev/%s (%s) %s\n" $((i + 1)) "${name}" "${size}" "${model}"
    done

    local selection
    while true; do
        read -rp "Bitte wählen Sie das Ziellaufwerk: " selection
        if [[ "${selection}" =~ ^[0-9]+$ ]] && [ "${selection}" -ge 1 ] && [ "${selection}" -le "${#DISKS[@]}" ]; then
            TARGET_DEVICE="/dev/${DISKS[$((selection - 1))]%:*}"
            break
        else
            echo "Ungültige Auswahl."
        fi
    done

    if lsblk -no MOUNTPOINT "${TARGET_DEVICE}" | grep -q "/"; then
        echo "Warnung: Auf dem ausgewählten Gerät sind aktuell Partitionen eingehängt:"
        lsblk "${TARGET_DEVICE}"
        read -rp "Trotzdem fortfahren? (ja/nein) [nein]: " confirm
        if [ "${confirm}" != "ja" ]; then
            echo "Abbruch durch Benutzer."
            exit 1
        fi
    fi

    echo "Alle Daten auf ${TARGET_DEVICE} werden überschrieben!"
    read -rp "Fortfahren? (ja/nein) [nein]: " confirm
    if [ "${confirm}" != "ja" ]; then
        echo "Abbruch durch Benutzer."
        exit 1
    fi
}

choose_partitions() {
    partprobe "${TARGET_DEVICE}" >/dev/null 2>&1 || true
    udevadm settle >/dev/null 2>&1 || true

    mapfile -t PARTITIONS < <(lsblk -ln -o PATH,TYPE "${TARGET_DEVICE}" | awk '$2=="part" {print $1}')
    if [ "${#PARTITIONS[@]}" -lt 2 ]; then
        echo "Es wurden weniger als zwei Partitionen gefunden."
        exit 1
    fi

    echo "Erkannte Partitionen:" 
    local i
    for i in "${!PARTITIONS[@]}"; do
        size=$(lsblk -dn -o SIZE "${PARTITIONS[$i]}" 2>/dev/null)
        printf "%2d) %s (%s)\n" $((i + 1)) "${PARTITIONS[$i]}" "${size}"
    done

    local selection
    read -rp "Bitte wählen Sie die Boot-Partition [1]: " selection
    if [ -z "${selection}" ]; then
        selection=1
    fi
    if ! [[ "${selection}" =~ ^[0-9]+$ ]] || [ "${selection}" -lt 1 ] || [ "${selection}" -gt "${#PARTITIONS[@]}" ]; then
        echo "Ungültige Auswahl für die Boot-Partition."
        exit 1
    fi
    BOOT_TARGET="${PARTITIONS[$((selection - 1))]}"

    read -rp "Bitte wählen Sie die Root-Partition [2]: " selection
    if [ -z "${selection}" ]; then
        selection=2
    fi
    if ! [[ "${selection}" =~ ^[0-9]+$ ]] || [ "${selection}" -lt 1 ] || [ "${selection}" -gt "${#PARTITIONS[@]}" ]; then
        echo "Ungültige Auswahl für die Root-Partition."
        exit 1
    fi
    ROOT_TARGET="${PARTITIONS[$((selection - 1))]}"
}

read_backup_path
select_backup
select_target_device

if [ ! -f "${BACKUP_DIR}/partitions.sfdisk" ] || [ ! -f "${BACKUP_DIR}/mbr.img" ]; then
    echo "Benötigte Metadaten (partitions.sfdisk oder mbr.img) fehlen im Backup."
    exit 1
fi

echo "Stelle Partitionstabelle wieder her..."
/usr/sbin/sfdisk "${TARGET_DEVICE}" < "${BACKUP_DIR}/partitions.sfdisk"

echo "Schreibe MBR..."
dd if="${BACKUP_DIR}/mbr.img" of="${TARGET_DEVICE}" bs=512 count=1 conv=notrunc

choose_partitions

mkdir -p "${MOUNTPOINT_BOOT}" "${MOUNTPOINT_ROOT}"

echo "Stelle Boot-Partition wieder her..."
mount "${BOOT_TARGET}" "${MOUNTPOINT_BOOT}"
rsync -aAX --delete "${BACKUP_DIR}/boot/" "${MOUNTPOINT_BOOT}/"

echo "Stelle Root-Partition wieder her..."
mount "${ROOT_TARGET}" "${MOUNTPOINT_ROOT}"
rsync -aAX --delete "${BACKUP_DIR}/root/" "${MOUNTPOINT_ROOT}/"

echo "Wiederherstellung abgeschlossen!"
