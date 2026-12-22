# LibvirtexCluster

`libvirtex_cluster` owns the inventory-rendered libcluster topology and the
Mnesia-backed transient scheduling registry. Applications interact only through
`LibvirtexCluster.Registry`; they must not write Mnesia tables directly.

Production runtime configuration must include the immutable long node name,
TLS-distribution secret paths, bounded port range, persistent `mnesia_dir`, and
the configured inventory/registration credentials. A local configuration with
no node name is supported only for tests.

## Mnesia recovery

`bootstrap?: true` is permitted only on the first CCM and only when its
configured Mnesia directory has no schema. All other first starts are joins:
the node must reach a configured seed, obtain the schema, and add persistent
local table copies. A node with an existing directory recovers its local schema
and reattaches to reachable seeds. An HSM with a lost directory and no recovery
peer fails closed; it never creates an isolated scheduling registry.

The recovery engine is excluded from the unit coverage calculation because its
successful join and copy-recovery paths require separately named Erlang nodes
with persistent volumes. Those cases belong in the multi-node failure matrix
tracked by P3.8; the registry and configuration boundaries remain unit tested.
