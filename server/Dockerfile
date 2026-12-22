FROM python:3.12-slim
RUN apt-get update && apt-get install -y --no-install-recommends tzdata ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY server.py /app/server.py
RUN mkdir -p /data && chown -R 10001:10001 /data /app
USER 10001:10001
ENV SALINA_DB=/data/gtfs.sqlite PYTHONUNBUFFERED=1
VOLUME /data
EXPOSE 8080
CMD ["python","server.py","--host","0.0.0.0","--port","8080"]
