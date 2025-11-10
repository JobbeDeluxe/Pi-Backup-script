#!/bin/bash

# Überprüfen, ob das Skript als root ausgeführt wird
if [ "$(id -u)" -ne 0 ]; then
    echo "Dieses Skript muss als root ausgeführt werden."
    exit 1
fi

set -euo pipefail

# Variablen
BACKUP_PFAD="/home/jobbe/Fertig/backup_pi"
BACKUP_NAME="Sicherung_pi5"
MOUNTPOINT_BOOT="/mnt/backup_boot"
MOUNTPOINT_ROOT="/mnt/backup_root"
DATUM=$(date +%Y%m%d)
BACKUP_DIR="${BACKUP_PFAD}/${BACKUP_NAME}-${DATUM}"

# Hilfsfunktion zur Bereinigung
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

# Root- und Boot-Partition ermitteln
ROOT_SOURCE=$(findmnt -no SOURCE /)
if [ -z "${ROOT_SOURCE}" ]; then
    echo "Konnte die Root-Partition nicht ermitteln."
    exit 1
fi

ROOT_PARTITION=$(realpath "${ROOT_SOURCE}")
if [ ! -b "${ROOT_PARTITION}" ]; then
    echo "Root-Partition ${ROOT_PARTITION} ist kein Blockgerät."
    exit 1
fi

BASE_DEVICE_NAME=$(lsblk -no pkname "${ROOT_PARTITION}" 2>/dev/null | head -n1)
if [ -n "${BASE_DEVICE_NAME}" ]; then
    BASE_DEVICE="/dev/${BASE_DEVICE_NAME}"
else
    BASE_DEVICE="${ROOT_PARTITION}"
fi

BOOT_PARTITION=$(lsblk -ln -o PATH,MOUNTPOINT "${BASE_DEVICE}" 2>/dev/null | awk '$2=="/boot" || $2=="/boot/firmware" {print $1}' | head -n1)
if [ -z "${BOOT_PARTITION}" ]; then
    BOOT_PARTITION=$(lsblk -ln -o PATH,TYPE "${BASE_DEVICE}" 2>/dev/null | awk '$2=="part" {print $1}' | head -n1)
fi

if [ -z "${BOOT_PARTITION}" ] || [ -z "${ROOT_PARTITION}" ]; then
    echo "Konnte Boot- oder Root-Partition nicht bestimmen."
    exit 1
fi

echo "Ermittelte Partitionen:"
echo "  Boot: ${BOOT_PARTITION}"
echo "  Root: ${ROOT_PARTITION}"

# Backup-Ordner erstellen
mkdir -p "${BACKUP_DIR}/boot" "${BACKUP_DIR}/root"
echo "Erstelle Backup-Ordner: ${BACKUP_DIR}"

# Temporäre Mountpoints erstellen
mkdir -p "${MOUNTPOINT_BOOT}" "${MOUNTPOINT_ROOT}"
echo "Erstelle temporäre Mountpoints: ${MOUNTPOINT_BOOT}, ${MOUNTPOINT_ROOT}"

# Partitionen mounten
mount "${BOOT_PARTITION}" "${MOUNTPOINT_BOOT}"
mount "${ROOT_PARTITION}" "${MOUNTPOINT_ROOT}"
echo "Mount der Partitionen abgeschlossen: ${BOOT_PARTITION} -> ${MOUNTPOINT_BOOT}, ${ROOT_PARTITION} -> ${MOUNTPOINT_ROOT}"

# Rsync Backup der belegten Dateien mit minimierter Ausgabe
echo "Starte Datei-Sicherung mit rsync..."
rsync -aAX --delete "${MOUNTPOINT_BOOT}/" "${BACKUP_DIR}/boot/" > /dev/null
rsync -aAX --delete "${MOUNTPOINT_ROOT}/" "${BACKUP_DIR}/root/" > /dev/null
echo "Datei-Sicherung abgeschlossen."

# Umount der Partitionen erfolgt in cleanup()

# MBR und Partitionstabelle sichern
echo "Sichere MBR und Partitionstabelle..."
dd if="${BASE_DEVICE}" of="${BACKUP_DIR}/mbr.img" bs=512 count=1
/usr/sbin/sfdisk -d "${BASE_DEVICE}" > "${BACKUP_DIR}/partitions.sfdisk"
echo "MBR und Partitionstabelle erfolgreich gesichert."

# Alte Sicherungen löschen
echo "Starte Bereinigung alter Backups..."

# Alle existierenden Backups auflisten (nach Datum sortiert)
BACKUPS=$(find "${BACKUP_PFAD}" -maxdepth 1 -type d -name "${BACKUP_NAME}-*" | sort)

# Monatliche Backups: Letztes Backup jedes Monats (jahresübergreifend)
MONTHLY_BACKUPS=$(echo "$BACKUPS" | awk -F"-" '
{
    date=$NF;
    year=substr(date, 1, 4);
    month=substr(date, 5, 2);
    day=substr(date, 7, 2);
    if (!seen[year"-"month] || seen[year"-"month] < date) {
        seen[year"-"month] = date;
        backup[year"-"month] = $0;
    }
}
END {
    # Sortiere Monate und wähle die letzten 4
    n = asorti(backup, sorted);
    for (i = n; i > n-4 && i > 0; i--) {
        print backup[sorted[i]];
    }
}')

# Wöchentliche Backups: Letzte 2 Backups
WEEKLY_BACKUPS=$(echo "$BACKUPS" | tail -n 2)

# Zusammenführen der Behalten-Listen
KEEP_BACKUPS=$(echo -e "${MONTHLY_BACKUPS}\n${WEEKLY_BACKUPS}" | sort | uniq)
echo "Behaltene Backups:"
echo "$KEEP_BACKUPS"

# Löschen der alten Backups
for BACKUP in $BACKUPS; do
    if ! echo "$KEEP_BACKUPS" | grep -q "$BACKUP"; then
        echo "Lösche altes Backup: $BACKUP"
        rm -rf "$BACKUP"
    fi
done

# Temporäre Mountpoints werden im Cleanup entfernt

echo "Backup erfolgreich abgeschlossen: ${BACKUP_DIR}"
