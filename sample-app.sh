#!/bin/bash
set -euo pipefail

# Remove only resources owned by this build job.
if docker container inspect samplerunning >/dev/null 2>&1; then
    docker rm -f samplerunning
fi

rm -rf tempdir
mkdir -p tempdir/templates tempdir/static

cp sample_app.py tempdir/
cp -R templates/. tempdir/templates/
cp -R static/. tempdir/static/

cat > tempdir/Dockerfile <<'EOF'
FROM python
RUN pip install --no-cache-dir flask
WORKDIR /home/myapp
COPY ./static /home/myapp/static/
COPY ./templates /home/myapp/templates/
COPY sample_app.py /home/myapp/
EXPOSE 5050
CMD ["python", "/home/myapp/sample_app.py"]
EOF

cd tempdir
docker build -t sampleapp .
docker run -d -p 5050:5050 --name samplerunning sampleapp
docker ps --filter name=samplerunning
