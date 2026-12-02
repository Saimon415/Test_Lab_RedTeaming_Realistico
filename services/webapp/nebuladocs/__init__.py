"""NebulaDocs — app factory.

SaaS multi-tenant di document collaboration usato come superficie d'attacco web
del range. Cinque vulnerabilità concatenabili (IDOR+HPP, SSRF, LFI, SSTI,
deserializzazione), ciascuna dietro un filtro aggirabile (vedi security_filters).
"""
from flask import Flask

from .config import Config
from .extensions import db


def create_app(overrides=None):
    app = Flask(__name__)
    app.config.from_object(Config)
    if overrides:
        app.config.update(overrides)

    db.init_app(app)

    from . import models  # noqa: F401  (registra i modelli)
    from .admin import bp as admin_bp
    from .api import bp as api_bp
    from .auth import bp as auth_bp, current_user
    from .documents import bp as documents_bp
    from .integrations import bp as integrations_bp
    from .main import bp as main_bp
    from .reports import bp as reports_bp

    for bp in (auth_bp, main_bp, documents_bp, api_bp,
               integrations_bp, reports_bp, admin_bp):
        app.register_blueprint(bp)

    @app.context_processor
    def _inject_user():
        return {"current_user": current_user()}

    with app.app_context():
        db.create_all()
        from .seed import seed_if_empty
        seed_if_empty()

    return app
