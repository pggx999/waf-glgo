#!/usr/bin/env bash
# Dentro del LXC, como root, DESPUÉS de WAFControl.
# Agrega: IP real desde HAProxy, rate limiting, perfiles Laravel/Synology,
# baneo L7 con fail2ban, default server y herramientas waf-*.
# No toca la config que gestiona WAFControl (/etc/nginx/modsec, bloque WAFCONTROL en nginx.conf).
#
# Uso: PFSENSE_IP="192.168.1.1" [INTERNAL_NETS="10.0.0.0/8 172.16.0.0/12 192.168.0.0/16"] ./03-overlay.sh
set -euo pipefail

die()  { echo "ERROR: $*" >&2; exit 1; }
info() { echo "==> $*"; }

[ "$EUID" -eq 0 ] || die "ejecuta como root"
: "${PFSENSE_IP:?Define PFSENSE_IP (IP(s) del pfSense/HAProxy hacia este LXC, separadas por espacio)}"
INTERNAL_NETS="${INTERNAL_NETS:-10.0.0.0/8 172.16.0.0/12 192.168.0.0/16}"
SRC="$(cd "$(dirname "$0")" && pwd)"
NGX=/etc/nginx

command -v nginx >/dev/null || die "Nginx no está instalado: ejecuta antes 02-install-wafcontrol.sh"
grep -REq '^\s*load_module\s+\S*modsecurity' "$NGX/nginx.conf" "$NGX/modules-enabled" 2>/dev/null || die "El módulo ModSecurity no está cargado en Nginx (load_module)"

# --- Respaldo ---
BK="/var/backups/waf-overlay-$(date +%Y%m%d-%H%M%S).tgz"
tar czf "$BK" -C / etc/nginx
info "Respaldo de /etc/nginx en $BK"

# --- conf.d (contexto http) ---
install -d "$NGX/conf.d" "$NGX/snippets" "$NGX/waf" "$NGX/waf/templates"
touch "$NGX/waf/banned.conf"

realip=""; for ip in $PFSENSE_IP; do realip+="set_real_ip_from  ${ip};"$'\n'; done
geo="";    for n in $INTERNAL_NETS; do geo+="    ${n} 1;"$'\n'; done

c="$(<"$SRC/nginx/conf.d/00-waf-realip.conf")"; printf '%s\n' "${c//\{\{SET_REAL_IP_FROM\}\}/${realip%$'\n'}}" > "$NGX/conf.d/00-waf-realip.conf"
c="$(<"$SRC/nginx/conf.d/01-waf-base.conf")";   printf '%s\n' "${c//\{\{INTERNAL_GEO\}\}/${geo%$'\n'}}"     > "$NGX/conf.d/01-waf-base.conf"
install -m 644 "$SRC/nginx/conf.d/02-waf-ratelimit.conf" "$NGX/conf.d/"

# Default server propio: reemplaza el sitio "default" de Nginx (página de bienvenida)
if [ -L "$NGX/sites-enabled/default" ]; then
  rm "$NGX/sites-enabled/default"
  info "Sitio 'default' de Nginx deshabilitado (sigue en sites-available/default)"
fi
if grep -REl 'listen\s+(\[::\]:)?80\s+[^;]*default_server' "$NGX/nginx.conf" "$NGX/conf.d" "$NGX/sites-enabled" 2>/dev/null | grep -qv '09-waf-default'; then
  echo "AVISO: ya existe otro default_server en :80; no instalo 09-waf-default.conf (health check /waf-health no disponible)"
else
  install -m 644 "$SRC/nginx/conf.d/09-waf-default.conf" "$NGX/conf.d/"
fi

# --- snippets ---
install -m 644 "$SRC"/nginx/snippets/waf-*.conf "$NGX/snippets/"
install -m 644 "$SRC/nginx/templates/site.conf.tpl" "$NGX/waf/templates/"

# --- ¿ModSecurity activo globalmente (bloque de WAFControl) o hay que activarlo por sitio? ---
if grep -Eq '^\s*modsecurity\s+on\s*;' "$NGX/nginx.conf" && grep -Eq '^\s*modsecurity_rules_file\s' "$NGX/nginx.conf"; then
  cat > "$NGX/snippets/waf-engine.conf" <<'EOF'
# ModSecurity + CRS ya están activos a nivel http (bloque WAFCONTROL en nginx.conf).
# Este archivo queda vacío a propósito.
EOF
  rm -f "$NGX/conf.d/05-waf-engine.conf"
  info "ModSecurity global detectado (gestionado por WAFControl)"
else
  RULES=""
  for f in "$NGX/modsec/main.conf" "$NGX/modsec/modsec_includes.conf"; do [ -f "$f" ] && { RULES="$f"; break; }; done
  [ -n "$RULES" ] || RULES="$(grep -rlE '^\s*Include\s+.*(crs-setup|coreruleset|crs/)' "$NGX/modsec" 2>/dev/null | head -1 || true)"
  [ -n "$RULES" ] || die "No encontré el archivo de reglas de WAFControl en $NGX/modsec. Revisa nginx -T y define snippets/waf-engine.conf a mano."
  # A nivel http (no por server): así el override de modo por sitio (waf-mode-*.conf) funciona.
  # En el mismo contexto, SecRuleEngine de modsecurity_rules NO sobrescribe al del archivo cargado.
  cat > "$NGX/conf.d/05-waf-engine.conf" <<EOF
# ModSecurity activado por 03-overlay.sh (nginx.conf no lo activa a nivel http).
# Si WAFControl agrega luego su bloque en nginx.conf, re-ejecuta 03-overlay.sh (borra este archivo).
modsecurity on;
modsecurity_rules_file $RULES;
EOF
  echo "# ModSecurity se activa en conf.d/05-waf-engine.conf (nivel http)." > "$NGX/snippets/waf-engine.conf"
  info "ModSecurity activado a nivel http con $RULES (conf.d/05-waf-engine.conf)"
fi

# --- herramientas ---
install -m 755 "$SRC"/bin/waf-* /usr/local/sbin/

# --- fail2ban ---
export DEBIAN_FRONTEND=noninteractive
dpkg -s fail2ban >/dev/null 2>&1 || { apt-get update; apt-get -y install fail2ban; }
install -m 644 "$SRC/fail2ban/filter.d/modsecurity-nginx.conf" /etc/fail2ban/filter.d/
install -m 644 "$SRC/fail2ban/action.d/nginx-banfile.conf"     /etc/fail2ban/action.d/
c="$(<"$SRC/fail2ban/jail.d/waf.local")"; printf '%s\n' "${c//\{\{IGNOREIP\}\}/$PFSENSE_IP $INTERNAL_NETS}" > /etc/fail2ban/jail.d/waf.local

# --- aplicar ---
nginx -t || { echo "nginx -t falló. Restaura con: tar xzf $BK -C /"; exit 1; }
systemctl reload nginx
systemctl enable --now fail2ban
fail2ban-client reload >/dev/null || echo "AVISO: fail2ban-client reload falló; revisa: fail2ban-client -d y journalctl -u fail2ban"
command -v etckeeper >/dev/null && etckeeper commit "WAF overlay (realip, ratelimit, perfiles, fail2ban)" >/dev/null || true

cat <<EOF

OK. Próximos pasos:
  1) Crear sitios (parten en modo detect):
       waf-newsite laravel  app.example.com   http://IP_APACHE:80 --session-cookie miapp_session
       waf-newsite synology photos.dominio.cl https://IP_SYNOLOGY:PUERTO
  2) Probar:            ./waf-test.sh app.example.com
  3) Afinar (1-2 sem):  waf-top-rules app.example.com
  4) Activar bloqueo:   waf-mode app.example.com block
EOF
