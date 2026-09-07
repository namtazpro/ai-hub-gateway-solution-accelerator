---
name: citadel-jumpbox-deployment
description: "Use when: Citadel jumpbox Azure azd/Bicep deployment, upstream sync, or troubleshooting - Brought to you by namtazpro/ai-hub-gateway-solution-accelerator"
---

# Citadel Jumpbox Deployment

## Overview

Use this skill whenever a request involves synchronizing the Citadel fork,
provisioning the default Citadel infrastructure, adding or updating the private
jumpbox, or troubleshooting either deployment. It preserves the separation
between upstream-owned infrastructure and the repository's day-2 jumpbox add-on.

Read the [deployment lessons](./references/LESSONS.md) before synchronizing,
planning a deployment, running Azure operations, or diagnosing an incident.
Distinguish runtime-verified facts from refactor-only validation and remaining
unverified steps.

## Intent Gate

Classify the request before taking action:

* For review, planning, or troubleshooting, perform read-only inspection and
  previews only.
* Run create or update operations only when the user requests deployment.
* Obtain separate approval before replacement, VNet modification, deployment
  cancellation, or cleanup.

## Prerequisites

* PowerShell 7, Azure CLI, Azure Developer CLI, and Bicep are available.
* Required subscription-scope permissions exist for the base deployment.
* Required resource-group permissions exist for the add-on deployment.
* VM quota, VM SKU availability, and Azure Bastion Developer regional support
  are confirmed before mutation.
* The current jumpbox add-on Bicep, parameter, deployment script, and README are
  read before use.
* The working tree is inspected before synchronization or deployment.
* The active Azure identity, tenant, subscription, `azd` environment, resource
  group, region, VNet name, VNet location, and VNet address space are confirmed
  as one correlated target.
* Current Azure and Bicep best practices are retrieved before infrastructure is
  edited.
* Unrelated local changes are preserved when synchronizing or refactoring.

## Quick Start

1. Read [the deployment lessons](./references/LESSONS.md).
2. Inspect the current source files instead of relying on remembered content.
3. Confirm that upstream-owned Citadel files contain no jumpbox coupling.
4. Select the intended `azd` environment and verify every target value.
5. Select the fresh-environment or existing-environment branch in Deployment
  Ordering.
6. Compile the base and add-on Bicep files.
7. Reject unresolved `REQUIRED-*` sentinel values before preview or deployment.
8. Review the appropriate preview before deployment.
9. Verify the VM, private IP, public IP absence, power state, Bastion state,
  subnet, and NSG rule after deployment.

## Upstream Synchronization

1. Confirm the active branch and inspect `git status --short`.
2. Do not proceed with unrelated staged changes. Stash deliberate unstaged work
  before merge or rebase and record the stash.
3. Verify which remote and branch represent the source repository. Do not
  assume that `origin` is upstream.
4. Fetch the source branch and review incoming commits and file changes.
5. Create a local backup branch before rewriting history.
6. Select merge or rebase explicitly. Never mix operations or rewrite the
  remote branch.
7. Stop immediately on conflicts. List each conflicted file, inspect both sides,
  and apply only understood resolutions. Do not continue the merge or rebase
  until all markers are removed, the staged diff is reviewed, and the user
  approves any uncertain resolution. Abort the operation when a safe resolution
  cannot be established.
8. After synchronization, verify that upstream-owned Citadel files remain free
  of jumpbox-specific parameters, modules, subnet resources, and outputs.
9. Restore stashed work, resolve any resulting conflicts, and compile the base
  and add-on templates.
10. Never push or force-push automatically.

## Required Safety Rules

* Never print, log, commit, or persist the jumpbox administrator password.
* Never pass the password as a visible command-line argument.
* Never assume that values stored by `azd` are process environment variables.
* Never run direct Bicep deployment commands until all required target values
  have been explicitly loaded and validated.
* Never treat successful parameter compilation as deployment readiness. Reject
  all `REQUIRED-*` sentinel values first.
* Never continue when tenant, subscription, resource group, or region differs
  from the user's intended target.
* Never use `-EnvironmentName` alone to target another environment. Switch the
  active environment or supply and verify the complete correlated target tuple.
* Never enable hotpatching for the known Windows Server image unless current
  image capability checks prove support.
* Never set Windows Server Hybrid Benefit through `licenseType` unless the user
  confirms eligible licenses.
* Never use a public IP for the jumpbox.
* Never allow RDP from the internet. Restrict TCP 3389 to `VirtualNetwork`.
* Never delete, recreate, or shrink the VNet without previewing the change and
  obtaining explicit approval.
* Never interpret a long-running parent deployment as success. Inspect child
  deployment operations for early failures.

## Deployment Ordering

The default Citadel networking module owns the VNet subnet collection. Choose
the branch that matches current Azure state.

For a new environment:

1. Set the persistent `azd` value for `VNET_ADDRESS_PREFIX` to
   `10.170.0.0/23`.
2. Preview and deploy the default Citadel.
3. Preview and deploy the jumpbox add-on.

For an environment where the jumpbox already exists:

1. Preview the base deployment without mutating Azure.
2. Stop if the preview would alter or remove add-on resources.
3. Present non-destructive options and do not run base provisioning until the
  user approves a safe plan.

For a Citadel-managed VNet, persist the expanded address prefix in the selected
`azd` environment. For an existing or centrally managed VNet, do not assume
Citadel can enlarge it. Verify ownership, approved address space, free subnet
capacity, peering effects, and authorization from the network owner. The current
add-on supports only a VNet in the add-on deployment resource group.

## Validation Gates

A deployment is complete only when all applicable checks pass:

* Bicep and Bicep parameter compilation succeeds.
* Every `REQUIRED-*` sentinel is replaced before preview.
* The default Citadel preview targets the intended subscription and region.
* The add-on what-if contains no unexpected deletes or replacements.
* The proposed subnet is contained by the VNet and does not overlap any
  existing subnet.
* The VNet location matches the add-on location.
* The VM provisioning state is `Succeeded`.
* The VM power state is `running`.
* The VM has a private IP and no public IP.
* Azure Bastion Developer provisioning state is `Succeeded`.
* The jumpbox NSG permits no internet-originated RDP. Review peering and
  effective rules because `VirtualNetwork` can include connected address space.
* The system-assigned identity exists. No role assignments are expected by the
  baseline add-on unless a separately approved requirement adds them.
* No unintended resource or resource group exists, and no obsolete deployment
  remains running. Retain deployment history unless cleanup is requested.
* The password is absent from files, `azd` values, logs, and final responses.

## Troubleshooting

### Deployment appears stuck

Inspect subscription and resource-group deployment operations immediately.
Locate failed child deployments before waiting for the parent deployment to
finish. Cancel only after identifying the failed operation and assessing impact.

### Resources target unexpected defaults

Stop the deployment. Direct Bicep commands read the process environment, not the
stored `azd` environment automatically. Load and validate every required value,
then rerun what-if before deployment.

The add-on script resolves several values, but it does not independently prove
identity, tenant, environment, region, and override consistency. Perform the
target checks in Prerequisites before relying on the script.

### VM image rejects hotpatching

Keep platform-managed patch assessment and patch mode, but do not set
`enableHotpatching` for the known image.

### VNet does not contain the jumpbox subnet

Do not modify tracked upstream parameter defaults. Persist the expanded VNet
prefix in the selected `azd` environment, preview the base deployment, and then
run the add-on deployment.

### Azure CLI reports connection error 10053

Treat the host-side connection abort as potentially transient only after target
validation. Retry the read-only preview once. Do not bypass what-if.

## Attribution

> Brought to you by namtazpro/ai-hub-gateway-solution-accelerator
