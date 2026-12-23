# Libvirtex Project Development Plan

This is the implementation checklist for Libvirtex. It converts the system
design into dependency-ordered work that can be checked off as the umbrella
applications, workflows, and deployment automation are delivered.

The plan assumes a single administrator-managed environment, a fixed inventory
of hypervisors, PostgreSQL for CCM-owned durable state, and Mnesia only for the
distributed scheduling registry. It does not add live migration, distributed
storage, automatic recovery placement after host loss, or multi-region
coordination.

## How to Use This Plan

- `[ ]` not started
- `[~]` in progress; add a short note with the relevant issue or pull request
- `[x]` complete and validated by the listed exit criteria
- `[!]` blocked; record the blocker and its owner below the task

Do not mark a phase complete merely because its code compiles. Complete its
exit criteria, run its required validation, and link the resulting issue or
pull request in the task before checking it off. When scope changes, update the
affected task and its dependency rather than silently moving work to a later
phase.

## Test Coverage Policy

Maintain at least 80% line coverage for the executable code in every umbrella
application and for the umbrella overall. CI must run the configured coverage
command and fail when either threshold falls below 80%. The coverage report must
be available with the build output.

Generated code and a deliberately untestable integration boundary may be
excluded only through a documented, reviewed configuration entry that names the
module and explains the reason. An exclusion must not hide application workflow
logic, state transitions, validation, provider response mapping, or error
handling. Each feature still requires normal, failure, recovery, and regression
tests; meeting the percentage is not by itself an acceptance criterion.

### Source Design Documents

- [System design and delivery plan](system-design.md)
- [High-level design](hld.md)
- [IPAM provider and fallback-election plan](ipam-provider-and-fallback-election.md)
- [Ansible provisioning design](ansible-provisioning.md)
- [PostgreSQL persistence conventions ADR](adr/0001-postgresql-persistence-conventions.md)
- [In-repository IPAM provider ADR](adr/0002-in-repository-ipam-provider.md)
- [Libvirt adapter and domain identity ADR](adr/0003-libvirt-adapter-and-domain-identity.md)
- [CoreDNS local manager contract ADR](adr/0004-coredns-local-manager-contract.md)

## Current Baseline

- [x] `libvirtex_core` exists as an umbrella application with shared domain
  structs, lifecycle validation, error taxonomy, provider behaviours, and
  ExUnit tests.
- [x] Root Mix umbrella configuration and formatting configuration exist.
- [x] No CCM, HSM, cluster, IPAM, DNS, provisioner, PostgreSQL schema, or
  Ansible implementation is present yet. Validated 2026-12-16: only
  `libvirtex_core` exists; `mix format --check-formatted`,
  `mix compile --warnings-as-errors`, and `mix test` passed (8 tests).

## Phase 0 — Project Foundation and Decisions

**Goal:** establish implementation conventions and resolve choices that affect
every application.

- [x] P0.1 Confirm the supported Erlang/Elixir versions from `.tool-versions`
  in CI and local developer setup. CI pins Erlang 29.1.1 and Elixir
  1.20.4-otp-29; `.tool-versions` and the README define the local requirement.
- [x] P0.2 Configure the built-in `mix test --cover` gate with an 80% threshold
  for every umbrella application and the umbrella overall. The report is
  retained in the build output.
- [x] P0.3 Add CI jobs for `mix format --check-formatted`,
  `mix compile --warnings-as-errors`, `mix test`, and the coverage gate across
  the umbrella. Run the same compiler command during local validation; any
  compiler warning, including a verified type violation, fails the build. CI
  runs `mix test --cover`; `mix quality` provides the corresponding local gate.
- [ ] P0.4 Periodically review compiler type warnings and type-inference
  performance as the core types and public APIs evolve. Do not add Dialyzer or
  PLT/cache work to the delivery roadmap.
- [x] P0.5 Decide and record the PostgreSQL access layer, migration tool, and
  naming conventions for schemas, migrations, and IDs in
  [ADR 0001](adr/0001-postgresql-persistence-conventions.md). A local
  PostgreSQL 17 Podman development service is available through
  `make postgres-up`.
- [x] P0.6 Decide and record the initial IPAM provider, its exact-address
  reservation capabilities, idempotency mechanism, and error mapping in
  [ADR 0002](adr/0002-in-repository-ipam-provider.md). The provider will be
  implemented as the `libvirtex_ipam` umbrella application and later extracted
  into a separately versioned package when its API is stable.
- [x] P0.7 Decide and record the libvirt connection library/API, domain
  metadata format, and connection/retry policy in
  [ADR 0003](adr/0003-libvirt-adapter-and-domain-identity.md). The initial
  adapter uses argv-based local `virsh` commands against `qemu:///system`.
- [x] P0.8 Decide and record the CoreDNS validation/reload command, managed
  `Corefile` block marker, `Corefile.hosts` path, and DNS TTL policy in
  [ADR 0004](adr/0004-coredns-local-manager-contract.md). Managed records use
  `/etc/coredns/Corefile.hosts` and a 60-second TTL.
- [x] P0.9 Define the TLS distribution, node naming, port-range, secret
  mounting, and certificate rotation approach for CCM and HSM nodes in
  [ADR 0005](adr/0005-erlang-tls-distribution.md). The environment-scoped
  Erlang distribution cookie is configuration supplied at runtime and is used
  only to authenticate nodes. Ansible creates the dedicated private cluster CA
  and inventory-derived leaf certificates; its later `cluster_pki` role owns
  issuance and rotation. The initial control-plane secret backend is the
  environment's Ansible Vault-encrypted file outside the repository; its
  password is Ansible-generated on bootstrap and reused unless an explicit
  refresh variable authorizes rekeying.
- [x] P0.10 Create an ADR or equivalent decision record for every P0 decision.
  [ADR 0006](adr/0006-development-toolchain-and-quality-gates.md) records the
  P0.1--P0.4 toolchain, quality-gate, and type-diagnostic decisions; ADRs
  0001--0005 record P0.5--P0.9. P0.4 remains an ongoing review activity.

**Exit criteria:** a new developer can run the quality checks and see an 80% or
higher coverage result; all external integration choices have a recorded
contract and development/test environment.

## Phase 1 — Core Contracts and Durable Data Model

**Goal:** make all applications share stable domain terms before implementing
distributed behaviour.

- [x] P1.1 Review `libvirtex_core` structs against the system design and add
  missing fields/types for hypervisors, offers, placements, leases, DNS
  records, operations, and topology claims.
- [x] P1.2 Add `Environment`, `VMLayoutPlan`, `VMLayoutEntry`,
  `PlanDeployment`, and `PlanAddressReservation` domain types and validation.
- [x] P1.3 Extend the IPAM `reserve/1` request contract design and tests for
  `requested_address` and `reservation_purpose` (`:vm` or `:layout_plan`),
  without introducing a second allocation API.
- [x] P1.4 Define explicit lifecycle/state-transition functions for VM
  requests, operations, DNS records, plan deployments, and plan-address
  reservations.
- [x] P1.5 Define a shared error taxonomy and retry policy. Preserve the
  distinction between `:subnet_exhausted`, transient provider errors,
  authentication, validation, conflict, and unknown outcomes.
- [x] P1.6 Add ExUnit tests for valid transitions, invalid transitions,
  idempotency keys, and error classification.
- [x] P1.7 Create the CCM PostgreSQL schema and migrations for inventory
  snapshots, operator/audit records, VM workflows, IP leases, DNS records,
  environments, immutable plans, plan entries, plan deployments, and plan
  address reservations.
- [x] P1.8 Add database constraints: unique stable IDs, one active deployment
  per environment, immutable plan/version data, foreign-key safety, and
  constraints that prevent deleting a plan with active deployment work.
- [x] P1.9 Add database repository tests, including migration-up and fresh
  database setup tests. Run `make database-test` after `make postgres-up`.
- [ ] P1.10 Extend repository tests to exercise the concrete Ecto persistence
  boundaries used by implemented workflows, including operation and placement
  upserts, lease-reference updates, incomplete-operation scans, and recovery
  queries. Use PostgreSQL-backed tests; do not count generated schema structs
  as independently executable workflow code.

**Exit criteria:** the core contract tests and database tests demonstrate that
invalid state cannot be persisted and that plans, active deployments, leases,
and DNS records have clear durable ownership.

## Phase 2 — Hypervisor Scheduler and Local VM Control

**Goal:** deliver safe host-local admission and VM reconciliation before
central scheduling depends on it.

- [x] P2.1 Create `apps/hypervisor_scheduler_module` as a supervised umbrella
  application.
- [x] P2.2 Implement HSM startup configuration validation: immutable host ID,
  capacity, labels/capabilities, IPAM subnet, libvirt socket, state directory,
  CCM endpoint, and node identity.
- [x] P2.3 Implement a durable local reservation ledger with atomic hold,
  commit, release, expiry, and restart recovery.
- [x] P2.4 Implement local admission checks against configured capacity,
  observed libvirt use, committed reservations, provisional reservations, and
  later topology claims.
- [x] P2.5 Define idempotent HSM commands: register, offer, commit reservation,
  release reservation, ensure VM, delete VM, and reconcile VM.
- [x] P2.6 Implement an HSM `DynamicSupervisor` and one VM Agent per managed
  VM. Ensure a restart reconstructs agents from durable state without creating
  duplicate domains.
- [x] P2.7 Implement the libvirt adapter/observer and persist/report observed
  VM state. Ensure unmanaged domains are reported but do not consume scheduler
  reservations.
- [x] P2.8 Store Libvirtex VM ID and placement generation in libvirt domain
  metadata and reject commands for a mismatched generation.
- [x] P2.9 Implement periodic heartbeats and immediate reports for reservation,
  agent, and observed-resource changes.
- [x] P2.10 Add unit and integration tests for concurrent admission, hold
  expiry, duplicate commands, HSM restart, VM Agent restart, and reconciliation
  drift.
- [ ] P2.11 Add focused coverage tests for the remaining local-control
  boundaries: `OfferAgent` offer publication/rejection/expiry behaviour,
  `VirshAdapter` command, timeout, and non-zero-exit mapping, and application
  startup with configured optional children. Preserve command execution behind
  the adapter boundary; tests must not require a live libvirt daemon.

**Exit criteria:** a test hypervisor never overcommits configured RAM/vCPUs,
recovers reservations after restart, and reconciles a managed VM exactly once.

## Phase 3 — Cluster Formation and Shared Scheduling Registry

**Goal:** connect CCM and HSM nodes safely and implement the shared, transient
scheduler registry.

- [x] P3.1 Create `apps/libvirtex_cluster` as a supervised umbrella
  application.
- [x] P3.2 Implement inventory-derived `libcluster` topology, stable long node
  names, TLS distribution configuration, and bounded distribution-port range.
- [x] P3.3 Define the Mnesia schema/tables for scheduling requests, offers,
  placements, VM records, topology claims, and hypervisor reports.
- [x] P3.4 Configure persistent `disc_copies`, bootstrap, rejoin, and recovery
  semantics for CCM and HSM Mnesia directories.
- [x] P3.5 Provide a small shared-registry API for publish, watch, offer,
  elect, placement, and report operations. Do not expose raw Mnesia tables to
  application callers.
- [x] P3.6 Implement authenticated HSM registration and initial full
  reconciliation. Do not make a node schedulable merely because it joined the
  Erlang cluster.
- [x] P3.7 Stop new offers when an HSM cannot reach the registry/election
  authority; continue local reconciliation for already committed VMs.
- [x] P3.8 Test duplicate/delayed messages, node restart, rejoin, partition,
  stale report, and lost-local-copy cases.

**Exit criteria:** CCM and at least two HSMs form and re-form a cluster, retain
the expected registry state, and safely exclude nodes that cannot participate
in election.

## Phase 4 — CCM API, Inventory, and Basic Scheduling Workflow

**Goal:** implement the central control plane and the end-to-end placement
protocol using a fake IPAM adapter.

- [x] P4.1 Create `apps/command_control_module` as a supervised umbrella
  application with Phoenix/API foundations and PostgreSQL access.
- [x] P4.2 Implement bootstrap-hypervisor configuration validation and
  transactional replacement of prior inventory entries. Ansible renders this
  configuration from its `hypervisors` group during CCM deployment; CCM does
  not fetch or mount an inventory file.
- [x] P4.3 Implement HSM registration matching, health state, enable/disable,
  drain state, and fleet reporting.
- [x] P4.4 Implement idempotent VM request create/read/delete APIs and durable
  operation/audit records.
- [x] P4.5 Publish a validated request generation to the shared registry and
  collect eligible HSM offers until deadline.
- [x] P4.6 Implement the sole CCM election transaction and deterministic score
  ordering. Commit exactly one offer.
- [x] P4.7 Implement durable workflow transitions for reservation commit,
  address reservation, VM ensure, confirmation, failure compensation, and
  deletion.
- [x] P4.8 Implement restart recovery for every workflow handoff; always use
  persisted idempotency keys before repeating an external call.
- [x] P4.9 Add a fake subnet-aware IPAM adapter and use it for single-host and
  multi-host integration tests. `CommandControlModule.FakeIPAM` provides
  independently exhaustible in-memory subnets, exact-address reservations,
  idempotency, confirmation, release, and lease inspection; workflow tests
  cover both single-host and multi-host placement.
- [x] P4.10 Test simultaneous offers, one election winner, expired losing
  offers, failed provisioning compensation, delete idempotency, and CCM restart
  at every workflow step. Control-plane and workflow integration tests cover
  concurrent elections, expiry filtering, compensation, idempotent deletion,
  and restart replay at each external workflow boundary.
- [x] P4.11 Add Phoenix API boundary tests for VM create/read/delete, fleet
  state, health, validation/error JSON, and generated route dispatch. The
  fleet list/state routes and VM routes are exercised through the Endpoint
  without a network listener; actor attribution is passed to the audit
  boundary. Authentication and authorization are intentionally deferred to the
  production-control-plane phase in the system design.
- [x] P4.12 Add adapter and persistence integration tests for `HSMClient` and
  `WorkflowStore`: command request/reply and failure mapping, durable operation
  recording, placement/lease updates, and restart recovery from PostgreSQL.
- [x] P4.13 Re-run the per-application coverage gate after P1.10, P2.11, and
  P4.11--P4.12. Keep the 80% threshold; do not lower it or exclude executable
  API, workflow, adapter, or supervision code merely to satisfy the gate.
  Validated 2026-12-23: `mix quality` passed with every umbrella application
  above the 80% threshold.

**Exit criteria:** a VM can be created and deleted through the control API on a
test hypervisor, with one elected HSM and no leaked reservation or fake lease.

## Phase 5 — IPAM Integration and Subnet-Exhaustion Fallback

**Goal:** replace fake address handling with the provider boundary and safe
fallback election.

- [ ] P5.1 Create `apps/libvirtex_ipam` and a configured facade that selects
  an adapter without exposing provider credentials to HSMs.
- [ ] P5.2 Implement the fake adapter contract suite: reserve, confirm,
  release, lookup, idempotency, independently exhaustible subnets, and exact
  requested-address support.
- [ ] P5.3 Implement the selected production adapter with provider response
  mapping, request timeouts, idempotency, and least-privilege runtime secrets.
- [ ] P5.4 Persist `IPAMAttempt` records and classify outcomes consistently.
- [ ] P5.5 Implement `open -> elected -> awaiting_ipam` and the
  `release_pending` fallback transition without external calls inside Mnesia
  transactions.
- [ ] P5.6 On `:subnet_exhausted`, release the elected HSM reservation, exclude
  that subnet for the generation, and elect only an eligible offer on a
  different subnet.
- [ ] P5.7 Publish a fresh generation when no valid held offer remains; enforce
  the configured fallback/generation limit and release every hold on terminal
  outcome.
- [ ] P5.8 Implement unknown-outcome recovery via the same idempotency key and
  `lookup/1` when a provider reference exists.
- [ ] P5.9 Add metrics and structured logs for allocation attempts, exhausted
  subnets, fallback elections, fallback result, and release latency.
- [ ] P5.10 Run the fallback test matrix in the IPAM plan, including topology
  validity, CCM crash boundaries, delayed replies, and no duplicate VM/lease.

**Exit criteria:** a classified exhausted subnet moves placement to a valid
different subnet without leaking an address, reservation, VM, or topology
claim; transient errors retry without a different election.

## Phase 6 — CoreDNS Managers and DNS Lifecycle

**Goal:** provide a central authoritative DNS record set and safe local CoreDNS
serving on every hypervisor.

- [ ] P6.1 Create `apps/libvirtex_dns` with a CCM-supervised Central CoreDNS
  Manager and an HSM-supervised Local CoreDNS Manager implementation.
- [ ] P6.2 Add PostgreSQL migrations/repositories for authoritative DNS
  records, monotonically increasing record-set revisions, and local-manager
  acknowledgements.
- [ ] P6.3 Implement Central Manager startup: load PostgreSQL state before
  accepting requests, then push a full revisioned snapshot to every connected
  Local Manager.
- [ ] P6.4 Implement the idempotent CCM DNS-record intent boundary:
  `inject_vm_record/1` and `delete_vm_record/1`.
- [ ] P6.5 Add a permanent Local Manager child to the HSM supervision tree,
  separate from the VM Agent `DynamicSupervisor`.
- [ ] P6.6 Implement Local Manager startup: authenticate/register, wait for a
  Central-pushed full snapshot, apply it, acknowledge the revision, and report
  ready only after success.
- [ ] P6.7 Implement ordered Central-pushed deltas, reconnect with bounded
  backoff, and full-snapshot resync after Central or Local Manager restart.
- [ ] P6.8 Implement safe CoreDNS file management: preserve all administrator
  sections, render `Corefile.hosts` and the imported Libvirtex fragment,
  validate synthetic staged files, atomically install both, and reload CoreDNS.
- [ ] P6.9 Implement Central outage behaviour: Local Managers serve their last
  applied files, make no local record decisions, report unhealthy sync, and
  wait for a new Central push.
- [ ] P6.10 Gate DNS-dependent placement on completed Local Manager initial
  sync; allow existing VM reconciliation while sync is unhealthy.
- [ ] P6.11 Require central commit, required Local acknowledgements, and DNS
  TTL expiry before releasing a deleted VM address.
- [ ] P6.12 Test file drift repair, invalid CoreDNS config, reload failure,
  Local/ Central restart, partial acknowledgement, and deletion safety.

**Exit criteria:** a confirmed VM is published from PostgreSQL-backed Central
state to every required local CoreDNS instance; its address cannot be reused
until DNS deletion has propagated and the configured TTL has elapsed.

## Phase 7 — Environments, Immutable Layout Plans, and Static Networking

**Goal:** implement reproducible environment layouts that can be stored,
reloaded, switched, and deployed without silently changing host or static
network assignments.

- [ ] P7.1 Implement environment CRUD and PostgreSQL-backed immutable plan
  persistence, plan versioning, content hashes, inventory/planner snapshots,
  and plan-entry validation.
- [ ] P7.2 Implement deterministic initial-plan generation across the complete
  requested VM set using a stable VM order and HSM-ID tie-breaker.
- [ ] P7.3 Validate hard topology, resource, labels/capabilities, and selected
  subnet constraints before writing a generated plan.
- [ ] P7.4 Implement plan list/read/compare APIs and make deployment load the
  environment's selected stored plan by default. Require an explicit request
  to generate or replace a plan.
- [ ] P7.5 Implement dynamic-network plan entries, which use ordinary
  deployment-time IPAM allocation.
- [ ] P7.6 Implement static-network plan entries: exact requested or
  provider-assigned plan addresses, desired FQDNs, durable
  `PlanAddressReservation` records, compensation on partial plan creation,
  and no plan-only CoreDNS publication.
- [ ] P7.7 Retain static address reservations for inactive retained plans;
  surface reserved-address capacity in the UI/API and metrics.
- [ ] P7.8 Implement deployment preflight against current inventory and HSM
  health. Reject/degrade a plan whose selected host or static address is no
  longer valid; never elect an alternate HSM or substitute address.
- [ ] P7.9 Implement static-address deployment by confirming/promoting the
  existing plan reservation as the VM lease and publishing DNS only after VM
  confirmation.
- [ ] P7.10 Implement the single-active-plan invariant and serialized
  `PlanDeployment` ownership per environment.
- [ ] P7.11 Implement plan switching as explicit redeployment: retire old VMs
  using DNS-before-release, leave no plan active during the transition, then
  deploy and atomically activate the chosen plan.
- [ ] P7.12 Implement explicit rollback as redeployment of a stored plan, not
  implicit concurrent activation of two plans.
- [ ] P7.13 Implement environment deletion that tears down VMs while retaining
  plans by default. Support `delete_plans: true` only after teardown; release
  static plan-address reservations only after VM absence and DNS removal.
- [ ] P7.14 Test generation determinism, static address conflict, plan restart
  recovery, retained-plan address consumption, failed switch, explicit
  rollback, stale host rejection, and one-active-plan enforcement.

**Exit criteria:** an operator can create or load a stored plan, deploy exactly
that host/IP/FQDN layout, switch to another plan through controlled
redeployment, and delete an environment without losing retained plans unless
explicitly requested.

## Phase 8 — Production API, Security, and Operator Experience

**Goal:** make the control plane usable and secure for operators and automation.

- [ ] P8.1 Complete Phoenix REST endpoints for inventory, HSM health, VM
  requests, operations, environments, plans, deployments, IP leases, and DNS
  state.
- [ ] P8.2 Implement authentication, authorization, request idempotency, audit
  identity, and secure operator session/API-token management.
- [ ] P8.3 Build UI views for request lifecycle, placement rationale, host
  capacity, operations/retries, DNS/IPAM state, and environment plan history.
- [ ] P8.4 Show the selected plan, planned HSM, static/dynamic networking mode,
  desired FQDN, plan-address reservation state, and switch/deletion progress.
- [ ] P8.5 Add audit events for plan generation, activation, switch, rollback,
  retention, deletion, static address allocation/release, and manual operator
  interventions.
- [ ] P8.6 Add audit and authorization tests for every mutating API endpoint.

**Exit criteria:** an authorized operator can safely perform every supported
VM, DNS, IPAM, inventory, and plan workflow without direct database access.

## Phase 9 — Deployment Automation and Operational Readiness

**Goal:** deploy the complete system repeatably with the narrowest practical
host privileges.

- [ ] P9.1 Create `infra/ansible/` with pinned collections, inventories,
  playbooks, and `cluster_pki`, `postgres`, `ccm`, and `hsm` roles.
- [ ] P9.1a Implement `cluster_pki`: bootstrap one private CA per environment
  in the encrypted control-plane secret backend; issue and provision
  inventory-derived CCM/HSM leaf certificates without copying a leaf private
  key or CA private key between hosts; generate and reuse the external Ansible
  Vault password unless an explicit refresh variable authorizes atomic
  rekeying; and verify the TLS distribution identity/chain.
- [ ] P9.1b Define Containerfiles and Makefile image targets for CCM and HSM:
  build immutable version-and-Git-revision tags, export OCI archives, and
  record content digests. Configure Ansible to load the selected archive into
  each target's local Podman image store, deploy only the expected digest, and
  retain the prior image/digest for rollback; do not introduce a registry
  service.
- [ ] P9.2 Implement the PostgreSQL role with a retained local volume,
  loopback-only endpoint, readiness check, backup procedure, and restore test.
- [ ] P9.3 Implement the CCM role with a pinned image, migrations as a
  serialized release action, bootstrap-hypervisor configuration, Mnesia volume, CoreDNS Manager
  database credentials, health checks, and host networking. Render the
  `hypervisors` Ansible group as CCM bootstrap-hypervisor configuration; never
  write CCM inventory rows directly.
- [ ] P9.4 Implement the HSM role with persistent HSM/Mnesia/reservation state,
  minimal libvirt socket mount, read-only root filesystem where feasible,
  CoreDNS configuration paths/credentials, and host networking.
- [ ] P9.5 Generate or mount Local CoreDNS Manager settings without allowing
  Ansible to manage administrator-owned CoreDNS configuration outside the
  designated managed block.
- [ ] P9.6 Implement `pki-bootstrap.yml`, `pki-renew.yml`,
  `pki-ca-rotate.yml`, `site.yml`, `postgres.yml`, `ccm.yml`, `hsm.yml`,
  `verify.yml`, and `drain_hsm.yml`; make normal update and rollback preserve
  database and HSM state volumes.
- [ ] P9.7 Add `ansible-lint`, syntax checks, and a representative non-production
  `--check` run to CI.
- [ ] P9.8 Document backup/restore, upgrade, rollback, host drain, secret
  rotation, certificate rotation, and emergency Central DNS Manager recovery.
- [ ] P9.9 Run staging acceptance: create/delete dynamic VM, deploy/switch
  static plan, HSM restart, CCM restart, Central DNS restart, provider timeout,
  and host-drain scenarios.

**Exit criteria:** a fresh staging environment is deployable from pinned
artifacts, recovers from routine container replacement, and has demonstrated
backup/restore and operational runbooks.

## Phase 10 — Fleet Scale and Advanced Policies

**Goal:** expand safely after the core lifecycle is proven.

- [ ] P10.1 Add workload roles and hard/soft affinity/anti-affinity claims to
  the planner, HSM admission, election scoring, API, and UI.
- [ ] P10.2 Add utilization-aware ranking and capacity reporting while retaining
  HSM local admission as the only host-capacity authority.
- [ ] P10.3 Add safe inventory refresh and HSM decommission/drain workflows.
- [ ] P10.4 Add opt-in CPU/memory overcommit policies, visible limits, and
  exhaustive tests; never enable overcommit by default.
- [ ] P10.5 Add a bounded CCM workflow-worker pool with generation-scoped
  ownership leases, external-call concurrency limits, and crash recovery.
- [ ] P10.6 Load-test independent concurrent requests, duplicate delivery,
  worker crashes, lease expiry, database restart, registry partition/rejoin,
  and CoreDNS synchronization at expected fleet size.

**Exit criteria:** the selected fleet scale and advanced policies have explicit
limits, observability, failure tests, and an operator rollback path.

## Release Gate

Before the first production release, verify every applicable task in Phases
0–9 is checked and the following evidence is attached to the release:

- [ ] Full umbrella format, compile, and test results.
- [ ] Coverage report showing at least 80% line coverage for every umbrella
  application and the umbrella overall.
- [ ] Contract and integration test results for HSM, IPAM, DNS, and plan
  workflows.
- [ ] Staging Ansible deployment and verification output.
- [ ] PostgreSQL backup-and-restore exercise.
- [ ] HSM, CCM, and Central/Local CoreDNS Manager restart-recovery exercises.
- [ ] IPAM exhaustion, transient failure, and static-address conflict results.
- [ ] Environment plan generation, retained-plan deletion, and plan-switch
  results.
- [ ] Security review of secrets, Podman mounts/capabilities, database network
  exposure, Erlang distribution TLS, and CoreDNS file permissions.
- [ ] Operational runbooks and on-call ownership for every external dependency.
