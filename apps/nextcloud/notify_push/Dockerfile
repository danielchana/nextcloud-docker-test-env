FROM alpine

# Set by build.sh from apps/nextcloud/versions.env.
# Must match the major.minor of the notify_push app installed in Nextcloud.
ARG NOTIFY_PUSH_VERSION=1.5.1

RUN wget https://github.com/nextcloud/notify_push/releases/download/v${NOTIFY_PUSH_VERSION}/notify_push-x86_64-unknown-linux-musl -O /notify_push && chmod +x /notify_push && /notify_push --version

EXPOSE 7867

CMD ["/notify_push"]
