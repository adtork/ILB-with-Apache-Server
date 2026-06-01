#!/usr/bin/env bash
set -euo pipefail
RG="ILB-Apache-Lab-RG"
echo "Running terraform destroy ..."
terraform -chdir="$(dirname "$0")" destroy -auto-approve
echo "(If anything was left behind, run: az group delete -n $RG --yes --no-wait)"
