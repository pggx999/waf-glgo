#!/usr/bin/env bash
# Instala/actualiza los comandos waf-* y la plantilla de sitios, y deja /usr/local/sbin en el PATH.
# Lo llaman 02-install-modsec.sh y 03-overlay.sh; córrelo solo después de cada `git pull`.
set -euo pipefail
[ "$EUID" -eq 0 ] || { echo "Ejecuta como root"; exit 1; }
SRC="$(cd "$(dirname "$0")" && pwd)"

install -d /usr/local/sbin
install -m 755 "$SRC"/bin/waf-* /usr/local/sbin/
install -d /usr/local/lib/waf-glgo
install -m 644 "$SRC"/lib/*.py /usr/local/lib/waf-glgo/

# Plantilla y snippets del kit (solo si el overlay ya se instaló).
# Los snippets son del kit: tus ajustes por sitio van en /etc/nginx/sites-available/<dominio>.conf
if [ -d /etc/nginx/waf/templates ]; then
  install -m 644 "$SRC/nginx/templates/site.conf.tpl" /etc/nginx/waf/templates/
  BK="/var/backups/waf-snippets-$(date +%Y%m%d-%H%M%S).tgz"
  tar czf "$BK" -C / etc/nginx/snippets 2>/dev/null || true
  install -m 644 "$SRC"/nginx/snippets/waf-*.conf /etc/nginx/snippets/
  if nginx -t 2>/dev/null; then
    pgrep -x nginx >/dev/null && systemctl reload nginx
    echo "Snippets actualizados y Nginx recargado (respaldo: $BK)"
  else
    tar xzf "$BK" -C / && nginx -t || true
    echo "AVISO: nginx -t falló con los snippets nuevos; restaurados desde $BK" >&2
  fi
fi

# PATH: `pct enter` puede abrir una shell sin /usr/local/sbin
cat > /etc/profile.d/waf-glgo.sh <<'EOF'
# waf-glgo: comandos waf-* en /usr/local/sbin
case ":$PATH:" in *:/usr/local/sbin:*) ;; *) export PATH="/usr/local/sbin:$PATH" ;; esac
EOF
chmod 644 /etc/profile.d/waf-glgo.sh
grep -q 'profile.d/waf-glgo.sh' /root/.bashrc 2>/dev/null || \
  printf '\n# waf-glgo\n[ -f /etc/profile.d/waf-glgo.sh ] && . /etc/profile.d/waf-glgo.sh\n' >> /root/.bashrc

echo "Comandos instalados en /usr/local/sbin: $(cd "$SRC/bin" && echo waf-*)"
case ":$PATH:" in
  *:/usr/local/sbin:*) ;;
  *) echo "Abre una shell nueva o ejecuta: . /etc/profile.d/waf-glgo.sh" ;;
esac
