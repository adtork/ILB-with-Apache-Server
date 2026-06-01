#!/usr/bin/env bash
set -euo pipefail
RG="ILB-Apache-Lab-RG"
echo "Deleting resource group $RG ..."
az group delete -n "$RG" --yes --no-wait
echo "Delete initiated (running asynchronously)."
