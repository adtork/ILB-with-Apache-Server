# ILB with Apache Server

A self-contained Azure lab that demonstrates an **Internal Load Balancer (ILB)** in front of two Apache backend VMs, reached from a client VM in a separate VNet over **VNet peering**. None of the VMs have public IPs — access is via **Azure Serial Console**.

## Topology

```
   ┌───────────────────────── westus2 / ILB-Apache-Lab-RG ─────────────────────────┐
   │                                                                               │
   │   VNet1 (10.0.0.0/16)                  VNet2 (10.1.0.0/16)                    │
   │   ┌───────────────────┐                ┌─────────────────────────────────┐    │
   │   │ ClientSubnet      │   peering      │ BackendSubnet (10.1.1.0/24)     │    │
   │   │ 10.0.1.0/24       │ <===========>  │                                 │    │
   │   │                   │                │   ILB Frontend  10.1.1.10:80    │    │
   │   │   ClientVM        │   curl/ping    │     │                           │    │
   │   │   (Ubuntu)        │ ─────────────► │     ├──► VM1 (Apache "VM1")     │    │
   │   │                   │                │     └──► VM2 (Apache "VM2")     │    │
   │   └───────────────────┘                └─────────────────────────────────┘    │
   └───────────────────────────────────────────────────────────────────────────────┘
```

| Resource                 | Value                                  |
| ------------------------ | -------------------------------------- |
| Region                   | `westus2`                              |
| Resource Group           | `ILB-Apache-Lab-RG`                    |
| VNet1 / Subnet           | `10.0.0.0/16` / `10.0.1.0/24`          |
| VNet2 / Subnet           | `10.1.0.0/16` / `10.1.1.0/24`          |
| ILB Frontend IP          | `10.1.1.10` (Standard SKU, internal)   |
| Backend VMs              | `VM1`, `VM2` (Ubuntu 22.04 + Apache)   |
| Health Probe / LB rule   | TCP 80                                 |
| Admin username           | `Azureuser`                            |
| Admin password           | `Azureuser123!`                        |
| Public IPs               | **None** — Serial Console only         |
| VM size                  | `Standard_B1s`                         |

## What gets deployed

* 1 resource group, 2 VNets + peering (both directions)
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

1. Open the Azure portal → `ClientVM` → **Serial console**, log in with `Azureuser` / `Azureuser123!`.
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

> **Heads-up on credentials.** The default password `Azureuser123!` contains the username `Azureuser`, which Azure VM password validation usually rejects. If `az vm create` / Bicep / Terraform fails with `InvalidPassword` ("password cannot contain the username"), override either the username or password at deploy time, e.g. `./deploy.sh` after `export AZURE_PASSWORD='AzLab#Pass2026!'`, or pass `-AdminPassword 'AzLab#Pass2026!'` to `deploy.ps1`, or `--parameters adminPassword=...` for Bicep, or `-var admin_password=...` for Terraform.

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
