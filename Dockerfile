# Gotenberg, which converts HTML to PDF with Chromium. The -chromium variant has no LibreOffice.
# The tag and the digest are pinned, and Dependabot updates both (.github/dependabot.yml).
FROM gotenberg/gotenberg:9.10.3-chromium@sha256:f339353ebf27d49280c3fe009adf5318c2df19d52abd65d42db0380e79259644

USER root

# Gotenberg's releases come out later than Debian's security updates, so the packages, Chromium included, are upgraded
# when the image is built. The workflows build without the cache: with it, this layer would be reused, and no new
# packages would be fetched. curl is in the image for Docker's health checks only, and Nais uses HTTP probes. If another
# package depends on curl, dpkg fails the build. The last line writes the version of Chromium to the build log.
RUN apt-get update -qq \
    && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y -qq --with-new-pkgs \
    && dpkg --purge curl \
    && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/* \
    && dpkg-query -W chromium

USER gotenberg

# Gotenberg's settings are here and not in .nais/config.yml, so that the smoke test runs the image with the settings it
# has on Nais.

# Chromium writes to its home directory, and on Nais only /tmp can be written to
ENV HOME=/tmp
# The documents have no scripts, and a script in an archived page must not run
ENV CHROMIUM_DISABLE_JAVASCRIPT=true
# Chromium may load the files of the request, which Gotenberg puts under /tmp, and the font that archive.css loads.
# Nothing else. .nais/config.yml lets the pod reach cdn.nav.no and no other host. The entries are separated by commas,
# and the font takes two, because Gotenberg checks it twice: its proxy sees only the host of an HTTPS request, as
# https://cdn.nav.no/, and its check of each request in Chromium sees the full URL.
ENV CHROMIUM_ALLOW_LIST='^file:///tmp/,^https://cdn\.nav\.no/$,^https://cdn\.nav\.no/aksel/fonts/'
# Two conversions at a time, in the 2 GiB that the pod has. Gotenberg's default is 6.
ENV CHROMIUM_MAX_CONCURRENCY=2
# Both make Gotenberg call a URL that the request gives: downloadFrom fetches files, and a webhook sends the PDF
ENV API_DISABLE_DOWNLOAD_FROM=true
ENV WEBHOOK_DISABLE=true
# One JSON object on each line of the log, and no line for each request to /health
ENV LOG_STD_FORMAT=json
ENV API_DISABLE_HEALTH_CHECK_ROUTE_TELEMETRY=true
