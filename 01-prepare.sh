#!/usr/bin/env bash
# Dentro del LXC, como root. Base del sistema antes de WAFControl.
set -euo pipefail
[ "$EUID" -eq 0 ] || { echo "Ejecuta como root"; exit 1; }

export DEBIAN_FRONTEND=noninteractive
ln -sf /usr/share/zoneinfo/America/Santiago /etc/localtime
echo "America/Santiago" > /etc/timezone

# Locale: `pct enter` hereda el LANG del host Proxmox (ej. es_CL.UTF-8), que no existe en el LXC.
# Sin esto, PostgreSQL no logra crear/levantar su cluster (WAFControl falla con "psql inaccessible").
apt-get update
apt-get -y install locales
sed -i -E 's/^# *(en_US\.UTF-8 UTF-8|es_CL\.UTF-8 UTF-8)/\1/' /etc/locale.gen
locale-gen
update-locale LANG=en_US.UTF-8
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

apt-get -y full-upgrade
apt-get -y install curl ca-certificates git etckeeper unattended-upgrades jq less python3

# Parches de seguridad automáticos (solo -security)
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

# etckeeper: todo /etc versionado en git (incluye cambios que haga WAFControl desde la GUI)
git config --global user.name  "root@$(hostname)"
git config --global user.email "root@$(hostname).local"
[ -d /etc/.git ] || etckeeper init
etckeeper commit "Base antes de WAFControl" || true

echo "OK. Siguiente: ./02-install-wafcontrol.sh (variante A) o ./02-install-modsec.sh (variante B)"
