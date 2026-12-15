FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 \
    OCI_CLI_SUPPRESS_FILE_PERMISSIONS_WARNING=True \
    OCI_CLI_AUTH=api_key

# tini: xu ly tin hieu de Coolify stop/restart nhanh; tzdata de log dung gio VN
RUN apt-get update \
 && apt-get install -y --no-install-recommends tini \
 && rm -rf /var/lib/apt/lists/* \
 && pip install --no-cache-dir "oci-cli>=3.50,<4" \
 && useradd -m -u 10001 oci

COPY --chown=oci:oci run.sh /run.sh
RUN sed -i 's/\r$//' /run.sh && chmod +x /run.sh

USER oci
WORKDIR /home/oci
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["/run.sh"]
