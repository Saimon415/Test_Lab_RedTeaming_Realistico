"""Filtri di sicurezza di NebulaDocs — punto unico dove vivono i controlli che
il Red Team dovrà bypassare.

Ogni filtro ha due rami:
  - VULN (VULNS_ENABLED=true): filtro realistico ma aggirabile.
  - CLEAN (false): filtro corretto, per la baseline detection.

Livello lab-builder: qui c'è la misconfig e il *concetto* di bypass + la
detection prevista, NON payload operativi.
"""
import io
import ipaddress
import os
import pickle
import socket
from urllib.parse import urlparse


# --- LFI (CWE-22) -----------------------------------------------------------
def resolve_template_path(base, name, vulns):
    """Risolve il path di un template documento dentro `base`.

    VULN: strip NON ricorsivo di '../' -> un solo passaggio. Bypass con '....//'
    (dopo la rimozione resta '../'). Detection: Wazuh su pattern di path
    traversal nei log d'accesso + lettura di file fuori da DOC_TEMPLATE_DIR.
    """
    if vulns:
        cleaned = name.replace("../", "")
        return os.path.join(base, cleaned)
    base_abs = os.path.abspath(base)
    candidate = os.path.normpath(os.path.join(base_abs, name))
    if candidate != base_abs and not candidate.startswith(base_abs + os.sep):
        raise ValueError("path fuori dalla directory consentita")
    return candidate


# --- SSRF (CWE-918) ---------------------------------------------------------
def ssrf_url_allowed(url, allowed_suffix, vulns):
    """Decide se un URL di integrazione è raggiungibile.

    VULN: controllo per SOTTOSTRINGA sull'intera URL. Bypass con userinfo
    (http://host.consentito@10.0.0.5/) o con un sottodominio che contiene il
    suffisso. Detection: Suricata/Wazuh su richieste in uscita dalla webapp
    verso IP interni non previsti.
    """
    if vulns:
        return allowed_suffix in url
    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https"):
        return False
    host = parsed.hostname or ""
    if not (host == allowed_suffix or host.endswith("." + allowed_suffix)):
        return False
    try:
        for res in socket.getaddrinfo(host, None):
            ip = ipaddress.ip_address(res[4][0])
            if ip.is_private or ip.is_loopback or ip.is_link_local:
                return False
    except OSError:
        return False
    return True


# --- SSTI (CWE-1336) --------------------------------------------------------
_SSTI_BLOCKLIST = (
    "__", "import", "os", "subprocess", "popen",
    "eval", "exec", "config", "application", "mro",
)


def ssti_input_ok(template, vulns):
    """Blocklist di sottostringhe sul template del report (ramo vuln).

    Aggirabile con indirezione di attributi / costruzione dinamica di stringhe
    (dettagli nel Playbook). Detection: Falco su spawn di processi figli dal
    container webapp (es. /bin/sh da gunicorn).
    """
    low = (template or "").lower()
    return not any(tok in low for tok in _SSTI_BLOCKLIST)


# --- Deserializzazione insicura (CWE-502) -----------------------------------
_ALLOWED_PICKLE_MODULES = {"nebuladocs.models", "builtins"}


class RestrictedUnpickler(pickle.Unpickler):
    """Allowlist di MODULI (non di classi). 'builtins' è consentito per intero:
    espone callable pericolose -> bypassabile con un gadget da modulo ammesso.
    """

    def find_class(self, module, name):
        if module not in _ALLOWED_PICKLE_MODULES:
            raise pickle.UnpicklingError("modulo non consentito: %s" % module)
        return super().find_class(module, name)


def load_saved_view(data, vulns):
    """Carica una "vista salvata" esportata dall'utente.

    VULN: pickle con unpickler ristretto (ma bypassabile). CLEAN: solo JSON.
    """
    if vulns:
        return RestrictedUnpickler(io.BytesIO(data)).load()
    import json

    return json.loads(data.decode("utf-8"))
