#!/usr/bin/env bash
# Reportes HTML estáticos del WAF en el mismo LXC (después de 03-overlay.sh).
#   - GoAccess: tráfico global, por sitio y solo bloqueados (403/429)
#   - waf-report: IPs/URLs más bloqueadas, reglas ModSecurity, fail2ban, por sitio
#   - Se regeneran cada 10 min (systemd timer) y se sirven en http://IP_LXC:PUERTO/ solo para LAN/VPN
#
# Uso: [REPORT_PORT=8090] [REPORT_DAYS=7] [GEOIP_DB=/ruta/país.mmdb] ./04-install-reports.sh
set -euo pipefail
[ "$EUID" -eq 0 ] || { echo "Ejecuta como root"; exit 1; }
SRC="$(cd "$(dirname "$0")" && pwd)"
[ -f /etc/nginx/conf.d/01-waf-base.conf ] || { echo "Primero ejecuta 03-overlay.sh"; exit 1; }

CONF=/etc/waf-glgo/reports.conf
install -d -m 755 /etc/waf-glgo
if [ ! -f "$CONF" ]; then
  cat > "$CONF" <<EOF
# Configuración de waf-reports-run
REPORT_DIR=/var/www/waf-reports
REPORT_PORT=${REPORT_PORT:-8090}
REPORT_DAYS=${REPORT_DAYS:-7}
# Base GeoIP opcional (país por IP en GoAccess), formato .mmdb:
#   DB-IP Lite (sin registro) o MaxMind GeoLite2-Country (con registro gratuito)
GEOIP_DB=${GEOIP_DB:-}
EOF
fi
# shellcheck source=/dev/null
. "$CONF"

export DEBIAN_FRONTEND=noninteractive
dpkg -s goaccess >/dev/null 2>&1 || { apt-get update; apt-get -y install goaccess; }
"$SRC/tools-install.sh" >/dev/null

# Servidor de reportes: puerto propio, solo redes internas ($waf_internal), sin ModSecurity
cat > /etc/nginx/conf.d/10-waf-reports.conf <<EOF
# Reportes del WAF (04-install-reports.sh). Solo LAN/VPN, según geo \$waf_internal (01-waf-base.conf).
server {
    listen ${REPORT_PORT};
    server_name _;
    root ${REPORT_DIR};
    index index.html;
    access_log off;
    modsecurity off;
    if (\$waf_internal = 0) {
        return 403;
    }
    add_header Cache-Control "no-store" always;
    add_header X-Robots-Tag "noindex" always;
    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF

cat > /etc/systemd/system/waf-reports.service <<'EOF'
[Unit]
Description=Genera reportes HTML del WAF (GoAccess + waf-report)

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/waf-reports-run
Nice=10
IOSchedulingClass=idle
EOF
cat > /etc/systemd/system/waf-reports.timer <<'EOF'
[Unit]
Description=Regenera los reportes del WAF cada 10 minutos

[Timer]
OnBootSec=2min
OnUnitActiveSec=10min
Persistent=true

[Install]
WantedBy=timers.target
EOF

install -d -m 755 "$REPORT_DIR"
nginx -t && systemctl reload nginx
systemctl daemon-reload
systemctl enable --now waf-reports.timer
/usr/local/sbin/waf-reports-run
command -v etckeeper >/dev/null && etckeeper commit "Reportes WAF (GoAccess + waf-report)" >/dev/null || true

IP="$(hostname -I | awk '{print $1}')"
echo
echo "OK. Reportes en: http://${IP}:${REPORT_PORT}/   (solo desde las redes de INTERNAL_NETS)"
echo "    Regenerar ahora: waf-reports-run    Config: $CONF"
