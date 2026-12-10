#!/bin/bash -ex

if [ -z "$SNAPSHOT" ]; then
  SNAPSHOT_ARGUMENT=""
else
  SNAPSHOT_ARGUMENT="--build-arg SNAPSHOT=${SNAPSHOT}"
fi

if [ -z "$VERSION" ]; then
  VERSION_ARGUMENT=""
else
  VERSION_ARGUMENT="--build-arg VERSION=${VERSION}"
fi

if [ -z "$JAVA" ]; then
  JAVA_ARGUMENT=""
else
  JAVA_ARGUMENT="--build-arg JAVA=${JAVA}"
fi

REPO=docker.io
IMAGE=cibseven/cibseven
# Java 21 is the default and keeps the unprefixed tag; other Java versions get a javaNN- prefix.
if [ "${JAVA:-21}" = "21" ]; then
    IMAGE_NAME=${REPO}/${IMAGE}:${DISTRO}-${PLATFORM}
else
    IMAGE_NAME=${REPO}/${IMAGE}:java${JAVA}-${DISTRO}-${PLATFORM}
fi

# --no-cache-filter final: never take the final stage from the cache of an earlier run,
# so "apk upgrade" picks up the current Alpine fixes. With the default cache mode (min)
# the builder stage is not cached either, so the distribution is downloaded fresh too.
# The cache is still written, and release.sh reuses this run's layers for publishing.
docker buildx build .                         \
    -t "${IMAGE_NAME}"                        \
    --platform linux/${PLATFORM}              \
    --build-arg DISTRO=${DISTRO}              \
    --build-arg USER=${NEXUS_USER}            \
    --build-arg PASSWORD=${NEXUS_PASS}        \
    ${VERSION_ARGUMENT}                       \
    ${SNAPSHOT_ARGUMENT}                      \
    ${JAVA_ARGUMENT}                          \
    --cache-to type=gha,scope="$GITHUB_REF_NAME-$DISTRO-java${JAVA:-21}-image" \
    --cache-from type=gha,scope="$GITHUB_REF_NAME-$DISTRO-java${JAVA:-21}-image" \
    --no-cache-filter final                   \
    --load

docker inspect "${IMAGE_NAME}" | grep "Architecture" -A2
