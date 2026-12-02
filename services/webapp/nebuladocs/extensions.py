"""Estensioni Flask condivise (evita import circolari)."""
from flask_sqlalchemy import SQLAlchemy

db = SQLAlchemy()
