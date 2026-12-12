FROM python:3.12-slim
RUN pip install --no-cache-dir oci-cli
COPY run.sh /run.sh
RUN sed -i 's/\r$//' /run.sh && chmod +x /run.sh
CMD ["/run.sh"]