# Remove o LimpezaPC: tarefa agendada, atalhos e (opcionalmente) os dados.
# Normalmente chamado por Remover.bat.

param([switch]$RemoverDados, [switch]$NaoInterativo)

$ErrorActionPreference = 'SilentlyContinue'
Import-Module (Join-Path $PSScriptRoot 'LimpezaPC.Core.psm1') -Force
$P = Get-LpcPaths

Unregister-ScheduledTask -TaskName 'LimpezaPC' -Confirm:$false
Write-Host 'Tarefa agendada removida.'

Remove-Item -LiteralPath (Join-Path ([Environment]::GetFolderPath('Programs')) 'LimpezaPC') -Recurse -Force
Write-Host 'Atalhos do Menu Iniciar removidos.'

if (-not $RemoverDados -and -not $NaoInterativo) {
    Write-Host ''
    Write-Host "Os dados ficam em $($P.DataRoot): configuração, logs, backups do registro e QUARENTENA (arquivos que ainda dá para recuperar)."
    $RemoverDados = (Read-Host 'Apagar também os dados? [s/N]') -match '^(s|sim|y|yes)$'
}
if ($RemoverDados) {
    Get-ChildItem -LiteralPath $P.DataRoot -Force | Where-Object { $_.FullName -ne $P.AppRoot } | Remove-Item -Recurse -Force
    Write-Host 'Dados removidos.'
}

# Remove a cópia instalada do programa (se este script estiver rodando dela)
$instalado = Join-Path $env:LOCALAPPDATA 'LimpezaPC\app'
if ($P.AppRoot -eq $instalado) {
    Write-Host 'Removendo os arquivos do programa...'
    Start-Process cmd.exe -ArgumentList '/c', "timeout /t 2 >nul & rd /s /q `"$instalado`"" -WindowStyle Hidden
}
Write-Host 'LimpezaPC removido.'
