#!/bin/bash

# Überprüfen, ob das Skript als root ausgeführt wird
if [ "$(id -u)" -ne 0 ]; then
    echo "Dieses Skript muss als root ausgeführt werden."
    exit 1
fi

# Überprüfen, ob alle erforderlichen Parameter übergeben wurden
if [ -z "$1" ] || [ -z "$2" ]; then
    echo "Fehler: Nicht alle erforderlichen Parameter angegeben."
    echo "Nutzung: $0 <Backup-Pfad> <Target-Device>"
    echo "Beispiel: $0 /home/jobbe/Fertig/backup_pi /dev/sda"
    exit 1
fi

# Variablen
BACKUP_PFAD="$1"
TARGET_DEVICE="$2"
MOUNTPOINT_BOOT="/mnt/restore_boot"
MOUNTPOINT_ROOT="/mnt/restore_root"

# Verfügbare Backups anzeigen
echo "Verfügbare Backups:"
BACKUPS=($(find ${BACKUP_PFAD} -maxdepth 1 -type d -name "Sicherung_pi5-*" -printf "%f\n"))
if [ ${#BACKUPS[@]} -eq 0 ]; then
    echo "Keine Backups gefunden."
    exit 1
fi

select BACKUP in "${BACKUPS[@]}"; do
    if [ -n "$BACKUP" ]; then
        BACKUP_DIR="${BACKUP_PFAD}/${BACKUP}"
        break
    else
        echo "Ungültige Auswahl. Bitte erneut versuchen."
    fi
done

# Sicherstellen, dass das ausgewählte Backup existiert
if [ ! -d "$BACKUP_DIR" ]; then
    echo "Das ausgewählte Backup existiert nicht."
    exit 1
fi

# Partitionstabelle wiederherstellen
/usr/sbin/sfdisk ${TARGET_DEVICE} < ${BACKUP_DIR}/partitions.sfdisk

# MBR wiederherstellen
dd if=${BACKUP_DIR}/mbr.img of=${TARGET_DEVICE} bs=512 count=1

# Temporäre Mountpoints erstellen
mkdir -p ${MOUNTPOINT_BOOT}
mkdir -p ${MOUNTPOINT_ROOT}

# Partitionen mounten und Dateien wiederherstellen
mount ${TARGET_DEVICE}1 ${MOUNTPOINT_BOOT}
rsync -aAXv ${BACKUP_DIR}/boot/ ${MOUNTPOINT_BOOT}/

mount ${TARGET_DEVICE}2 ${MOUNTPOINT_ROOT}
rsync -aAXv ${BACKUP_DIR}/root/ ${MOUNTPOINT_ROOT}/

# Umount und Cleanup
umount ${MOUNTPOINT_BOOT}
umount ${MOUNTPOINT_ROOT}
rmdir ${MOUNTPOINT_BOOT}
rmdir ${MOUNTPOINT_ROOT}

echo "Wiederherstellung abgeschlossen!"
