"""Documenti: elenco, vista, apertura da template (LFI) e import (deserial.)."""
from flask import (Blueprint, abort, current_app, flash, redirect,
                   render_template, request, url_for)

from .auth import current_user, login_required
from .extensions import db
from .models import Document, audit
from .security_filters import load_saved_view, resolve_template_path

bp = Blueprint("documents", __name__, url_prefix="/documents")


@bp.route("/")
@login_required
def list_docs():
    user = current_user()
    docs = Document.query.filter_by(org_id=user.org_id).all()
    return render_template("documents_list.html", docs=docs)


@bp.route("/<int:doc_id>")
@login_required
def view(doc_id):
    # La UI applica il controllo di org correttamente: l'IDOR vive nell'API.
    user = current_user()
    doc = db.session.get(Document, doc_id)
    if not doc or doc.org_id != user.org_id:
        abort(404)
    return render_template("document_view.html", doc=doc, raw=None)


@bp.route("/template")
@login_required
def template_preview():
    """Apri documento da template. LFI (CWE-22): il filtro del path fa uno strip
    NON ricorsivo di '../', aggirabile con '....//'."""
    name = request.args.get("name", "blank.txt")
    base = current_app.config["DOC_TEMPLATE_DIR"]
    vulns = current_app.config["VULNS_ENABLED"]
    try:
        path = resolve_template_path(base, name, vulns)
        with open(path, "r", errors="replace") as handle:
            content = handle.read(65536)
    except (OSError, ValueError) as exc:
        content = "Errore nell'apertura del template: %s" % exc
    audit(current_user().username, "template_preview", name)
    return render_template("document_view.html", doc=None, raw=content,
                           template_name=name)


@bp.route("/import", methods=["POST"])
@login_required
def import_view():
    """Importa una "vista salvata". Deserializzazione (CWE-502): in modalità
    vuln usa pickle con un unpickler ristretto ma aggirabile."""
    upload = request.files.get("view")
    if not upload:
        abort(400)
    data = upload.read(1_000_000)
    vulns = current_app.config["VULNS_ENABLED"]
    try:
        obj = load_saved_view(data, vulns)
        message = "Vista importata correttamente: %r" % (obj,)
    except Exception as exc:  # noqa: BLE001  (l'errore va mostrato, non ingoiato)
        message = "Import fallito: %s" % exc
    audit(current_user().username, "import_view", "%d bytes" % len(data))
    flash(message, "info")
    return redirect(url_for("documents.list_docs"))
