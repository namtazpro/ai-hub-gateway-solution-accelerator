---
title: Citadel Jumpbox Add-On
description: Deploy a private Windows jumpbox after provisioning the default Citadel environment
author: Microsoft
ms.date: 2026-09-07
ms.topic: how-to
---

## Overview

The jumpbox is a day-2 add-on for an existing Citadel deployment. Its Bicep files do
not modify the default Citadel orchestration or networking modules, which keeps
upstream synchronization conflicts to a minimum.

The add-on creates these resources:

* A dedicated jumpbox subnet and network security group
* A Windows Server 2022 Azure Edition virtual machine with Trusted Launch
* A private network interface without a public IP address
* An Azure Bastion Developer resource for browser-based RDP access

## Deployment order

The default Citadel VNet consumes its original `/24` address space. Reserve a larger
address space in the `azd` environment before provisioning Citadel so the add-on can
create its dedicated subnet without changing upstream files.

```powershell
azd env set VNET_ADDRESS_PREFIX 10.170.0.0/23
azd up
./bicep/infra/jumpbox-addon/Deploy-Jumpbox.ps1
```

The `VNET_ADDRESS_PREFIX` setting is stored in the active `azd` environment rather
than in the tracked Citadel parameter file. Keep this setting for later Citadel
provisioning runs so the base deployment does not attempt to shrink the VNet.

The deployment script obtains `AZURE_SUBSCRIPTION_ID`, `AZURE_RESOURCE_GROUP`,
`AZURE_LOCATION`, and `AZURE_ENV_NAME` from the active `azd` environment. If the
environment does not contain `VNET_NAME`, the script discovers the VNet when the
resource group contains exactly one virtual network.

## Existing environments

The currently deployed environment already uses `10.170.0.0/23`, so the add-on can
manage the existing jumpbox resources without recreating them. Query the existing
VM administrator name or provide the intended environment-specific value.

```powershell
./bicep/infra/jumpbox-addon/Deploy-Jumpbox.ps1 -AdministratorUsername azureadmin
```

The password prompt is secure. The script exposes the password only through its
process environment while Azure CLI runs, then clears and restores that environment.
It does not write the password to source files, command arguments, or the `azd`
environment.

## Repeating the workflow after an upstream sync

For a new Citadel environment:

1. Select or create the `azd` environment.
2. Set `VNET_ADDRESS_PREFIX` to `10.170.0.0/23`.
3. Deploy the default Citadel with `azd up`.
4. Run `Deploy-Jumpbox.ps1`.

For an environment where the jumpbox already exists, preview the default Citadel
deployment first. Stop if the preview would alter or remove the jumpbox subnet or
other add-on resources. Do not provision the base or remove the add-on until a
non-destructive plan is reviewed and explicitly approved.

The current add-on supports a VNet in the same resource group as the deployment. For
a centrally managed VNet, verify ownership, approved address space, free subnet
capacity, peering impact, and change authorization. Extend the template and script
before targeting a VNet in another resource group.

## Network security

The jumpbox has no public IP address. Its network security group allows inbound TCP
port 3389 from the `VirtualNetwork` service tag. That tag can include peered or
otherwise connected address spaces, so review peering and effective security rules.
Azure Bastion Developer provides browser-based access without an
`AzureBastionSubnet` or Bastion public IP address.

## Custom parameters

The script accepts optional overrides for the tenant, resource group, subscription,
environment, location, VNet name, administrator username, VM size, and subnet. Target
overrides must provide the complete tenant-to-VNet tuple to prevent mixed-environment
deployments. Run the following command for the complete parameter list:

```powershell
Get-Help ./bicep/infra/jumpbox-addon/Deploy-Jumpbox.ps1 -Full
```