pipeline {
    agent any

    options {
        disableConcurrentBuilds()
        timestamps()
    }

    environment {
        IMAGE_NAME = 'sampleapp'
        CONTAINER_NAME = 'sample-app'
        DEPLOY_HOST = 'vagrant@192.0.2.10'
        SSH_OPTIONS = '-i /var/jenkins_home/.ssh/id_ed25519 -o IdentitiesOnly=yes -o UserKnownHostsFile=/var/jenkins_home/.ssh/known_hosts -o StrictHostKeyChecking=yes -o BatchMode=yes'
    }

    stages {
        stage('Checkout') {
            steps {
                checkout scm
            }
        }

        stage('Validate source') {
            steps {
                sh '''
                    set -eu
                    test -f sample_app.py
                    test -f templates/index.html
                    test -f static/style.css
                '''
            }
        }

        stage('Build image') {
            steps {
                sh '''
                    set -eu
                    docker build \
                        --pull \
                        -t "${IMAGE_NAME}:${BUILD_NUMBER}" \
                        -f - . <<'DOCKERFILE'
FROM python:3.12-slim
WORKDIR /home/myapp
RUN pip install --no-cache-dir flask
COPY sample_app.py .
COPY templates/ templates/
COPY static/ static/
EXPOSE 5050
CMD ["python", "sample_app.py"]
DOCKERFILE
                '''
            }
        }

        stage('Test candidate on Jenkins') {
            steps {
                sh '''
                    set -eu
                    docker rm -f sampleapp-candidate 2>/dev/null || true
                    trap 'docker rm -f sampleapp-candidate 2>/dev/null || true' EXIT

                    docker run -d --name sampleapp-candidate \
                        "${IMAGE_NAME}:${BUILD_NUMBER}"

                    candidate_ip=$(docker inspect \
                        --format='{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' \
                        sampleapp-candidate)

                    healthy=false
                    for attempt in $(seq 1 15); do
                        if curl -fsS "http://${candidate_ip}:5050/" >/dev/null; then
                            healthy=true
                            break
                        fi
                        sleep 2
                    done

                    test "$healthy" = true
                    echo "Jenkins candidate passed its HTTP health check."
                '''
            }
        }

        stage('Deploy and verify staging') {
            steps {
                sh '''
                    set -eu

                    STAGING_CONTAINER="sample-app-staging"
                    STAGING_CANDIDATE="${STAGING_CONTAINER}-candidate"
                    STAGING_PREVIOUS="${STAGING_CONTAINER}-previous"
                    STAGING_NETWORK="rise-net"

                    docker network inspect "$STAGING_NETWORK" >/dev/null

                    if docker container inspect "$STAGING_PREVIOUS" >/dev/null 2>&1; then
                        echo "ERROR: Previous staging container exists. Refusing deployment."
                        exit 1
                    fi

                    if docker container inspect "$STAGING_CANDIDATE" >/dev/null 2>&1; then
                        echo "ERROR: Staging candidate already exists. Refusing deployment."
                        exit 1
                    fi

                    trap 'docker rm -f "$STAGING_CANDIDATE" >/dev/null 2>&1 || true' EXIT

                    docker run -d --restart unless-stopped --name "$STAGING_CANDIDATE" \
                        --network "$STAGING_NETWORK" \
                        "${IMAGE_NAME}:${BUILD_NUMBER}"

                    candidate_ip=$(docker inspect \
                        --format='{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' \
                        "$STAGING_CANDIDATE")

                    candidate_healthy=false
                    for attempt in $(seq 1 15); do
                        if curl -fsS "http://${candidate_ip}:5050/" >/dev/null; then
                            candidate_healthy=true
                            break
                        fi
                        sleep 2
                    done

                    if [ "$candidate_healthy" != true ]; then
                        echo "ERROR: Staging candidate failed its health check."
                        exit 1
                    fi

                    echo "Staging candidate passed its health check."

                    had_previous=false
                    if docker container inspect "$STAGING_CONTAINER" >/dev/null 2>&1; then
                        docker rename "$STAGING_CONTAINER" "$STAGING_PREVIOUS"
                        had_previous=true
                    fi

                    if ! docker rename "$STAGING_CANDIDATE" "$STAGING_CONTAINER"; then
                        if [ "$had_previous" = true ]; then
                            docker rename "$STAGING_PREVIOUS" "$STAGING_CONTAINER"
                        fi
                        exit 1
                    fi

                    live_ip=$(docker inspect \
                        --format='{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' \
                        "$STAGING_CONTAINER")

                    live_healthy=false
                    for attempt in $(seq 1 15); do
                        if curl -fsS "http://${live_ip}:5050/" >/dev/null; then
                            live_healthy=true
                            break
                        fi
                        sleep 2
                    done

                    if [ "$live_healthy" != true ]; then
                        echo "ERROR: Staging health check failed. Rolling back."
                        docker rm -f "$STAGING_CONTAINER" >/dev/null 2>&1 || true
                        if [ "$had_previous" = true ]; then
                            docker rename "$STAGING_PREVIOUS" "$STAGING_CONTAINER"
                        fi
                        exit 1
                    fi

                    if [ "$had_previous" = true ]; then
                        docker stop "$STAGING_PREVIOUS"
                        docker rm "$STAGING_PREVIOUS"
                    fi

                    echo "Staging deployment successful."
                '''
            }
        }
        stage('Transfer image to production') {
            steps {
                sh '''
                    set -euo pipefail
                    set +x

                    docker save "${IMAGE_NAME}:${BUILD_NUMBER}" |
                        gzip -1 |
                        ssh ${SSH_OPTIONS} "${DEPLOY_HOST}" 'gzip -dc | docker load'

                    echo "Production image transfer completed."
                '''
            }
        }

        stage('Deploy and verify production') {
            steps {
                sh '''
                    set -eu
                    set +x

                    ssh ${SSH_OPTIONS} "${DEPLOY_HOST}" \
                        "bash -s -- '${IMAGE_NAME}:${BUILD_NUMBER}' '${CONTAINER_NAME}'" <<'REMOTE'
set -euo pipefail

IMAGE="$1"
CONTAINER="$2"
CANDIDATE="${CONTAINER}-candidate"
PREVIOUS="${CONTAINER}-previous"

cleanup() {
    docker rm -f "$CANDIDATE" >/dev/null 2>&1 || true
}
trap cleanup EXIT

if docker container inspect "$PREVIOUS" >/dev/null 2>&1; then
    echo "ERROR: Previous container already exists. Refusing deployment."
    exit 1
fi

docker rm -f "$CANDIDATE" >/dev/null 2>&1 || true

docker run -d --name "$CANDIDATE" \
    -p 127.0.0.1:5051:5050 \
    "$IMAGE"

candidate_healthy=false
for attempt in $(seq 1 15); do
    if curl -fsS http://127.0.0.1:5051/ >/dev/null; then
        candidate_healthy=true
        break
    fi
    sleep 2
done

if [ "$candidate_healthy" != true ]; then
    echo "ERROR: Production candidate failed its health check."
    exit 1
fi

echo "Production candidate passed its health check."
docker rm -f "$CANDIDATE"

had_previous=false
if docker container inspect "$CONTAINER" >/dev/null 2>&1; then
    docker rename "$CONTAINER" "$PREVIOUS"
    docker stop "$PREVIOUS"
    had_previous=true
fi

if ! docker run -d --name "$CONTAINER" \
    --restart unless-stopped \
    -p 127.0.0.1:5050:5050 \
    "$IMAGE"; then
    echo "ERROR: New production container could not start."
    docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
    if [ "$had_previous" = true ]; then
        docker rename "$PREVIOUS" "$CONTAINER"
        docker start "$CONTAINER"
    fi
    exit 1
fi

live_healthy=false
for attempt in $(seq 1 15); do
    if curl -fsS http://127.0.0.1:5050/ >/dev/null; then
        live_healthy=true
        break
    fi
    sleep 2
done

if [ "$live_healthy" != true ]; then
    echo "ERROR: Production health check failed. Rolling back."
    docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
    if [ "$had_previous" = true ]; then
        docker rename "$PREVIOUS" "$CONTAINER"
        docker start "$CONTAINER"
    fi
    exit 1
fi

if [ "$had_previous" = true ]; then
    docker rm "$PREVIOUS"
fi

echo "Production deployment successful."
REMOTE
                '''
            }
        }
    }

    post {
        always {
            sh 'docker rm -f sampleapp-candidate 2>/dev/null || true'
        }
    }
}
