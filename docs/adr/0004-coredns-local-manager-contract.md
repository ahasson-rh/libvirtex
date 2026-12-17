# ADR 0004 CoreDNS Local Manager Contract

## Status

Accepted 2026-12-16.

## Context

The Local CoreDNS Manager must publish centrally authorized VM records on each
hypervisor without taking ownership of the administrator's DNS zones,
forwarders, listeners, or base Corefile. It needs a stable imported location
for its configuration, an atomic update path, and a narrowly scoped reload
capability.

## Decision

The infrastructure administrator installs and operates CoreDNS and owns
`/etc/coredns/Corefile`. During HSM provisioning, Ansible makes the only
Libvirtex change to that file, using an idempotent marker block inside the
administrator-selected server block:

```text
# BEGIN LIBVIRTEX MANAGED BLOCK
import /etc/coredns/conf.d/libvirtex/*.conf
# END LIBVIRTEX MANAGED BLOCK
```

Ansible fails rather than adding a second marker block, and it preserves every
other Corefile line. The imported directory is intentionally specific to
Libvirtex; do not import a broad `conf.d` glob. After provisioning, neither the
HSM container nor `libvirtex_dns` has write access to `Corefile`.

`libvirtex_dns` owns only these paths:

- `/etc/coredns/conf.d/libvirtex/10-hosts.conf`
- `/etc/coredns/Corefile.hosts`

The fragment is the sole `hosts` plugin instance in its server block:

```text
hosts /etc/coredns/Corefile.hosts {
    ttl 60
    reload 0s
    fallthrough
}
```

`Corefile.hosts` uses normal hosts-file records (`address canonical-fqdn
aliases...`) and contains no administrator records. The DNS TTL is fixed at 60
seconds. CCM waits for required local-manager acknowledgements and this TTL
before reusing a deleted address.

The manager renders the fragment and hosts file into a revision-specific
staging directory. It also renders a synthetic staging Corefile that imports
the staged fragment; the validation form of that fragment points to the staged
hosts file. This validates everything Libvirtex owns without reading, writing,
or starting the administrator's base Corefile. The generated production and
validation fragments differ only in their hosts-file path.

The provisioned CoreDNS binary is `/usr/local/bin/coredns`. To validate staged
files, the manager executes:

```sh
/usr/bin/timeout --signal=TERM --kill-after=2s 5s \
  /usr/local/bin/coredns -conf STAGING_DIR/Corefile -dns.port 0
```

An exit status of 124 means the parsed staging configuration ran for the full
validation period and is accepted; any other nonzero status is rejected and its
output is recorded. The validation process uses only an ephemeral DNS port.

After validation, the manager atomically installs `10-hosts.conf` and
`Corefile.hosts`, then runs the Libvirtex-owned, no-argument helper:

```sh
sudo -n /usr/local/libexec/libvirtex-coredns-reload
```

Ansible deploys that helper and its narrowly scoped sudoers entry; it only runs
`systemctl kill --signal=USR1 --kill-who=main coredns.service`. CoreDNS itself
remains administrator-owned. The manager confirms a successful reload through a
post-reload DNS probe before acknowledging the central revision. A failed
command or probe leaves the revision unacknowledged and retries with bounded
backoff. `reload 0s` disables independent hosts-file polling, so the atomic
install and explicit reload are the only Libvirtex update path.

## Consequences

The Ansible HSM role performs the one-time marker/import insertion on the host,
then mounts the dedicated fragment directory and hosts file read-write into the
HSM container. It deploys the Libvirtex-owned reload helper but does not
install or configure CoreDNS itself. Phase 6 implements fragment rendering,
synthetic staged validation, atomic replacement, reload confirmation, and
failure tests. A host cannot become DNS-placement eligible until its manager
applies the initial revision.
