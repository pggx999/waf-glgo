#!/usr/bin/env bash
# VARIANTE NATIVA (sin WAFControl). Dentro del LXC, como root, después de 01-prepare.sh.
# Instala Nginx + libmodsecurity v3 + conector (paquetes Ubuntu) y OWASP CRS 4.25 LTS desde GitHub.
# Deja la misma estructura que usa 03-overlay.sh: /etc/nginx/modsec/{modsecurity.conf,crs-setup.conf,main.conf,crs -> coreruleset-X}
#
# Uso: ./02-install-modsec.sh [VERSION_CRS]      (default: última 4.25.x LTS)
#      CRS_TARBALL=/root/coreruleset-4.25.2.tar.gz ./02-install-modsec.sh   (sin acceso a GitHub)
#      CRS_BRANCH=latest ./02-install-modsec.sh   (libmodsecurity de Ubuntu 24.04 = 3.0.12: no carga CRS 4.25.1+ LTS)
set -euo pipefail
[ "$EUID" -eq 0 ] || { echo "Ejecuta como root"; exit 1; }
SRC="$(cd "$(dirname "$0")" && pwd)"
MS=/etc/nginx/modsec

grep -q 'WAFCONTROL' /etc/nginx/nginx.conf 2>/dev/null && { echo "Este LXC tiene WAFControl: usa la otra variante."; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update
# --no-install-recommends: evita el paquete modsecurity-crs de Ubuntu (CRS 3.3.5, sin soporte)
apt-get -y install --no-install-recommends nginx libnginx-mod-http-modsecurity curl jq ca-certificates python3

install -d -m 755 "$MS"

# modsecurity.conf base (el recomendado del paquete), con ajustes:
if [ ! -f "$MS/modsecurity.conf" ]; then
  cp /etc/nginx/modsecurity.conf "$MS/modsecurity.conf"
  sed -i \
    -e 's#^SecRuleEngine .*#SecRuleEngine DetectionOnly#' \
    -e 's#^SecAuditLog .*#SecAuditLog /var/log/nginx/modsec_audit.log#' \
    -e 's#^SecAuditLogParts .*#SecAuditLogParts ABFHZ#' \
    "$MS/modsecurity.conf"
  # ABFHZ: sin cuerpos de request/response (no guardar contraseñas ni datos personales en el audit log).
  # El valor que disparó cada regla igual queda en la sección H.
fi
[ -f "$MS/unicode.mapping" ] || cp /etc/nginx/unicode.mapping "$MS/unicode.mapping"
sed -i "s#^SecUnicodeMapFile .*#SecUnicodeMapFile $MS/unicode.mapping 20127#" "$MS/modsecurity.conf"

cat > "$MS/main.conf" <<EOF
# Cargado por Nginx (conf.d/05-waf-engine.conf, lo crea 03-overlay.sh)
Include $MS/modsecurity.conf
Include $MS/crs-setup.conf
Include $MS/crs/rules/*.conf
EOF

install -m 755 "$SRC"/bin/waf-* /usr/local/sbin/
if [ -n "${CRS_TARBALL:-}" ]; then
  /usr/local/sbin/waf-crs-update --from-tarball "$CRS_TARBALL"     # instalación sin internet
else
  /usr/local/sbin/waf-crs-update --install "${1:-}"
fi

touch /var/log/nginx/modsec_audit.log && chown www-data:adm /var/log/nginx/modsec_audit.log && chmod 640 /var/log/nginx/modsec_audit.log
rm -f /etc/nginx/sites-enabled/default-modsecurity.conf

command -v etckeeper >/dev/null && etckeeper commit "ModSecurity nativo + CRS instalado" >/dev/null || true
echo "OK. Siguiente: PFSENSE_IP=<ip> ./03-overlay.sh"
