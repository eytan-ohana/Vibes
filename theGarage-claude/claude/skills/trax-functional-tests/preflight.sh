#!/usr/bin/env bash
# Gets a machine ready to run theGarage functional tests.
# Run from the repo (or worktree) root:  bash .claude/skills/trax-functional-tests/preflight.sh
# It starts Docker, logs in to the GCR registry, and pulls the DB image that
# Trax/Utils/Environments/mysql_docker_tag.py pins. It changes nothing in the repo.
set -u

TAG_FILE="Trax/Utils/Environments/mysql_docker_tag.py"
DB_REPO="us.gcr.io/trax-retail/traxdatabase/db"

[ -f "$TAG_FILE" ] || { echo "Run this from the theGarage repo root (missing $TAG_FILE)"; exit 2; }
TAG=$(sed -E "s/.*'([0-9_]+)'.*/\1/" "$TAG_FILE")
echo "Pinned DB image tag: $TAG"

# 1. Docker daemon
if ! docker info >/dev/null 2>&1; then
  echo "Docker daemon is down, starting Docker Desktop..."
  open -a Docker
  for _ in $(seq 1 24); do docker info >/dev/null 2>&1 && break; sleep 5; done
fi
docker info >/dev/null 2>&1 || { echo "FAIL: Docker daemon did not start within 2 minutes"; exit 1; }
echo "Docker: up"

# 2. DB image for the pinned tag
if docker image inspect "$DB_REPO:$TAG" >/dev/null 2>&1; then
  echo "DB image $TAG: already present"
else
  echo "DB image $TAG: missing, logging in to us.gcr.io and pulling"
  gcloud auth print-access-token 2>/dev/null \
    | docker login -u oauth2accesstoken --password-stdin https://us.gcr.io >/dev/null 2>&1 \
    || { echo "FAIL: docker login to us.gcr.io failed. Run: gcloud auth login (and connect the VPN)"; exit 1; }
  docker pull "$DB_REPO:$TAG" >/dev/null 2>&1 \
    || { echo "FAIL: pull of $DB_REPO:$TAG failed (VPN? tag deleted? check the tag list below)"; exit 1; }
  echo "DB image $TAG: pulled"
fi

# 3. Is a newer DB image published? (informational)
NEWEST=$(gcloud container images list-tags "$DB_REPO" --limit 1 --format='value(tags[0])' 2>/dev/null)
if [ -n "$NEWEST" ] && [ "$NEWEST" != "$TAG" ]; then
  echo "Note: newest published DB image is $NEWEST (pinned: $TAG). CI may run against a newer schema."
fi

# 4. Leftover test containers from an aborted run
LEFT=$(docker ps -a --filter network=trax_test --format '{{.Names}}' 2>/dev/null)
[ -n "$LEFT" ] && echo "Leftover test containers (remove with: docker rm -f \$(docker ps -aq --filter network=trax_test)):" && echo "$LEFT"

echo "Preflight OK. The pytest session pulls the mongo, redis, postgres images itself (ECR login uses your AWS credentials)."
