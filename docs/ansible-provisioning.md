# Ansible Provisioning Design

## Purpose

Ansible deploys and maintains the Libvirtex service containers:

- **CommandControlModule (CCM):** the central Phoenix/API control plane in a
  Podman container on the bastion or other control host.
- **HypervisorSchedulerModule (HSM):** one host-networked Podman container on
  each libvirt hypervisor.
- **PostgreSQL:** a dedicated Podman container on the bastion, with a local
  persistent volume for its data directory.

Ansible deploys these containers and their systemd units. CCM remains
responsible for VM placement and lifecycle. A host is not schedulable merely
because its playbook completed: its HSM must join the `libcluster` Erlang
cluster and pass its first libvirt reconciliation.

## Assumptions and Non-Goals

The infrastructure administrator provides a flat, reachable network between
the bastion and all hypervisors, including DNS, routes, and firewall rules for
EPMD on TCP 4369, Erlang TLS distribution on TCP 9100--9199, and the bastion's
HTTPS endpoint. Ansible and Podman are assumed to be preinstalled and
functional on all target systems. Installing, validating, or configuring KVM,
libvirt, networking, storage, or other host infrastructure is out of scope.
The Libvirtex Erlang-distribution PKI and PostgreSQL are exceptions: Ansible
deploys the private cluster CA, per-node leaf certificates, and the PostgreSQL
container/application data volume. Ansible must not attempt to remediate the
remaining prerequisites.

## Proposed Automation Layout

Keep automation under `infra/ansible/` once implementation begins:

```text
infra/ansible/
  inventories/{dev,stage,prod}/{hosts.yml,group_vars/,host_vars/}
  playbooks/{pki-bootstrap.yml,pki-renew.yml,pki-ca-rotate.yml,site.yml,
             postgres.yml,ccm.yml,hsm.yml,verify.yml,drain_hsm.yml}
  roles/{cluster_pki,postgres,ccm,hsm}/
  collections/requirements.yml
```

Pin Ansible collections and container image digests in source control. Use
`containers.podman` for images, containers, and generated systemd units rather
than shelling out to Podman. CI should run `ansible-lint`, syntax checks, and a
non-production `--check` run against representative inventory.

## Container Image Lifecycle

The deployment repository builds the CCM and HSM images from versioned
Containerfiles. `make image-build` builds both images with Podman and applies
an immutable release tag containing the application version and Git revision;
`make image-export` saves them as OCI archives; and `make image-inspect`
records their content digests in the release output. A release image is built
once and promoted between environments as the same OCI archive/digest, never
rebuilt for a later environment.

There is no Libvirtex container-registry service. The deployment controller
stores each selected release archive at
`/var/lib/libvirtex/images/ENV/IMAGE-VERSION-GIT_REVISION.oci.tar`; this is the
source artifact for deployment and promotion. When the controller is the
bastion, CCM loads that archive directly into its local Podman image store.
For an HSM, Ansible copies the archive from the controller to the target's
temporary staging path, `/var/tmp/libvirtex-image-load/`, loads and verifies
the expected digest in that target's local Podman image store, then removes the
staged archive. The roles retain the previous local image/digest and
configuration for rollback and record the deployed digest in deployment
verification. Image cleanup must keep every image referenced by a deployable
environment or rollback record.

## Inventory and Variables

Inventory groups describe operational role, not scheduling state:

```yaml
ccm:
  hosts:
    bastion-01:
      ansible_host: 192.0.2.10
hypervisors:
  hosts:
    hv-01:
      ansible_host: 192.0.2.21
      libvirtex_hypervisor_id: hv-01
      libvirtex_allocatable_ram_mib: 49152
      libvirtex_allocatable_vcpus: 24
      libvirtex_capabilities: ["kvm", "x86_64"]
```

Store environment-wide, non-secret settings in `group_vars`: image digest,
CCM public URL, Erlang node-name domain, static libcluster seed list,
distribution-port range, heartbeat interval, and log level. Put host-specific
capacity, labels, immutable HSM ID, IPAM subnet ID/prefix, and libvirt socket
choice in `host_vars`.
The fixed distribution range is `9100..9199`; node names use the stable long
`ROLE-ID@FQDN` form. The `ccm` role renders deployment-time CCM configuration
from the Ansible `hypervisors` group and its `host_vars`; it does not call an
inventory endpoint. The `bootstrap_hypervisors` configuration contains the
immutable hypervisor ID, hostname/node name, capacity, labels/capabilities,
and IPAM subnet data that CCM needs for its authoritative host snapshot.
Ansible never writes directly to CCM's database.

Do not place database URLs, Erlang distribution cookies, passwords, private
keys, or IPAM tokens in plaintext inventory. The `cluster_pki` role creates and
rotates the private distribution CA and inventory-derived node leaf
certificates; it stores the CA private key and common distribution cookie in
`/etc/libvirtex/ansible/ENV/vault.yml`, an Ansible Vault-encrypted file on the
deployment controller. It is outside the checkout and must never be committed,
even as ciphertext. `pki-bootstrap.yml` generates
`/etc/libvirtex/ansible/ENV/ansible-vault-password` when absent and reuses it
on later runs. Set `libvirtex_vault_password_refresh: true` only to explicitly rekey
the vault and replace that password; it defaults to `false`. Both files are
owned by `root` and mode `0400`. Invoke normal playbooks with
`--vault-password-file /etc/libvirtex/ansible/ENV/ansible-vault-password`. The role
creates each leaf private key on its target and installs only required per-node
material for a read-only `/run/secrets/libvirtex/` container mount. Mark all
tasks handling private material `no_log: true`.

## Container Deployment Boundary

There is intentionally no `common` or host-configuration role. The `postgres`,
`ccm`, and `hsm` roles may create their container, systemd unit, and
application-owned configuration/state directories only. The separate
`cluster_pki` role may manage only Libvirtex distribution certificate material
in its application-owned secret directory; it must not manage general host
certificates. No role may change packages, users, libvirt, or network/firewall
rules. A failed host prerequisite should cause a clear deployment failure for
the infrastructure administrator to resolve.

## PostgreSQL Role

The `postgres` role runs first on the bastion. It creates a dedicated named or
explicit local Podman volume, mounts it at PostgreSQL's data directory, and
deploys a pinned PostgreSQL image with a systemd-managed Podman unit. The
volume is never removed by normal update, rollback, or teardown playbooks.

Publish PostgreSQL only on the bastion loopback interface so host-networked CCM
can connect while no hypervisor can reach it. Render the database name and
least-privilege CCM credentials from encrypted Ansible variables or externally
provided secret files; use `no_log: true` for these tasks. Run a local database
readiness probe before allowing CCM deployment. Backup scheduling and restore
testing must be explicit Ansible operational tasks targeting the persistent
volume; they must never depend on container-layer persistence.

## CCM Role

The `ccm` role deploys a pinned CCM image, configuration and `cluster_pki`
secret mounts, and a systemd-managed Podman unit on the bastion. CCM
application state belongs in the Ansible-managed PostgreSQL container, not the
CCM filesystem; the CCM container may be replaced safely without losing
operations or inventory. Configure the loopback-only database endpoint, IPAM
adapter settings, public base URL, operator authentication, static libcluster
seed list, CCM node name, fixed distribution-port range, and distribution-cookie
file.

The role renders the Ansible `hypervisors` group into CCM's
`bootstrap_hypervisors` runtime configuration during deployment. At startup,
CCM validates that configuration and transactionally replaces its prior
`Hypervisor` inventory snapshot with the configured records. Inventory changes
therefore go through the Ansible source inventory and a CCM deployment/restart;
they do not use an HTTP endpoint, an inventory-file mount, or direct database
writes.

Mount a persistent Mnesia data directory for CCM. It holds its `disc_copies` of
the shared request, offer, placement, VM-record, and hypervisor-report tables;
it is distinct from PostgreSQL's database volume.

Run CCM with `--network host` so its distributed Erlang node is directly
reachable by HSMs. Keep the container unprivileged where host policy permits,
drop unnecessary capabilities, and mount configuration/secrets read-only.
Database migrations are a distinct, serialized CCM release action, performed
only after the infrastructure administrator has backed up the database. A CCM
health probe must verify the application, database, cluster membership, and
required IPAM-adapter configuration before deployment is declared healthy.

## HSM Role

The `hsm` role must:

1. Deploy a pinned HSM image and render configuration containing the immutable
   hypervisor ID, CCM endpoint, resource limits, labels, state directory, and
   libvirt-socket path.
2. Mount the distribution cookie from the configured secret backend and the
   `cluster_pki`-issued TLS private key, certificate, CA bundle, and TLS
   distribution-options file read-only;
   configure a unique HSM node name and the same fixed distribution-port range
   as CCM.
3. Create a Podman container with `--network host`, a persistent HSM state
   volume containing its Mnesia data and local reservation ledger, the minimal
   libvirt socket bind mount, `--read-only` where supported, dropped
   capabilities, and a systemd restart policy.
4. Start the service and wait for readiness, then verify that its node joined
   the libcluster topology and that CCM reports the same hypervisor ID healthy.

Host networking is required by the stated design, but it does not justify broad
privilege. Avoid `--privileged`, host PID namespaces, arbitrary host mounts, or
IPAM credentials in HSM. Restrict outbound network policy to CCM, required
image registries, and approved monitoring endpoints. The HSM's persistent
state must survive container recreation so reservation recovery can reconcile
after restart.

For Local CoreDNS management, the HSM role performs the one-time, idempotent
marker/import insertion described in
[ADR 0004](../adr/0004-coredns-local-manager-contract.md), then mounts only
`/etc/coredns/conf.d/libvirtex/` and `/etc/coredns/Corefile.hosts` read-write
into the HSM container. It must not mount the base Corefile read-write. The
role deploys the no-argument, root-owned `libvirtex-coredns-reload` helper and
its narrowly scoped sudoers entry, which only delivers `SIGUSR1` to
`coredns.service`. CoreDNS itself—including its binary, service unit, base
configuration, and DNS-zone policy—remains installed and operated by the
infrastructure administrator. The role must not grant broader CoreDNS or host
management access.

## Erlang Cluster Formation

All CCM/HSM containers use `libcluster` with a static, inventory-derived
topology in the first release. Ansible renders each container's stable long
node name, seed list, and `9100..9199` distribution-port range. The
`cluster_pki` role creates the private, environment-scoped CA through the
explicit bootstrap playbook, issues leaf certificates from inventory identities,
and mounts the resulting per-node TLS material. Nodes use `inet_tls`, mutual
certificate verification, and TLS 1.3 as defined in
[ADR 0005](adr/0005-erlang-tls-distribution.md). CCM and HSM must use host
networking so the node names resolve and distribution connections are directly
reachable on the flat network.

The environment-scoped distribution cookie authenticates Erlang nodes only; it
does not encrypt traffic and is not an application credential. Ansible does
not open ports or configure DNS. `pki-renew.yml` renews eligible leaves and
uses the documented serial restart procedure; `pki-ca-rotate.yml` uses the
dual-trust rotation procedure. On rejoin, HSM synchronizes reservations and
observed capacity with CCM before making offers.

## Playbooks and Safe Rollout

`site.yml` applies `cluster_pki`, `postgres`, CCM, and HSM roles in dependency
order. PKI material and PostgreSQL must pass readiness before CCM deployment.
Prefer these explicit operational entry points:

- `pki-bootstrap.yml`: explicitly initialize the environment's cluster CA once
  in the encrypted control-plane secret backend, then issue the first inventory
  leaf certificates. It fails if a CA already exists.
- `pki-renew.yml`: renew in-window leaf certificates and apply the serial
  restart/rejoin checks.
- `pki-ca-rotate.yml`: perform the explicit dual-trust CA rotation procedure.

- `postgres.yml`: deploy or upgrade PostgreSQL, retain its data volume, and
  verify local readiness before CCM is changed.
- `ccm.yml`: deploy or upgrade CCM, run the separately authorized serialized
  migration action, and validate the API and cluster before touching agents.
- `hsm.yml --limit hv-01`: bootstrap or upgrade a selected HSM. Use
  `serial: 1` initially; later use a conservative batch size with capacity
  headroom.
- `drain_hsm.yml --limit hv-01`: call CCM to mark the host draining, wait until
  it has no managed VMs/reservations, then stop or upgrade HSM. It must not
  force-stop guests.
- `verify.yml`: assert CCM health, libcluster membership, fresh heartbeats, and
  reservation/reconciliation status for every targeted host.

Before HSM upgrade, drain it through CCM. After restart, wait for registration
and reconciliation completion before clearing drain. Roll back by restoring the
previous pinned image digest and configuration, then repeat verification; do
not delete the HSM state volume as part of rollback.

## Provisioning New Hypervisors

The optional `libvirtex_provisioner` creates the underlying machine through a
provider-specific adapter. Once the provider returns an address, it must add
the host to the selected Ansible inventory source with its immutable ID,
capacity, and labels, then invoke the HSM bootstrap playbook. Treat host
creation and configuration as separate durable CCM operations with retry and
audit records. CCM enables the host for placement only after `verify.yml`
observes a trusted, healthy agent. Failed bootstrap leaves the host disabled;
the cleanup policy should be explicit rather than automatically destroying a
machine that might contain diagnostic state.

## Verification and Acceptance

For a new environment, validate: CCM HTTPS and database health; HSM libcluster
membership; HSM visibility of the local libvirt connection; correct allocatable
RAM/vCPU values in CCM; and a create/delete test VM using a test network/IPAM
allocation. Re-run the HSM role to prove idempotency, restart its container to
prove reservation recovery and cluster rejoin, and simulate an unreachable HSM
to confirm CCM excludes it from new placement. Record the image digests,
Ansible revision, inventory revision, and verification result in the deployment
audit.
