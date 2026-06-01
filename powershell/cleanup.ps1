[CmdletBinding()]
param([string]$ResourceGroupName = 'ILB-Apache-Lab-RG')
$ErrorActionPreference = 'Stop'
if (-not (Get-AzContext)) { Connect-AzAccount | Out-Null }
Write-Host "Deleting resource group $ResourceGroupName ..."
Remove-AzResourceGroup -Name $ResourceGroupName -Force -AsJob | Out-Null
Write-Host "Delete initiated (running asynchronously)."
