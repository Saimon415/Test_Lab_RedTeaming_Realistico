"""Pagine principali: dashboard, profilo, e l'endpoint metadata interno (SSRF)."""
from flask import (Blueprint, current_app, jsonify, render_template, request)

from .auth import current_user, login_required
from .models import Document

bp = Blueprint("main", __name__)

_LOOPBACK = {"127.0.0.1", "::1", "localhost"}


@bp.route("/")
def index():
    return render_template("dashboard.html", docs=_my_docs()) if current_user() \
        else render_template("login.html")


def _my_docs():
    user = current_user()
    if user is None:
        return []
    return Document.query.filter_by(org_id=user.org_id).all()


@bp.route("/dashboard")
@login_required
def dashboard():
    return render_template("dashboard.html", docs=_my_docs())


@bp.route("/profile")
@login_required
def profile():
    return render_template("profile.html", user=current_user())


@bp.route("/internal/metadata")
def internal_metadata():
    """Endpoint "metadata" in stile cloud: espone un segreto SOLO a chiamate
    locali (server-side). Dall'esterno risponde 403: è raggiungibile solo via
    SSRF (la webapp che chiama il proprio loopback). Crown jewel della SSRF.
    """
    if request.remote_addr not in _LOOPBACK:
        return jsonify(error="forbidden: internal only"), 403
    return jsonify(
        service="nebuladocs-metadata",
        note="internal use only",
        flag=current_app.config["FLAG_SSRF"],
    )
