// ILB with Apache Server - lab deployment
// Deploys 2 peered VNets, an Internal LB and two Apache backend VMs plus a client VM.
targetScope = 'resourceGroup'

@description('Azure region for all resources.')
param location string = 'westus2'

@description('Admin username for all VMs.')
param adminUsername string = 'azureuser'

@secure()
@description('Admin password for all VMs.')
param adminPassword string = 'AzLab#Pass2026!'

@description('VM size for all three VMs.')
param vmSize string = 'Standard_B2als_v2'

var vnet1Name      = 'vnet1-client'
var vnet2Name      = 'vnet2-backend'
var clientSubnet   = 'ClientSubnet'
var backendSubnet  = 'BackendSubnet'
var lbName         = 'ilb-apache'
var bepoolName     = 'apache-pool'
var probeName      = 'health-port80'
var ruleName       = 'rule-port80'
var lbFrontendIp   = '10.1.1.10'

var ciVm1 = loadFileAsBase64('../cloud-init/apache-vm1.yaml')
var ciVm2 = loadFileAsBase64('../cloud-init/apache-vm2.yaml')
var ciCli = loadFileAsBase64('../cloud-init/client.yaml')

resource clientNsg 'Microsoft.Network/networkSecurityGroups@2023-09-01' = {
  name: 'ClientNSG'
  location: location
  properties: { securityRules: [] }
}

resource backendNsg 'Microsoft.Network/networkSecurityGroups@2023-09-01' = {
  name: 'BackendNSG'
  location: location
  properties: {
    securityRules: [
      {
        name: 'Allow-HTTP-FromVNet1'
        properties: {
          priority: 1000, access: 'Allow', direction: 'Inbound', protocol: 'Tcp'
          sourceAddressPrefix: '10.0.0.0/16', sourcePortRange: '*'
          destinationAddressPrefix: '*', destinationPortRange: '80'
        }
      }
      {
        name: 'Allow-ICMP-FromVNet1'
        properties: {
          priority: 1010, access: 'Allow', direction: 'Inbound', protocol: 'Icmp'
          sourceAddressPrefix: '10.0.0.0/16', sourcePortRange: '*'
          destinationAddressPrefix: '*', destinationPortRange: '*'
        }
      }
      {
        name: 'Allow-LB-Probe'
        properties: {
          priority: 1020, access: 'Allow', direction: 'Inbound', protocol: 'Tcp'
          sourceAddressPrefix: 'AzureLoadBalancer', sourcePortRange: '*'
          destinationAddressPrefix: '*', destinationPortRange: '80'
        }
      }
    ]
  }
}

resource clientNatPip 'Microsoft.Network/publicIPAddresses@2023-09-01' = {
  name: 'nat-pip-client'
  location: location
  sku: { name: 'Standard' }
  properties: { publicIPAllocationMethod: 'Static' }
}

resource backendNatPip 'Microsoft.Network/publicIPAddresses@2023-09-01' = {
  name: 'nat-pip-backend'
  location: location
  sku: { name: 'Standard' }
  properties: { publicIPAllocationMethod: 'Static' }
}

resource clientNatGw 'Microsoft.Network/natGateways@2023-09-01' = {
  name: 'natgw-client'
  location: location
  sku: { name: 'Standard' }
  properties: {
    idleTimeoutInMinutes: 10
    publicIpAddresses: [ { id: clientNatPip.id } ]
  }
}

resource backendNatGw 'Microsoft.Network/natGateways@2023-09-01' = {
  name: 'natgw-backend'
  location: location
  sku: { name: 'Standard' }
  properties: {
    idleTimeoutInMinutes: 10
    publicIpAddresses: [ { id: backendNatPip.id } ]
  }
}

resource vnet1 'Microsoft.Network/virtualNetworks@2023-09-01' = {
  name: vnet1Name
  location: location
  properties: {
    addressSpace: { addressPrefixes: [ '10.0.0.0/16' ] }
    subnets: [
      {
        name: clientSubnet
        properties: {
          addressPrefix: '10.0.1.0/24'
          networkSecurityGroup: { id: clientNsg.id }
          natGateway: { id: clientNatGw.id }
        }
      }
    ]
  }
}

resource vnet2 'Microsoft.Network/virtualNetworks@2023-09-01' = {
  name: vnet2Name
  location: location
  properties: {
    addressSpace: { addressPrefixes: [ '10.1.0.0/16' ] }
    subnets: [
      {
        name: backendSubnet
        properties: {
          addressPrefix: '10.1.1.0/24'
          networkSecurityGroup: { id: backendNsg.id }
          natGateway: { id: backendNatGw.id }
        }
      }
    ]
  }
}

resource peer1to2 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2023-09-01' = {
  parent: vnet1
  name: 'vnet1-to-vnet2'
  properties: {
    allowVirtualNetworkAccess: true
    allowForwardedTraffic: false
    allowGatewayTransit: false
    useRemoteGateways: false
    remoteVirtualNetwork: { id: vnet2.id }
  }
}

resource peer2to1 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2023-09-01' = {
  parent: vnet2
  name: 'vnet2-to-vnet1'
  properties: {
    allowVirtualNetworkAccess: true
    allowForwardedTraffic: false
    allowGatewayTransit: false
    useRemoteGateways: false
    remoteVirtualNetwork: { id: vnet1.id }
  }
}

resource lb 'Microsoft.Network/loadBalancers@2023-09-01' = {
  name: lbName
  location: location
  sku: { name: 'Standard' }
  properties: {
    frontendIPConfigurations: [
      {
        name: 'fe'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: lbFrontendIp
          subnet: { id: '${vnet2.id}/subnets/${backendSubnet}' }
        }
      }
    ]
    backendAddressPools: [ { name: bepoolName } ]
    probes: [
      {
        name: probeName
        properties: { protocol: 'Tcp', port: 80, intervalInSeconds: 5, numberOfProbes: 2 }
      }
    ]
    loadBalancingRules: [
      {
        name: ruleName
        properties: {
          frontendIPConfiguration: { id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', lbName, 'fe') }
          backendAddressPool:      { id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', lbName, bepoolName) }
          probe:                   { id: resourceId('Microsoft.Network/loadBalancers/probes', lbName, probeName) }
          protocol: 'Tcp', frontendPort: 80, backendPort: 80
          idleTimeoutInMinutes: 4, enableTcpReset: true
        }
      }
    ]
  }
}

var backendNicNames = [ 'VM1-nic', 'VM2-nic' ]
var backendIps      = [ '10.1.1.4', '10.1.1.5' ]

resource backendNics 'Microsoft.Network/networkInterfaces@2023-09-01' = [for (n, i) in backendNicNames: {
  name: n
  location: location
  dependsOn: [ lb, vnet2 ]
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: backendIps[i]
          subnet: { id: '${vnet2.id}/subnets/${backendSubnet}' }
          loadBalancerBackendAddressPools: [
            { id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', lbName, bepoolName) }
          ]
        }
      }
    ]
  }
}]

resource clientNic 'Microsoft.Network/networkInterfaces@2023-09-01' = {
  name: 'ClientVM-nic'
  location: location
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: { id: '${vnet1.id}/subnets/${clientSubnet}' }
        }
      }
    ]
  }
}

var vms = [
  { name: 'VM1',      nicId: backendNics[0].id, customData: ciVm1 }
  { name: 'VM2',      nicId: backendNics[1].id, customData: ciVm2 }
  { name: 'ClientVM', nicId: clientNic.id,      customData: ciCli }
]

resource vm 'Microsoft.Compute/virtualMachines@2024-03-01' = [for v in vms: {
  name: v.name
  location: location
  properties: {
    hardwareProfile: { vmSize: vmSize }
    osProfile: {
      computerName: v.name
      adminUsername: adminUsername
      adminPassword: adminPassword
      customData: v.customData
      linuxConfiguration: { disablePasswordAuthentication: false }
    }
    storageProfile: {
      imageReference: {
        publisher: 'Canonical'
        offer:     '0001-com-ubuntu-server-jammy'
        sku:       '22_04-lts-gen2'
        version:   'latest'
      }
      osDisk: { createOption: 'FromImage', managedDisk: { storageAccountType: 'Standard_LRS' } }
    }
    networkProfile: {
      networkInterfaces: [ { id: v.nicId } ]
    }
    diagnosticsProfile: {
      bootDiagnostics: { enabled: true }
    }
  }
}]

output ilbFrontendIp string = lbFrontendIp
output vm1Ip string = backendIps[0]
output vm2Ip string = backendIps[1]
