#!/usr/bin/env bash
# Ejecutar en el HOST Proxmox (no dentro del LXC).
# Crea un LXC Ubuntu 24.04 sin privilegios para el WAF.
#   VARIANT=wafcontrol  -> 2 vCPU, 4 GB RAM, 20 GB (requisito de WAFControl)
#   VARIANT=nativo      -> 1 vCPU, 1 GB RAM, 10 GB (Nginx + ModSecurity + CRS, sin panel)
# Ej: VARIANT=nativo CTID=151 HOSTNAME_CT=waf-nativo IP_CIDR=192.168.1.51/24 GW=192.168.1.1 ./00-pct-create.sh
set -euo pipefail

VARIANT="${VARIANT:?Define VARIANT=wafcontrol o VARIANT=nativo}"
case "$VARIANT" in
  wafcontrol) D_CORES=2; D_MEM=4096; D_DISK=20 ;;
  nativo)     D_CORES=1; D_MEM=1024; D_DISK=10 ;;
  *) echo "VARIANT debe ser wafcontrol o nativo"; exit 1 ;;
esac

CTID="${CTID:-150}"
HOSTNAME_CT="${HOSTNAME_CT:-waf-$VARIANT}"
STORAGE="${STORAGE:-local-zfs}"          # rootfs
TPL_STORAGE="${TPL_STORAGE:-local}"      # plantillas
BRIDGE="${BRIDGE:-vmbr0}"
IP_CIDR="${IP_CIDR:?Define IP_CIDR, ej: 192.168.1.50/24}"
GW="${GW:?Define GW, ej: 192.168.1.1}"
VLAN="${VLAN:-}"                          # opcional, ej: 30
CORES="${CORES:-$D_CORES}"
MEMORY="${MEMORY:-$D_MEM}"
SWAP="${SWAP:-1024}"
DISK_GB="${DISK_GB:-$D_DISK}"             # sube si Synology recibirá videos grandes (buffer en disco)

pct status "$CTID" >/dev/null 2>&1 && { echo "El CTID $CTID ya existe"; exit 1; }

pveam update >/dev/null
TPL="$(pveam available --section system | awk '/ubuntu-24\.04-standard/ {print $2}' | sort -V | tail -1)"
[ -n "$TPL" ] || { echo "No encontré plantilla ubuntu-24.04-standard"; exit 1; }
pveam list "$TPL_STORAGE" | grep -q "$TPL" || pveam download "$TPL_STORAGE" "$TPL"

NET="name=eth0,bridge=${BRIDGE},ip=${IP_CIDR},gw=${GW},firewall=1"
[ -n "$VLAN" ] && NET="${NET},tag=${VLAN}"

pct create "$CTID" "${TPL_STORAGE}:vztmpl/${TPL}" \
  --hostname "$HOSTNAME_CT" \
  --cores "$CORES" --memory "$MEMORY" --swap "$SWAP" \
  --rootfs "${STORAGE}:${DISK_GB}" \
  --net0 "$NET" \
  --unprivileged 1 --features nesting=1 \
  --onboot 1 --timezone America/Santiago --ostype ubuntu \
  --description "WAF ($VARIANT): Nginx + ModSecurity v3 + OWASP CRS"

pct start "$CTID"
echo "LXC $CTID ($VARIANT) creado: ${CORES} vCPU, ${MEMORY} MB, ${DISK_GB} GB"
echo "Siguiente: pct enter $CTID  y dentro: apt-get update && apt-get -y install git && git clone https://github.com/pggx999/waf-glgo /root/waf-glgo"
