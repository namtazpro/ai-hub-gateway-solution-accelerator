using './main.bicep'

var azdEnvironmentName = readEnvironmentVariable('AZURE_ENV_NAME', 'citadel-dev')

param environmentName = azdEnvironmentName
param location = readEnvironmentVariable('AZURE_LOCATION', 'swedencentral')
param vNetName = readEnvironmentVariable('VNET_NAME', 'REQUIRED-VNET-NAME')

param subnetName = readEnvironmentVariable('JUMPBOX_SUBNET_NAME', 'snet-jumpbox')
param subnetAddressPrefix = readEnvironmentVariable('JUMPBOX_SUBNET_PREFIX', '10.170.1.0/27')

param virtualMachineSize = readEnvironmentVariable('JUMPBOX_VM_SIZE', 'Standard_D2als_v7')
param administratorUsername = readEnvironmentVariable('JUMPBOX_ADMIN_USERNAME', 'azureadmin')
param administratorPassword = readEnvironmentVariable('JUMPBOX_ADMIN_PASSWORD', 'REQUIRED-JUMPBOX-PASSWORD')

param tags = {
  'azd-env-name': azdEnvironmentName
  component: 'jumpbox-addon'
}
