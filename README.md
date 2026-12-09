# WAF en LXC: Nginx + ModSecurity v3 + OWASP CRS (con o sin WAFControl)

```
Internet ──► pfSense / HAProxy ──HTTP:80──► LXC WAF ──► Laravel (LXC Apache)
             (TLS, routing,                 Nginx + ModSecurity    ──► Synology (apps puntuales)
              forwardfor)                   + CRS [+ WAFControl]
```

El kit trae dos variantes con la misma base. Puedes levantar ambas en paralelo para compararlas.

| | **A: con WAFControl** | **B: nativo** |
|---|---|---|
| LXC | 2 vCPU, 4 GB RAM, 20 GB | 1 vCPU, 1 GB RAM, 10 GB |
| Servicios | Nginx + PostgreSQL + Redis + Celery + Django | Nginx |
| CRS | 4.25 LTS desde el *CRS Version Switcher* del panel | 4.25 LTS desde `waf-crs-update` (valida y revierte) |
| libmodsecurity | La que instale WAFControl | Paquete Ubuntu (3.0.12) |
| Vista de ataques | GUI en `:7000` | `waf-top-rules` |
| Proponer exclusiones desde logs | `waf-suggest` | `waf-suggest` |
| Sitios, modo, rate limit, fail2ban | Igual en ambas | Igual en ambas |

## Archivos

| Archivo | A | B | Qué hace |
|---|:-:|:-:|---|
| `00-pct-create.sh` | ✓ | ✓ | Crea el LXC (`VARIANT=wafcontrol` o `VARIANT=nativo`) |
| `01-prepare.sh` | ✓ | ✓ | Actualiza el sistema, zona horaria, parches automáticos y etckeeper (`/etc` en git) |
| `02-install-wafcontrol.sh` | ✓ | | Ejecuta el instalador oficial de WAFControl (interactivo) |
| `02-install-modsec.sh` | | ✓ | Instala Nginx + ModSecurity (paquetes Ubuntu) + CRS 4.25 LTS |
| `03-overlay.sh` | ✓ | ✓ | IP real, rate limiting, perfiles Laravel/Synology, fail2ban L7, default server |
| `tools-install.sh` | ✓ | ✓ | Instala o actualiza los comandos `waf-*`, la plantilla y los snippets, y recarga Nginx (después de `git pull`) |
| `04-install-reports.sh` | ✓ | ✓ | Reportes HTML estáticos (GoAccess + `waf-report`), regenerados cada 10 min y servidos solo a LAN/VPN |
| `waf-test.sh` | ✓ | ✓ | Lanza payloads de ataque contra un sitio |
| `waf-newsite` | ✓ | ✓ | Crea un sitio: `laravel`, `synology` o `generic`; upstream con o sin ruta |
| `waf-sites` | ✓ | ✓ | Lista los sitios: estado, modo, perfil y upstream |
| `waf-delsite` | ✓ | ✓ | Borra un sitio (con copia de respaldo), o lo deshabilita y rehabilita (`--disable` / `--enable`) |
| `waf-mode` | ✓ | ✓ | Cambia un sitio entre `detect` y `block` |
| `waf-top-rules` | ✓ | ✓ | Reglas que más disparan, por URI |
| `waf-suggest` | ✓ | ✓ | Propone exclusiones (`modsecurity_rules` listas para pegar) a partir del audit log |
| `waf-crs-update` | | ✓ | Actualiza CRS con validación previa; `--rollback` para volver atrás |
| `waf-report` | ✓ | ✓ | Genera el reporte del WAF: IPs/URLs más bloqueadas, reglas ModSecurity, fail2ban, por sitio |
| `waf-reports-run` | ✓ | ✓ | Regenera todos los reportes (lo usa el timer) |

## Instalación

```bash
# 0) En el host Proxmox
git clone https://github.com/pggx999/waf-glgo && cd waf-glgo
VARIANT=wafcontrol CTID=150 IP_CIDR=192.168.1.50/24 GW=192.168.1.1 ./00-pct-create.sh
VARIANT=nativo     CTID=151 IP_CIDR=192.168.1.51/24 GW=192.168.1.1 ./00-pct-create.sh
pct enter 150

# 1) En cada LXC
apt-get update && apt-get -y install git
git clone https://github.com/pggx999/waf-glgo /root/waf-glgo && cd /root/waf-glgo
./01-prepare.sh

# 2) Según la variante
./02-install-wafcontrol.sh     # A: nginx | ip | sin SSL | PostgreSQL nuevo | Basic Auth: sí
CRS_BRANCH=latest ./02-install-modsec.sh   # B: ver nota sobre libmodsecurity

# 3) En ambas
PFSENSE_IP="192.168.1.1" INTERNAL_NETS="192.168.1.0/24 10.8.0.0/24" ./03-overlay.sh

# 4) Sitios (parten en modo detect)
waf-newsite laravel  app.example.com   http://IP_APACHE:80 --session-cookie miapp_session
waf-newsite synology photos.example.com https://IP_SYNOLOGY:PUERTO_APP
waf-newsite generic  zabbix.example.com http://IP_ZABBIX/zabbix               # / redirige a /zabbix/
./waf-test.sh app.example.com
```

### Administrar sitios

```bash
waf-sites                                   # lista
waf-delsite zabbix.example.com --disable    # deshabilitar (sigue en sites-available)
waf-delsite zabbix.example.com --enable     # rehabilitar
waf-delsite zabbix.example.com              # borrar (pide confirmación; copia en /var/backups/waf-sites/)
```

### Actualizar el kit

```bash
cd /root/waf-glgo && git pull && ./tools-install.sh   # actualiza comandos waf-* y plantilla de sitios
```

Notas:
- **`PFSENSE_IP`:** la IP con la que el pfSense llega al LXC (la de la interfaz o VLAN), no la pública.
- **`--session-cookie`:** es `Str::slug(APP_NAME, '_').'_session'`, o `SESSION_COOKIE` en `.env`.
- **Upstream:** `http(s)://IP[:PUERTO][/ruta]`. Usa una IP y no un hostname, porque `proxy_pass` usa una variable.
- **Upstream con ruta** (ej. Zabbix en `/zabbix`): por defecto `/` redirige a `/zabbix/` y todo lo demás pasa tal cual, que es lo más compatible. Con `--strip-path` la app queda publicada en la raíz (`zabbix.example.com/` = `/zabbix/` del backend; reescribe redirecciones y cookies). Si la app genera enlaces absolutos a `/zabbix/` en el HTML, usa el modo por defecto.
- **Perfiles:** `laravel`, `synology` o `generic`. Para cualquier otra app (Zabbix, Grafana, etc.) usa `generic`.
- **PATH:** los comandos `waf-*` quedan en `/usr/local/sbin`. Si una shell abierta con `pct enter` no los encuentra, abre una nueva o ejecuta `. /etc/profile.d/waf-glgo.sh`.
- **Variante A:** en el panel, *CRS Version Switcher* → **4.25.x LTS**. Además, en los ajustes de ModSecurity, deja `SecAuditLogParts ABFHZ` para que el audit log no guarde cuerpos de request (contraseñas). La variante B ya viene así.
- **Variante B sin acceso a GitHub:** `CRS_TARBALL=/root/coreruleset-4.25.2.tar.gz ./02-install-modsec.sh`.
- **Variante B y libmodsecurity:** Ubuntu 24.04 trae libmodsecurity 3.0.12, que no carga CRS 4.25.1+ LTS (requiere 3.0.16 o superior). Instala la rama principal con `CRS_BRANCH=latest ./02-install-modsec.sh` y actualiza con `CRS_BRANCH=latest waf-crs-update`. Para volver a la LTS hay que compilar libmodsecurity 3.0.16 o superior.

### Probar ambas con el mismo sitio

En HAProxy, crea dos backends (`waf_a` → `IP_150:80` y `waf_b` → `IP_151:80`) y cambia el backend del frontend según cuál quieras probar. También puedes usar un subdominio de prueba por variante. Ambos LXC deben tener el mismo sitio creado con `waf-newsite`.

## pfSense / HAProxy

- **Backend:** servidor `IP_LXC:80`, sin SSL. Health check HTTP `GET /waf-health`. Un Host desconocido recibe 444 (conexión cortada).
- **Frontend:** marca *Use "forwardfor" option*. En *Advanced pass thru*:
  ```
  http-request set-header X-Forwarded-Proto https if { ssl_fc }
  ```
- **Firewall:** solo el WAF debe llegar a los puertos web de las apps y del Synology.

## Laravel (en cada app)

```php
// Laravel 11+: bootstrap/app.php
->withMiddleware(function (Middleware $middleware) {
    $middleware->trustProxies(at: ['IP_LXC_WAF']);   // ambas IPs si pruebas A y B
})
// Laravel ≤10: App\Http\Middleware\TrustProxies::$proxies = ['IP_LXC_WAF'];
```

## Qué agrega el overlay

| Función | Detalle |
|---|---|
| IP real | `set_real_ip_from` solo con el pfSense, `X-Forwarded-For` recursivo. Al backend le llega una IP limpia. |
| Rate limit general | 20 r/s por IP. Ráfaga de 60 (Laravel) o 200 (Synology). |
| Rate limit de login | 10/min por IP en `POST /login`, `/register`, `/forgot-password`, `/two-factor-challenge`, `/admin/login` y `SYNO.API.Auth` en la URL. Responde 429. |
| fail2ban (L7) | 5 bloqueos de ModSecurity, o 10 rechazos de login, en 10 min → ban de 1 h, creciente hasta 1 semana. El ban se aplica en Nginx (geo map), no con iptables, porque todo llega desde el pfSense. |
| Laravel | Excluye del CRS `XSRF-TOKEN`, la cookie de sesión y `X-XSRF-TOKEN`. Telescope, Horizon, Pulse, Debugbar e Ignition solo desde LAN/VPN. `vendor/phpunit`, `vendor/composer`, `storage/logs`, `*.sql`, `*.bak` → 404 (el resto de `/vendor/` pasa: ahí van los assets publicados de paquetes). |
| Synology | Sin límite de tamaño en Nginx y timeouts de 1 h. Si `Content-Length` supera 13 MB no se inspecciona el cuerpo (sí la URI, la query y los headers). |
| Común | `.env`, `.git` y archivos ocultos → 404. `server_tokens off`. |

## Reportes (HTML estático)

```bash
./04-install-reports.sh            # opcional: REPORT_PORT=8090 REPORT_DAYS=7 GEOIP_DB=/ruta/pais.mmdb
```

Se abren en `http://IP_LXC:8090/`, solo desde las redes de `INTERNAL_NETS`; desde otras IPs responde 403. Se regeneran cada 10 minutos con `waf-reports.timer`, o a mano con `waf-reports-run`.

| Página | Fuente | Qué muestra |
|---|---|---|
| `index.html` (waf-report) | access logs, audit log, fail2ban | Resumen y actividad por día; IPs y URLs más bloqueadas (403/429, con query); IPs y URLs más visitadas; reglas, IPs y URIs que más disparan ModSecurity (incluye modo detect); baneadas ahora, reincidentes, baneos por jail y últimos eventos; detalle por sitio |
| `goaccess/all.html` | access logs | Tráfico de todos los sitios: visitantes, URLs, códigos, user agents, horas |
| `goaccess/bloqueados.html` | access logs (solo 403/429) | Lo mismo, pero solo de lo bloqueado y con query string, para ver los payloads |
| `goaccess/<dominio>.html` | access log del sitio | Tráfico por sitio |

- **Ventana:** `REPORT_DAYS` (7 por defecto), limitada por la retención de logs (Nginx: 14 días; fail2ban: 4 semanas).
- **Países:** opcional, con una base `.mmdb` en `GEOIP_DB` (DB-IP Lite o MaxMind GeoLite2-Country).
- **Configuración:** `/etc/waf-glgo/reports.conf`. Los reportes contienen IPs y URLs, así que no los publiques en HAProxy.

## Afinar con `waf-suggest` y pasar a bloqueo

1. Deja cada sitio **1–2 semanas en `detect`**. Recorre tú mismo las funciones de la app **desde la LAN o la VPN**: esas peticiones cuentan como confianza ALTA.
2. Genera las propuestas:
   ```bash
   waf-suggest app.example.com          # propuestas ALTA/MEDIA
   waf-suggest app.example.com --all    # incluye BAJA (comentadas)
   ```
   - Agrupa por ruta, regla y parámetro, y generaliza los ids (`/posts/123/edit` → `^/posts/[0-9]+/edit$`).
   - Descarta las peticiones que terminaron en 404, las de escáneres y las que dispararon 3 o más categorías de ataque a la vez.
   - Clasifica cada propuesta en **ALTA** (desde LAN/VPN o desde 3 o más IPs), **MEDIA** (2 IPs) o **BAJA** (1 IP, probablemente un ataque; sale comentada).
   - Muestra el valor que disparó cada regla, para que decidas.
3. Revisa cada línea. Pega las `modsecurity_rules ...` dentro del `server { }` del sitio y luego ejecuta `nginx -t && systemctl reload nginx`.
4. `waf-mode app.example.com block`, y después `./waf-test.sh app.example.com` (los ataques deben dar 403).

Las exclusiones son acotadas: solo esa regla, en ese parámetro y en esa ruta. El mismo payload en otro campo o en otra ruta se sigue bloqueando.

## Actualizar CRS

- **A:** desde el panel, dentro de la rama 4.25.x.
- **B:**
  ```bash
  waf-crs-update            # última 4.25.x
  waf-crs-update --list     # activa, instaladas y última disponible
  waf-crs-update --rollback # vuelve a la anterior
  ```
  Cada versión nueva se valida en un Nginx aislado **antes** de activarse. Si sus reglas no cargan, no cambia nada. Tu `crs-setup.conf` se conserva entre versiones, y te avisa si cambió el ejemplo. Guarda las últimas 3 versiones.

Después de actualizar, revisa `waf-top-rules`: una versión nueva puede traer falsos positivos nuevos.

## Synology

- **No publiques el DSM** (5000/5001). La administración va por VPN.
- Publica solo las apps puntuales. Activa también el *Bloqueo automático* del DSM.

## Firewall de Proxmox para el LXC (recomendado)

`/etc/pve/firewall/<CTID>.fw` (requiere el firewall activado en el datacenter):

```
[OPTIONS]
enable: 1
policy_in: DROP

[RULES]
IN ACCEPT -source 192.168.1.1 -p tcp -dport 80      # pfSense / HAProxy
IN ACCEPT -source 10.8.0.0/24 -p tcp -dport 7000    # panel WAFControl (solo A)
IN ACCEPT -source 10.8.0.0/24 -p tcp -dport 22
```

## Mantención

- **Historial de cambios:** `cd /etc && git log --oneline` (etckeeper; incluye lo que cambies desde WAFControl).
- **Rollback del overlay:** `tar xzf /var/backups/waf-overlay-FECHA.tgz -C / && nginx -t && systemctl reload nginx`.
- **Desbanear una IP:** `fail2ban-client set modsecurity unbanip IP` (o el jail `waf-login`).
- **libmodsecurity:** revisa la versión con `dpkg -l | grep -i modsecurity`. Ubuntu 24.04 trae la 3.0.12; la versión upstream es la 3.0.17.

## Supuestos y límites

- **Variante A:** la documentación de WAFControl no indica el archivo de reglas ni el audit log, así que el overlay los detecta. Si el audit log está en otra ruta, usa `WAF_AUDIT_LOG=/ruta` con `waf-top-rules` y `waf-suggest`.
- **Modo `detect`:** las detecciones van solo al audit log. fail2ban actúa únicamente con bloqueos reales, en modo `block`.
- **Synology:** los uploads chunked de más de 13 MB sin `Content-Length` pueden fallar en modo `block`.
- **`waf-crs-update`:** valida que las reglas carguen. Un regex inválido dentro de una regla no siempre lo detecta libmodsecurity al cargar.

## Licencia

Apache License 2.0. Ver [LICENSE](LICENSE).
