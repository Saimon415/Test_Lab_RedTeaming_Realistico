"""Pannello di amministrazione (solo ruolo admin)."""
from flask import Blueprint, render_template

from .auth import admin_required
from .models import AuditLog, User

bp = Blueprint("admin", __name__, url_prefix="/admin")


@bp.route("/")
@admin_required
def index():
    users = User.query.all()
    logs = AuditLog.query.order_by(AuditLog.id.desc()).limit(50).all()
    return render_template("admin.html", users=users, logs=logs)
