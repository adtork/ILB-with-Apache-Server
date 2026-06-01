#!/usr/bin/env bash
# Deploy: ILB with Apache Server lab via Azure CLI
set -euo pipefail

LOCATION="westus2"
RG="ILB-Apache-Lab-RG"
ADMIN_USER="azureuser"
ADMIN_PW="AzLab#Pass2026!"
VM_SIZE="Standard_B2als_v2"
IMAGE="Ubuntu2204"

VNET1="vnet1-client"
VNET2="vnet2-backend"
SUBNET1="ClientSubnet"
SUBNET2="BackendSubnet"
CLIENT_NSG="ClientNSG"
BACKEND_NSG="BackendNSG"
LB="ilb-apache"
LB_FRONTEND_IP="10.1.1.10"
LB_PROBE="health-port80"
LB_RULE="rule-port80"
LB_BEPOOL="apache-pool"

CI_DIR="$(cd "$(dirname "$0")/../cloud-init" && pwd)"

echo "==> Creating resource group $RG in $LOCATION"
az group create -n "$RG" -l "$LOCATION" -o none

echo "==> Creating NSGs"
az network nsg create -g "$RG" -n "$CLIENT_NSG" -l "$LOCATION" -o none
az network nsg create -g "$RG" -n "$BACKEND_NSG" -l "$LOCATION" -o none

echo "==> Backend NSG rules (HTTP + ICMP from VNet1)"
az network nsg rule create -g "$RG" --nsg-name "$BACKEND_NSG" \
  -n Allow-HTTP-FromVNet1 --priority 1000 --access Allow --direction Inbound \
  --protocol Tcp --source-address-prefixes 10.0.0.0/16 --source-port-ranges '*' \
  --destination-address-prefixes '*' --destination-port-ranges 80 -o none

az network nsg rule create -g "$RG" --nsg-name "$BACKEND_NSG" \
  -n Allow-ICMP-FromVNet1 --priority 1010 --access Allow --direction Inbound \
  --protocol Icmp --source-address-prefixes 10.0.0.0/16 --source-port-ranges '*' \
  --destination-address-prefixes '*' --destination-port-ranges '*' -o none

az network nsg rule create -g "$RG" --nsg-name "$BACKEND_NSG" \
  -n Allow-LB-Probe --priority 1020 --access Allow --direction Inbound \
  --protocol Tcp --source-address-prefixes AzureLoadBalancer --source-port-ranges '*' \
  --destination-address-prefixes '*' --destination-port-ranges 80 -o none

echo "==> Creating NAT Gateways (so VMs can reach the internet without public IPs)"
az network public-ip create -g "$RG" -n nat-pip-client  -l "$LOCATION" --sku Standard --allocation-method Static -o none
az network public-ip create -g "$RG" -n nat-pip-backend -l "$LOCATION" --sku Standard --allocation-method Static -o none
az network nat gateway create -g "$RG" -n natgw-client  -l "$LOCATION" --public-ip-addresses nat-pip-client  --idle-timeout 10 -o none
az network nat gateway create -g "$RG" -n natgw-backend -l "$LOCATION" --public-ip-addresses nat-pip-backend --idle-timeout 10 -o none

echo "==> Creating VNets and subnets"
az network vnet create -g "$RG" -n "$VNET1" -l "$LOCATION" \
  --address-prefixes 10.0.0.0/16 \
  --subnet-name "$SUBNET1" --subnet-prefixes 10.0.1.0/24 \
  --nsg "$CLIENT_NSG" -o none

az network vnet create -g "$RG" -n "$VNET2" -l "$LOCATION" \
  --address-prefixes 10.1.0.0/16 \
  --subnet-name "$SUBNET2" --subnet-prefixes 10.1.1.0/24 \
  --nsg "$BACKEND_NSG" -o none

echo "==> Attaching NAT Gateways to subnets"
az network vnet subnet update -g "$RG" --vnet-name "$VNET1" -n "$SUBNET1" --nat-gateway natgw-client  -o none
az network vnet subnet update -g "$RG" --vnet-name "$VNET2" -n "$SUBNET2" --nat-gateway natgw-backend -o none

echo "==> Peering VNets in both directions"
V1ID=$(az network vnet show -g "$RG" -n "$VNET1" --query id -o tsv)
V2ID=$(az network vnet show -g "$RG" -n "$VNET2" --query id -o tsv)
az network vnet peering create -g "$RG" -n "$VNET1-to-$VNET2" \
  --vnet-name "$VNET1" --remote-vnet "$V2ID" --allow-vnet-access -o none
az network vnet peering create -g "$RG" -n "$VNET2-to-$VNET1" \
  --vnet-name "$VNET2" --remote-vnet "$V1ID" --allow-vnet-access -o none

echo "==> Creating Internal Load Balancer"
az network lb create -g "$RG" -n "$LB" -l "$LOCATION" --sku Standard \
  --vnet-name "$VNET2" --subnet "$SUBNET2" \
  --private-ip-address "$LB_FRONTEND_IP" \
  --frontend-ip-name fe --backend-pool-name "$LB_BEPOOL" -o none

az network lb probe create -g "$RG" --lb-name "$LB" -n "$LB_PROBE" \
  --protocol Tcp --port 80 -o none

az network lb rule create -g "$RG" --lb-name "$LB" -n "$LB_RULE" \
  --protocol Tcp --frontend-port 80 --backend-port 80 \
  --frontend-ip-name fe --backend-pool-name "$LB_BEPOOL" \
  --probe-name "$LB_PROBE" --idle-timeout 4 --enable-tcp-reset true -o none

echo "==> Creating NICs for backend VMs"
LB_BEPOOL_ID=$(az network lb address-pool show -g "$RG" --lb-name "$LB" -n "$LB_BEPOOL" --query id -o tsv)

for i in 1 2; do
  az network nic create -g "$RG" -n "VM${i}-nic" -l "$LOCATION" \
    --vnet-name "$VNET2" --subnet "$SUBNET2" \
    --lb-address-pools "$LB_BEPOOL_ID" \
    --private-ip-address "10.1.1.$((3+i))" -o none
done

echo "==> Creating ClientVM NIC"
az network nic create -g "$RG" -n "ClientVM-nic" -l "$LOCATION" \
  --vnet-name "$VNET1" --subnet "$SUBNET1" -o none

echo "==> Creating VM1 and VM2 (Apache backends)"
az vm create -g "$RG" -n VM1 -l "$LOCATION" --size "$VM_SIZE" \
  --image "$IMAGE" --nics VM1-nic \
  --admin-username "$ADMIN_USER" --admin-password "$ADMIN_PW" \
  --authentication-type password \
  --custom-data "$CI_DIR/apache-vm1.yaml" -o none &

az vm create -g "$RG" -n VM2 -l "$LOCATION" --size "$VM_SIZE" \
  --image "$IMAGE" --nics VM2-nic \
  --admin-username "$ADMIN_USER" --admin-password "$ADMIN_PW" \
  --authentication-type password \
  --custom-data "$CI_DIR/apache-vm2.yaml" -o none &

echo "==> Creating ClientVM"
az vm create -g "$RG" -n ClientVM -l "$LOCATION" --size "$VM_SIZE" \
  --image "$IMAGE" --nics ClientVM-nic \
  --admin-username "$ADMIN_USER" --admin-password "$ADMIN_PW" \
  --authentication-type password \
  --custom-data "$CI_DIR/client.yaml" -o none &

wait

echo "==> Enabling boot diagnostics (managed storage) for Serial Console"
for v in VM1 VM2 ClientVM; do
  az vm boot-diagnostics enable -g "$RG" -n "$v" -o none
done

echo
echo "Deployment complete."
echo "  ILB frontend : http://$LB_FRONTEND_IP/"
echo "  VM1 private  : 10.1.1.4"
echo "  VM2          : 10.1.1.5"
echo "  Client (RG $RG, VNet $VNET1) — access via Serial Console."
