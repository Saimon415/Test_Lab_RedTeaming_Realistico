"""Configurazione di NebulaDocs (SaaS di document collaboration del range).

Le flag CTF e il toggle delle vulnerabilità arrivano dall'ambiente (iniettati
dal ruolo Ansible corp_webapp). Con NEBULA_VULNS_ENABLED=false i filtri di
sicurezza diventano corretti: utile per la baseline detection / falsi positivi.
"""
import os


def _flag(name, default):
    return os.environ.get(name, default)


class Config:
    SECRET_KEY = os.environ.get("NEBULA_SECRET_KEY", "dev-lab-secret-change-me")
    SQLALCHEMY_DATABASE_URI = os.environ.get(
        "NEBULA_DB_URI", "sqlite:////data/nebuladocs.db"
    )
    SQLALCHEMY_TRACK_MODIFICATIONS = False

    # Feature "apri da template": directory dei template documento (-> LFI).
    DOC_TEMPLATE_DIR = os.environ.get("NEBULA_TEMPLATE_DIR", "/app/doc_templates")

    # Allowlist SSRF per il fetch delle integrazioni.
    SSRF_ALLOWED_SUFFIX = os.environ.get("NEBULA_SSRF_ALLOWED", "nebula.range.lab")
    SSRF_TIMEOUT = float(os.environ.get("NEBULA_SSRF_TIMEOUT", "4"))

    # Interruttore globale delle vulnerabilità intenzionali.
    VULNS_ENABLED = os.environ.get("NEBULA_VULNS_ENABLED", "true").lower() == "true"

    # Flag CTF (una per step/vuln). Sostituite dal ruolo Ansible.
    FLAG_IDOR = _flag("FLAG_IDOR", "FLAG{idor-not-set}")
    FLAG_SSRF = _flag("FLAG_SSRF", "FLAG{ssrf-not-set}")
    FLAG_LFI = _flag("FLAG_LFI", "FLAG{lfi-not-set}")
    FLAG_SSTI = _flag("FLAG_SSTI", "FLAG{ssti-not-set}")
    FLAG_DESERIAL = _flag("FLAG_DESERIAL", "FLAG{deserial-not-set}")
