# CS2 dedicated server for the IxiGo game nights, run as a container on the mini PC (see README.md), with
# server-helper beside it as on the Azure VM.
#
# The game is not in the image: entrypoint.sh installs or updates CS2 at every start into the volume
# mounted at /home/steam/cs2, so restarting the container also updates the server. Metamod and
# CounterStrikeSharp are fetched at every start too; our IxigoPlugin is built here, and the Quake sounds' plugin copied in.

# server-helper's image, built and pushed by csgo_util's CI with the rest of the IxiGo services: its jar and
# its Java runtime are copied below. Pulling it needs a login to that registry (the mini PC has one).
ARG SERVER_HELPER_IMAGE=docker-registry.marco.selfip.net/ixigo/server-helper:latest
FROM ${SERVER_HELPER_IMAGE} AS server-helper

# IxigoPlugin. Its source is the build context "plugin_src" (compose.yml: csgo_util's plugins/IxigoPlugin,
# from GitHub or a local folder). As on the Azure VM, it tries the newest CounterStrikeSharp API first; since
# 1.0.381 that package needs .NET 10 while the plugin targets .NET 8, so the build then keeps the version the
# project pins. The version used is printed in the build log.
FROM mcr.microsoft.com/dotnet/sdk:8.0 AS plugin
WORKDIR /src
COPY --from=plugin_src . .
RUN (dotnet add package CounterStrikeSharp.API \
     || echo "The newest CounterStrikeSharp.API does not fit this project, keeping the pinned version") \
 && grep -h -o 'CounterStrikeSharp.API" Version="[^"]*"' ./*.csproj \
 && dotnet build -c Release -o /out

FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=en_US.UTF-8 \
    TERM=xterm \
    SCREENDIR=/home/steam/.screen \
    JAVA_HOME=/opt/java/openjdk \
    PATH=/opt/java/openjdk/bin:$PATH \
    ENV_CSGO_INSTALL_FOLDER=/home/steam/cs2

# lib32gcc-s1 and lib32stdc++6: SteamCMD is a 32-bit program. screen: the console server-helper types into.
# unzip: CounterStrikeSharp's package. libicu70: the .NET runtime bundled with CounterStrikeSharp stops the
# whole server without ICU (on the Azure VM the .NET SDK package brings it). The en_US.UTF-8 locale: CS2 asks
# for it, and falls back to ASCII. python3: quake-sounds/merge-settings.py.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl lib32gcc-s1 lib32stdc++6 libicu70 locales python3 screen unzip \
 && locale-gen en_US.UTF-8 \
 && rm -rf /var/lib/apt/lists/*

# uid 1000, the same as marco on the mini PC
RUN useradd --create-home --uid 1000 --shell /bin/bash steam

# The plugin, copied into the game's add-ons at every start
COPY --from=plugin /out /opt/ixigo-plugin

# The Quake sounds (README.md): the plugin that plays them, a fixed release checked by its SHA-256 because our settings are
# written for it, and those settings. No sound is in here: the players get them from the Steam Workshop.
ADD --checksum=sha256:beedaba337f589848cc4747292b6f342a7aff3e405cb37a9fdb575c65fda98ba \
    https://github.com/Kandru/cs2-quake-sounds/releases/download/26.08.1/cs2-quake-sounds-release-26.08.1.zip /tmp/quake.zip
COPY quake-sounds /opt/quake-sounds
# The .cfg may come from a Windows checkout with CRLF line endings
RUN unzip -q /tmp/quake.zip -d /opt/quake-sounds && rm /tmp/quake.zip \
 && sed -i 's/\r$//' /opt/quake-sounds/multiaddonmanager.cfg \
 && chmod -R a+rX /opt/quake-sounds

# The map group of the vote for the next map (README.md)
COPY map-group.py /opt/map-group.py
RUN chmod a+r /opt/map-group.py

# server-helper and the Java runtime it was built for
COPY --from=server-helper /opt/java/openjdk /opt/java/openjdk
COPY --from=server-helper /app/app.jar /opt/server-helper/app.jar

USER steam
WORKDIR /home/steam

# SteamCMD, updated once at build time. CS2 looks for Steam's client library in ~/.steam/sdk64.
# The cs2 folder is created here so that a new named volume mounted on it belongs to uid 1000.
RUN mkdir -p steamcmd cs2 .steam/sdk64 \
 && install -d -m 700 .screen \
 && curl -fsSL https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz | tar -xz -C steamcmd \
 && (steamcmd/steamcmd.sh +quit || true) \
 && test -f steamcmd/linux64/steamclient.so \
 && ln -s /home/steam/steamcmd/linux64/steamclient.so .steam/sdk64/steamclient.so \
 && printf 'logfile flush 1\n' > .screenrc

COPY --chown=steam:steam --chmod=0755 entrypoint.sh /home/steam/entrypoint.sh
# The file may come from a Windows checkout with CRLF line endings
RUN sed -i 's/\r$//' /home/steam/entrypoint.sh

# 27015/udp game, 27015/tcp RCON (LAN only), 27020/udp SourceTV, 8084/tcp server-helper (LAN only)
EXPOSE 27015/udp 27015/tcp 27020/udp 8084/tcp
ENTRYPOINT ["/home/steam/entrypoint.sh"]
