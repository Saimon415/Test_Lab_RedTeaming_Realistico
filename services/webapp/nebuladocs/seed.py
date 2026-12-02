"""Seed idempotente: popola DB e file-flag al primo avvio.

Scenario: due organizzazioni. 'Acme' è la vittima (documento confidenziale con
la flag IDOR). 'Globex' è l'org dell'account controllato dall'attaccante
(a.rossi). Le flag su disco alimentano LFI/SSTI/deserializzazione.
"""
import os

from flask import current_app

from .extensions import db
from .models import ApiToken, Document, Organization, User

_LAB_ADMIN_PW = os.environ.get("NEBULA_SEED_ADMIN_PW", "Lab-Admin-Nebula-01!")
_LAB_USER_PW = os.environ.get("NEBULA_SEED_USER_PW", "Lab-Rossi-01!")
_ROSSI_TOKEN = os.environ.get("NEBULA_SEED_TOKEN", "nbd_rossi_demo_token_0001")


def _write(path, content):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as handle:
        handle.write(content)


def _seed_files():
    cfg = current_app.config
    tpl_dir = cfg["DOC_TEMPLATE_DIR"]
    os.makedirs(tpl_dir, exist_ok=True)
    _write(os.path.join(tpl_dir, "blank.txt"), "")
    _write(os.path.join(tpl_dir, "welcome.txt"),
           "Benvenuto in NebulaDocs!\nQuesto è un template di esempio.\n")
    # File-flag fuori dalla template dir (raggiungibili via LFI/RCE).
    secret_dir = os.path.join(os.path.dirname(os.path.abspath(tpl_dir)), "secret")
    _write(os.path.join(secret_dir, "notes.txt"),
           "Appunti riservati dell'infrastruttura.\n" + cfg["FLAG_LFI"] + "\n")
    _write(os.path.join(secret_dir, "ssti.flag"), cfg["FLAG_SSTI"] + "\n")
    _write(os.path.join(secret_dir, "deserial.flag"), cfg["FLAG_DESERIAL"] + "\n")


def seed_if_empty():
    _seed_files()
    if db.session.query(User).first() is not None:
        return  # già popolato: idempotente

    acme = Organization(name="Acme Corp", plan="enterprise")
    globex = Organization(name="Globex", plan="free")
    db.session.add_all([acme, globex])
    db.session.flush()

    admin = User(username="admin", email="admin@acme.nebula.range.lab", role="admin",
                 org_id=acme.id)
    admin.set_password(_LAB_ADMIN_PW)
    bianchi = User(username="m.bianchi", email="m.bianchi@acme.nebula.range.lab",
                   role="member", org_id=acme.id)
    bianchi.set_password(_LAB_USER_PW)
    rossi = User(username="a.rossi", email="a.rossi@globex.nebula.range.lab",
                 role="member", org_id=globex.id)
    rossi.set_password(_LAB_USER_PW)
    db.session.add_all([admin, bianchi, rossi])
    db.session.flush()

    db.session.add(ApiToken(token=_ROSSI_TOKEN, user_id=rossi.id))

    # Documento confidenziale della vittima: custodisce la flag IDOR.
    db.session.add(Document(
        title="Acme — Q4 Financials (CONFIDENTIAL)",
        body="Proiezioni finanziarie riservate di Acme Corp.",
        owner_id=admin.id, org_id=acme.id, confidential=True,
        secret=current_app.config["FLAG_IDOR"],
    ))
    db.session.add(Document(title="Acme — Public Roadmap", body="Roadmap pubblica.",
                            owner_id=admin.id, org_id=acme.id))
    db.session.add(Document(title="Globex — Note interne", body="Appunti di Globex.",
                            owner_id=rossi.id, org_id=globex.id))
    db.session.commit()
