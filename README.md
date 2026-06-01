# Simple ILB with Apache Server

A self-contained Azure lab that demonstrates an **Internal Load Balancer (ILB)** in front of two Apache backend VMs, reached from a client VM in a separate VNet over **VNet peering**. None of the VMs have public IPs — access is via **Azure Serial Console**. **NatGW** solely used to private SNAT for Apache config for the deployment to work! 

## Topology

```mermaid
flowchart LR
    subgraph RG["Resource Group: ILB-Apache-Lab-RG (westus2)"]
      subgraph VNet1["VNet1 — 10.0.0.0/16"]
        subgraph CS["ClientSubnet — 10.0.1.0/24"]
          Client["ClientVM<br/>Ubuntu 22.04"]
        end
        NGW1{{"natgw-client<br/>(SNAT egress)"}}
      end
      subgraph VNet2["VNet2 — 10.1.0.0/16"]
        subgraph BS["BackendSubnet — 10.1.1.0/24"]
          ILB(["ILB frontend<br/>10.1.1.10:80"])
          VM1["VM1 — 10.1.1.4<br/>Apache 'VM1'"]
          VM2["VM2 — 10.1.1.5<br/>Apache 'VM2'"]
        end
        NGW2{{"natgw-backend<br/>(SNAT egress)"}}
      end
      Client -- "curl :80 / ping" --> ILB
      Client -. "ping (ICMP)" .-> VM1
      Client -. "ping (ICMP)" .-> VM2
      ILB --> VM1
      ILB --> VM2
      CS -.->|outbound| NGW1
      BS -.->|outbound| NGW2
      NGW1 -.-> Internet((Internet))
      NGW2 -.-> Internet
    end
    VNet1 <== "VNet peering<br/>(both directions)" ==> VNet2
```

> ### Why are there NAT Gateways in a "no public IPs" lab?
>
> The VMs themselves still have **no public IPs** — they remain reachable only via Serial Console. The NAT Gateways exist solely to give the subnets an explicit **outbound SNAT path to the internet** so the cloud-init step on each VM can `apt install apache2` and pull package updates.
>
> Why this is required: Azure retired **default outbound access** for new VMs on **September 30, 2025** ([announcement](https://azure.microsoft.com/en-us/updates?id=default-outbound-access-for-vms-in-azure-will-be-retired-transition-to-a-new-method-of-internet-access)). After that date, a VM with no public IP that isn't part of a Standard LB **outbound rule** or a NAT Gateway has **no internet egress** — `apt`, `curl`, image pulls, etc. all fail. Because this lab uses an **Internal** Standard LB, outbound rules aren't an option (those require a public-facing frontend), so **NAT Gateway is the correct way to provide SNAT** for the backend subnet. The client-subnet NAT Gateway is included for symmetry / future-proofing; if you don't need outbound from the client subnet you can safely remove it.
>
> Cost note: NAT Gateway is roughly $0.045/hr per gateway + data processed; for a short-lived lab this is negligible, but remember to run the cleanup script when you're done.

| Resource                 | Value                                  |
| ------------------------ | -------------------------------------- |
| Region                   | `westus2`                              |
| Resource Group           | `ILB-Apache-Lab-RG`                    |
| VNet1 / Subnet           | `10.0.0.0/16` / `10.0.1.0/24`          |
| VNet2 / Subnet           | `10.1.0.0/16` / `10.1.1.0/24`          |
| ILB Frontend IP          | `10.1.1.10` (Standard SKU, internal)   |
| Backend VMs              | `VM1`, `VM2` (Ubuntu 22.04 + Apache)   |
| Health Probe / LB rule   | TCP 80                                 |
| Admin username           | `azureuser`                            |
| Admin password           | `AzLab#Pass2026!`                      |
| Public IPs               | **None** — Serial Console only         |
| VM size                  | `Standard_B2als_v2`                    |

## What gets deployed

* 1 resource group, 2 VNets + peering (both directions)
* 2 NAT Gateways (one per subnet) — **provide outbound SNAT** so cloud-init can install Apache. Required because Azure retired default outbound access on 2025-09-30 and an Internal LB cannot provide outbound rules. See the call-out above the topology diagram for details.
* 2 NSGs:
  * **ClientNSG** on the client subnet (defaults)
  * **BackendNSG** on the backend subnet — explicit **inbound TCP 80** and **inbound ICMP** from `10.0.0.0/16`, plus `AzureLoadBalancer` probe traffic
* 1 Standard SKU Internal Load Balancer, 1 backend pool, 1 TCP:80 health probe, 1 LB rule
* 3 Linux VMs (`ClientVM`, `VM1`, `VM2`), all with **boot diagnostics enabled** (so Serial Console works) and **no public IP**
* Apache is installed on VM1/VM2 via `cloud-init`. Each VM serves an `index.html` that prints its own name so you can see the load balancer rotating between them.

## Deploy

Pick **one** of the four options. They all produce the same resources.

### 1. Azure PowerShell

```powershell
cd powershell
./deploy.ps1
```

### 2. Azure CLI (bash)

```bash
cd cli
./deploy.sh
```

### 3. Bicep

```bash
cd bicep
az group create -n ILB-Apache-Lab-RG -l westus2
az deployment group create -g ILB-Apache-Lab-RG -f main.bicep
```

or run the wrapper:

```bash
./deploy.sh
```

### 4. Terraform

```bash
cd terraform
terraform init
terraform apply -auto-approve
```

## Validate the lab

After the deployment finishes:

1. Open the Azure portal → `ClientVM` → **Serial console**, log in with `azureuser` / `AzLab#Pass2026!`.
3. Curl the ILB several times and confirm responses come back from **both** VM1 and VM2 (Azure LB uses 5-tuple hash distribution, not strict round-robin — so you may see runs of the same VM before it switches, but over many requests you'll hit both):

   ```bash
   for i in {1..10}; do curl -s http://10.1.1.10/ | grep -oE 'VM[12]'; done
   ```

3. Ping each backend VM over VNet peering (ICMP is explicitly allowed on the backend NSG):

   ```bash
   ping -c 4 10.1.1.4   # VM1
   ping -c 4 10.1.1.5   # VM2
   ```

   Note: pinging the ILB frontend (`10.1.1.10`) itself will not respond — Azure Load Balancers don't answer ICMP. Ping the backend VM IPs directly.

Apache takes 1–2 minutes after VM provisioning to finish installing via cloud-init; if `curl` initially returns nothing, wait a moment and retry.

## Clean up

Each deployment folder has its own destroy/cleanup helper:

```powershell
# PowerShell
./powershell/cleanup.ps1
```

```bash
# CLI / Bicep
./cli/cleanup.sh

# Terraform
cd terraform && terraform destroy -auto-approve
```

All of them simply delete the **`ILB-Apache-Lab-RG`** resource group, which removes the entire lab.
