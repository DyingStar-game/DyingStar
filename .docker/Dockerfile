# The dedicated server image. The server is exported beforehand on the runner (tools/ci/export_server.sh),
# and this build only packs that export: its context is the export folder, not the repository (sending the
# ~2.5 GB repository and exporting in here took 7 min 54, 2026-12-01).
#   app/          the binary, its .pck, the .NET assemblies, server.ini, run-server.sh  -> /app
#   chunk_cache/  the chunk cache the export left in user://  -> user://chunk_cache

FROM debian:trixie-slim

# .NET runtime is required at runtime: the Godot Mono binary loads the CLR on
# startup to execute C# assemblies. Without it the process crashes (SIGSEGV/139).
RUN apt-get update && apt-get install -y --no-install-recommends \
    wget \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && wget https://packages.microsoft.com/config/debian/13/packages-microsoft-prod.deb \
    && dpkg -i packages-microsoft-prod.deb \
    && rm packages-microsoft-prod.deb \
    && apt-get update && apt-get install -y --no-install-recommends \
        libstdc++6 \
        libicu76 \
        libtbbmalloc2 \
        dotnet-runtime-9.0 \
        gdb \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
# Server binary, PCK, .NET assemblies, server.ini, and run-server.sh: the entrypoint wrapper, which runs the
# server under gdb so any crash (SIGSEGV/139) prints a full backtrace of all threads to stdout instead of
# dying silently (DEBUG_GDB=0 in the container env bypasses gdb, the production default).
COPY app/ .
# chunk_cache goes directly to Godot's user:// path, in its own layer.
COPY chunk_cache/ /root/.local/share/godot/app_userdata/DyingStar/chunk_cache/
# createdump must be executable or .NET cannot write a dump when the process dies (DOTNET_DbgEnableMiniDump below):
# the 2026-09-13 SIGSEGV left "Problem launching createdump ... Permission denied" and no core.
RUN chmod +x dyingstar_server.x86_64 /app/run-server.sh data_DyingStar_linuxbsd_x86_64/createdump && ls -la /app/

# .NET diagnostics: enable mini-dumps on managed crashes (written to /tmp).
ENV DOTNET_DbgEnableMiniDump=1 \
    DOTNET_DbgMiniDumpType=2 \
    DOTNET_DbgMiniDumpName=/tmp/coredump.%d.%t \
    DOTNET_EnableDiagnostics=1

CMD ["/app/run-server.sh"]
