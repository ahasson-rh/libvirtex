# IPAM Provider and Fallback Election Plan

## Goal

When IPAM cannot allocate an address from an elected HSM's subnet because the
range is exhausted, CCM must select another eligible HSM on a different subnet
without duplicating a VM, leaking an address, or holding capacity indefinitely.
CCM remains the sole authority that elects an offer.

## Module boundary

Implement IPAM as the independent umbrella application
`apps/libvirtex_ipam`. It depends on `libvirtex_core` and owns the configured
provider adapters, provider-specific dependencies, and runtime provider
configuration. A configured facade selects and delegates to the active adapter.

The module must not make placement decisions, create VMs, persist CCM workflow
state, or receive provider credentials on an HSM. CCM is the only consumer of
the adapter during VM lifecycle orchestration. It persists `IPLease`,
`IPAMAttempt`, retries, and compensating operations; the IPAM module returns
provider results only.

`LibvirtexCore.Behaviours.IPAM` is the shared, stable provider contract:

- `reserve/1` accepts a VM request ID, elected hypervisor ID, subnet ID, and
  stable idempotency key, and returns an `IPLease`.
- `confirm/1` verifies a provider lease after provisioning or recovery.
- `release/1` idempotently returns a provider lease to the address pool.
- `lookup/1` retrieves a lease by its provider reference for reconciliation.

Adapters return `LibvirtexCore.Error` values and must classify true pool
exhaustion as `:subnet_exhausted`, distinctly from retryable `:unavailable`,
`:timeout`, and `:provider` failures. Authentication and validation failures
are terminal. `IPLease.provider_ref` is the only provider identifier
stored in Libvirtex records; provider credentials are runtime secrets and are
never persisted or sent to an HSM.

## Static-network layout reservations

Extend the `reserve/1` request map, without adding a new IPAM operation, with
an optional requested address and reservation purpose (`:vm` or
`:layout_plan`). Static VM layout plans use `reservation_purpose: :layout_plan`.
After deterministic host/subnet selection, CCM may supply a requested address
or let IPAM choose one, then persists the returned provider reference and
address as a `PlanAddressReservation`. The reservation remains held for the
lifetime of the retained plan; it is confirmed for the planned VM at deployment
and released only when the plan is explicitly deleted after its VM and DNS
record are absent.

An adapter must honor an accepted requested address exactly. If that address is
unavailable, outside the selected subnet, or unsupported by the provider, it
returns a classified validation or conflict error; CCM must not silently choose
a different address for a static layout. Static plan creation compensates every
address reservation if any entry cannot be reserved. Inactive retained plans
therefore consume their static addresses by design, while dynamic-network plans
continue to allocate addresses only at deployment time.

## Phase 1 — Model and contracts

Add `ipam_subnet_id` to `Hypervisor`, `Placement`, and `IPLease`. Extend
`SchedulingRequest` with a generation, IPAM attempt count, excluded subnet IDs,
and a bounded fallback limit. Add `IPAMAttempt` with the elected HSM, subnet,
idempotency key, timestamp, and normalized outcome:
`allocated`, `subnet_exhausted`, `transient`, `authentication`, or `validation`.

Keep `LibvirtexCore.Behaviours.IPAM` as the sole provider interface; do not add
an `allocate/3` interface. `reserve/1` is the idempotent allocation operation
and takes the elected subnet in its request map. Add a fake, subnet-aware
adapter with independently exhaustible subnets, then define contract tests that
every real adapter must pass for `reserve/1`, `confirm/1`, `release/1`, and
`lookup/1`, including error classification and idempotency. Add static-network
contract cases for exact requested-address allocation, plan-address retention,
and release only after plan deletion.

Implement the first production provider as the in-repository `libvirtex_ipam`
umbrella application selected in [ADR 0002](adr/0002-in-repository-ipam-provider.md).
Keep its public contract isolated from CCM and HSM details so it can later move
to a separately versioned package without changing placement orchestration.

## Phase 2 — Election state machine

Implement Mnesia transactions for `open -> elected -> awaiting_ipam` and the
fallback transition. On `subnet_exhausted`, write the attempt record, release
the elected reservation through a durable `release_pending` operation, and add
its subnet to the generation exclusion set. Only after the HSM confirms release
may CCM return the request to election; never make an external HSM call inside
the Mnesia transaction.

Keep unexpired losing offers held until IPAM succeeds. CCM chooses the next
offer whose HSM subnet is not excluded; it must never self-elect a different
HSM. If no valid held offer remains, publish a fresh generation carrying the
exclusions and collect new offers. Release every hold when the request reaches
`provisioning` or a terminal state.

## Phase 3 — Workflow and recovery

Wire fallback into the CCM operation worker. Reserve addresses idempotently by
request generation and selected subnet. On crash or restart, replay the Mnesia
request and operation records: if a lease exists, continue with that placement;
if an exhaustion attempt is recorded, resume only eligible fallback election;
if the reserve outcome is unknown, retry `reserve/1` with the same idempotency
key and use `lookup/1` when a provider reference has been recorded.

Apply bounded exponential backoff to `transient` outcomes. Fail immediately on
authentication or validation outcomes, and fail as `failed_ipam_capacity`
after the configured fallback limit or after all eligible subnets are exhausted.
Emit an audit event for every election, release, attempt, and final outcome.

## Phase 4 — Tests and observability

Cover the following with the fake adapter and every adapter's contract suite:

- Two offers on different subnets; first election exhausts and CCM elects the
  second HSM.
- Several HSMs on one exhausted subnet; CCM skips all of them for that
  generation.
- A fallback offer that violates a hard role-based affinity or anti-affinity
  rule is skipped even when its subnet has free addresses.
- All eligible subnets exhausted; all reservations are released and no VM is
  created.
- IPAM success after fallback; exactly one lease, placement, VM Agent, and
  libvirt domain exist.
- CCM restart between IPAM failure, reservation release, and re-election.
- Duplicate IPAM callbacks and delayed HSM replies; no duplicate lease or VM.
- Repeated `reserve/1` calls with the same idempotency key return the same
  lease, and repeated `release/1` calls are safe.
- Provider responses map to the correct retryable, terminal, and
  `subnet_exhausted` error categories.

Expose counters for allocation attempts, exhausted subnets, fallback elections,
fallback success/failure, reservation-release latency, and requests exhausted
by subnet. Include request ID, generation, HSM ID, subnet ID, and IPAM outcome
in structured logs.

## Rollout

Ship schema/read support first, then enable fallback behind a CCM feature flag.
Start with a low attempt limit and one test subnet in staging. Promote after
metrics confirm no stranded reservations or leaked leases. Keep the flag as an
emergency disable switch; disabled mode preserves the prior behavior of failing
cleanly after the first classified subnet-exhaustion response.
