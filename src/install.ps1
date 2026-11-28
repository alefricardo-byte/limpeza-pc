# Instalador do LimpezaPC. Normalmente chamado por Instalar.bat (na raiz do repositório).
#
# O que faz:
#   1. Copia o programa para %LOCALAPPDATA%\LimpezaPC\app (não precisa de administrador).
#   2. Cria a sua configuração (user-config.json) com perguntas simples. Tudo que é arriscado vem DESLIGADO.
#   3. Agenda a limpeza diária no Agendador de Tarefas.
#   4. Cria atalhos no Menu Iniciar (pasta "LimpezaPC").
#   5. Roda uma simulação e oferece ativar a exclusão real com uma frase de confirmação.
#
# Parâmetros:
#   -NaoInterativo   não faz perguntas (mantém o padrão seguro: só simulação)
#   -Destino         pasta de instalação (padrão: %LOCALAPPDATA%\LimpezaPC\app)

param(
    [switch]$NaoInterativo,
    [string]$Destino = (Join-Path $env:LOCALAPPDATA 'LimpezaPC\app')
)

$ErrorActionPreference = 'Stop'
$origem = Split-Path -Parent $PSScriptRoot
$Destino = $Destino.TrimEnd('\')

function Write-Etapa([string]$t) { Write-Host ''; Write-Host "== $t" -ForegroundColor Cyan }
function Read-SimNao([string]$Pergunta, [bool]$Padrao = $false) {
    if ($NaoInterativo) { return $Padrao }
    $sufixo = if ($Padrao) { '[S/n]' } else { '[s/N]' }
    $r = Read-Host "$Pergunta $sufixo"
    if (-not $r) { return $Padrao }
    return ($r -match '^(s|sim|y|yes)$')
}

Write-Host 'LimpezaPC - instalação' -ForegroundColor Green

# ----------------------------------------------------------------------
Write-Etapa "1/5 Copiando arquivos para $Destino"
if ($origem -ne $Destino) {
    if (Test-Path -LiteralPath $Destino) { Remove-Item -LiteralPath $Destino -Recurse -Force }
    New-Item -ItemType Directory -Path $Destino -Force | Out-Null
    foreach ($item in 'src', 'config', 'README.md', 'README.en.md', 'LICENSE', 'CHANGELOG.md', 'Instalar.bat', 'Remover.bat') {
        $c = Join-Path $origem $item
        if (Test-Path -LiteralPath $c) { Copy-Item -LiteralPath $c -Destination $Destino -Recurse -Force }
    }
}
# O PowerShell 5.1 precisa de UTF-8 COM BOM para ler acentos (o git pode remover o BOM).
foreach ($f in Get-ChildItem -LiteralPath (Join-Path $Destino 'src') -Include *.ps1, *.psm1 -Recurse -File) {
    $t = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
    [IO.File]::WriteAllText($f.FullName, $t, (New-Object Text.UTF8Encoding $true))
}
Import-Module (Join-Path $Destino 'src\LimpezaPC.Core.psm1') -Force
$P = Get-LpcPaths
foreach ($d in $P.DataRoot, $P.Logs, $P.Backups, $P.Quarentena) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
Write-Host "   Programa: $Destino"
Write-Host "   Dados (configuração, logs, backups, quarentena): $($P.DataRoot)"

# ----------------------------------------------------------------------
Write-Etapa '2/5 Configuração'
if (Test-Path -LiteralPath $P.UserConfig) {
    Write-Host "   Mantida a configuração existente: $($P.UserConfig)"
} else {
    Write-Host '   Por padrão, a limpeza apaga só temporários, caches do sistema e cache dos navegadores.'
    Write-Host '   Responda as perguntas abaixo para ligar o resto (Enter = Não).'
    $u = [ordered]@{ SafetyArmed = $false; Clean = [ordered]@{} }
    $u.Clean.BrowserHistory = Read-SimNao '   Limpar histórico e sessões dos navegadores?'
    $u.Clean.BrowserCookies = Read-SimNao '   Limpar cookies? (você sai de todos os sites; senhas salvas ficam)'
    $u.Clean.EmptyRecycleBin = Read-SimNao '   Esvaziar a Lixeira em toda limpeza?'
    Write-Host ''
    Write-Host '   ATENÇÃO: a próxima opção apaga TODO o conteúdo de Área de Trabalho, Downloads, Documentos,' -ForegroundColor Yellow
    Write-Host '   Músicas, Vídeos e Imagens a cada limpeza. Pastas dentro do OneDrive ficam protegidas.' -ForegroundColor Yellow
    $u.Clean.WipePersonalFolders = Read-SimNao '   Apagar o conteúdo das pastas pessoais?'
    if ($u.Clean.WipePersonalFolders) {
        $m = if ($NaoInterativo) { 'q' } else { Read-Host '   Para onde vão os arquivos? [Q]uarentena por 7 dias (recomendado) / [L]ixeira / [P]ermanente' }
        $u.PersonalDeleteMode = switch -Regex ($m) { '^[pP]' { 'Permanent' } '^[lL]' { 'RecycleBin' } default { 'Quarantine' } }
    }
    Set-LpcUserConfig $u
    Write-Host "   Configuração salva em $($P.UserConfig) (dá para editar depois)."
}
$cfg = Get-LpcConfig

# ----------------------------------------------------------------------
Write-Etapa '3/5 Agendando a limpeza'
$script = Join-Path $Destino 'src\limpeza-diaria.ps1'
$nomeTarefa = 'LimpezaPC'
if ($cfg.Schedule.Enabled) {
    $acao = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`""
    $gatilhos = @(New-ScheduledTaskTrigger -Daily -At ([datetime]::ParseExact($cfg.Schedule.DailyAt, 'HH:mm', $null)))
    if ($cfg.Schedule.AtLogon) {
        $g = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"; $g.Delay = 'PT2M'; $gatilhos += $g
    }
    $conf = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
    Register-ScheduledTask -TaskName $nomeTarefa -Action $acao -Trigger $gatilhos -Settings $conf -Force `
        -Description 'LimpezaPC: limpeza diária conforme user-config.json. Só simula até ser ativada.' | Out-Null
    $quando = "todo dia às $($cfg.Schedule.DailyAt)" + $(if ($cfg.Schedule.AtLogon) { ' e ao entrar no Windows' } else { '' })
    Write-Host "   Tarefa '$nomeTarefa' agendada: $quando."
} else {
    Write-Host '   Agendamento desligado na configuração (Schedule.Enabled = false).'
}

# ----------------------------------------------------------------------
Write-Etapa '4/5 Criando atalhos no Menu Iniciar'
$menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'LimpezaPC'
New-Item -ItemType Directory -Path $menu -Force | Out-Null
$ps = "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
$sh = New-Object -ComObject WScript.Shell
function New-Atalho([string]$Nome, [string]$Alvo, [string]$Argumentos, [string]$Icone, [int]$Janela = 1) {
    $s = $sh.CreateShortcut((Join-Path $menu "$Nome.lnk"))
    $s.TargetPath = $Alvo; $s.Arguments = $Argumentos; $s.WindowStyle = $Janela
    $s.WorkingDirectory = $Destino
    if ($Icone) { $s.IconLocation = $Icone }
    $s.Save()
}
$desinst = Join-Path $Destino 'src\desinstalador.ps1'
New-Atalho 'Desinstalador' $ps "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$desinst`"" "$env:windir\System32\appwiz.cpl,0" 7
New-Atalho 'Simular limpeza' $ps "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$script`" -Simular" "$env:windir\System32\cleanmgr.exe,0"
New-Atalho 'Ativar exclusão' $ps "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$script`" -Armar" "$env:windir\System32\shell32.dll,77"
New-Atalho 'Configurações' "$env:windir\notepad.exe" "`"$($P.UserConfig)`"" "$env:windir\System32\shell32.dll,21"
New-Atalho 'Remover LimpezaPC' (Join-Path $Destino 'Remover.bat') '' "$env:windir\System32\shell32.dll,31"
Write-Host "   Atalhos em: Menu Iniciar > LimpezaPC"

# ----------------------------------------------------------------------
Write-Etapa '5/5 Simulação (nada é apagado)'
& $script -Simular | ForEach-Object { Write-Host "   $_" }
Write-Host "   Lista completa: $($P.UltimaSimulacao)"
if ($cfg.SafetyArmed) {
    Write-Host '   A exclusão real já estava ativada.'
} elseif (-not $NaoInterativo) {
    Write-Host ''
    Write-Host '   Até você ativar, a limpeza agendada SÓ SIMULA. Para ativar agora, digite a frase abaixo.' -ForegroundColor Yellow
    $frase = Get-LpcFraseConfirmacao
    $f = Read-Host "   Digite '$frase' para ativar (ou Enter para deixar só simulando)"
    if ($f -ceq $frase) {
        Set-LpcUserConfig @{ SafetyArmed = $true }
        Write-LpcLog $P.LogLimpeza 'Exclusão real ATIVADA na instalação (frase de confirmação).'
        Write-Host '   Exclusão ativada.' -ForegroundColor Green
    } else {
        Write-Host "   Continua só simulando. Ative depois em: Menu Iniciar > LimpezaPC > Ativar exclusão."
    }
}

# Verificação de dependência: Proteção do Sistema (pontos de restauração usados pelo desinstalador)
try {
    $pr = Get-CimInstance -Namespace root/default -ClassName SystemRestoreConfig -ErrorAction Stop
    $chave = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' -ErrorAction Stop
    if ($chave.RPSessionInterval -eq 0) {
        Write-Host ''
        Write-Host '   Aviso: a Proteção do Sistema parece desligada. O desinstalador não vai conseguir criar pontos de restauração.' -ForegroundColor Yellow
        Write-Host '   Para ligar: Painel de Controle > Sistema > Proteção do Sistema > Configurar.' -ForegroundColor Yellow
    }
} catch { }

Write-Host ''
Write-Host 'Instalação concluída.' -ForegroundColor Green
