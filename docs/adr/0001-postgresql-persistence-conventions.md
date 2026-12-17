# ADR 0001 PostgreSQL Persistence Conventions

## Status

Accepted 2026-12-16.

## Context

PostgreSQL is the durable control-plane store for inventory snapshots,
operations, audit data, IP leases, DNS state, and environment layout plans.
It must remain distinct from Mnesia, which is the distributed scheduling
registry. The project needs one access layer, one migration mechanism, and
consistent relational names before the CCM application introduces persistence.

## Decision

`command_control_module` will own the sole PostgreSQL repository,
`CommandControlModule.Repo`. It will use Ecto for schemas, changesets, queries,
and transactions; Ecto SQL for the repository and migration tasks; and Postgrex
as the PostgreSQL driver. `libvirtex_core` remains database-free. Other
applications access durable control-plane data through CCM-owned interfaces,
not by creating an independent repository or querying CCM tables directly.

The repository configuration belongs to `command_control_module` runtime
configuration. Database URLs and credentials are runtime secrets, never values
committed to source control. Migration execution is a separate, serialized
release action using `mix ecto.migrate`; the application does not migrate a
production database during normal startup. `mix ecto.rollback` is reserved for
a reviewed operational rollback, not an automatic deployment step.

Migrations live in
`apps/command_control_module/priv/repo/migrations/`. Name each migration with
the Ecto timestamp prefix and a concise snake-case action, for example
`20261216143000_create_vm_requests.exs`. A released migration is immutable;
subsequent corrections use a new migration. Migrations create database
constraints and unique indexes for invariants that must survive every caller,
while changesets provide the corresponding early validation. Use explicit names
for indexes, foreign keys, and check constraints so error mapping is stable.

The CCM database uses PostgreSQL's `public` namespace initially. Ecto schema
modules live under `CommandControlModule.Persistence` and map to plural,
snake-case table names, such as
`CommandControlModule.Persistence.VMRequest` and `"vm_requests"`. Columns use
snake case; relationship columns end in `_id`; boolean columns start with
`is_` or `has_`; and timestamp columns use `inserted_at` and `updated_at` with
microsecond UTC precision. Avoid PostgreSQL enums initially: store validated
text values with explicit check constraints so state changes remain auditable
and migrations remain straightforward.

Relational primary keys are UUIDs stored in an `id` column and represented by
Ecto as `:binary_id`. The CCM generates IDs with `Ecto.UUID` before persistence;
foreign keys use the matching UUID type and a `<singular>_id` column name. Do
not expose sequential database IDs. An immutable natural key supplied by an
external system or inventory—such as the configured `hv-01` hypervisor
identity—has a descriptive `*_key` or `*_ref` column, a unique constraint, and
does not replace the relational primary key. Provider-issued identifiers use
`*_ref`; idempotency keys use `idempotency_key` and have the uniqueness scope
required by their operation.

## Consequences

The future CCM application will add Ecto, Ecto SQL, and Postgrex dependencies
when it is created; adding them to the umbrella root or `libvirtex_core` is out
of scope. CCM migration and repository tests will use the Compose-managed local
PostgreSQL service in development and an isolated PostgreSQL database in CI.
Database schema implementation starts in Phase 1 after the required domain
records and lifecycle contracts are finalized.
