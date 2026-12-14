FROM python:3.12-slim

ARG SERVICE_NAME
ARG WITH_DUMMY_SECRETS=0

WORKDIR /app
COPY services/server.py /app/server.py
COPY scripts/make-dummy-secrets.sh /tmp/make-dummy-secrets.sh

RUN sed -i 's/\r$//' /tmp/make-dummy-secrets.sh \
 && if [ "$WITH_DUMMY_SECRETS" = "1" ]; then sh /tmp/make-dummy-secrets.sh /app "$SERVICE_NAME"; fi \
 && rm /tmp/make-dummy-secrets.sh \
 && useradd --system --no-create-home --uid 10001 app

ENV SERVICE_NAME=${SERVICE_NAME} PYTHONUNBUFFERED=1
USER app
CMD ["python", "/app/server.py"]
