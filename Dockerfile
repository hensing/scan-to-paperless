# scan-to-paperless
# Pinned to a digest so Dependabot (docker ecosystem) opens a PR whenever the
# alpine:3.24 tag is rebuilt. Patched apk packages are picked up independently
# of that by the `apk upgrade` below (nightly no-cache builds re-run it).
# Refresh with: docker buildx imagetools inspect alpine:3.24 | grep -i '^Digest:'
FROM alpine:3.25@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc

# Number of pre-provisioned Samba "pool" accounts available for multi-user
# mode. Each configured user in users.conf is mapped (via Samba's
# `username map`) onto one of these accounts at container start, so that
# Samba's tdbsam backend has an NSS-resolvable Unix account to attach a
# password to, without ever creating Unix accounts at runtime (which would
# require root). Rebuild with a larger value if you need more than this many
# simultaneous users.
ARG SMB_POOL_SIZE=32
ENV SMB_POOL_SIZE=${SMB_POOL_SIZE}

# Fixed UID/GID the container always runs as. Default follows the
# "distroless nonroot" convention (65532) rather than 1000, specifically to
# avoid colliding with a real interactive/sudo-capable host user -- Docker
# does not remap UIDs into a separate namespace by default, so "UID 1000 in
# the container" is literally the same UID as a host account, which is
# often the operator's own login on single-user Debian/Raspberry Pi OS
# hosts. Override at build time (e.g. --build-arg APP_UID=1000
# --build-arg APP_GID=1000) to match your own host user instead, if you'd
# rather avoid the one-time chown than avoid the UID collision.
ARG APP_UID=65532
ARG APP_GID=65532

# Upgrade packages inherited from the base image, then install what we need.
# `apk add` alone never upgrades packages already in the base layer (e.g.
# busybox, libssl3/libcrypto3), so without `apk upgrade` security fixes that
# Alpine has published to the v3.24 repo would only arrive once the
# alpine:3.24 tag itself is rebuilt -- which can lag by days or weeks.
RUN apk upgrade --no-cache && \
    apk add --no-cache \
    samba \
    samba-common-tools \
    inotify-tools \
    bash \
    tzdata \
    curl \
    jq

# Create the app user/group and a fixed pool of login-disabled Samba
# accounts (smbuser01..smbuserNN) at build time. The container always runs
# as appuser (UID/GID APP_UID/APP_GID) -- there is no runtime UID/GID
# remapping.
RUN addgroup -g "${APP_GID}" appgroup && \
    adduser -u "${APP_UID}" -G appgroup -h /home/appuser -D appuser && \
    i=1; while [ "$i" -le "${SMB_POOL_SIZE}" ]; do \
        slot=$(printf "smbuser%02d" "$i"); \
        adduser -D -H -G appgroup "$slot"; \
        i=$((i + 1)); \
    done

WORKDIR /app

COPY entrypoint.sh /app/entrypoint.sh
RUN chmod +x /app/entrypoint.sh

RUN mkdir -p /data/inbox /data/archive /var/lib/samba /var/log/samba /run/samba /config \
    && chown -R appuser:appgroup /app /data /var/lib/samba /var/log/samba /run/samba /home/appuser \
    && chmod 755 /config

# smbd listens on an unprivileged port internally; the well-known SMB port
# 445 is published externally via compose's port mapping (445:8445), so no
# Linux capabilities are required to run this image.
EXPOSE 8445

USER appuser

ENTRYPOINT ["/app/entrypoint.sh"]
