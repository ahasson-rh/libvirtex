# ADR 0006 Development Toolchain and Quality Gates

## Status

Accepted 2026-12-22.

## Context

Libvirtex is an Elixir umbrella project. Its applications share compiler and
formatter behaviour, while each application must retain sufficient test
coverage as the umbrella grows. The project needs reproducible local and CI
tooling, a clear definition of the required quality gate, and a proportionate
approach to compiler type diagnostics without adding a second static-analysis
toolchain prematurely.

## Decision

### Supported toolchain

Development and CI use Erlang/OTP 29.1.1 and Elixir 1.20.4 on OTP 29. The
authoritative local version declaration is `.tool-versions`; CI configures the
same versions with `erlef/setup-beam`. A contributor must use those pinned
versions for formatting, compilation, and test results that are expected to
match CI.

### Required quality gate

Every change runs these commands, in this order:

```sh
mix format --check-formatted
mix compile --warnings-as-errors
mix test --cover
```

`mix quality` is the local alias for the same gate. CI runs these commands on
pushes and pull requests. Formatting changes are made with `mix format`, not
manual alignment. Any compiler warning fails the build.

Every umbrella application configures ExUnit coverage with an 80% line
threshold, and the umbrella must retain at least 80% overall line coverage.
The coverage report is retained with CI build output. Generated code and a
deliberately untestable integration boundary may be excluded only through a
reviewed, documented configuration entry that identifies the module and reason;
workflow logic, validation, state transitions, provider mappings, and error
handling are not eligible for exclusion.

### Type diagnostics

Public APIs continue to use `@type`, `@spec`, and behaviours as contract
documentation. Compiler warnings, including verified type violations, are
release-blocking under `--warnings-as-errors`. Maintain type declarations as
the core domain types and public APIs evolve, and periodically review compiler
type warnings and type-inference performance during normal maintenance.

Dialyzer, PLTs, and PLT caching are not part of the current delivery roadmap.
They may be proposed later through a new decision record only if the project
has evidence that compiler diagnostics and review are insufficient.

## Consequences

Contributors have one reproducible local command, `mix quality`, and CI applies
the same quality expectations. New umbrella applications must add coverage
configuration before executable code is introduced. P0.4 remains an ongoing
maintenance practice rather than a one-time completed task; this ADR records
the decision governing that practice.
