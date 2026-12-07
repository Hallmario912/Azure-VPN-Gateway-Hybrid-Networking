targetScope = 'resourceGroup'

param location string = resourceGroup().location

@secure()
param vpnSharedKey string

var sites = [
  {
    name: 'vnet-p17-azure'
    addressSpace: '10.17.0.0/16'
    workloadSubnet: '10.17.1.0/24'
    gatewaySubnet: '10.17.255.0/27'
  }
  {
    name: 'vnet-p17-branch'
    addressSpace: '10.18.0.0/16'
    workloadSubnet: '10.18.1.0/24'
    gatewaySubnet: '10.18.255.0/27'
  }
]

resource networks 'Microsoft.Network/virtualNetworks@2024-05-01' = [for site in sites: {
  name: site.name
  location: location
  properties: {
    addressSpace: {
      addressPrefixes: [site.addressSpace]
    }
    subnets: [
      {
        name: 'Workload'
        properties: {
          addressPrefix: site.workloadSubnet
        }
      }
      {
        name: 'GatewaySubnet'
        properties: {
          addressPrefix: site.gatewaySubnet
        }
      }
    ]
  }
}]

// Each site has a public VPN endpoint. Workload subnets use private addresses.
resource gatewayPublicIps 'Microsoft.Network/publicIPAddresses@2024-05-01' = [for site in sites: {
  name: 'pip-${site.name}-vpn'
  location: location
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
    publicIPAddressVersion: 'IPv4'
  }
}]

resource vpnGateways 'Microsoft.Network/virtualNetworkGateways@2024-03-01' = [for (site, i) in sites: {
  name: 'vng-${site.name}'
  location: location
  properties: {
    gatewayType: 'Vpn'
    vpnType: 'RouteBased'
    activeActive: false
    enableBgp: false
    sku: {
      name: 'Basic'
      tier: 'Basic'
    }
    ipConfigurations: [
      {
        name: 'gateway-ipconfig'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          publicIPAddress: {
            id: gatewayPublicIps[i].id
          }
          subnet: {
            id: '${networks[i].id}/subnets/GatewaySubnet'
          }
        }
      }
    ]
  }
}]

// Each local network gateway describes the opposite site's public IP and private network.
resource peerSites 'Microsoft.Network/localNetworkGateways@2024-05-01' = [for (site, i) in sites: {
  name: 'lng-${site.name}-peer'
  location: location
  properties: {
    gatewayIpAddress: gatewayPublicIps[1 - i].properties.ipAddress!
    localNetworkAddressSpace: {
      addressPrefixes: [sites[1 - i].addressSpace]
    }
  }
  dependsOn: [
    vpnGateways[1 - i]
  ]
}]

resource vpnConnections 'Microsoft.Network/connections@2024-01-01' = [for (site, i) in sites: {
  name: 'conn-${site.name}-to-peer'
  location: location
  properties: {
    connectionType: 'IPsec'
    connectionProtocol: 'IKEv2'
    enableBgp: false
    sharedKey: vpnSharedKey
    virtualNetworkGateway1: {
      id: vpnGateways[i].id
      properties: {}
    }
    localNetworkGateway2: {
      id: peerSites[i].id
      properties: {}
    }
  }
}]

output azureNetworkId string = networks[0].id
output branchNetworkId string = networks[1].id
