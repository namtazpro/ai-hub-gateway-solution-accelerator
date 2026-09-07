#!/usr/bin/env pwsh
# Copyright (c) Microsoft Corporation.
# SPDX-License-Identifier: MIT
#Requires -Version 7.0

<#
.SYNOPSIS
    Deploys the Citadel jumpbox add-on into the active Azure Developer CLI environment.
.DESCRIPTION
    Resolves and validates the Citadel tenant, subscription, resource group, location,
    environment, and virtual network as one deployment target. The script verifies that
    the jumpbox subnet fits inside the VNet without overlapping another subnet, prompts
    securely for the local administrator password, runs an Azure deployment what-if,
    and requests confirmation before deploying the add-on.
.PARAMETER TenantId
    Microsoft Entra tenant ID. Defaults to AZURE_TENANT_ID from the active azd environment.
.PARAMETER ResourceGroupName
    Existing Citadel resource group. Defaults to AZURE_RESOURCE_GROUP from the active azd environment.
.PARAMETER SubscriptionId
    Azure subscription ID. Defaults to AZURE_SUBSCRIPTION_ID from the active azd environment.
.PARAMETER EnvironmentName
    Azure Developer CLI environment name. Defaults to AZURE_ENV_NAME from the active azd environment.
.PARAMETER Location
    Azure region containing the Citadel deployment. Defaults to AZURE_LOCATION from the active azd environment.
.PARAMETER VNetName
    Existing Citadel virtual network. When omitted, the script requires exactly one VNet in the resource group.
.PARAMETER SubnetName
    Name of the dedicated jumpbox subnet.
.PARAMETER AdministratorUsername
    Local administrator username for the Windows jumpbox.
.PARAMETER VirtualMachineSize
    Azure VM size for the Windows jumpbox.
.PARAMETER SubnetAddressPrefix
    Dedicated jumpbox subnet prefix. The existing VNet address space must contain this range.
.EXAMPLE
    ./Deploy-Jumpbox.ps1
.EXAMPLE
    ./Deploy-Jumpbox.ps1 -AdministratorUsername azureadmin -VirtualMachineSize Standard_D2als_v7
.NOTES
    The password is held only in this process environment while Azure CLI runs. It is not written to the azd environment or to disk.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$TenantId,

    [Parameter(Mandatory = $false)]
    [string]$ResourceGroupName,

    [Parameter(Mandatory = $false)]
    [string]$SubscriptionId,

    [Parameter(Mandatory = $false)]
    [string]$EnvironmentName,

    [Parameter(Mandatory = $false)]
    [string]$Location,

    [Parameter(Mandatory = $false)]
    [string]$VNetName,

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$SubnetName = 'snet-jumpbox',

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$AdministratorUsername = 'azureadmin',

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$VirtualMachineSize = 'Standard_D2als_v7',

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$SubnetAddressPrefix = '10.170.1.0/27'
)

$ErrorActionPreference = 'Stop'

#region Functions

function Get-AzdEnvironmentValue {
    <#
    .SYNOPSIS
        Reads one value from the active Azure Developer CLI environment.
    .OUTPUTS
        System.String
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Name
    )

    $Value = & azd env get-value $Name 2>$null
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($Value)) {
        return $null
    }

    return $Value.Trim()
}

function ConvertTo-Ipv4Number {
    <#
    .SYNOPSIS
        Converts an IPv4 address to an unsigned numeric value.
    .OUTPUTS
        System.UInt64
    #>
    [CmdletBinding()]
    [OutputType([uint64])]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Address
    )

    $Bytes = [System.Net.IPAddress]::Parse($Address).GetAddressBytes()
    return ([uint64]$Bytes[0] -shl 24) -bor
        ([uint64]$Bytes[1] -shl 16) -bor
        ([uint64]$Bytes[2] -shl 8) -bor
        [uint64]$Bytes[3]
}

function Test-Ipv4CidrContains {
    <#
    .SYNOPSIS
        Tests whether one IPv4 CIDR range fully contains another.
    .OUTPUTS
        System.Boolean
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$ContainerCidr,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$CandidateCidr
    )

    $ContainerParts = $ContainerCidr.Split('/')
    $CandidateParts = $CandidateCidr.Split('/')
    if ($ContainerParts.Count -ne 2 -or $CandidateParts.Count -ne 2) {
        throw 'CIDR values must use IPv4 address/prefix notation.'
    }

    $ContainerPrefix = [int]$ContainerParts[1]
    $CandidatePrefix = [int]$CandidateParts[1]
    if ($ContainerPrefix -lt 0 -or $ContainerPrefix -gt 32 -or $CandidatePrefix -lt 0 -or $CandidatePrefix -gt 32) {
        throw 'CIDR prefix lengths must be between 0 and 32.'
    }

    $ContainerSize = [uint64][Math]::Pow(2, 32 - $ContainerPrefix)
    $CandidateSize = [uint64][Math]::Pow(2, 32 - $CandidatePrefix)
    $ContainerStart = [uint64]([Math]::Floor((ConvertTo-Ipv4Number $ContainerParts[0]) / $ContainerSize) * $ContainerSize)
    $CandidateStart = [uint64]([Math]::Floor((ConvertTo-Ipv4Number $CandidateParts[0]) / $CandidateSize) * $CandidateSize)
    $ContainerEnd = $ContainerStart + $ContainerSize - 1
    $CandidateEnd = $CandidateStart + $CandidateSize - 1

    return $CandidateStart -ge $ContainerStart -and $CandidateEnd -le $ContainerEnd
}

function Test-Ipv4CidrOverlap {
    <#
    .SYNOPSIS
        Tests whether two IPv4 CIDR ranges overlap.
    .OUTPUTS
        System.Boolean
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$FirstCidr,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$SecondCidr
    )

    return (Test-Ipv4CidrContains -ContainerCidr $FirstCidr -CandidateCidr $SecondCidr) -or
        (Test-Ipv4CidrContains -ContainerCidr $SecondCidr -CandidateCidr $FirstCidr)
}

function Resolve-RequiredValue {
    <#
    .SYNOPSIS
        Resolves an explicit value or an azd environment fallback.
    .OUTPUTS
        System.String
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $false)]
        [AllowEmptyString()]
        [string]$Value,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$EnvironmentVariableName
    )

    $ResolvedValue = if ([string]::IsNullOrWhiteSpace($Value)) {
        Get-AzdEnvironmentValue -Name $EnvironmentVariableName
    }
    else {
        $Value
    }

    if ([string]::IsNullOrWhiteSpace($ResolvedValue)) {
        throw "Provide a value or set $EnvironmentVariableName in the active azd environment."
    }

    if ($ResolvedValue -like 'REQUIRED-*') {
        throw "The value for $EnvironmentVariableName is an unresolved sentinel ('$ResolvedValue')."
    }

    return $ResolvedValue
}

#endregion Functions

#region Main Execution

if ($MyInvocation.InvocationName -ne '.') {
    $PasswordPointer = [IntPtr]::Zero
    $OriginalEnvironment = @{}

    try {
        foreach ($CommandName in @('az', 'azd')) {
            if (-not (Get-Command -Name $CommandName -ErrorAction SilentlyContinue)) {
                throw "Required command '$CommandName' is not installed or is not available on PATH."
            }
        }

        & az bicep version | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw 'Azure CLI Bicep is not installed or available.'
        }

        $TargetParameterNames = @('TenantId', 'ResourceGroupName', 'SubscriptionId', 'EnvironmentName', 'Location', 'VNetName')
        $SuppliedTargetParameters = @($TargetParameterNames | Where-Object { $PSBoundParameters.ContainsKey($_) })
        if ($SuppliedTargetParameters.Count -gt 0 -and $SuppliedTargetParameters.Count -ne $TargetParameterNames.Count) {
            $MissingTargetParameters = @($TargetParameterNames | Where-Object { -not $PSBoundParameters.ContainsKey($_) })
            throw "Target overrides must form one complete tuple. Also provide: $($MissingTargetParameters -join ', ')."
        }

        $ActiveEnvironmentName = Get-AzdEnvironmentValue -Name 'AZURE_ENV_NAME'
        if ([string]::IsNullOrWhiteSpace($ActiveEnvironmentName)) {
            throw 'Select an active azd environment before running this script.'
        }

        $ResolvedTenantId = Resolve-RequiredValue -Value $TenantId -EnvironmentVariableName 'AZURE_TENANT_ID'
        $ResolvedResourceGroupName = Resolve-RequiredValue -Value $ResourceGroupName -EnvironmentVariableName 'AZURE_RESOURCE_GROUP'
        $ResolvedSubscriptionId = Resolve-RequiredValue -Value $SubscriptionId -EnvironmentVariableName 'AZURE_SUBSCRIPTION_ID'
        $ResolvedEnvironmentName = Resolve-RequiredValue -Value $EnvironmentName -EnvironmentVariableName 'AZURE_ENV_NAME'
        $ResolvedLocation = Resolve-RequiredValue -Value $Location -EnvironmentVariableName 'AZURE_LOCATION'

        if ($SuppliedTargetParameters.Count -eq 0 -and $ResolvedEnvironmentName -ne $ActiveEnvironmentName) {
            throw "Resolved environment '$ResolvedEnvironmentName' differs from active environment '$ActiveEnvironmentName'."
        }

        $ResolvedVNetName = $VNetName
        if ([string]::IsNullOrWhiteSpace($ResolvedVNetName)) {
            $ResolvedVNetName = Get-AzdEnvironmentValue -Name 'VNET_NAME'
        }

        if ([string]::IsNullOrWhiteSpace($ResolvedVNetName)) {
            $VirtualNetworks = @(& az network vnet list --subscription $ResolvedSubscriptionId --resource-group $ResolvedResourceGroupName --query '[].name' --output json | ConvertFrom-Json)
            if ($LASTEXITCODE -ne 0) {
                throw 'Failed to discover the Citadel virtual network.'
            }
            if ($VirtualNetworks.Count -ne 1) {
                throw "Expected one virtual network in '$ResolvedResourceGroupName' but found $($VirtualNetworks.Count). Provide -VNetName explicitly."
            }
            $ResolvedVNetName = $VirtualNetworks[0]
        }

        $Account = & az account show --subscription $ResolvedSubscriptionId --output json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0) {
            throw "Unable to read subscription '$ResolvedSubscriptionId' with the signed-in Azure identity."
        }
        if ($Account.id -ne $ResolvedSubscriptionId) {
            throw "Azure CLI resolved subscription '$($Account.id)' instead of '$ResolvedSubscriptionId'."
        }
        if ($Account.tenantId -ne $ResolvedTenantId) {
            throw "Subscription '$($Account.name)' belongs to tenant '$($Account.tenantId)', not '$ResolvedTenantId'."
        }
        if ($Account.state -ne 'Enabled') {
            throw "Subscription '$($Account.name)' is not enabled. Current state: '$($Account.state)'."
        }

        $ResourceGroup = & az group show --subscription $ResolvedSubscriptionId --name $ResolvedResourceGroupName --output json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0) {
            throw "Resource group '$ResolvedResourceGroupName' was not found in subscription '$ResolvedSubscriptionId'."
        }

        $VNet = & az network vnet show --subscription $ResolvedSubscriptionId --resource-group $ResolvedResourceGroupName --name $ResolvedVNetName --output json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0) {
            throw "Virtual network '$ResolvedVNetName' was not found in '$ResolvedResourceGroupName'."
        }
        if ($VNet.location -ne $ResolvedLocation) {
            throw "VNet '$ResolvedVNetName' is in '$($VNet.location)', not requested location '$ResolvedLocation'."
        }
        if ($ResourceGroup.location -ne $ResolvedLocation) {
            Write-Warning "Resource group metadata location is '$($ResourceGroup.location)'; resources will target '$ResolvedLocation'."
        }

        $SubnetIsContained = $false
        foreach ($AddressPrefix in $VNet.addressSpace.addressPrefixes) {
            if (Test-Ipv4CidrContains -ContainerCidr $AddressPrefix -CandidateCidr $SubnetAddressPrefix) {
                $SubnetIsContained = $true
                break
            }
        }

        if (-not $SubnetIsContained) {
            throw "Subnet '$SubnetAddressPrefix' is outside the VNet address space. Before provisioning the default Citadel, run 'azd env set VNET_ADDRESS_PREFIX 10.170.0.0/23'. Then run 'azd provision' and retry this script."
        }

        foreach ($ExistingSubnet in @($VNet.subnets)) {
            $ExistingPrefixes = @()
            if (-not [string]::IsNullOrWhiteSpace($ExistingSubnet.addressPrefix)) {
                $ExistingPrefixes += $ExistingSubnet.addressPrefix
            }
            $ExistingPrefixes += @($ExistingSubnet.addressPrefixes | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

            if ($ExistingSubnet.name -eq $SubnetName) {
                if ($ExistingPrefixes -notcontains $SubnetAddressPrefix) {
                    throw "Subnet '$SubnetName' already exists with prefix '$($ExistingPrefixes -join ', ')', not '$SubnetAddressPrefix'."
                }
                continue
            }

            foreach ($ExistingPrefix in $ExistingPrefixes) {
                if (Test-Ipv4CidrOverlap -FirstCidr $ExistingPrefix -SecondCidr $SubnetAddressPrefix) {
                    throw "Subnet '$SubnetAddressPrefix' overlaps existing subnet '$($ExistingSubnet.name)' with prefix '$ExistingPrefix'."
                }
            }
        }

        Write-Host 'Validated deployment target:' -ForegroundColor Cyan
        $TargetSummary = [ordered]@{
            'Signed-in identity' = $Account.user.name
            'Tenant' = $ResolvedTenantId
            'Subscription' = "$($Account.name) ($ResolvedSubscriptionId)"
            'Active azd environment' = $ActiveEnvironmentName
            'Target environment' = $ResolvedEnvironmentName
            'Resource group' = $ResolvedResourceGroupName
            'Location' = $ResolvedLocation
            'VNet resource group' = $ResolvedResourceGroupName
            'VNet' = $ResolvedVNetName
            'VNet address space' = ($VNet.addressSpace.addressPrefixes -join ', ')
            'Jumpbox subnet' = "$SubnetName ($SubnetAddressPrefix)"
            'VM size' = $VirtualMachineSize
            'Administrator' = $AdministratorUsername
            'Password' = '<secure prompt; not displayed>'
        }
        $TargetSummary.GetEnumerator() | ForEach-Object {
            Write-Host "  $($_.Key): $($_.Value)"
        }

        $SecurePassword = Read-Host 'Enter the jumpbox local administrator password' -AsSecureString
        $PasswordPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecurePassword)
        $PlainTextPassword = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($PasswordPointer)

        $DeploymentEnvironment = @{
            AZURE_ENV_NAME = $ResolvedEnvironmentName
            AZURE_LOCATION = $ResolvedLocation
            JUMPBOX_ADMIN_PASSWORD = $PlainTextPassword
            JUMPBOX_ADMIN_USERNAME = $AdministratorUsername
            JUMPBOX_SUBNET_NAME = $SubnetName
            JUMPBOX_SUBNET_PREFIX = $SubnetAddressPrefix
            JUMPBOX_VM_SIZE = $VirtualMachineSize
            VNET_NAME = $ResolvedVNetName
        }

        foreach ($Entry in $DeploymentEnvironment.GetEnumerator()) {
            $OriginalEnvironment[$Entry.Key] = [Environment]::GetEnvironmentVariable($Entry.Key, 'Process')
            [Environment]::SetEnvironmentVariable($Entry.Key, $Entry.Value, 'Process')
        }

        $TemplateFile = Join-Path $PSScriptRoot 'main.bicep'
        $ParameterFile = Join-Path $PSScriptRoot 'main.bicepparam'
        $DeploymentName = "jumpbox-addon-$(Get-Date -Format 'yyyyMMdd-HHmmss')"

        Write-Host 'Running deployment preview...' -ForegroundColor Cyan
        & az deployment group what-if --name $DeploymentName --subscription $ResolvedSubscriptionId --resource-group $ResolvedResourceGroupName --template-file $TemplateFile --parameters $ParameterFile --result-format ResourceIdOnly
        if ($LASTEXITCODE -ne 0) {
            throw 'Jumpbox add-on deployment preview failed.'
        }

        $DeploymentConfirmation = Read-Host "Deploy the reviewed changes to '$ResolvedResourceGroupName'? Enter YES to continue"
        if ($DeploymentConfirmation -cne 'YES') {
            Write-Host 'Deployment cancelled after preview. No add-on changes were submitted.' -ForegroundColor Yellow
            exit 0
        }

        Write-Host 'Deploying jumpbox add-on...' -ForegroundColor Cyan
        & az deployment group create --name $DeploymentName --subscription $ResolvedSubscriptionId --resource-group $ResolvedResourceGroupName --template-file $TemplateFile --parameters $ParameterFile --output table
        if ($LASTEXITCODE -ne 0) {
            throw 'Jumpbox add-on deployment failed.'
        }

        Write-Host 'Jumpbox add-on deployment completed.' -ForegroundColor Green
    }
    catch {
        Write-Error -ErrorAction Continue "Jumpbox deployment failed: $($_.Exception.Message)"
        exit 1
    }
    finally {
        if ($PasswordPointer -ne [IntPtr]::Zero) {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($PasswordPointer)
        }

        $PlainTextPassword = $null
        foreach ($Entry in $OriginalEnvironment.GetEnumerator()) {
            [Environment]::SetEnvironmentVariable($Entry.Key, $Entry.Value, 'Process')
        }
    }
}

#endregion Main Execution