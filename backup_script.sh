#!/bin/bash

# Überprüfen, ob das Skript als root ausgeführt wird
if [ "$(id -u)" -ne 0 ]; then
    echo "Dieses Skript muss als root ausgeführt werden."
    exit 1
fi

# Variablen
BACKUP_PFAD="/home/jobbe/Fertig/backup_pi"
BACKUP_NAME="Sicherung_pi5"
PARTITION="/dev/mmcblk0"
MOUNTPOINT_BOOT="/mnt/backup_boot"
MOUNTPOINT_ROOT="/mnt/backup_root"
DATUM=$(date +%Y%m%d)
BACKUP_DIR="${BACKUP_PFAD}/${BACKUP_NAME}-${DATUM}"

# Backup-Ordner erstellen
mkdir -p ${BACKUP_DIR}
echo "Erstelle Backup-Ordner: ${BACKUP_DIR}"

# Temporäre Mountpoints erstellen
mkdir -p ${MOUNTPOINT_BOOT}
mkdir -p ${MOUNTPOINT_ROOT}
echo "Erstelle temporäre Mountpoints: ${MOUNTPOINT_BOOT}, ${MOUNTPOINT_ROOT}"

# Partitionen mounten
mount ${PARTITION}p1 ${MOUNTPOINT_BOOT}
mount ${PARTITION}p2 ${MOUNTPOINT_ROOT}
echo "Mount der Partitionen abgeschlossen: ${PARTITION}p1 -> ${MOUNTPOINT_BOOT}, ${PARTITION}p2 -> ${MOUNTPOINT_ROOT}"

# Rsync Backup der belegten Dateien mit minimierter Ausgabe
echo "Starte Datei-Sicherung mit rsync..."
rsync -aAX --delete ${MOUNTPOINT_BOOT}/ ${BACKUP_DIR}/boot > /dev/null
rsync -aAX --delete ${MOUNTPOINT_ROOT}/ ${BACKUP_DIR}/root > /dev/null
echo "Datei-Sicherung abgeschlossen."

# Umount der Partitionen
umount ${MOUNTPOINT_BOOT}
umount ${MOUNTPOINT_ROOT}
echo "Partitionen unmounted: ${MOUNTPOINT_BOOT}, ${MOUNTPOINT_ROOT}"

# MBR und Partitionstabelle sichern
echo "Sichere MBR und Partitionstabelle..."
dd if=${PARTITION} of=${BACKUP_DIR}/mbr.img bs=512 count=1
/usr/sbin/sfdisk -d ${PARTITION} > ${BACKUP_DIR}/partitions.sfdisk
echo "MBR und Partitionstabelle erfolgreich gesichert."

# Alte Sicherungen löschen
echo "Starte Bereinigung alter Backups..."

# Alle existierenden Backups auflisten (nach Datum sortiert)
BACKUPS=$(find ${BACKUP_PFAD} -maxdepth 1 -type d -name "${BACKUP_NAME}-*" | sort)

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

# Temporäre Mountpoints entfernen
rmdir ${MOUNTPOINT_BOOT}
rmdir ${MOUNTPOINT_ROOT}
echo "Bereinigung abgeschlossen. Temporäre Mountpoints entfernt."

echo "Backup erfolgreich abgeschlossen: ${BACKUP_DIR}"
