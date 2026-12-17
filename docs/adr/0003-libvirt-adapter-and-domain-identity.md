# ADR 0003 Libvirt Adapter and Domain Identity

## Status

Accepted 2026-12-16.

## Context

Each HSM must observe and reconcile its local KVM/libvirt domains while
preserving a durable association between a Libvirtex VM request and the
libvirt domain. The adapter must work through the narrow socket mount already
allowed to the HSM container, survive libvirtd restarts, and prevent a delayed
command from operating on a replacement domain.

## Decision

The initial adapter invokes the supported local `virsh` interface against
`qemu:///system`. `hypervisor_scheduler_module` calls it with `System.cmd/3`
or an equivalent argv-based port wrapper; it never builds a shell command from
request data. The HSM container receives only the required libvirt socket
mount, normally `/var/run/libvirt/libvirt-sock`, and its dedicated service
account must have the host-provided permission to use that socket. Remote
libvirt TCP/TLS transport is out of scope for the first release.

Use stable `virsh` subcommands and machine-readable output where available:
`dominfo`, `domstate`, `domuuid`, `list --all`, `dumpxml`, `define`, `start`,
`shutdown`, `destroy`, `undefine`, and `metadata`. The future adapter exposes
an Elixir behaviour so tests use a fake implementation and no application code
depends directly on command-line output. Adding a native binding later remains
possible behind that behaviour, but is not a prerequisite for implementation.

Every Libvirtex-managed domain contains one private metadata element:

```xml
<libvirtex:identity xmlns:libvirtex="https://libvirtex.dev/xmlns/domain/1" version="1">
  <libvirtex:vm-request-id>UUID</libvirtex:vm-request-id>
  <libvirtex:placement-generation>7</libvirtex:placement-generation>
</libvirtex:identity>
```

The element is part of the persistent domain XML at definition time. The
adapter reads and writes it through `virsh metadata` using the namespace URI
`https://libvirtex.dev/xmlns/domain/1` and the key `identity`; for a running
domain, reconciliation updates both live and persistent definitions. The VM
request ID and placement generation are the only machine identity fields.
Credentials, IPAM references, IP addresses, user data, and mutable workflow
state do not belong in domain metadata.

Before a mutating command, the adapter reads the domain identity. A missing
domain is acceptable for idempotent deletion and triggers definition during an
ensure operation. A present domain whose request ID or generation differs from
the requested identity is a terminal `:conflict`: the adapter must not start,
stop, redefine, or delete it. Domains with no Libvirtex identity are reported
as unmanaged and do not consume scheduler reservations.

Commands have a finite per-call timeout and execute under a durable CCM/HSM
operation idempotency key. Socket connection failures, libvirtd restarts, and
timeouts are retryable with bounded exponential backoff and jitter. Invalid
domain XML/configuration is `:validation`; permission failures are
`:authentication`; an identity mismatch is `:conflict`; and other libvirt
errors are `:provider` unless a more specific classification applies. After an
ambiguous timeout, the HSM reconciles domain existence, state, and metadata
before retrying; it never blindly repeats a destructive command. Retry limits
and command outcomes are recorded in the operation/audit trail.

## Consequences

Phase 2 implements the adapter behaviour, its `virsh` implementation, command
runner, and fake. HSM deployment mounts the configured socket path and supplies
the `qemu:///system` connection URI; no broad host mount or privileged
container is required. The domain identity format is versioned so later
metadata additions require an explicit version change and compatibility plan.
