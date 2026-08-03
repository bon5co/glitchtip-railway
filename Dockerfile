FROM glitchtip/glitchtip:6.2.3

# Railway mounts volumes owned by uid 0, and the upstream image runs as
# app (uid 5000). The entrypoint repairs ownership as root and then drops
# back to app before exec'ing the stock start script.
USER root

# MEDIA_ROOT defaults to "" upstream, which resolves to the working
# directory (/code) -- i.e. the ephemeral container filesystem. Uploaded
# release artifacts (source maps) and event attachments are written to
# <MEDIA_ROOT>/uploads/file_blobs by apps.files.models.FileBlob. Pointing
# it at the volume is what makes those survive a redeploy.
ENV MEDIA_ROOT=/data

# start.sh promotes SERVER_ROLE=web to all_in_one when this is set, so web,
# worker and scheduler share one container instead of needing a second service.
ENV GLITCHTIP_EMBED_WORKER=true

# Upstream default is True, which leaves a public instance open to anyone who
# finds the URL. Disabling it still lets the DEPLOYER create the first account:
# apps.users.utils.is_user_registration_open() returns True whenever no user
# exists yet, and the same exception exists for the first organization.
ENV ENABLE_USER_REGISTRATION=False

COPY railway-entrypoint.sh /usr/local/bin/railway-entrypoint.sh
RUN chmod +x /usr/local/bin/railway-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/railway-entrypoint.sh"]
CMD ["./bin/start.sh"]
