#!/usr/bin/env bash
# Build the wildcam-logger image for the nodes (amd64) and push it to GHCR.
# The tag is the chart's appVersion, so the chart and the image always match.
#   APP_DIR    app source (default: ../../wildcam-logger, next to this repo)
#   ENGINE     docker (default, e.g. via Colima) or podman
set -euo pipefail
cd "$(dirname "$0")"

APP_DIR="${APP_DIR:-../../wildcam-logger}"
ENGINE="${ENGINE:-docker}"
REPO=$(awk '/^  repository:/ {print $2; exit}' charts/wildcam/values.yaml)
TAG=$(awk '/^appVersion:/ {gsub(/"/, "", $2); print $2}' charts/wildcam/Chart.yaml)
IMAGE="$REPO:$TAG"

echo "==> $ENGINE: building $IMAGE (linux/amd64) from $APP_DIR"
"$ENGINE" build --platform linux/amd64 -t "$IMAGE" "$APP_DIR"
"$ENGINE" push "$IMAGE"
