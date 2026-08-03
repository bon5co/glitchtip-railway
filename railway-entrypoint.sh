#!/bin/sh
# Railway entrypoint for GlitchTip.
#
# Runs as root only long enough to repair the volume, then drops to the
# image's own app user (uid 5000) and execs the stock start script.
set -e

MEDIA_ROOT="${MEDIA_ROOT:-/data}"

# Railway mounts the volume owned by uid 0 and the app user cannot create
# MEDIA_ROOT/uploads inside it:
#   PermissionError: [Errno 13] Permission denied: '/data/uploads'
# ext4 also leaves a lost+found at the mount root.
if [ -d "$MEDIA_ROOT" ]; then
    rm -rf "$MEDIA_ROOT/lost+found" 2>/dev/null || true
    mkdir -p "$MEDIA_ROOT/uploads"
    chown -R 5000:5000 "$MEDIA_ROOT"
fi

# Django's CSRF origin check compares the browser's https Origin against the
# scheme Django believes it is serving. Railway terminates TLS at the edge and
# GlitchTip exposes no SECURE_PROXY_SSL_HEADER setting, so name the public
# origin explicitly. Harmless when it already matches.
if [ -n "$RAILWAY_PUBLIC_DOMAIN" ] && [ -z "$CSRF_TRUSTED_ORIGINS" ]; then
    CSRF_TRUSTED_ORIGINS="https://${RAILWAY_PUBLIC_DOMAIN}"
    export CSRF_TRUSTED_ORIGINS
fi

echo "railway-entrypoint: MEDIA_ROOT=$MEDIA_ROOT owner=$(stat -c %u:%g "$MEDIA_ROOT" 2>/dev/null || echo none) csrf=${CSRF_TRUSTED_ORIGINS:-unset}"

exec setpriv --reuid=5000 --regid=5000 --init-groups --inh-caps=-all "$@"
