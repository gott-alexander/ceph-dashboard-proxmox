#!/bin/bash
# Patcht das Ceph Dashboard Frontend, um den cephadm API-Call auf proxmox umzuleiten.
# Wird durch den APT-Hook bei jeder Installation/Änderung von ceph-mgr-dashboard aufgerufen.
#
# Ab Ceph 20.2.5 (Angular/esbuild) liegt das Frontend unter dist/browser/<sprache>/ und die
# Dateien heißen main-<HASH>.js bzw. chunk-<HASH>.js (früher main.<HASH>.js). Daher werden
# alle *.js-Dateien unterhalb von dist durchsucht. Die Ersetzungen sind idempotent.

TARGET_DIR="${TARGET_DIR:-/usr/share/ceph/mgr/dashboard/frontend/dist}"
ORCH_FILE="${ORCH_FILE:-/usr/share/ceph/mgr/orchestrator/module.py}"
TAG="patch-dashboard"

log() { echo "$TAG: $*"; logger -t "$TAG" -- "$*" 2>/dev/null; }

patch_js() {
    # $1 = sed-Ausdruck, $2 = Suchmuster (fixed string) zur Vorauswahl der Dateien
    grep -rlF --include='*.js' -- "$2" "$TARGET_DIR" 2>/dev/null | xargs -r sed -i "$1"
}

if [ -d "$TARGET_DIR" ]; then
    # cephadm-Konfiguration -> proxmox-Modul
    patch_js "s/mgrModuleService\.getConfig([\"']cephadm[\"'])/mgrModuleService.getConfig(\"proxmox\")/g" 'cephadm'

    # Menüpunkte ausblenden (NVMe-oF, Multi-Cluster, SMB)
    patch_js 's/"tc_submenuitem","tc_submenuitem_block_nvme"/"tc_submenuitem","d-none","tc_submenuitem_block_nvme"/g' 'tc_submenuitem_block_nvme'
    patch_js 's/"tc_submenuitem","tc_submenuitem_multiCluster_overview"/"tc_submenuitem","d-none","tc_submenuitem_multiCluster_overview"/g' 'tc_submenuitem_multiCluster_overview'
    patch_js 's/"tc_submenuitem","tc_submenuitem_file_smb"/"tc_submenuitem","d-none","tc_submenuitem_file_smb"/g' 'tc_submenuitem_file_smb'

    # Kontrolle: bleibt ein cephadm-Aufruf übrig, hat sich das Frontend-Format geändert
    left=$(grep -rlE --include='*.js' "getConfig\([\"']cephadm[\"']\)" "$TARGET_DIR" 2>/dev/null | wc -l)
    if [ "$left" -gt 0 ]; then
        log "WARNUNG: $left Datei(en) enthalten noch getConfig(\"cephadm\") - Patch greift nicht, bitte Skript pruefen"
    else
        log "Dashboard-Frontend gepatcht"
    fi
else
    log "WARNUNG: $TARGET_DIR nicht gefunden"
fi

# Orchestrator anpassen (nur dann ist ein mgr-Neustart noetig; das Frontend wird von der
# Platte ausgeliefert, dort reicht ein Neuladen im Browser)
restart=0
if [ -f "$ORCH_FILE" ] && ! grep -q "'proxmox'" "$ORCH_FILE"; then
    sed -i.bak -E "s/enum_allowed\s*=\s*\['cephadm',\s*'rook',\s*'test_orchestrator'\],/enum_allowed=['cephadm', 'rook', 'test_orchestrator', 'proxmox'],/" "$ORCH_FILE"
    if grep -q "'proxmox'" "$ORCH_FILE"; then
        log "Orchestrator-Modul gepatcht"
        restart=1
    else
        log "WARNUNG: enum_allowed in $ORCH_FILE nicht gefunden - Orchestrator nicht gepatcht"
    fi
fi

if [ "$restart" -eq 1 ] && [ -z "$NO_RESTART" ]; then
    systemctl daemon-reload
    systemctl reset-failed 'ceph-mgr*'
    systemctl restart ceph-mgr.target
    log "ceph-mgr neu gestartet"
fi

exit 0
