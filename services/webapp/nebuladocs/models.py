"""Modello dati di NebulaDocs.

Organizzazioni multi-tenant, utenti, documenti (alcuni confidenziali), token API
e audit log. La separazione per organizzazione è la base dei controlli di
accesso che le vulnerabilità IDOR aggireranno.
"""
from datetime import datetime

from werkzeug.security import check_password_hash, generate_password_hash

from .extensions import db


class Organization(db.Model):
    __tablename__ = "organizations"
    id = db.Column(db.Integer, primary_key=True)
    name = db.Column(db.String(120), unique=True, nullable=False)
    plan = db.Column(db.String(32), default="free")
    users = db.relationship("User", back_populates="org")
    documents = db.relationship("Document", back_populates="org")


class User(db.Model):
    __tablename__ = "users"
    id = db.Column(db.Integer, primary_key=True)
    username = db.Column(db.String(80), unique=True, nullable=False)
    email = db.Column(db.String(160), unique=True, nullable=False)
    password_hash = db.Column(db.String(256), nullable=False)
    role = db.Column(db.String(32), default="member")  # member | admin
    org_id = db.Column(db.Integer, db.ForeignKey("organizations.id"))
    org = db.relationship("Organization", back_populates="users")
    tokens = db.relationship("ApiToken", back_populates="user")

    def set_password(self, pw):
        self.password_hash = generate_password_hash(pw)

    def check_password(self, pw):
        return check_password_hash(self.password_hash, pw)

    @property
    def is_admin(self):
        return self.role == "admin"


class Document(db.Model):
    __tablename__ = "documents"
    id = db.Column(db.Integer, primary_key=True)
    title = db.Column(db.String(200), nullable=False)
    body = db.Column(db.Text, default="")
    owner_id = db.Column(db.Integer, db.ForeignKey("users.id"))
    org_id = db.Column(db.Integer, db.ForeignKey("organizations.id"))
    confidential = db.Column(db.Boolean, default=False)
    # Alcuni documenti confidenziali custodiscono una flag (crown jewel IDOR).
    secret = db.Column(db.Text, default="")
    created_at = db.Column(db.DateTime, default=datetime.utcnow)
    org = db.relationship("Organization", back_populates="documents")


class ApiToken(db.Model):
    __tablename__ = "api_tokens"
    id = db.Column(db.Integer, primary_key=True)
    token = db.Column(db.String(64), unique=True, nullable=False, index=True)
    user_id = db.Column(db.Integer, db.ForeignKey("users.id"))
    user = db.relationship("User", back_populates="tokens")


class AuditLog(db.Model):
    __tablename__ = "audit_log"
    id = db.Column(db.Integer, primary_key=True)
    ts = db.Column(db.DateTime, default=datetime.utcnow)
    actor = db.Column(db.String(80))
    action = db.Column(db.String(200))
    detail = db.Column(db.Text, default="")


def audit(actor, action, detail=""):
    """Scrive una riga di audit. Centralizzare qui aiuta la detection lato Blue
    Team (eventi applicativi spediti poi a Wazuh)."""
    db.session.add(AuditLog(actor=actor or "anon", action=action, detail=detail))
    db.session.commit()
