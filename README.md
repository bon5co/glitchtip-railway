# glitchtip-railway

Railway-tuned [GlitchTip](https://glitchtip.com) image: uploaded source maps kept on the
volume (and therefore recoverable), signup closed after the first account, one container
instead of three.

Image: `ghcr.io/bon5co/glitchtip-railway:latest` — `FROM glitchtip/glitchtip:6.2.3`.

GlitchTip is error tracking that speaks the Sentry SDK protocol, so existing
`sentry-sdk` clients point at it by changing the DSN and nothing else.

## What this image changes, and why

### 1. `MEDIA_ROOT=/data` — uploaded source maps survive a redeploy

`apps.files.models.FileBlob` stores uploads in a plain Django `FileField`
(`upload_to="uploads/file_blobs"`), and `MEDIA_ROOT` defaults to `""`, which resolves
relative to the working directory `/code` — the ephemeral container filesystem. On
Railway, where a redeploy replaces the container, every uploaded release artifact is
lost while its row stays in Postgres.

The interesting part is that **re-uploading the same source map does not repair it**.
`FileBlob` deduplicates on a sha1 checksum stored in Postgres:

```python
file_blob, _ = cls.objects.get_or_create(
    checksum=checksum.hexdigest(),
    defaults={"blob": fileobj, "size": fileobj.size},
)
```

The surviving row is found, the `defaults` are never applied, and no file is written.
Measured against the stock image (container recreated between the two steps):

```
created blob id=1 checksum=372b0702… name=uploads/file_blobs/app.min.js.map
disk path  = /code/uploads/file_blobs/app.min.js.map
exists     = True
--- after redeploy ---
DB row     = PRESENT id=1 checksum=372b0702…
exists     = False
read       = FAILED FileNotFoundError: '/code/uploads/file_blobs/app.min.js.map'
--- re-upload of the identical source map ---
blobs before/after re-upload = 1/1
returned id=1  exists=False
```

So the UI keeps listing the artifact, `sentry-cli` keeps reporting a successful upload,
and stack traces stay minified until somebody deletes the row by hand. With
`MEDIA_ROOT=/data` on the volume the same sequence ends `exists = True`, `read = OK`.

### 2. Volume ownership repaired before the privilege drop

Railway mounts volumes owned by uid 0; the upstream image runs as `app` (uid 5000), so
the app cannot create `MEDIA_ROOT/uploads`:

```
PermissionError: [Errno 13] Permission denied: '/data/uploads'
```

`railway-entrypoint.sh` runs as root, removes `lost+found`, creates `uploads`, chowns the
mount to 5000:5000, then `setpriv`s back to uid 5000 before exec'ing the stock
`./bin/start.sh`. Verified in the running container: `pid=1 uid=5000 comm=granian`.

### 3. `ENABLE_USER_REGISTRATION=False` — the deployer keeps the instance

Upstream defaults this to `True`, so a public GlitchTip URL accepts signups from anyone
who finds it. Turning it off does **not** lock out the deployer, because upstream already
special-cases the empty instance:

```python
def is_user_registration_open() -> bool:
    return settings.ENABLE_USER_REGISTRATION or not User.objects.exists()
```

Measured with this image, through the allauth adapter that actually gates signup:

```
ENABLE_USER_REGISTRATION = False
users = 0 -> registration open = True
users = 1 -> registration open = False
```

The same exception exists for the first organization
(`apps.organizations_ext.utils.is_organization_creation_open`), so first-run setup is
unaffected. Flip the variable back to `True` if you want an open instance.

### 4. `GLITCHTIP_EMBED_WORKER=true` — one service, not two

`bin/start.sh` promotes `SERVER_ROLE=web` to `all_in_one` when this is set, so the web
server, the task worker and the scheduler share a container. Upstream supports it
directly; it is the difference between three billed services and two.

### 5. `CSRF_TRUSTED_ORIGINS` derived from the Railway domain

Railway terminates TLS at the edge and GlitchTip exposes no `SECURE_PROXY_SSL_HEADER`
setting, so Django can compare a browser's `https` `Origin` against an `http` view of its
own host. The entrypoint sets `CSRF_TRUSTED_ORIGINS=https://$RAILWAY_PUBLIC_DOMAIN` when
the deployer has not set one.

### 6. Pinned to 6.2.3

Upstream `:6`/`:latest` moves under running deployments, and GlitchTip applies Django
migrations on boot that are not designed to be rolled back.

## What this image deliberately does NOT change

- **Memory sizing.** GlitchTip 6 already reads the cgroup: `bin/tune-malloc.sh` sets
  `MALLOC_ARENA_MAX` from `/sys/fs/cgroup/cpu.max`, and `run-all-in-one.sh` derives
  `GRANIAN_WORKERS_MAX_RSS` from `/sys/fs/cgroup/memory.max`. There is nothing to fix.
- **`ALLOWED_HOSTS`.** Upstream warns about the wildcard default, but Railway's health
  check dials the container directly and a wrong value turns a working deploy into a
  `DisallowedHost` failure. Single-service Railway projects only receive traffic for
  their own domain; set it explicitly if you put GlitchTip behind your own proxy.
- **`I_PAID_FOR_GLITCHTIP` / `GLITCHTIP_LICENSE_KEY`.** These only hide the upstream
  project's "Support GlitchTip" banner. Left alone deliberately — please support them.
- **`PORT`.** The app honours Railway's injected value through
  `GRANIAN_PORT:-${PORT:-8000}`; nothing is pinned, so the HTTP health check and the
  public domain agree.

## Environment

| Variable | Set by | Notes |
| --- | --- | --- |
| `DATABASE_URL` | template | Postgres connection string |
| `VALKEY_URL` | template | Valkey/Redis; cache + task broker |
| `SECRET_KEY` | template | `${{secret(50)}}`, generated per deploy |
| `GLITCHTIP_DOMAIN` | template | `https://${{RAILWAY_PUBLIC_DOMAIN}}` |
| `MEDIA_ROOT` | image | `/data`, the volume mount |
| `ENABLE_USER_REGISTRATION` | image | `False` after the first account |
| `GLITCHTIP_EMBED_WORKER` | image | `true` |
| `CSRF_TRUSTED_ORIGINS` | entrypoint | from `RAILWAY_PUBLIC_DOMAIN` |

Volume mount path: `/data`.
