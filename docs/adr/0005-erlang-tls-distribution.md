# ADR 0005 Erlang TLS Distribution and Node Authentication

## Status

Accepted 2026-12-22.

## Context

CCM and every HSM exchange scheduling state over distributed Erlang. A shared
distribution cookie authenticates a node but does not encrypt distribution
traffic. The cluster needs stable identities that can be placed in inventory,
mutually authenticated encrypted transport, a firewallable port allocation,
and an operationally safe way to renew certificates.

## Decision

### Node identity and topology

Every CCM and HSM uses a stable, unique long node name in the form
`ROLE-ID@fully-qualified-hostname`. For example, the HSM on `hv-01.example.net`
is `hsm-hv-01@hv-01.example.net`; the CCM is
`ccm-01@bastion-01.example.net`. The hostname portion must resolve directly
and consistently for every cluster member. Names are rendered from the
inventory and are immutable for the lifetime of a deployed node.

`libvirtex_cluster` is the only application that consumes this cluster
configuration. Its runtime configuration has these non-secret values:

```elixir
config :libvirtex_cluster, :distribution,
  node_name: "hsm-hv-01@hv-01.example.net",
  seed_nodes: ["ccm-01@bastion-01.example.net"],
  epmd_port: 4369,
  port_range: 9_100..9_199,
  cookie_file: "/run/secrets/libvirtex/distribution-cookie",
  tls_dist_optfile: "/run/secrets/libvirtex/tls-dist.config"
```

The actual cookie is not a value in source-controlled configuration: it is a
single environment-scoped, high-entropy secret supplied at `cookie_file`. It
is shared by every node in that Erlang cluster and is used **only** for Erlang
node authentication. It must not be repurposed as an API credential, HSM
registration credential, encryption key, or general application secret. HSM
registration remains separately authenticated and authorized by CCM.

EPMD listens on TCP 4369. Erlang distribution listens only in TCP 9100--9199,
configured with `inet_dist_listen_min` and `inet_dist_listen_max`. Firewall
policy permits these ports only between the configured CCM/HSM node addresses;
neither is publicly reachable.

### TLS distribution

All cluster members use Erlang's `inet_tls` distribution protocol from first
production deployment. Nodes start with `-proto_dist inet_tls` and
`-ssl_dist_optfile /run/secrets/libvirtex/tls-dist.config`; cookie-only TCP
distribution is not a production fallback. TLS options are supplied only by
the options file, not legacy `ssl_dist_opt` command-line flags.

The externally provisioned options file configures both client and server with
the node's certificate and private key, the cluster CA bundle,
`{verify, verify_peer}`, and TLS 1.3. The server additionally sets
`{fail_if_no_peer_cert, true}`. A representative file is:

```erlang
[
 {server, [
   {certfile, "/run/secrets/libvirtex/tls.crt"},
   {keyfile, "/run/secrets/libvirtex/tls.key"},
   {cacertfile, "/run/secrets/libvirtex/cluster-ca.pem"},
   {verify, verify_peer},
   {fail_if_no_peer_cert, true},
   {versions, ['tlsv1.3']}
 ]},
 {client, [
   {certfile, "/run/secrets/libvirtex/tls.crt"},
   {keyfile, "/run/secrets/libvirtex/tls.key"},
   {cacertfile, "/run/secrets/libvirtex/cluster-ca.pem"},
   {verify, verify_peer},
   {versions, ['tlsv1.3']}
 ]}
].
```

Each leaf certificate is issued for its exact full Erlang node name (for
example, `hsm-hv-01@hv-01.example.net`), which is the name TLS distribution
uses when it connects to a peer. It also includes the host FQDN as a DNS SAN
for operational tooling. The private CA is dedicated to Libvirtex Erlang
distribution; do not use the public HTTPS certificate or the CoreDNS mTLS CA.

### Cluster PKI, secret mounting, and rotation

Ansible owns the dedicated private PKI for each Libvirtex Erlang cluster. This
is appropriate because distribution traffic is confined to the configured
CCM/HSM network boundary and never relies on public trust. It creates a
self-signed, environment-specific cluster CA during an explicit
`pki-bootstrap.yml` action. The CA certificate is distributed to every cluster
node; the CA private key remains only in the protected Ansible control-plane
secret store. It is never copied to a target, container, image, or inventory.

`pki-bootstrap.yml` is intentionally separate from normal deployment and
requires an explicit confirmation variable. It creates the CA only when no CA
exists; it must fail rather than silently replacing one. The CA private key is
stored in the environment's Ansible Vault-encrypted secrets file:
`/etc/libvirtex/ansible/ENV/vault.yml` on the deployment controller. It is
outside the source checkout and is never committed to Git. Its Ansible Vault
password file is also outside the checkout:
`/etc/libvirtex/ansible/ENV/ansible-vault-password`, owned by `root` and mode
`0400`.
Ansible runs with `--vault-password-file` pointing to that path. The role uses
`community.crypto` and all tasks handling private material use `no_log: true`.

`pki-bootstrap.yml` creates `ansible-vault-password` with cryptographically
secure random data when it does not exist, then creates and encrypts
`vault.yml`. A normal deployment reuses both files unchanged. Setting the explicit
`libvirtex_vault_password_refresh: true` variable authorizes a password
rotation: the playbook first rekeys `vault.yml` using the new generated
password, atomically replaces the password file, and verifies it can decrypt
the rekeyed vault. It fails without making a partial replacement. The variable
defaults to `false`; changing it is a deployment-controller credential
operation, not routine certificate renewal.

An external secret manager may replace Ansible Vault later, but it is not a
first-release dependency. The externally stored encrypted vault file, not the
Libvirtex runtime configuration, source repository, or a container mount, is
the source of truth for the CA private key and common distribution cookie.

For each `ccm` and `hypervisors` inventory host, Ansible derives the immutable
long node name, creates that host's private leaf key on the target, obtains a
CSR, and signs it with the cluster CA on the control plane. The leaf contains
the exact full Erlang node name and the host FQDN as described above. It is
installed with the CA bundle and rendered TLS-options file under the
application-owned secret directory. A private key never leaves its target;
only its CSR is returned to the control plane. Re-running the role preserves a
valid leaf certificate and renews it only within the configured renewal window
or when its identity/SANs change.

The role mounts the per-node key, certificate, CA bundle, and options file into
each Podman container read-only at `/run/secrets/libvirtex/`, owned by the
service UID and mode `0400` for private files. It also mounts the separately
supplied common cookie at `distribution-cookie`. Container configuration
contains paths only. Secret content must not appear in inventory, image layers,
environment dumps, command lines, logs, Mnesia, PostgreSQL, or health output.

Certificate renewal is a controlled Ansible workflow, not a manual secret
copy. `pki-renew.yml` first issues and installs eligible leaf renewals, then
performs a rolling restart. Replacing a mounted file does not promise to reload
an already-running distribution listener. It drains and restarts one HSM,
waits for TLS cluster membership plus registration/reconciliation, and then
continues serially. It rotates CCM last in a planned control-plane maintenance
window. Existing trusted certificates remain valid during this rollout.

`pki-ca-rotate.yml` performs CA rotation: it first creates a replacement CA in
the secret store and mounts a trust bundle containing both old and new CAs on
every node, with a rolling restart. It next issues new-CA leaf certificates and
uses the same serial procedure. After every node presents a new certificate,
it removes the old CA from the trust bundle and rolls restart again. Do not
rotate a CA and its leaf certificates in one step.

Cookie rotation is separate from certificate rotation and requires a planned
whole-cluster restart: stop CCM and all HSMs, replace the common cookie on all
nodes, then start CCM followed by HSMs and verify rejoin/reconciliation. There
is no dual-cookie compatibility window.

## Consequences

Phase 3 must validate the complete startup contract before joining the
topology: long name, port bounds, readable cookie and TLS files, TLS peer
verification settings, and certificate identity. Deployment verification must
test a rejected untrusted/missing client certificate as well as normal CCM/HSM
formation. Phase 9 implements the `cluster_pki` Ansible role and its bootstrap,
renewal, and CA-rotation playbooks, including idempotency and negative
verification tests. Libvirtex does not modify DNS or host firewalls.

Erlang requires cookies even with TLS: TLS provides confidentiality and mutual
certificate authentication, while the cookie distinguishes this Erlang network
from another one. These controls do not make cluster membership equivalent to
authorization to schedule work; CCM registration and reconciliation still
decide schedulability.
