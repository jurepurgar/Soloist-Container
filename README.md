# Spotify Soloist container

Run [Spotify Soloist](https://developer.spotify.com/documentation/soloist/tutorials/getting-started)
as a Spotify Connect device on an Ubuntu Server with Docker Engine. The image
does **not** contain Spotify's binary: at startup it checks Spotify's download
and stores the executable and ETag in a persistent volume.

## Requirements

- Linux Docker Engine with Docker Compose, on x86-64 or ARM64. ARM32 is not
  supported by this image, although Spotify supplies an ARM32 binary.
- A Spotify Premium account and a private
  [Soloist API key](https://developer.spotify.com/dashboard/soloist).
- A working host ALSA sound device, such as a built-in analog/aux output, and
  network access to Spotify. No host PulseAudio or PipeWire installation is
  needed.
- The Spotify app and server on the same local network for discovery.

## Setup

1. Make sure the host detects the card and the analog output is connected and
   unmuted. For example, inspect `/proc/asound/cards` and `/dev/snd`. On a host
   with ALSA utilities installed, `aplay -l` lists playback devices and
   `alsamixer` adjusts hardware output/mute settings.
2. Find the numeric group owning the desired playback device:

   ```sh
   ls -l /dev/snd
   stat -c '%g' /dev/snd/pcmC0D0p
   ```

   Replace the example device with the one for your card. Its control device
   (`controlC0`, for card 0) must also be accessible to that group. ACL-only
   permissions may need separate host configuration.
3. Copy `.env.example` to `.env`, set `SOLOIST_API_KEY` and `AUDIO_GID`, and
   optionally choose `SOLOIST_DEVICE_NAME` and `ALSA_DEVICE`. Restrict access:

   ```sh
   cp .env.example .env
   chmod 600 .env
   # Edit .env privately.
   docker compose pull
   docker compose up -d
   docker compose logs -f
   ```

4. Open Spotify on the same network and select the configured device.

The Compose file uses `ghcr.io/jurepurgar/soloist-container:latest`. After the
first publish, the package must be made public in its GitHub Packages settings
for unauthenticated pulls. To build locally instead, run
`docker compose up -d --build`.

The API key is passed to Soloist on its command line as required by Spotify.
It can be visible to sufficiently privileged users via process inspection,
Docker configuration, and the `.env` file. Do not share logs or configuration
containing the key. Docker host access and the stored Spotify session are
sensitive too.

## Audio and output selection

The container runs a **per-user PulseAudio** daemon and an ALSA playback sink;
it uses the host kernel sound devices directly, not the host's sound server.
The host must expose `/dev/snd` and grant the configured numeric supplementary
group access. The processes run as UID/GID 10001, not root. The volume is
initialized with that user's ownership when Docker creates it; for an existing
or bind-mounted directory, make it writable by UID 10001.

`ALSA_DEVICE=default` uses the container's ALSA default (normally card 0), not
necessarily a desktop user's host PipeWire/PulseAudio default. To choose another
output, set an ALSA device such as `plughw:1,0` based on `aplay -l`, then run
`docker compose up -d`. This selects an ALSA playback device, not a PipeWire
node. ALSA card indices can change after reboot; use stable ALSA card names
where possible. Some hardware needs a specific mixer port/profile or UCM
configuration; set that on the host. A busy host sound server or other
application may prevent exclusive ALSA access. Stop it or use a sharing
configuration; this setup does not share the host audio server.

Direct sound-device access exposes the mapped sound devices to the container.
No privileged mode is needed. Rootless Docker, user-namespace remapping,
dynamic device hotplug, ACLs, or nonstandard device permissions may require
additional host configuration. The example is intended for a stable, local
sound card, not Bluetooth or automatic hotplug routing.

## Updates and persistence

The `soloist-data` volume preserves the device identity, Spotify session,
playback cache, and downloaded binary. Each startup sends an `If-None-Match`
request when an ETag is available. If Spotify returns 304, or returns 200 with
the same ETag, the cached executable is reused without reading the archive.
Otherwise the archive is downloaded over HTTPS, the executable is extracted
and checked with `--version`, and only then replaces the cached binary. An
absent ETag causes a fresh download next time. The ETag is a cache validator,
not a cryptographic signature.

Updates are checked on **container startup**, not continuously; periodically
restart it (`docker compose restart`) to pick up releases. Spotify builds expire
90 days after their **build date**, not their download date, and exit with code
10. If Spotify has not published a newer build, restarting cannot extend its
lifetime. Startup fails explicitly if the download check fails, even with a
cached binary. Do not share or redistribute the cached Spotify binary.

### Container image updates

The GitHub Actions workflow publishes a multi-architecture image to GHCR on
relevant changes to the main branch and on manual runs. A daily scheduled run
compares both base-image digests with annotations on the published image and
rebuilds only when they change. It pins the resolved digests during the build
so the recorded metadata matches the actual inputs. A failed registry check
fails the workflow; if the image has never been published, run the workflow
manually first. Repository workflow settings must permit package writes.
GitHub schedules may be delayed or disabled for inactive repositories.

Soloist is not in the image, so a Spotify release does not require an image
rebuild. Restart the container to check for it. To update the container itself:

```sh
docker compose pull
docker compose up -d
```

The image build is not triggered by updates to Ubuntu packages alone unless a
base image or the project changes, or the workflow is run manually.

## Troubleshooting

- `docker compose logs -f` shows download, audio, and Soloist errors. Verify
  `/dev/snd`, `AUDIO_GID`, the device name, mixer settings, and device access
  if PulseAudio cannot create its sink.
- The default output may be HDMI rather than analog. Select the appropriate
  ALSA card/device and unmute the analog/headphone controls.
- The service uses Linux host networking for Spotify Connect discovery. This
  removes network isolation; Docker port publishing does not apply. Check
  firewall and Wi-Fi client isolation if discovery fails.
- `docker compose exec soloist aplay -l` lists ALSA hardware available to the
  container. `docker compose exec soloist sh -c 'XDG_RUNTIME_DIR=/tmp/soloist-runtime-soloist PULSE_SERVER=unix:/tmp/soloist-runtime-soloist/pulse/native pactl list short sinks'`
  lists its PulseAudio sink.
- Removing the volume erases the stored identity and session as well as the
  binary. Back it up securely if the identity must be retained.

## Design and references

Spotify documents [Linux audio requirements and build lifetime](https://developer.spotify.com/documentation/soloist/tutorials/getting-started)
and [download URLs](https://developer.spotify.com/documentation/soloist/reference/downloads-and-updates).
PulseAudio's [ALSA sink](https://www.freedesktop.org/wiki/Software/PulseAudio/Documentation/User/Modules/)
opens an ALSA device directly. Running a per-user daemon avoids the
[security and functionality tradeoffs of system mode](https://www.freedesktop.org/wiki/Software/PulseAudio/Documentation/User/WhatIsWrongWithSystemWide/).
PipeWire is an alternative, but needs a daemon, session manager, and their
user/session setup; this container deliberately uses the simpler supported
PulseAudio path. See Docker's documentation on
[device access](https://docs.docker.com/engine/containers/run/#runtime-privilege-and-linux-capabilities)
and [host networking](https://docs.docker.com/engine/network/drivers/host/).
