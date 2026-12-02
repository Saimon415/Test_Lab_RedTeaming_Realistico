"""Integrazioni: fetch di URL esterne (webhook/preview). Ospita la SSRF."""
from flask import Blueprint, current_app, jsonify, request

from .auth import current_user, login_required
from .models import audit
from .security_filters import ssrf_url_allowed

bp = Blueprint("integrations", __name__, url_prefix="/integrations")


@bp.route("/fetch")
@login_required
def fetch():
    """SSRF (CWE-918): valida l'URL con un filtro aggirabile, poi la richiede
    server-side. In modalità vuln l'allowlist è un controllo per sottostringa."""
    url = request.args.get("url", "")
    allowed = current_app.config["SSRF_ALLOWED_SUFFIX"]
    vulns = current_app.config["VULNS_ENABLED"]

    if not ssrf_url_allowed(url, allowed, vulns):
        audit(current_user().username, "ssrf_blocked", url)
        return jsonify(error="url non consentita", url=url), 400

    try:
        import requests
        resp = requests.get(url, timeout=current_app.config["SSRF_TIMEOUT"])
        body, status = resp.text[:4096], resp.status_code
    except Exception as exc:  # noqa: BLE001  (errore mostrato, non ingoiato)
        body, status = "fetch error: %s" % exc, 502

    audit(current_user().username, "ssrf_fetch", url)
    return jsonify(url=url, status=status, body=body)
