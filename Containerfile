# syntax=docker/dockerfile:1
# check=skip=InvalidDefaultArgInFrom

# Release tag from frappe-version.txt, without a default so that no other version is built by mistake.
# Frappe publishes matching base images for every release with Python, Node.js, nginx and all system packages.
ARG FRAPPE_VERSION

FROM frappe/build:${FRAPPE_VERSION} AS builder
ARG FRAPPE_VERSION
USER frappe
RUN --mount=type=bind,source=apps.json,target=/tmp/apps.json \
  bench init \
    --apps_path=/tmp/apps.json \
    --frappe-branch="${FRAPPE_VERSION}" \
    --no-procfile \
    --no-backups \
    --skip-redis-config-generation \
    --verbose \
    /home/frappe/frappe-bench && \
  cd /home/frappe/frappe-bench && \
  echo "{}" > sites/common_site_config.json && \
  find apps -name .git -prune -exec rm -rf {} + && \
  # The sites volume hides this directory, entrypoint.sh links the assets back into it
  mv sites/assets assets

FROM frappe/base:${FRAPPE_VERSION}
COPY --chmod=755 image/entrypoint.sh image/start.sh /usr/local/bin/
COPY --from=builder --chown=frappe:0 /home/frappe/frappe-bench /home/frappe/frappe-bench
USER frappe
WORKDIR /home/frappe/frappe-bench
VOLUME ["/home/frappe/frappe-bench/sites", "/home/frappe/frappe-bench/logs"]
ENTRYPOINT ["entrypoint.sh"]
CMD ["start.sh"]
