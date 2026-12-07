ARG POWERSHELL_IMAGE=mcr.microsoft.com/dotnet/sdk:10.0-resolute
ARG RUNTIME_IMAGE=mcr.microsoft.com/dotnet/runtime:10.0-resolute

FROM ${POWERSHELL_IMAGE} AS powershell

FROM ${RUNTIME_IMAGE}

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        alsa-utils ca-certificates libasound2t64 libatomic1 libpulse0 pulseaudio pulseaudio-utils tar tini \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --uid 10001 --create-home --shell /usr/sbin/nologin soloist \
    && mkdir -p /var/lib/soloist \
    && chown soloist:soloist /var/lib/soloist

COPY --from=powershell /usr/share/powershell /usr/share/powershell
COPY --chmod=755 src/ /opt/soloist-container/

ENV HOME=/home/soloist \
    POWERSHELL_TELEMETRY_OPTOUT=1
USER 10001:10001
ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/share/powershell/pwsh", "-NoLogo", "-NoProfile", "-File", "/opt/soloist-container/start.ps1"]
