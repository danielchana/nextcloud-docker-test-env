cd ${PWD}/apps/nextcloud/notify_push
. ../versions.env
docker build --build-arg NOTIFY_PUSH_VERSION="${NOTIFY_PUSH_VERSION}" -f "Dockerfile" -t notify_push .
