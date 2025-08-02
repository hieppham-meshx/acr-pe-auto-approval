# function-app/ACRPEAutoApproval/run.ps1
# Timer-triggered function to auto-approve ACR private endpoint connections

param($Timer)

# Get resource group from environment variable
$resourceGroupName = $env:RESOURCE_GROUP_NAME

Write-Host "================== ACR PE Auto-Approval =================="
Write-Host "Execution Time: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss UTC')"
Write-Host "Resource Group: $resourceGroupName"
Write-Host "========================================================="

try {
    # Connect using Managed Identity
    Write-Host "Connecting to Azure with Managed Identity..."
    Connect-AzAccount -Identity | Out-Null
    
    # Get all ACRs in the resource group
    Write-Host "Retrieving ACRs from resource group..."
    $acrs = Get-AzContainerRegistry -ResourceGroupName $resourceGroupName
    Write-Host "Found $($acrs.Count) ACR(s)"
    
    $totalPending = 0
    $totalApproved = 0
    $totalFailed = 0
    
    foreach ($acr in $acrs) {
        Write-Host "`n--- Processing ACR: $($acr.Name) ---"
        
        # Get private endpoint connections
        $connections = Get-AzPrivateEndpointConnection `
            -PrivateLinkResourceType 'Microsoft.ContainerRegistry/registries' `
            -ResourceGroupName $resourceGroupName `
            -ServiceName $acr.Name `
            -ErrorAction SilentlyContinue
        
        if (-not $connections) {
            Write-Host "  No private endpoint connections found"
            continue
        }
        
        # Show all connections and their status
        Write-Host "  Total connections: $($connections.Count)"
        
        # Filter for pending connections
        $pendingConnections = $connections | Where-Object { 
            $_.PrivateLinkServiceConnectionState.Status -eq "Pending" 
        }
        
        $totalPending += $pendingConnections.Count
        
        if ($pendingConnections.Count -eq 0) {
            Write-Host "  ✓ No pending connections"
            continue
        }
        
        Write-Host "  ⚠ Found $($pendingConnections.Count) pending connection(s)"
        
        foreach ($connection in $pendingConnections) {
            Write-Host "  Processing: $($connection.Name)"
            Write-Host "    Private Endpoint: $($connection.PrivateEndpoint.Id.Split('/')[-1])"
            
            try {
                # Approve the connection
                $result = Approve-AzPrivateEndpointConnection `
                    -ResourceGroupName $resourceGroupName `
                    -ServiceName $acr.Name `
                    -Name $connection.Name `
                    -PrivateLinkResourceType 'Microsoft.ContainerRegistry/registries' `
                    -Description "Auto-approved by Function App at $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss UTC')" `
                    -ErrorAction Stop
                
                Write-Host "    ✅ APPROVED successfully" -ForegroundColor Green
                $totalApproved++
            }
            catch {
                Write-Host "    ❌ FAILED: $_" -ForegroundColor Red
                $totalFailed++
            }
        }
    }
    
    # Summary
    Write-Host "`n================== Summary =================="
    Write-Host "Total ACRs checked:        $($acrs.Count)"
    Write-Host "Total pending found:       $totalPending"
    Write-Host "Total approved:           $totalApproved" -ForegroundColor Green
    Write-Host "Total failed:             $totalFailed" -ForegroundColor $(if ($totalFailed -gt 0) { 'Red' } else { 'Gray' })
    Write-Host "==========================================="
    
    if ($totalApproved -gt 0) {
        Write-Host "`n✅ Successfully approved $totalApproved connection(s)" -ForegroundColor Green
    }
}
catch {
    Write-Error "Critical error in function execution: $_"
    Write-Error $_.Exception.StackTrace
    throw
}