# Deploy: ILB with Apache Server lab via Azure PowerShell (Az module)
# Requires: Az.Accounts, Az.Resources, Az.Network, Az.Compute
[CmdletBinding()]
param(
    [string]$Location          = 'westus2',
    [string]$ResourceGroupName = 'ILB-Apache-Lab-RG',
    [string]$AdminUsername     = 'azureuser',
    [string]$AdminPassword     = 'AzLab#Pass2026!',
    [string]$VmSize            = 'Standard_B2als_v2'
)

$ErrorActionPreference = 'Stop'

if (-not (Get-AzContext)) { Connect-AzAccount | Out-Null }

$ciDir   = Join-Path $PSScriptRoot '..\cloud-init' | Resolve-Path
$ciVM1   = (Get-Content (Join-Path $ciDir 'apache-vm1.yaml') -Raw)
$ciVM2   = (Get-Content (Join-Path $ciDir 'apache-vm2.yaml') -Raw)
$ciCli   = (Get-Content (Join-Path $ciDir 'client.yaml')     -Raw)

Write-Host "==> Resource group $ResourceGroupName in $Location"
New-AzResourceGroup -Name $ResourceGroupName -Location $Location -Force | Out-Null

Write-Host "==> NSGs and rules"
$ruleHttp = New-AzNetworkSecurityRuleConfig -Name 'Allow-HTTP-FromVNet1' -Priority 1000 `
    -Access Allow -Direction Inbound -Protocol Tcp `
    -SourceAddressPrefix '10.0.0.0/16' -SourcePortRange '*' `
    -DestinationAddressPrefix '*' -DestinationPortRange 80
$ruleIcmp = New-AzNetworkSecurityRuleConfig -Name 'Allow-ICMP-FromVNet1' -Priority 1010 `
    -Access Allow -Direction Inbound -Protocol Icmp `
    -SourceAddressPrefix '10.0.0.0/16' -SourcePortRange '*' `
    -DestinationAddressPrefix '*' -DestinationPortRange '*'
$ruleLb   = New-AzNetworkSecurityRuleConfig -Name 'Allow-LB-Probe' -Priority 1020 `
    -Access Allow -Direction Inbound -Protocol Tcp `
    -SourceAddressPrefix 'AzureLoadBalancer' -SourcePortRange '*' `
    -DestinationAddressPrefix '*' -DestinationPortRange 80

$backendNsg = New-AzNetworkSecurityGroup -ResourceGroupName $ResourceGroupName `
    -Location $Location -Name 'BackendNSG' -SecurityRules $ruleHttp,$ruleIcmp,$ruleLb -Force
$clientNsg  = New-AzNetworkSecurityGroup -ResourceGroupName $ResourceGroupName `
    -Location $Location -Name 'ClientNSG' -Force

Write-Host "==> NAT Gateways (so VMs reach the internet without public IPs)"
$natPipClient = New-AzPublicIpAddress -ResourceGroupName $ResourceGroupName -Location $Location `
    -Name 'nat-pip-client' -Sku Standard -AllocationMethod Static -Force
$natPipBackend = New-AzPublicIpAddress -ResourceGroupName $ResourceGroupName -Location $Location `
    -Name 'nat-pip-backend' -Sku Standard -AllocationMethod Static -Force
$natGwClient = New-AzNatGateway -ResourceGroupName $ResourceGroupName -Location $Location `
    -Name 'natgw-client' -PublicIpAddress $natPipClient -IdleTimeoutInMinutes 10 -Sku Standard -Force
$natGwBackend = New-AzNatGateway -ResourceGroupName $ResourceGroupName -Location $Location `
    -Name 'natgw-backend' -PublicIpAddress $natPipBackend -IdleTimeoutInMinutes 10 -Sku Standard -Force

Write-Host "==> VNets, subnets, peering"
$sub1 = New-AzVirtualNetworkSubnetConfig -Name 'ClientSubnet'  -AddressPrefix '10.0.1.0/24' -NetworkSecurityGroup $clientNsg  -NatGateway $natGwClient
$sub2 = New-AzVirtualNetworkSubnetConfig -Name 'BackendSubnet' -AddressPrefix '10.1.1.0/24' -NetworkSecurityGroup $backendNsg -NatGateway $natGwBackend
$vnet1 = New-AzVirtualNetwork -ResourceGroupName $ResourceGroupName -Location $Location `
    -Name 'vnet1-client'  -AddressPrefix '10.0.0.0/16' -Subnet $sub1 -Force
$vnet2 = New-AzVirtualNetwork -ResourceGroupName $ResourceGroupName -Location $Location `
    -Name 'vnet2-backend' -AddressPrefix '10.1.0.0/16' -Subnet $sub2 -Force

Add-AzVirtualNetworkPeering -Name 'vnet1-to-vnet2' -VirtualNetwork $vnet1 -RemoteVirtualNetworkId $vnet2.Id | Out-Null
Add-AzVirtualNetworkPeering -Name 'vnet2-to-vnet1' -VirtualNetwork $vnet2 -RemoteVirtualNetworkId $vnet1.Id | Out-Null

$vnet2 = Get-AzVirtualNetwork -ResourceGroupName $ResourceGroupName -Name 'vnet2-backend'
$backendSubnet = Get-AzVirtualNetworkSubnetConfig -Name 'BackendSubnet' -VirtualNetwork $vnet2
$vnet1 = Get-AzVirtualNetwork -ResourceGroupName $ResourceGroupName -Name 'vnet1-client'
$clientSubnet  = Get-AzVirtualNetworkSubnetConfig -Name 'ClientSubnet'  -VirtualNetwork $vnet1

Write-Host "==> Internal Load Balancer"
$fe = New-AzLoadBalancerFrontendIpConfig -Name 'fe' -PrivateIpAddress '10.1.1.10' -Subnet $backendSubnet
$bepool = New-AzLoadBalancerBackendAddressPoolConfig -Name 'apache-pool'
$probe  = New-AzLoadBalancerProbeConfig -Name 'health-port80' -Protocol Tcp -Port 80 -IntervalInSeconds 5 -ProbeCount 2
$rule   = New-AzLoadBalancerRuleConfig -Name 'rule-port80' -Protocol Tcp `
    -FrontendPort 80 -BackendPort 80 -FrontendIpConfiguration $fe `
    -BackendAddressPool $bepool -Probe $probe -IdleTimeoutInMinutes 4 -EnableTcpReset
$lb = New-AzLoadBalancer -ResourceGroupName $ResourceGroupName -Name 'ilb-apache' `
    -Location $Location -Sku Standard `
    -FrontendIpConfiguration $fe -BackendAddressPool $bepool `
    -Probe $probe -LoadBalancingRule $rule -Force
$bepool = Get-AzLoadBalancerBackendAddressPoolConfig -Name 'apache-pool' -LoadBalancer $lb

Write-Host "==> NICs"
$nicVm1 = New-AzNetworkInterface -ResourceGroupName $ResourceGroupName -Location $Location `
    -Name 'VM1-nic' -Subnet $backendSubnet -PrivateIpAddress '10.1.1.4' `
    -LoadBalancerBackendAddressPool $bepool -Force
$nicVm2 = New-AzNetworkInterface -ResourceGroupName $ResourceGroupName -Location $Location `
    -Name 'VM2-nic' -Subnet $backendSubnet -PrivateIpAddress '10.1.1.5' `
    -LoadBalancerBackendAddressPool $bepool -Force
$nicCli = New-AzNetworkInterface -ResourceGroupName $ResourceGroupName -Location $Location `
    -Name 'ClientVM-nic' -Subnet $clientSubnet -Force

$secPw  = ConvertTo-SecureString $AdminPassword -AsPlainText -Force
$cred   = New-Object System.Management.Automation.PSCredential ($AdminUsername, $secPw)

function New-LabVM($name, $nicId, $cloudInit) {
    $vm = New-AzVMConfig -VMName $name -VMSize $VmSize
    $vm = Set-AzVMOperatingSystem -VM $vm -Linux -ComputerName $name `
        -Credential $cred -DisablePasswordAuthentication:$false `
        -CustomData $cloudInit
    $vm = Set-AzVMSourceImage -VM $vm `
        -PublisherName 'Canonical' -Offer '0001-com-ubuntu-server-jammy' `
        -Skus '22_04-lts-gen2' -Version 'latest'
    $vm = Add-AzVMNetworkInterface -VM $vm -Id $nicId
    $vm = Set-AzVMBootDiagnostic -VM $vm -Enable
    New-AzVM -ResourceGroupName $ResourceGroupName -Location $Location -VM $vm | Out-Null
}

Write-Host "==> Creating VM1, VM2, ClientVM"
New-LabVM -name 'VM1'      -nicId $nicVm1.Id -cloudInit $ciVM1
New-LabVM -name 'VM2'      -nicId $nicVm2.Id -cloudInit $ciVM2
New-LabVM -name 'ClientVM' -nicId $nicCli.Id -cloudInit $ciCli

Write-Host ""
Write-Host "Deployment complete."
Write-Host "  ILB frontend : http://10.1.1.10/"
Write-Host "  VM1 private  : 10.1.1.4"
Write-Host "  VM2 private  : 10.1.1.5"
Write-Host "  Access ClientVM via the Azure portal Serial Console."
