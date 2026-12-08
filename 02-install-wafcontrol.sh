#!/usr/bin/env bash
# Dentro del LXC, como root. Descarga el instalador OFICIAL de OWASP WAFControl,
# te deja revisarlo y lo ejecuta (interactivo). Instala Nginx, libmodsecurity,
# el conector Nginx, OWASP CRS, PostgreSQL, Redis, Celery y el panel (Django).
set -euo pipefail
[ "$EUID" -eq 0 ] || { echo "Ejecuta como root"; exit 1; }

WORK=/root/wafcontrol-installer
mkdir -p "$WORK" && cd "$WORK"
curl -fsSL https://wafcontrol.org/download/install.sh -o install.sh
chmod +x install.sh
echo "SHA256: $(sha256sum install.sh | cut -d' ' -f1)"

read -rp "¿Revisar el script antes de ejecutarlo? [S/n] " r
[[ "${r:-S}" =~ ^[Ss]$ ]] && less install.sh

cat <<'EOF'

Respuestas recomendadas:
  Web server ........ nginx
  Run mode .......... ip   (panel en IP_LXC:7000, solo LAN/VPN)
  SSL ............... no   (TLS termina en HAProxy)
  PostgreSQL ........ instalar nuevo (password autogenerada)
  Basic Auth ........ SÍ   (capa extra delante del login)

EOF
read -rp "Ejecutar instalador ahora? [s/N] " r
[[ "${r:-N}" =~ ^[Ss]$ ]] || exit 0

./install.sh

etckeeper commit "WAFControl instalado" || true
systemctl --no-pager --lines=0 status wafcontrol wafcontrol-celery-worker wafcontrol-celery-beat nginx || true
echo "Siguiente: PFSENSE_IP=<ip> ./03-overlay.sh"
