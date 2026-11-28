FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8

# Stage 1: only the release pocket is enabled, so these packages are installed
# at their original release versions and show up as pending updates later.
RUN cp /etc/apt/sources.list /etc/apt/sources.list.full \
    && grep -vE 'jammy-(updates|security|backports)' /etc/apt/sources.list.full > /etc/apt/sources.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends nginx curl openssl ca-certificates tzdata jq \
    && rm -rf /var/lib/apt/lists/*

COPY make-labrepo.sh policy.conf patchctl.sh monitor.sh /opt/patch/

# Stage 2: full sources back on. Add systemd, unattended-upgrades and labtool 1.0.
# policy-rc.d is removed so package upgrades restart services like on a real server.
RUN chmod +x /opt/patch/*.sh \
    && cp /etc/apt/sources.list.full /etc/apt/sources.list \
    && /opt/patch/make-labrepo.sh \
    && apt-get update \
    && apt-get install -y --no-install-recommends systemd systemd-sysv dbus unattended-upgrades labtool=1.0 \
    && rm -f /usr/sbin/policy-rc.d

# Build check: the image must start with real pending updates.
RUN apt-get update \
    && apt-get -s dist-upgrade > /tmp/pending.txt \
    && echo "pending updates at build time: $(grep -c '^Inst ' /tmp/pending.txt)" \
    && { grep -q '^Inst nginx ' /tmp/pending.txt || { echo "build check: nginx has no pending update" >&2; exit 1; }; } \
    && rm -rf /var/lib/apt/lists/* /tmp/pending.txt

STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
