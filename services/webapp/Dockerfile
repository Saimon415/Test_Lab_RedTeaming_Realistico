FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    NEBULA_DB_URI=sqlite:////data/nebuladocs.db \
    NEBULA_TEMPLATE_DIR=/app/doc_templates

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY nebuladocs ./nebuladocs
COPY wsgi.py .

RUN mkdir -p /data /app/doc_templates

EXPOSE 8000

# 2 worker per contenere la RAM. Il DB vive sul volume /data (restart-safe).
CMD ["gunicorn", "-b", "0.0.0.0:8000", "-w", "2", "--timeout", "60", "wsgi:app"]
