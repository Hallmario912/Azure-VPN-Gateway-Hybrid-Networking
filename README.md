# Project 17 · Azure VPN Gateway & Hybrid Network Connectivity

I built a site-to-site IPsec VPN between two Azure virtual networks in East US. One VNet stood in for an on-premises branch office. Both VPN connections reported `Connected`, and a Linux VM in the Azure-side network received `HTTP/1.0 200 OK` from the branch VM at its private address.

## Architecture

```mermaid
flowchart LR
    subgraph Azure["Azure site · 10.17.0.0/16"]
        direction TB
        Client["Test client · 10.17.1.10"]
        AzureGW["Azure VPN gateway"]
        Client --> AzureGW
    end
    subgraph Branch["Simulated branch · 10.18.0.0/16"]
        direction TB
        BranchGW["Branch VPN gateway"]
        Server["HTTP server · 10.18.1.10:8080"]
        BranchGW --> Server
    end
    AzureGW <-->|"Site-to-site IPsec / IKEv2"| BranchGW
```

| Site | Workload subnet | Gateway subnet |
| --- | --- | --- |
| Azure | `10.17.1.0/24` | `10.17.255.0/27` |
| Simulated branch | `10.18.1.0/24` | `10.18.255.0/27` |

[main.bicep](main.bicep) creates the VNets, two Basic route-based VPN gateways, two Standard static public IPs, two local network gateway definitions, and two site-to-site connections. Each peer definition maps the opposite gateway's public IP to its private network. Both connections use the same pre-shared key, passed as a secure deployment parameter.

[test-vms.bicep](test-vms.bicep) creates the temporary Ubuntu test machines. The Azure-side VM has a public IP for Run Command's outbound access, and its NSG denies inbound connections. The branch server has only a private IP. Its NSG allows TCP 8080 from `10.17.1.10` and denies other inbound connections. Cloud-init starts the branch HTTP service.

## Deploy and verify

Run the following from the repository root in PowerShell 7 with Azure CLI signed in. The gateways and VM test resources are billable while provisioned.

```powershell
$rg = 'rg-p17-vpn'
$vpnSharedKey = [Convert]::ToHexString(
    [System.Security.Cryptography.RandomNumberGenerator]::GetBytes(32)
)

az group create --name $rg --location eastus --output table
az deployment group create --name p17-vpn --resource-group $rg `
    --template-file .\main.bicep --parameters "vpnSharedKey=$vpnSharedKey" `
    --confirm-with-what-if
```

The VPN preview showed 10 creates. Once deployment completes, check both status values.

```powershell
$connections = 'conn-vnet-p17-azure-to-peer', 'conn-vnet-p17-branch-to-peer'

foreach ($connection in $connections) {
    az network vpn-connection show --resource-group $rg --name $connection `
        --query "{Connection:name,Status:connectionStatus,Provisioning:provisioningState}" `
        --output table
}
```

Deploy the test VMs using an existing SSH **public** key. The VM size used in the lab was `Standard_D2s_v6`.

```powershell
$sshPublicKey = (Get-Content -LiteralPath "$env:USERPROFILE\.ssh\id_rsa.pub" -Raw).Trim()

az deployment group create --name p17-test-vms --resource-group $rg `
    --template-file .\test-vms.bicep `
    --parameters "sshPublicKey=$sshPublicKey" "adminUsername=labadmin" "vmSize=Standard_D2s_v6" `
    --confirm-with-what-if

az vm run-command invoke --resource-group $rg --name vm-p17-azure `
    --command-id RunShellScript `
    --scripts 'curl --fail --silent --show-error --include --connect-timeout 5 --max-time 15 http://10.18.1.10:8080/' `
    --query "value[0].message" --output tsv
```

The branch VM returned `200 OK` and the body `Project 17: response from the simulated branch.` This verified that a private HTTP request crossed the VPN and the response came back.

## Troubleshooting

| Symptom | Diagnosis and resolution |
| --- | --- |
| Bicep reported `BCP035` on the VPN connection gateway references | Added the empty `properties` objects the Bicep schema expects on those resource references. The template then compiled. |
| Bicep flagged the literal VM username | Made `adminUsername` a template parameter and supplied `labadmin` at deployment. |
| The test VM preview failed with `QuotaExceeded` | Both `Standard_D2s_v5` VMs needed four vCPUs, and East US had zero DSv5 family quota. Checked regional and family quota, then selected `Standard_D2s_v6` because the Dsv6 family had ten vCPUs available. |
| The quota filter failed with a string-versus-integer comparison | Retrieved JSON with `az vm list-usage` and converted the quota values to integers in PowerShell. The next preview showed seven creates and ten VPN resources to ignore. |

## Evidence

**Deployment preview and result**

![Ten resources planned and deployment succeeded](screenshots/02-network-deployment-succeeded.webp)

**Both VPN connections established**

![Azure and simulated branch connections both show Connected](screenshots/03-vpn-connections-connected.webp)

**Private application traffic verified**

![Azure-side VM receives HTTP 200 and the test response from the private branch VM](screenshots/06-private-http-200-ok.webp)

**Troubleshooting captures**

![Bicep BCP035 warnings on the VPN connection resource](screenshots/01-bicep-gateway-reference-warning.webp)

![Azure CLI quota filter failed on a string-versus-integer comparison](screenshots/05-quota-filter-type-error.png)


## Cleanup

The resource group is dedicated to this lab. Delete it after verification and confirm that `az group exists` returns `false`.

```powershell
az group delete --name rg-p17-vpn --yes
az group exists --name rg-p17-vpn
```
