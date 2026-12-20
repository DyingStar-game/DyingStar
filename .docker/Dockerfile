# The dedicated server image. The server is exported beforehand on the runner (tools/ci/export_server.sh),
# and this build only packs that export: its context is the export folder, not the repository (sending the
# ~2.5 GB repository and exporting in here took 7 min 54, 2026-12-01).
#   app/          the binary, its .pck, the .NET assemblies, server.ini, run-server.sh  -> /app
#   user/         the server's user:// folder under the data folder (godot/app_userdata/DyingStar-server-<channel>/,
#                 project.godot), with the chunk cache the export left  -> /root/.local/share

FROM debian:trixie-slim

# gdb is only installed on demand (--build-arg WITH_GDB=true, the `with_gdb` input of the preprod build): every
# environment runs with DEBUG_GDB=0, and gdb brings Python, expat, sqlite and curl, most of the image's CVEs.
# run-server.sh starts the server directly when gdb is absent.
ARG WITH_GDB=false
# The preprod build reads this layer from the cache: it passes the ISO week here so the Debian security
# updates below are picked up at least once a week (a release is built without cache).
ARG APT_CACHE_WEEK=none

# The Microsoft repository package (.NET runtime) is fetched by ADD: no wget in the image.
ADD https://packages.microsoft.com/config/debian/13/packages-microsoft-prod.deb /tmp/packages-microsoft-prod.deb

# .NET runtime is required at runtime: the Godot Mono binary loads the CLR on
# startup to execute C# assemblies. Without it the process crashes (SIGSEGV/139).
RUN echo "apt cache week: ${APT_CACHE_WEEK}" \
    && apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates \
    && dpkg -i /tmp/packages-microsoft-prod.deb \
    && rm /tmp/packages-microsoft-prod.deb \
    && apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends \
        libstdc++6 \
        libicu76 \
        libtbbmalloc2 \
        dotnet-runtime-10.0 \
        $(if [ "${WITH_GDB}" = "true" ]; then echo gdb; fi) \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
# Server binary, PCK, .NET assemblies, server.ini, and run-server.sh: the entrypoint wrapper, which can run the
# server under gdb so any crash (SIGSEGV/139) prints a full backtrace of all threads to stdout instead of
# dying silently (image built with WITH_GDB=true and DEBUG_GDB=1 in the container env; DEBUG_GDB=0, the
# default of every environment, bypasses gdb).
COPY app/ .
# The chunk cache goes directly to Godot's user:// path, in its own layer: export_server.sh laid it out under the
# folder project.godot names, so nothing here has to follow the channel.
COPY user/ /root/.local/share/
# createdump must be executable or .NET cannot write a dump when the process dies (DOTNET_DbgEnableMiniDump below):
# the 2026-09-13 SIGSEGV left "Problem launching createdump ... Permission denied" and no core.
RUN chmod +x dyingstar_server.x86_64 /app/run-server.sh data_DyingStar_linuxbsd_x86_64/createdump && ls -la /app/

# .NET diagnostics: enable mini-dumps on managed crashes (written to /tmp).
ENV DOTNET_DbgEnableMiniDump=1 \
    DOTNET_DbgMiniDumpType=2 \
    DOTNET_DbgMiniDumpName=/tmp/coredump.%d.%t \
    DOTNET_EnableDiagnostics=1

CMD ["/app/run-server.sh"]
