# Libvirtex

Libvirtex is an Elixir umbrella project for a lightweight distributed scheduler
of libvirt virtual machines. A central Command Control service accepts operator
requests and selects capacity; a scheduler agent on each hypervisor owns local
resource reservations and VM reconciliation. An IPAM integration reserves and
releases VM addresses as part of provisioning.
VM roles (`master`, `worker`, and `infra`) support workload affinity and
anti-affinity placement rules.

## Planned components

- **`command_control_module`** — central Phoenix web/API service in a Podman
  container on the bastion; owns inventory, desired VM state, placement
  coordination, and operations control.
- **`hypervisor_scheduler_module`** — one host-networked Podman container per
  hypervisor; supervises one VM Agent per managed VM, watches libvirt, and
  enforces local RAM/vCPU reservations.
- **`libvirtex_core`** — shared domain types, behaviour contracts, validation,
  and protocol messages. It must not own runtime state.
- **`libvirtex_cluster`** — libcluster/Mnesia-based cluster formation and
  distributed scheduling registry.
- **`libvirtex_ipam`** — IPAM behaviour plus provider adapters; address leases
  are tied to VM lifecycle and compensated on failed provisioning.
- **`libvirtex_provisioner`** — optional hypervisor-instantiation behaviour and
  adapters for environments that can grow beyond static inventory.

See [the system design and delivery plan](docs/system-design.md) for component
boundaries, workflows, failure handling, and phased implementation.
The [project development plan](docs/project-plan.md) provides the detailed,
checkable implementation roadmap.
The [IPAM provider and fallback-election plan](docs/ipam-provider-and-fallback-election.md)
defines the provider boundary and how CCM retries placement on a different HSM
when an elected subnet is exhausted.
Deployment roles, inventory layout, secret handling, and rollout checks are
defined in [the Ansible provisioning design](docs/ansible-provisioning.md).

## Development validation

Use the Erlang 29.1.1 and Elixir 1.20.4-otp-29 versions pinned in
`.tool-versions`. Run the complete local quality gate with:

```sh
mix quality
```

It checks formatting, compiles with all warnings treated as errors, and runs
the test suite with the required 80% coverage threshold.

## Local PostgreSQL

Start the development database with Podman:

```sh
make postgres-up
```

This requires Podman and its native `podman-compose` provider. The Makefile
selects that provider through `podman compose`.

It starts the PostgreSQL service defined in `compose.yaml` on
`127.0.0.1:54329`, with persistent data in the `libvirtex-postgres-data` Podman
volume. The default development connection URL is:

```text
postgresql://libvirtex:libvirtex_dev_password@127.0.0.1:54329/libvirtex_dev
```

Use `make postgres-status`, `make postgres-logs`, and `make postgres-psql` to
inspect it. `make postgres-down` stops the container without deleting data.
`make postgres-destroy CONFIRM=1` removes both the container and its local
volume. Override any `POSTGRES_*` Make variable when starting the service to
use different local settings.

