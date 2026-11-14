FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY worker.py .
RUN useradd --create-home appuser
USER appuser
# -u: печатать логи сразу, без буфера (видно в docker logs)
CMD ["python", "-u", "worker.py"]
