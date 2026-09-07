targetScope = 'resourceGroup'

metadata name = 'Citadel jumpbox add-on'
metadata description = 'Adds a private Windows jumpbox and Azure Bastion Developer access to an existing Citadel virtual network.'

/*
 * Common parameters
 */

@description('Name of the Azure Developer CLI environment used by the Citadel deployment.')
param environmentName string

@description('Azure region containing the existing Citadel virtual network.')
param location string

@description('Tags applied to the jumpbox resources.')
param tags object = {}

/*
 * Networking parameters
 */

@description('Name of the existing Citadel virtual network in the deployment resource group.')
param vNetName string

@description('Name of the dedicated jumpbox subnet.')
param subnetName string = 'snet-jumpbox'

@description('Address prefix for the dedicated jumpbox subnet. The existing virtual network address space must contain this prefix.')
param subnetAddressPrefix string = '10.170.1.0/27'

@description('Name of the network security group. Uses the Citadel naming convention when omitted.')
param networkSecurityGroupName string?

/*
 * Compute parameters
 */

@description('Name of the Windows jumpbox virtual machine. Uses the Citadel naming convention when omitted.')
param virtualMachineName string?

@description('Size of the Windows jumpbox virtual machine.')
param virtualMachineSize string = 'Standard_D2als_v7'

@description('Local administrator username for the Windows jumpbox.')
param administratorUsername string = 'azureadmin'

@secure()
@minLength(12)
@description('Local administrator password for the Windows jumpbox.')
param administratorPassword string

@description('Name of the Azure Bastion Developer resource. Uses the Citadel naming convention when omitted.')
param bastionName string?

/*
 * Variables
 */

var resourceToken = toLower(uniqueString(subscription().id, environmentName, location))
var resolvedVirtualMachineName = virtualMachineName ?? 'vm-jumpbox-${resourceToken}'
var resolvedNetworkSecurityGroupName = networkSecurityGroupName ?? 'nsg-jumpbox-${resourceToken}'
var resolvedBastionName = bastionName ?? 'bas-jumpbox-${resourceToken}'
var resourceTags = union(tags, {
  'azd-env-name': environmentName
  component: 'jumpbox-addon'
})

/*
 * Networking resources
 */

resource virtualNetwork 'Microsoft.Network/virtualNetworks@2024-05-01' existing = {
  name: vNetName
}

resource networkSecurityGroup 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: resolvedNetworkSecurityGroupName
  location: location
  tags: resourceTags
  properties: {
    securityRules: [
      {
        name: 'AllowRdpFromVirtualNetwork'
        properties: {
          access: 'Allow'
          destinationAddressPrefix: '*'
          destinationPortRange: '3389'
          direction: 'Inbound'
          priority: 100
          protocol: 'Tcp'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
        }
      }
    ]
  }
}

resource subnet 'Microsoft.Network/virtualNetworks/subnets@2024-05-01' = {
  name: subnetName
  parent: virtualNetwork
  properties: {
    addressPrefix: subnetAddressPrefix
    networkSecurityGroup: {
      id: networkSecurityGroup.id
    }
    privateEndpointNetworkPolicies: 'Enabled'
    privateLinkServiceNetworkPolicies: 'Enabled'
  }
}

/*
 * Compute resources
 */

module jumpbox './modules/jumpbox.bicep' = {
  params: {
    administratorPassword: administratorPassword
    administratorUsername: administratorUsername
    bastionName: resolvedBastionName
    location: location
    subnetName: subnet.name
    tags: resourceTags
    virtualMachineName: resolvedVirtualMachineName
    virtualMachineSize: virtualMachineSize
    vNetName: virtualNetwork.name
  }
}

/*
 * Outputs
 */

@description('Name of the deployed jumpbox virtual machine.')
output JUMPBOX_NAME string = jumpbox.outputs.virtualMachineName

@description('Private IP address assigned to the jumpbox.')
output JUMPBOX_PRIVATE_IP string = jumpbox.outputs.privateIpAddress

@description('Name of the Azure Bastion Developer resource.')
output JUMPBOX_BASTION_NAME string = jumpbox.outputs.bastionName

@description('Name of the jumpbox subnet.')
output JUMPBOX_SUBNET_NAME string = subnet.name
