# pip-audit for tests/audit.sh: the requirements of the image, which pip
# resolves at the build, and the exact packages the built image carries. The
# audit runs when a container of this image starts, so its advisories are those
# of that moment; it runs as an unprivileged user.
FROM python:slim
RUN pip install --no-cache-dir pip-audit
RUN useradd --create-home auditor
USER auditor
WORKDIR /audit
COPY --from=main requirements.txt requirements.txt
COPY --from=installed installed.txt installed.txt
