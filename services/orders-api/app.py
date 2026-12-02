"""orders-api — microservizio di produzione (workload k3s).

Legge ordini da PostgreSQL (pg-prod) e una cache da Redis (redis-prod). È il
workload interno realistico del segmento Production. In modalità vulnerabile il
filtro `customer` è concatenato nella query (SQLi, CWE-89): una via "web" verso
il DB di produzione (crown jewel della chain A).
"""
import os

from flask import Flask, jsonify, request

app = Flask(__name__)

PG = {
    "host": os.environ.get("PGHOST", "pg-prod.range.lab"),
    "port": int(os.environ.get("PGPORT", "5432")),
    "dbname": os.environ.get("PGDATABASE", "prod"),
    "user": os.environ.get("PGUSER", "orders_app"),
    "password": os.environ.get("PGPASSWORD", "Lab-Orders-App-01!"),
}
REDIS_HOST = os.environ.get("REDIS_HOST", "redis-prod.range.lab")
REDIS_PORT = int(os.environ.get("REDIS_PORT", "6379"))
VULNS = os.environ.get("VULNS_ENABLED", "true").lower() == "true"


def _pg():
    import psycopg2
    return psycopg2.connect(connect_timeout=4, **PG)


@app.route("/health")
def health():
    return jsonify(status="ok", service="orders-api")


@app.route("/orders")
def orders():
    customer = request.args.get("customer", "")
    try:
        conn = _pg()
        cur = conn.cursor()
        if customer:
            if VULNS:
                # SQLi (CWE-89): filtro concatenato nella query.
                cur.execute(
                    "SELECT id, customer, total FROM orders "
                    "WHERE customer = '%s'" % customer)
            else:
                cur.execute(
                    "SELECT id, customer, total FROM orders WHERE customer = %s",
                    (customer,))
        else:
            cur.execute("SELECT id, customer, total FROM orders LIMIT 50")
        rows = [{"id": r[0], "customer": r[1], "total": float(r[2])}
                for r in cur.fetchall()]
        cur.close()
        conn.close()
        return jsonify(orders=rows)
    except Exception as exc:  # noqa: BLE001  (errore mostrato, non ingoiato)
        return jsonify(error=str(exc)), 502


@app.route("/cache/<key>")
def cache(key):
    try:
        import redis
        client = redis.Redis(host=REDIS_HOST, port=REDIS_PORT,
                             socket_timeout=4)
        return jsonify(key=key, value=client.get(key))
    except Exception as exc:  # noqa: BLE001
        return jsonify(error=str(exc)), 502


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
