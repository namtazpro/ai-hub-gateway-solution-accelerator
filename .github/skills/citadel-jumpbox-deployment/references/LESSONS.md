---
title: Citadel Jumpbox Deployment Lessons
description: Verified deployment constraints, failure modes, and recovery guidance for the Citadel jumpbox add-on
ms.date: 2026-09-07
ms.topic: reference
---

## Purpose

These lessons were captured from the integrated Citadel and jumpbox deployment
completed on 2026-09-04 and the standalone add-on refactor validated on
2026-09-07. Use them to avoid repeating target-selection, networking, image
compatibility, and deployment-monitoring failures.

## Verification status

| Area                        | Date       | Evidence source                         | Status     |
|-----------------------------|------------|-----------------------------------------|------------|
| Integrated jumpbox runtime  | 2026-09-04 | Deployment `jumpbox-corrected-20260904-172108` and Azure resource queries | Verified   |
| Standalone add-on Bicep     | 2026-09-07 | Bicep and parameter compilation at source commit `2bc8b8a` | Verified   |
| Deployment script syntax    | 2026-09-07 | PowerShell parser, sentinel, containment, and overlap checks | Verified   |
| Standalone add-on Azure run | 2026-09-07 | What-if was cancelled before completion | Unverified |
| Post-refactor runtime state | 2026-09-07 | No standalone deployment was completed  | Unverified |

The standalone workflow must not be described as runtime-verified until its
what-if, deployment, and post-deployment checks complete successfully. Record
the deployment name, source commit, environment, and validation result when that
occurs. Do not record secrets or full sensitive identifiers.

## Intended add-on architecture

The jumpbox is a day-2 add-on rather than part of the upstream Citadel entry
point. The add-on contains its own orchestration template, parameter file,
compute module, deployment script, and README.

The integrated deployment verified this jumpbox resource configuration. The
standalone add-on reproduces it but still requires runtime verification:

| Setting            | Value                                          |
|--------------------|------------------------------------------------|
| Operating system   | Windows Server 2022 Datacenter Azure Edition   |
| VM size            | `Standard_D2als_v7`                             |
| Security type      | Trusted Launch                                  |
| Secure Boot        | Enabled                                         |
| vTPM               | Enabled                                         |
| Public IP          | None                                            |
| Access             | Azure Bastion Developer                         |
| Subnet             | Dedicated `10.170.1.0/27`                       |
| VNet address space | `10.170.0.0/23`                                 |
| RDP source         | `VirtualNetwork` only                           |
| Administrator      | Environment-specific; query or request it       |

The resource token is derived with the same inputs as the base Citadel:
subscription ID, `azd` environment name, and location. This allows the add-on to
manage the resources that were originally deployed through the integrated
implementation rather than creating duplicates. Confirm this behavior in the
standalone Azure what-if before deployment.

## Separation from upstream

Keep jumpbox-specific code out of the upstream-owned Citadel entry point,
parameter file, and networking modules. Upstream synchronization should retain
only the isolated add-on directory and its repository skill.

Unrelated local changes can still exist in upstream-owned files. Inspect and
preserve them independently. Do not assume every existing diff belongs to the
jumpbox work.

## Deployment order and VNet ownership

The default Citadel VNet originally uses `10.170.0.0/24`, which is fully consumed
by four `/26` subnets. The jumpbox requires additional address space.

Persist this setting in each relevant `azd` environment before provisioning the
base infrastructure:

```powershell
azd env set VNET_ADDRESS_PREFIX 10.170.0.0/23
```

Do not change the tracked default parameter solely for the jumpbox.

For an existing or centrally managed VNet, do not use this default expansion
procedure without approval. Confirm the network owner, address-space plan, free
capacity, peering impact, and change authorization.

The base networking module declares the VNet subnet collection. Therefore:

1. Deploy the default Citadel first.
2. Deploy the jumpbox add-on second.
3. Before redeploying the base over an environment that already has the
   jumpbox, preview whether the base would remove the add-on subnet.
4. Stop if the preview proposes deleting or replacing the jumpbox subnet, NIC,
   VM, or Bastion resource.
5. Present non-destructive options before any cleanup or recreation.

## Target-selection failure

A direct Bicep deployment once ran without importing the stored `azd`
environment values. `readEnvironmentVariable()` reads the current process
environment. It does not automatically read every value stored in the selected
`azd` environment.

That mistake selected template defaults and created resources in an unintended
resource group and region. The accidental resource group was deleted only after
explicit approval.

Before any direct Bicep operation, verify all of these values:

* Signed-in account
* Tenant ID
* Subscription ID and display name
* Active `azd` environment
* Resource group
* Azure region
* VNet name and resource group
* VNet address space

Prefer the add-on deployment script because it resolves several of these values
before invoking Azure CLI. The script does not independently prove signed-in
identity, tenant, active-environment consistency, VNet location consistency, or
the correlation of explicit overrides. Verify the complete target tuple before
using it.

Do not use an `EnvironmentName` override by itself to target another environment.
Switch the active `azd` environment or provide and validate every correlated
target value.

## Image compatibility failure

The initial VM deployment enabled hotpatching on an image that did not support
it. Azure rejected the VM with this effective cause: the selected VM image is
not supported for hotpatching.

The corrected configuration retains platform-managed patch assessment and patch
mode but omits `enableHotpatching`.

Do not add `licenseType: Windows_Server` unless the user confirms entitlement to
Azure Hybrid Benefit. The successful deployment deliberately omitted this
property.

## Parent deployment behavior

A full subscription deployment can continue showing a running state after a
nested VM deployment has already failed. Do not wait indefinitely based only on
the parent status.

When progress appears stalled:

1. Query the parent deployment state.
2. Inspect deployment operations and nested deployments.
3. Identify the earliest failed resource and its exact provider error.
4. Correct the narrow failure.
5. Cancel an obsolete parent deployment only after impact assessment.
6. Run a fresh what-if before retrying.

## Password handling

The administrator password was collected through a secure terminal prompt. It
was not printed, stored in source control, written to the `azd` environment, or
included in a command argument.

Future deployments must follow the same pattern. Do not attempt to recover or
repeat a previous password. Prompt for a new value when required.

## Preview and retry behavior

Run a preview before every deployment:

* Use `azd provision --preview` for the base Citadel.
* Use an Azure resource-group what-if for the add-on.

A host-side Windows connection abort with error 10053 occurred during one
preview. After confirming the target, retrying the read-only preview is
acceptable. It is not a reason to skip preview validation.

Reject previews containing unexpected deletes, replacements, resource-group
changes, region changes, or broad VNet modifications.

Successful Bicep parameter compilation proves syntax only. Reject any
`REQUIRED-*` fallback value before preview or deployment.

The current deployment script validates that the candidate subnet is contained
by the VNet address space and enumerates existing subnet prefixes to reject
overlaps before collecting credentials or running what-if. Keep both checks in
place when the script changes.

## Post-deployment verification

Do not stop at a successful deployment status. Verify:

1. VM provisioning state and power state.
2. Private IP assignment.
3. Absence of a public IP.
4. Bastion Developer SKU and provisioning state.
5. Dedicated subnet prefix and NSG attachment.
6. Inbound RDP restricted to `VirtualNetwork`.
7. System-assigned managed identity state. The baseline add-on creates no role
   assignments, so zero assignments is expected unless separately approved.
8. Absence of unintended resources or resource groups and absence of obsolete
   running deployments. Retain completed deployment history for audit evidence.

The previously verified deployment produced a running VM at private IP
`10.170.1.4`, with no public IP and a successfully provisioned Bastion Developer
resource. This evidence belongs to the integrated implementation. Treat resource
names and IP addresses as environment-specific and query them again rather than
hardcoding them.

The `VirtualNetwork` NSG service tag can include peered or otherwise connected
address spaces. Validate effective security rules and peering. The verified
security claim is that the add-on exposes no internet-originated RDP, not that
RDP is restricted to the local subnet alone.

## Existing warnings

The base repository contains Bicep linter and schema warnings unrelated to the
jumpbox. Distinguish existing warnings from new diagnostics. The acceptance gate
for jumpbox changes is no new add-on error and successful compilation of both
the add-on and the base template.
