# ADR 0002 In Repository IPAM Provider

## Status

Accepted 2026-12-16.

## Context

Libvirtex needs subnet-aware allocation, exact-address reservations for static
layout plans, and safe retry after an uncertain provider outcome. Selecting an
external IPAM product now would make the control-plane protocol depend on a
vendor API before the required allocation semantics and contract suite exist.

## Decision

The first production provider will be `libvirtex_ipam`: an Elixir umbrella
application developed in this repository. `command_control_module` will depend
on it as an umbrella dependency, and CCM alone will call it. HSMs receive a
confirmed address in `EnsureVM`; they never receive IPAM credentials or invoke
the provider.

`libvirtex_ipam` implements the stable
`LibvirtexCore.Behaviours.IPAM` contract. Its public surface is limited to
`reserve/1`, `confirm/1`, `release/1`, and `lookup/1`; it does not make
placement decisions, create VMs, publish DNS records, or persist CCM workflow
state. `IPLease` and `IPAMAttempt` remain CCM-owned durable records.

The Phase 1 `reserve/1` request extension adds optional `requested_address` and
`reservation_purpose` (`:vm` or `:layout_plan`). For a requested address,
`libvirtex_ipam` validates that the address is inside the selected subnet and
is available, then reserves that exact address. It never substitutes another
address. A requested address that is outside the subnet or malformed returns
`:validation`; an unavailable address returns `:conflict`; an unsupported
address family or reservation mode returns `:validation` until explicitly
supported. Dynamic reservations may select any free address in the elected
subnet according to the allocator's documented policy.

The caller supplies a stable, generation-scoped `idempotency_key` on every
`reserve/1` request. Repeating a request with the same key and materially
identical allocation inputs returns the original lease. Reusing a key with
different request, subnet, address, or purpose inputs returns `:conflict`.
`release/1` is idempotent: releasing an already released lease succeeds, while
an unknown provider reference returns `:not_found`. After an ambiguous timeout,
CCM retries with the same key and uses `lookup/1` when a provider reference is
known.

Provider failures use `LibvirtexCore.Error`: no free address in the elected
subnet is `:subnet_exhausted`; invalid input is `:validation`; an incompatible
existing allocation or idempotency-key reuse is `:conflict`; unavailable
backing storage or service is `:unavailable`; elapsed request deadlines are
`:timeout`; credential failures are `:authentication`; and unclassified
provider faults are `:provider`. Only the retryable categories defined by
`LibvirtexCore.Error` are retried. CCM triggers alternate-subnet election only
for `:subnet_exhausted`.

`libvirtex_ipam` will use `net_address` for IPv4 and IPv6 parsing,
canonicalization, prefix/range operations, and subnet-containment validation.
It stores canonical address, network, and prefix values in its durable
allocation records rather than persisting a library-specific in-memory
representation. A radix tree is not part of the initial allocator: it cannot
provide transactional allocation or durable idempotency. If a future inventory
requires longest-prefix matching across many overlapping or routed networks,
add `iptrie` as an internal, rebuildable read-only lookup index. Do not depend
on raw `radix`; `iptrie` already supplies the IP-specific prefix abstraction.

The application is designed as an extraction candidate. Its public modules use
the `LibvirtexIPAM` namespace, its only Libvirtex dependency is
`libvirtex_core`, and its contract tests exercise only the behaviour and domain
records. It must not depend on `command_control_module` internals. Once the API
and allocator semantics have stabilized, it can move to a separately versioned
package; CCM will then replace its umbrella dependency with that package
without changing its provider contract.

## Consequences

Phase 5 creates `apps/libvirtex_ipam`, its allocator implementation, and the
provider contract suite. The application will be added as an in-umbrella
dependency of `command_control_module` when that application is created. The
current P0 decision does not add a provider dependency to `libvirtex_core` or
implement allocation before the Phase 1 request-contract work is complete. The
future `libvirtex_ipam` application adds `net_address` as its IP/subnet
dependency; a trie remains deferred until a concrete longest-prefix lookup
requirement exists.
