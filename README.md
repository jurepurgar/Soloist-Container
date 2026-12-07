# Spotify Soloist container

Run [Spotify Soloist](https://developer.spotify.com/documentation/soloist/tutorials/getting-started)
as a Spotify Connect device on an Ubuntu Server. The image downloads Soloist
from Spotify at startup; it does not redistribute the binary.

## Requirements

- Linux Docker Engine and Compose, on x86-64 or ARM64.
- A Spotify Premium account and [Soloist API key](https://developer.spotify.com/dashboard/soloist).
- A working ALSA sound device and a Spotify app on the same local network.
  No host PipeWire or PulseAudio installation is required.

## Setup

1. Connect and unmute the output. Use `aplay -l` and `alsamixer` on the host
   if ALSA utilities are installed.
2. Find the numeric group owning the playback device, replacing the example
   with the correct device from `/dev/snd`:

   ```sh
   ls -l /dev/snd
   stat -c '%g' /dev/snd/pcmC0D0p
   ```

   The corresponding control device must also be accessible to this group.
3. Configure and start:

   ```sh
   cp .env.example .env
   chmod 600 .env
   # Edit .env: set SOLOIST_API_KEY and AUDIO_GID.
   docker compose pull
   docker compose up -d
   docker compose logs -f
   ```

4. Select the configured device in the Spotify app.

The image is `ghcr.io/jurepurgar/soloist-container:latest`; its GitHub package
must be public for unauthenticated pulls. To build locally instead, use
`docker compose up -d --build`.

Keep the API key and persistent volume private. The key is also visible to
sufficiently privileged users through Docker configuration and Soloist's
process arguments.

## Audio

The container runs PulseAudio as an unprivileged user and accesses `/dev/snd`
directly. `ALSA_DEVICE=default` uses the container's ALSA default, not the
host desktop's audio default. To choose another output, set for example
`ALSA_DEVICE=plughw:1,0` in `.env`, using the card and device from `aplay -l`,
then run `docker compose up -d`. Card indices can change after reboot.

If there is no sound, check the device, group permissions, mixer and output
selection. Another application or host sound server may already have the device
open. Rootless Docker, user namespaces, ACLs and hotplug may require additional
configuration. The container uses host networking for discovery, exposing its
network services to the host network.

## Updates

The `soloist-data` volume preserves the device identity, session, cache and
downloaded binary. On startup, an ETag check avoids downloading an unchanged
build. Restart periodically with `docker compose restart` to check for updates.
Spotify builds expire 90 days after their **build date**; an expired build
exits with code 10. A failed download check prevents startup, even if a cached
binary exists. Do not redistribute the cached binary.

Update the container image separately:

```sh
docker compose pull
docker compose up -d
```

GitHub Actions publishes on relevant changes to `main` or a manual run, and
checks base-image digests daily. Scheduled builds run only if a base image
changes; Ubuntu package changes alone do not trigger one. The first publish
may be run manually, and the repository must permit package writes. GitHub
schedules can be delayed or disabled on inactive repositories.
