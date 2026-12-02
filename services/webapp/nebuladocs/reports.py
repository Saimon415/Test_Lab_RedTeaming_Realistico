"""Generatore di report personalizzati. Ospita la SSTI."""
from datetime import datetime

from flask import (Blueprint, current_app, render_template,
                   render_template_string, request)
from markupsafe import escape

from .auth import current_user, login_required
from .models import audit
from .security_filters import ssti_input_ok

bp = Blueprint("reports", __name__, url_prefix="/reports")


@bp.route("/new", methods=["GET", "POST"])
@login_required
def new():
    """Report da template utente. SSTI (CWE-1336): in modalità vuln il template
    passa un filtro blocklist (aggirabile) e viene reso con Jinja. In modalità
    pulita il testo è solo escapato, mai valutato."""
    rendered = None
    if request.method == "POST":
        template = request.form.get("template", "")
        vulns = current_app.config["VULNS_ENABLED"]
        user = current_user()
        ctx = {"user": user, "org": user.org, "now": datetime.utcnow()}
        if vulns:
            if ssti_input_ok(template, vulns):
                rendered = render_template_string(template, **ctx)
            else:
                rendered = "Template rifiutato dal filtro di sicurezza."
        else:
            rendered = str(escape(template))
        audit(user.username, "report_render", template[:80])
    return render_template("reports_new.html", rendered=rendered)
