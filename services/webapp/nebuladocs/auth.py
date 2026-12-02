"""Autenticazione a sessione e decoratori di autorizzazione."""
from functools import wraps

from flask import (Blueprint, abort, flash, redirect, render_template, request,
                   session, url_for)

from .extensions import db
from .models import User, audit

bp = Blueprint("auth", __name__)


def current_user():
    uid = session.get("uid")
    if uid is None:
        return None
    return db.session.get(User, uid)


def login_required(f):
    @wraps(f)
    def wrapper(*args, **kwargs):
        if current_user() is None:
            return redirect(url_for("auth.login", next=request.path))
        return f(*args, **kwargs)

    return wrapper


def admin_required(f):
    @wraps(f)
    def wrapper(*args, **kwargs):
        user = current_user()
        if user is None:
            return redirect(url_for("auth.login", next=request.path))
        if not user.is_admin:
            abort(403)
        return f(*args, **kwargs)

    return wrapper


@bp.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        username = request.form.get("username", "")
        user = User.query.filter_by(username=username).first()
        if user and user.check_password(request.form.get("password", "")):
            session["uid"] = user.id
            audit(user.username, "login", "ok")
            return redirect(request.args.get("next") or url_for("main.dashboard"))
        flash("Credenziali non valide.", "error")
        audit(username, "login", "fail")
    return render_template("login.html")


@bp.route("/logout")
def logout():
    session.clear()
    return redirect(url_for("auth.login"))
