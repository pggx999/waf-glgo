#!/usr/bin/env bash
# Instala/actualiza los comandos waf-* y la plantilla de sitios, y deja /usr/local/sbin en el PATH.
# Lo llaman 02-install-modsec.sh y 03-overlay.sh; córrelo solo después de cada `git pull`.
set -euo pipefail
[ "$EUID" -eq 0 ] || { echo "Ejecuta como root"; exit 1; }
SRC="$(cd "$(dirname "$0")" && pwd)"

install -d /usr/local/sbin
install -m 755 "$SRC"/bin/waf-* /usr/local/sbin/

# Plantilla de sitios (solo si el overlay ya se instaló)
if [ -d /etc/nginx/waf/templates ]; then
  install -m 644 "$SRC/nginx/templates/site.conf.tpl" /etc/nginx/waf/templates/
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
