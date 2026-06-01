#!/usr/bin/env bash
set -euo pipefail
LOCATION="westus2"
RG="ILB-Apache-Lab-RG"
az group create -n "$RG" -l "$LOCATION" -o none
az deployment group create -g "$RG" -f "$(dirname "$0")/main.bicep" -o table
