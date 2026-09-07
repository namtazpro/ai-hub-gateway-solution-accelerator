metadata name = 'Private Windows jumpbox'
metadata description = 'Deploys a Trusted Launch Windows jumpbox without a public IP and provides browser-based access through Azure Bastion Developer.'

@description('Name of the jumpbox virtual machine.')
param virtualMachineName string

@description('Azure region for the jumpbox resources.')
param location string

@description('Size of the jumpbox virtual machine.')
param virtualMachineSize string

@description('Local administrator username for the jumpbox.')
param administratorUsername string

@secure()
@minLength(12)
@description('Local administrator password for the jumpbox.')
param administratorPassword string

@description('Name of the existing virtual network that contains the jumpbox subnet.')
param vNetName string

@description('Name of the existing subnet used by the jumpbox.')
param subnetName string

@description('Name of the Azure Bastion Developer resource.')
param bastionName string

@description('Tags applied to the jumpbox resources.')
param tags object

resource virtualNetwork 'Microsoft.Network/virtualNetworks@2024-05-01' existing = {
  name: vNetName
}

resource subnet 'Microsoft.Network/virtualNetworks/subnets@2024-05-01' existing = {
  name: subnetName
  parent: virtualNetwork
}

resource networkInterface 'Microsoft.Network/networkInterfaces@2024-05-01' = {
  name: 'nic-${virtualMachineName}'
  location: location
  tags: tags
  properties: {
    enableAcceleratedNetworking: false
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: {
            id: subnet.id
          }
        }
      }
    ]
  }
}

resource virtualMachine 'Microsoft.Compute/virtualMachines@2024-11-01' = {
  name: virtualMachineName
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    hardwareProfile: {
      vmSize: virtualMachineSize
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: networkInterface.id
          properties: {
            deleteOption: 'Delete'
          }
        }
      ]
    }
    osProfile: {
      computerName: take(replace(virtualMachineName, '-', ''), 15)
      adminUsername: administratorUsername
      adminPassword: administratorPassword
      windowsConfiguration: {
        enableAutomaticUpdates: true
        provisionVMAgent: true
        patchSettings: {
          assessmentMode: 'AutomaticByPlatform'
          patchMode: 'AutomaticByPlatform'
        }
      }
    }
    securityProfile: {
      securityType: 'TrustedLaunch'
      uefiSettings: {
        secureBootEnabled: true
        vTpmEnabled: true
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftWindowsServer'
        offer: 'WindowsServer'
        sku: '2022-datacenter-azure-edition'
        version: 'latest'
      }
      osDisk: {
        caching: 'ReadWrite'
        createOption: 'FromImage'
        deleteOption: 'Delete'
        managedDisk: {
          storageAccountType: 'StandardSSD_LRS'
        }
      }
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
}

// Developer SKU uses shared service infrastructure and requires neither a public IP nor AzureBastionSubnet.
resource bastion 'Microsoft.Network/bastionHosts@2024-10-01' = {
  name: bastionName
  location: location
  tags: tags
  sku: {
    name: 'Developer'
  }
  properties: {
    virtualNetwork: {
      id: virtualNetwork.id
    }
  }
}

@description('Name of the deployed jumpbox virtual machine.')
output virtualMachineName string = virtualMachine.name

@description('Resource ID of the deployed jumpbox virtual machine.')
output virtualMachineId string = virtualMachine.id

@description('Private IP address assigned to the jumpbox.')
output privateIpAddress string = networkInterface.properties.ipConfigurations[0].properties.privateIPAddress

@description('Name of the Azure Bastion Developer resource.')
output bastionName string = bastion.name
