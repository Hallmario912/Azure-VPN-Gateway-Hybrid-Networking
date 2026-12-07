targetScope = 'resourceGroup'

param sshPublicKey string
param adminUsername string
param vmSize string = 'Standard_D2s_v5'
param location string = resourceGroup().location

var clientIp = '10.17.1.10'
var serverIp = '10.18.1.10'
var testPort = 8080

var hosts = [
  {
    name: 'vm-p17-azure'
    vnet: 'vnet-p17-azure'
    ip: clientIp
    isClient: true
  }
  {
    name: 'vm-p17-branch'
    vnet: 'vnet-p17-branch'
    ip: serverIp
    isClient: false
  }
]

var serverCloudInit = '''
#cloud-config
write_files:
  - path: /var/www/p17/index.html
    content: |
      Project 17: response from the simulated branch.
  - path: /etc/systemd/system/p17-http.service
    content: |
      [Unit]
      Description=Project 17 private HTTP test
      After=network.target
      [Service]
      User=nobody
      ExecStart=/usr/bin/python3 -m http.server 8080 --bind 10.18.1.10 --directory /var/www/p17
      Restart=on-failure
      [Install]
      WantedBy=multi-user.target
runcmd:
  - [systemctl, daemon-reload]
  - [systemctl, enable, --now, p17-http.service]
'''

resource networks 'Microsoft.Network/virtualNetworks@2024-05-01' existing = [for host in hosts: {
  name: host.vnet
}]

var allowPrivateHttp = {
  name: 'AllowLabHttpFromAzureVm'
  properties: {
    priority: 100
    direction: 'Inbound'
    access: 'Allow'
    protocol: 'Tcp'
    sourcePortRange: '*'
    destinationPortRange: string(testPort)
    sourceAddressPrefix: clientIp
    destinationAddressPrefix: serverIp
  }
}

var denyOtherInbound = {
  name: 'DenyOtherInbound'
  properties: {
    priority: 200
    direction: 'Inbound'
    access: 'Deny'
    protocol: '*'
    sourcePortRange: '*'
    destinationPortRange: '*'
    sourceAddressPrefix: '*'
    destinationAddressPrefix: '*'
  }
}

resource securityGroups 'Microsoft.Network/networkSecurityGroups@2024-05-01' = [for host in hosts: {
  name: 'nsg-${host.name}'
  location: location
  properties: {
    securityRules: host.isClient ? [denyOtherInbound] : [allowPrivateHttp, denyOtherInbound]
  }
}]

// The test client needs explicit outbound access for Azure VM Run Command.
resource clientPublicIp 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: 'pip-p17-test-client'
  location: location
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
    publicIPAddressVersion: 'IPv4'
  }
}

resource networkInterfaces 'Microsoft.Network/networkInterfaces@2024-05-01' = [for (host, i) in hosts: {
  name: 'nic-${host.name}'
  location: location
  properties: {
    networkSecurityGroup: {
      id: securityGroups[i].id
    }
    ipConfigurations: [
      {
        name: 'private-ip'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: host.ip
          subnet: {
            id: '${networks[i].id}/subnets/Workload'
          }
          publicIPAddress: host.isClient ? { id: clientPublicIp.id } : null
        }
      }
    ]
  }
}]

resource testVms 'Microsoft.Compute/virtualMachines@2024-11-01' = [for (host, i) in hosts: {
  name: host.name
  location: location
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    osProfile: {
      computerName: host.name
      adminUsername: adminUsername
      customData: host.isClient ? null : base64(serverCloudInit)
      linuxConfiguration: {
        disablePasswordAuthentication: true
        provisionVMAgent: true
        ssh: {
          publicKeys: [
            {
              path: '/home/${adminUsername}/.ssh/authorized_keys'
              keyData: sshPublicKey
            }
          ]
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
        publisher: 'Canonical'
        offer: '0001-com-ubuntu-server-jammy'
        sku: '22_04-lts-gen2'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        deleteOption: 'Delete'
        managedDisk: {
          storageAccountType: 'Standard_LRS'
        }
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: networkInterfaces[i].id
        }
      ]
    }
  }
}]

output testUrl string = 'http://${serverIp}:${testPort}/'
