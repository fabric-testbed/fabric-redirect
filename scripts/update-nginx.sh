#!/usr/bin/env bash
#
# Pull the nginx image referenced by docker-compose.yml and recreate the
# redirect-nginx container if a newer image is available. The current config
# is tested against the new image first; on failure the running container is
# left untouched and the script exits non-zero.

### Resolve paths
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
COMPOSE_FILE="$PROJECT_ROOT/docker-compose.yml"

SERVICE="nginx"
CONTAINER="redirect-nginx"

### Lock file shared with renew-certs.sh (both stop/start the container)
LOCK_FILE="/tmp/fabric-redirect-renew.lock"

cleanup() {
    rm -f "$LOCK_FILE"
}

echo "Run at: $(date)"

if [ -f "$LOCK_FILE" ]; then
    echo "[ERROR] Another instance is already running (lock file: $LOCK_FILE). Exiting."
    exit 1
fi
touch "$LOCK_FILE"
trap cleanup EXIT

### Preflight: verify Docker is available
if ! docker info >/dev/null 2>&1; then
    echo "[ERROR] Docker daemon is not available. Exiting."
    exit 1
fi

compose() {
    docker compose -f "$COMPOSE_FILE" "$@"
}

IMAGE="$(compose config --images | head -n 1)"
if [ -z "$IMAGE" ]; then
    echo "[ERROR] Unable to determine image from $COMPOSE_FILE. Exiting."
    exit 1
fi

echo "-- Pulling $IMAGE"
if ! compose pull --quiet; then
    echo "[ERROR] Failed to pull $IMAGE. Exiting."
    exit 1
fi

new_id="$(docker image inspect --format '{{.Id}}' "$IMAGE" 2>/dev/null)"
running_id="$(docker inspect --format '{{.Image}}' "$CONTAINER" 2>/dev/null)"

if [ -z "$new_id" ]; then
    echo "[ERROR] Image $IMAGE not found locally after pull. Exiting."
    exit 1
fi

if [ "$new_id" == "$running_id" ]; then
    echo "-- $CONTAINER is already running the latest $IMAGE ($(docker exec "$CONTAINER" nginx -v 2>&1))"
    exit 0
fi

echo "-- New image available: $new_id (running: ${running_id:-none})"

### Test the current config against the new image before touching the running container
echo "-- Testing nginx config against new image"
if ! compose run --rm --no-deps --entrypoint nginx "$SERVICE" -t; then
    echo "[ERROR] Config test failed against new image. $CONTAINER left unchanged."
    exit 1
fi

echo "-- Recreating $CONTAINER"
if ! compose up -d; then
    echo "[ERROR] Failed to recreate $CONTAINER."
    exit 1
fi
sleep 5s

### Verify the container is up on the new image
state="$(docker inspect --format '{{.State.Running}}' "$CONTAINER" 2>/dev/null)"
running_id="$(docker inspect --format '{{.Image}}' "$CONTAINER" 2>/dev/null)"
if [ "$state" != "true" ] || [ "$running_id" != "$new_id" ]; then
    echo "[ERROR] $CONTAINER is not running the new image after update (running=$state, image=$running_id)."
    exit 1
fi

echo "-- [SUCCESS] $CONTAINER updated: $(docker exec "$CONTAINER" nginx -v 2>&1)"
