"""API REST v1 con autenticazione a token.

Ospita l'IDOR (CWE-639) aggravato da HTTP Parameter Pollution: il controllo di
autorizzazione legge il PRIMO valore di `org_id`, il data layer l'ULTIMO. Con
`?org_id=<mia>&org_id=<vittima>` l'authz passa ma i dati sono dell'altra org.
"""
from flask import Blueprint, current_app, jsonify, request

from .extensions import db
from .models import ApiToken, Document, audit

bp = Blueprint("api", __name__, url_prefix="/api/v1")


def _token_user():
    tok = request.headers.get("X-Api-Token") or request.args.get("token")
    if not tok:
        return None
    row = ApiToken.query.filter_by(token=tok).first()
    return row.user if row else None


def _doc_json(doc, include_secret=False):
    out = {
        "id": doc.id,
        "title": doc.title,
        "org_id": doc.org_id,
        "confidential": doc.confidential,
    }
    if include_secret and doc.confidential:
        out["secret"] = doc.secret
    return out


@bp.route("/documents")
def documents():
    user = _token_user()
    if user is None:
        return jsonify(error="unauthorized"), 401
    vulns = current_app.config["VULNS_ENABLED"]
    first = request.args.get("org_id", default=str(user.org_id))
    if vulns:
        # authz sul PRIMO valore...
        if str(first) != str(user.org_id) and not user.is_admin:
            return jsonify(error="forbidden"), 403
        values = request.args.getlist("org_id") or [str(user.org_id)]
        effective = values[-1]  # ...ma i dati usano l'ULTIMO (HPP).
    else:
        effective = str(user.org_id)
    audit(user.username, "api_documents", "org=%s" % effective)
    docs = Document.query.filter_by(org_id=int(effective)).all()
    return jsonify(org_id=int(effective),
                   documents=[_doc_json(d) for d in docs])


@bp.route("/documents/<int:doc_id>")
def document(doc_id):
    user = _token_user()
    if user is None:
        return jsonify(error="unauthorized"), 401
    doc = db.session.get(Document, doc_id)
    if not doc:
        return jsonify(error="not found"), 404
    vulns = current_app.config["VULNS_ENABLED"]
    if not vulns and doc.org_id != user.org_id and not user.is_admin:
        return jsonify(error="forbidden"), 403
    audit(user.username, "api_document", "id=%d" % doc_id)
    # In modalità vuln nessun controllo di org: IDOR -> espone il secret (flag).
    return jsonify(_doc_json(doc, include_secret=True))
