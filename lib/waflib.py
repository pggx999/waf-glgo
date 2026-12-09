"""
waflib: utilidades compartidas por waf-suggest y waf-report (waf-glgo).
Lectura del audit log de ModSecurity (formato Serial/Native y JSON) y de la config del kit.
"""
import glob, gzip, ipaddress, json, re
from datetime import datetime

MODSEC_CONF = "/etc/nginx/modsec/modsecurity.conf"
GEO_CONF = "/etc/nginx/conf.d/01-waf-base.conf"

SKIP_RULES = {"949110", "949111", "959100", "959101", "980130", "980140", "980145", "980170", "980099"}
ATTACK_TAGS = {"attack-sqli", "attack-xss", "attack-rce", "attack-lfi", "attack-rfi",
               "attack-injection-php", "attack-injection-java", "attack-fixation", "attack-ssrf"}
RE_BOUND = re.compile(r"^---([A-Za-z0-9]+)---([A-Z])--$")
RE_VAR = re.compile(r"against variable `([^']*)' \(Value: `(.*?)' \)")
RE_FIELD = lambda k: re.compile(r'\[' + k + r' "([^"]*)"\]')
RE_ID, RE_MSG, RE_TAG, RE_DATA = RE_FIELD("id"), RE_FIELD("msg"), RE_FIELD("tag"), RE_FIELD("data")
# libinjection (941100, 942100...) no trae "against variable": la variable viene en [data "... found within ARGS:x: valor"]
RE_WITHIN = re.compile(r"found within ([A-Z_]+(?::[^ ]+?)?): (.*)$")


def audit_path():
    try:
        for line in open(MODSEC_CONF):
            p = line.split()
            if len(p) == 2 and p[0] == "SecAuditLog":
                path = p[1]
        return path
    except Exception:
        return "/var/log/nginx/modsec_audit.log"


def internal_nets():
    nets = []
    try:
        inside = False
        for line in open(GEO_CONF):
            if "geo $waf_internal" in line:
                inside = True
                continue
            if inside:
                if "}" in line:
                    break
                tok = line.split()
                if len(tok) >= 2 and tok[0] != "default":
                    try:
                        nets.append(ipaddress.ip_network(tok[0], strict=False))
                    except ValueError:
                        pass
    except FileNotFoundError:
        pass
    return nets


def open_any(path):
    return gzip.open(path, "rt", errors="replace") if path.endswith(".gz") else open(path, errors="replace")


def tx_native(fh):
    """Transacciones del formato Serial/Native."""
    tx, sec = None, None
    for raw in fh:
        line = raw.rstrip("\n")
        m = RE_BOUND.match(line)
        if m:
            sec = m.group(2)
            if sec == "A":
                tx = {"ip": "", "host": "", "uri": "", "status": "", "msgs": [], "ts": None}
            elif sec == "Z" and tx is not None:
                yield tx
                tx = None
            continue
        if tx is None:
            continue
        if sec == "A" and line.startswith("["):
            tx["ts"] = tx_time(line)
            parts = line.split("] ", 1)[-1].split()
            if len(parts) >= 2:
                tx["ip"] = parts[1]
        elif sec == "B":
            if not tx["uri"] and " HTTP/" in line:
                p = line.split()
                if len(p) >= 2:
                    tx["uri"] = p[1]
            elif line.lower().startswith("host:"):
                tx["host"] = line.split(":", 1)[1].strip().split(":")[0]
        elif sec == "F" and not tx["status"] and line.startswith("HTTP/"):
            p = line.split()
            tx["status"] = p[1] if len(p) > 1 else ""
        elif sec == "H" and "ModSecurity: " in line:
            tx["msgs"].append(line)


def tx_json(fh):
    for line in fh:
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            t = json.loads(line)["transaction"]
        except Exception:
            continue
        req, hdr = t.get("request", {}), t.get("request", {}).get("headers", {})
        host = (hdr.get("Host") or hdr.get("host") or "").split(":")[0]
        msgs = []
        for m in t.get("messages", []):
            d = m.get("details", {})
            tags = "".join(f' [tag "{x}"]' for x in d.get("tags", []))
            data = str(d.get("data", "")).replace('"', "'")
            msgs.append(f'{d.get("match", "")} [id "{d.get("ruleId", "")}"] [msg "{m.get("message", "")}"] [data "{data}"]{tags}')
        try:
            ts = datetime.strptime(t.get("time_stamp", ""), "%a %b %d %H:%M:%S %Y")
        except ValueError:
            ts = None
        yield {"ip": t.get("client_ip", ""), "host": host, "uri": req.get("uri", ""),
               "status": str(t.get("response", {}).get("http_code", "")), "msgs": msgs, "ts": ts}


RE_ATIME = re.compile(r"^\[(\d{2}/\w{3}/\d{4}:\d{2}:\d{2}:\d{2}) ")


def tx_time(tx_a_line):
    m = RE_ATIME.match(tx_a_line or "")
    if not m:
        return None
    try:
        return datetime.strptime(m.group(1), "%d/%b/%Y:%H:%M:%S")
    except ValueError:
        return None


def rule_var(m):
    """De una línea de mensaje de ModSecurity: (rule_id, variable, valor). Soporta libinjection."""
    rid = (RE_ID.search(m) or [None, ""])[1]
    vm = RE_VAR.search(m)
    if vm:
        return rid, vm.group(1), vm.group(2)
    dm = RE_DATA.search(m)
    wm = RE_WITHIN.search(dm.group(1)) if dm else None
    if wm:
        return rid, wm.group(1), wm.group(2)
    return rid, "", ""


def iter_transactions(log):
    """Recorre el audit log y sus rotaciones (.1, .gz...), en formato Serial o JSON."""
    for f in sorted(glob.glob(log + "*")):
        with open_any(f) as fh:
            first = fh.read(1); fh.seek(0)
            yield from (tx_json(fh) if first == "{" else tx_native(fh))

