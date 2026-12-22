# Libvirtex High-Level Design

## Overview

Libvirtex is a lightweight control plane for running libvirt virtual machines
across a fixed fleet of hypervisors. Operators and automation request a VM from
one central service. Libvirtex selects an eligible host, reserves the required
capacity and network address, creates the VM, and maintains its DNS mapping.

The design favors clear ownership and safe recovery over broad orchestration
features. It is intended for a single administrator-managed environment, not
as a general-purpose cloud or multi-region platform.

## Architectural Decisions

- **Central coordination with local enforcement.** The Command Control Module
  (CCM) makes fleet-wide placement decisions, while each Hypervisor Scheduler
  Module (HSM) makes the final local decision about whether its host has
  capacity. This avoids relying solely on potentially stale central data.
- **A fixed, declarative host fleet.** Hypervisors are not provisioned by
  Libvirtex. Ansible renders the `hypervisors` group as CCM bootstrap
  configuration during deployment, and an HSM must authenticate and register
  before its host is eligible for work.
- **Explicit VM lifecycle.** VM creation, deletion, address management, and
  DNS updates are treated as one recoverable workflow with clear states and
  audit history.
- **Persisted deterministic layouts.** CCM can dynamically generate and store
  immutable VM-to-hypervisor layout plans for an environment. Deployments load
  a stored plan by default; each environment has at most one deployed active
  plan, while retaining any number of inactive plans for later redeployment.
- **Infrastructure integrations behind interfaces.** IP address management and
  CoreDNS record management are separate integrations. This allows the control
  plane to use the infrastructure chosen by an administrator without making
  it responsible for operating those services.
- **Authoritative DNS with local serving.** CCM supervises the Central CoreDNS
  Manager, which owns the authoritative VM record set. Every HSM supervises
  one Local CoreDNS Manager child, which safely reconciles that host's Corefile
  and `Corefile.hosts` from revisioned central updates. A mapping is added
  after a VM is available and removed from all configured local managers before
  its address can be reused.

## Major Components

| Component | High-level responsibility |
| --- | --- |
| Operator UI and API | Accept VM and fleet-management requests and expose their progress. |
| Command Control Module | Own the loaded inventory, desired VM state, PostgreSQL-backed layout plans, placement decisions, workflow progress, and audit trail. |
| Hypervisor Scheduler Module | Register the host, enforce its local resource limits, and supervise its managed VMs. |
| VM Agent | Create, observe, reconcile, and retire one VM on its assigned host. |
| Ansible hypervisors group | Defines the known hypervisors that CCM may accept and schedule onto. |
| IPAM | Allocates and releases VM addresses. |
| Central CoreDNS Manager | CCM-supervised process that loads the authoritative managed VM record set, revision, and acknowledgements from PostgreSQL at startup, then pushes updates. |
| Local CoreDNS Manager | An HSM-supervised child that registers at every initialization, waits for a pushed full central snapshot, and applies it to one host's CoreDNS `Corefile` and `Corefile.hosts`. |

## VM Journey

1. An operator or automation submits a VM request to CCM.
2. CCM finds a suitable registered HSM and asks it to reserve capacity.
3. After the host accepts the reservation, CCM obtains an IP address from IPAM.
4. The selected HSM creates and monitors the VM.
5. Once the VM is confirmed, CCM commits its DNS mapping through the Central
   CoreDNS Manager, which distributes it to Local CoreDNS Manager children.
6. When the VM is retired, CCM removes the mapping through the central manager,
   waits for the required local deletion acknowledgements, then releases the
   address and host capacity.

If a step cannot complete, Libvirtex keeps enough workflow state to retry or
clean up safely. It does not silently reuse capacity or an address that may
still belong to a VM.

If the Central CoreDNS Manager is temporarily unavailable, Local CoreDNS
Managers continue serving their last applied configuration but make no local
record decisions or pull updates. They reconnect and wait for a full snapshot
push after the central manager restores its PostgreSQL state. CCM retries DNS
work and does not publish a VM or release its address until the required
central and local acknowledgements are present.

## Deterministic Environment Layouts

An environment can have multiple immutable, PostgreSQL-backed VM layout plans.
Each plan captures complete VM specifications and the selected hypervisor for
every logical VM, plus the inventory/planner revision used to create it. CCM can
generate an initial plan dynamically, but deployment loads an existing plan by
default and does not silently re-place VMs on different hosts.

Plans may use dynamic networking or fully static networking. A static entry
persists an IPAM-backed address reservation and its desired FQDN with the
plan; the address remains reserved while that plan is retained, but CoreDNS
publishes it only after its VM is deployed and confirmed.

Only one plan per environment may be deployed and active. Switching plans is a
serialized redeployment: CCM retires the active plan's VMs, then deploys the
selected stored plan. Deleting an environment tears down its VMs but retains
its plans unless plan deletion is explicitly requested. HSM admission remains
authoritative at deployment time; if a planned host cannot accept its VM, CCM
does not choose a different host automatically.

## System Boundaries

Libvirtex manages VM scheduling, lifecycle coordination, IP-address leases,
and the VM-record portion of the CoreDNS configuration on each hypervisor. The
infrastructure administrator remains responsible for the hypervisors, libvirt
installation, networking, routing, firewalls, each CoreDNS service's
availability, base configuration, storage, backups, and deployment environment.

The system intentionally does not provide live migration, distributed storage
management, automatic rescheduling after host loss, dynamic hypervisor
provisioning, or multi-region coordination.

## Expected Outcome

An operator has one place to request and retire VMs. Each VM has a known host,
an allocated address, and a managed DNS name; the system can explain the
current state of each step and recover safely when components restart or are
temporarily unavailable.
