# LimpezaPC - limpeza diária configurável.
#
# Tudo é controlado pela configuração (config\default-config.json + %LOCALAPPDATA%\LimpezaPC\user-config.json).
# Segurança:
#   - Enquanto "SafetyArmed" for false, o script SÓ SIMULA (nada é apagado), mesmo pela tarefa agendada.
#   - Apagar pastas pessoais é opt-in ("WipePersonalFolders": true).
#   - Pastas pessoais vão por padrão para a QUARENTENA (zip guardado por "QuarantineDays" dias).
#
# Uso:
#   limpeza-diaria.ps1 -Simular              só mostra o que seria apagado
#   limpeza-diaria.ps1 -Armar                simula e pede a frase de confirmação para ativar a exclusão real
#   limpeza-diaria.ps1 -Desarmar             volta ao modo só simulação
#   limpeza-diaria.ps1 -ListarQuarentena     lista os pacotes guardados
#   limpeza-diaria.ps1 -Restaurar <id>       devolve os arquivos de um pacote ("ultimo" = o mais recente)

param(
    [switch]$Simular,
    [switch]$Armar,
    [switch]$Desarmar,
    [switch]$ListarQuarentena,
    [string]$Restaurar
)

$ErrorActionPreference = 'SilentlyContinue'
Import-Module (Join-Path $PSScriptRoot 'LimpezaPC.Core.psm1') -Force -ErrorAction Stop
Add-Type -AssemblyName Microsoft.VisualBasic, System.IO.Compression, System.IO.Compression.FileSystem

$P = Get-LpcPaths
$cfg = Get-LpcConfig
$C = $cfg.Clean
$l = $env:LOCALAPPDATA
$frase = Get-LpcFraseConfirmacao
$restaurarPedido = $PSBoundParameters.ContainsKey('Restaurar')

# ======================================================================
#  Quarentena: listar / restaurar
# ======================================================================
function Get-Pacotes { @(Get-ChildItem -LiteralPath $P.Quarentena -Filter *.zip -File | Sort-Object Name) }

if ($ListarQuarentena) {
    $pac = Get-Pacotes
    if (-not $pac.Count) { 'Quarentena vazia.'; return }
    foreach ($z in $pac) {
        $expira = $z.CreationTime.AddDays([int]$cfg.QuarantineDays)
        "{0}  {1,10:N1} MB  apagado em {2:yyyy-MM-dd HH:mm}  expira em {3:yyyy-MM-dd}" -f $z.BaseName, ($z.Length / 1MB), $z.CreationTime, $expira
    }
    return
}

if ($restaurarPedido) {
    $pac = Get-Pacotes
    $z = if ($Restaurar -and $Restaurar -ne 'ultimo') { $pac | Where-Object BaseName -eq $Restaurar } else { $pac | Select-Object -Last 1 }
    if (-not $z) { "Pacote '$Restaurar' não encontrado. Use -ListarQuarentena."; return }
    $zip = [IO.Compression.ZipFile]::OpenRead($z.FullName)
    try {
        $man = $zip.Entries | Where-Object { $_.FullName -eq 'manifest.json' }
        $r = New-Object IO.StreamReader($man.Open())
        $manifesto = ConvertTo-LpcHashtable ($r.ReadToEnd() | ConvertFrom-Json); $r.Close()
        $ok = 0; $existentes = 0
        foreach ($e in $zip.Entries) {
            if ($e.FullName -eq 'manifest.json' -or -not $e.Name) { continue }
            $partes = $e.FullName -split '[\\/]', 2
            $raiz = $manifesto.Itens[$partes[0]]
            if (-not $raiz) { continue }
            $destino = Join-Path $raiz ($partes[1] -replace '/', '\')
            if (Test-Path -LiteralPath $destino) { $existentes++; continue }
            New-Item -ItemType Directory -Path (Split-Path -Parent $destino) -Force | Out-Null
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $destino)
            $ok++
        }
    } finally { $zip.Dispose() }
    $msg = "Restaurado o pacote $($z.BaseName): $ok arquivos devolvidos, $existentes já existiam (mantidos)."
    Write-LpcLog $P.LogLimpeza $msg
    $msg
    return
}

# ======================================================================
#  Armar / desarmar
# ======================================================================
if ($Desarmar) {
    Set-LpcUserConfig @{ SafetyArmed = $false }
    Write-LpcLog $P.LogLimpeza 'Exclusão real DESATIVADA (modo só simulação).'
    'Pronto: a limpeza agora só simula.'
    return
}
if ($Armar) {
    & $PSCommandPath -Simular | Out-Host
    ''
    "Relatório completo (lista de arquivos): $($P.UltimaSimulacao)"
    ''
    "ATENÇÃO: com a exclusão ativada, a limpeza agendada vai apagar de verdade tudo o que aparece acima."
    $f = Read-Host "Para ativar, digite exatamente: $frase"
    if ($f -ceq $frase) {
        Set-LpcUserConfig @{ SafetyArmed = $true }
        Write-LpcLog $P.LogLimpeza 'Exclusão real ATIVADA pelo usuário (frase de confirmação).'
        'Exclusão ativada.'
    } else { 'Frase diferente. Nada mudou: a limpeza continua só simulando.' }
    return
}

# Sem confirmação prévia, nunca apaga: força simulação.
$forcado = $false
if (-not $Simular -and -not $cfg.SafetyArmed) { $Simular = [switch]$true; $forcado = $true }

# ======================================================================
#  Motor de exclusão
# ======================================================================
$script:bytes = 0; $script:arquivos = 0; $script:falhas = 0
$script:resumo = [ordered]@{}
$script:pessoais = New-Object System.Collections.Generic.List[string]
$script:avisos = @()
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$script:staging = Join-Path $P.Quarentena "_$stamp"
$script:manifesto = [ordered]@{}

$protegidos = @($cfg.ProtectedResolved) + @($P.DataRoot, $P.AppRoot)

function Test-Link($item) {
    if ($item.LinkType -in 'Junction', 'SymbolicLink') { return $true }
    # Pastas do OneDrive têm ReparsePoint (arquivos sob demanda); nelas só vale o LinkType.
    $od = @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial) | Where-Object { $_ }
    $item.PSIsContainer -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and -not (Test-LpcDentroDe $item.FullName $od)
}

function Remove-Um($item, [string]$Modo, [string]$Rotulo, [string]$Raiz) {
    $len = $item.Length
    if ($Rotulo) { $script:pessoais.Add($item.FullName) }
    if ($Simular) { $script:bytes += $len; $script:arquivos++; return }
    try {
        switch ($Modo) {
            'Quarantine' {
                $rel = $item.FullName.Substring($Raiz.Length).TrimStart('\')
                $dest = Join-Path (Join-Path $script:staging $Rotulo) $rel
                New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
                [IO.File]::Move($item.FullName, $dest)
                $script:manifesto[$Rotulo] = $Raiz
            }
            'RecycleBin' { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($item.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin') }
            default { $item.Attributes = 'Normal'; [IO.File]::Delete($item.FullName) }
        }
        if (Test-Path -LiteralPath $item.FullName) { throw 'em uso' }
        $script:bytes += $len; $script:arquivos++
    } catch { $script:falhas++ }
}

# Apaga o CONTEÚDO de uma pasta (não a pasta). Nunca entra em links nem em caminhos protegidos.
function Clear-Pasta {
    param([string]$Path, [string]$Rotulo, [int]$MinAgeDays = 0, [string[]]$Manter = @('desktop.ini'),
          [string]$Modo = 'Permanent', [string]$Raiz, [string[]]$Excluir = @(), [string]$Grupo)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    if (-not $Raiz) { $Raiz = $Path.TrimEnd('\') }
    $limite = (Get-Date).AddDays(-$MinAgeDays)
    $antes = $script:bytes
    foreach ($item in Get-ChildItem -LiteralPath $Path -Force) {
        if ($Manter -contains $item.Name -or (Test-Link $item)) { continue }
        if (Test-LpcDentroDe $item.FullName ($protegidos + $Excluir)) { continue }
        if ($item.PSIsContainer) {
            Clear-Pasta -Path $item.FullName -Rotulo $Rotulo -MinAgeDays $MinAgeDays -Manter @() -Modo $Modo -Raiz $Raiz -Excluir $Excluir
            if (-not $Simular -and -not (Get-ChildItem -LiteralPath $item.FullName -Force)) { Remove-Item -LiteralPath $item.FullName -Force }
        } elseif ($item.LastWriteTime -lt $limite) {
            Remove-Um $item $Modo $Rotulo $Raiz
        }
    }
    if ($Grupo) { $script:resumo[$Grupo] += ($script:bytes - $antes) }
}

function Remove-Caminhos([string]$Grupo, [string[]]$Caminhos) {
    $antes = $script:bytes
    foreach ($c in $Caminhos) {
        if (-not (Test-Path -LiteralPath $c)) { continue }
        $it = Get-Item -LiteralPath $c -Force
        if ($it.PSIsContainer) { Clear-Pasta -Path $c -Manter @() } else { Remove-Um $it 'Permanent' $null $null }
    }
    $script:resumo[$Grupo] += ($script:bytes - $antes)
}

# ======================================================================
#  1) Pastas pessoais (opt-in)
# ======================================================================
if ($C.WipePersonalFolders) {
    $modo = [string]$cfg.PersonalDeleteMode
    if ($modo -notin 'Quarantine', 'RecycleBin', 'Permanent') { $modo = 'Quarantine' }
    $usados = @{}
    foreach ($nome in $C.PersonalFolders) {
        # Aceita nomes conhecidos (Desktop, Documents...) ou um caminho completo (ex.: "D:\\Rascunhos")
        if ([IO.Path]::IsPathRooted([Environment]::ExpandEnvironmentVariables($nome)) -or $nome -match '^%') {
            $pasta = Expand-LpcPath $nome; $rotulo = if ($pasta) { Split-Path $pasta -Leaf } else { $null }
        } else {
            $pasta = Get-LpcKnownFolder $nome; $rotulo = $nome
        }
        if (-not $pasta) { continue }
        while ($usados.ContainsKey($rotulo)) { $rotulo += '_' }
        $usados[$rotulo] = 1
        if ((Test-LpcDentroDe $pasta $protegidos) -or ($pasta -match '^[A-Za-z]:\\?$') -or $pasta -eq $env:USERPROFILE) {
            $script:avisos += "$nome pulada: fica em local protegido ($pasta)"; continue
        }
        Clear-Pasta -Path $pasta -Rotulo $rotulo -MinAgeDays ([int]$C.PersonalMinAgeDays) -Modo $modo -Grupo "Pasta pessoal: $rotulo"
    }
}

# ======================================================================
#  2) Temporários e lixo do sistema (nível usuário)
# ======================================================================
if ($C.UserTemp) {
    $excl = @($C.TempExclusions | ForEach-Object { Join-Path "$l\Temp" $_ })
    Clear-Pasta -Path "$l\Temp" -MinAgeDays ([int]$C.TempMinAgeDays) -Manter @() -Excluir $excl -Grupo 'Temporários'
}
if ($C.CrashDumps) { Clear-Pasta -Path "$l\CrashDumps" -Manter @() -Grupo 'Crash dumps' }
if ($C.ErrorReports) { Clear-Pasta -Path "$l\Microsoft\Windows\WER" -Manter @() -Grupo 'Relatórios de erro' }
if ($C.InternetCache) { Clear-Pasta -Path "$l\Microsoft\Windows\INetCache" -Manter @() -Grupo 'Cache de internet (sistema)' }
if ($C.ShaderCache) { Clear-Pasta -Path "$l\D3DSCache" -Manter @() -Grupo 'Cache de shaders' }
if ($C.Thumbnails) {
    $exp = "$l\Microsoft\Windows\Explorer"
    Remove-Caminhos 'Miniaturas' (@(Get-ChildItem -LiteralPath $exp -Force -Filter 'thumbcache_*.db') + @(Get-ChildItem -LiteralPath $exp -Force -Filter 'iconcache_*.db') | ForEach-Object FullName)
}

# ======================================================================
#  3) Navegadores
# ======================================================================
$baseNav = @{
    Chrome = @{ Proc = 'chrome'; Base = "$l\Google\Chrome\User Data" }
    Edge   = @{ Proc = 'msedge'; Base = "$l\Microsoft\Edge\User Data" }
    Brave  = @{ Proc = 'brave'; Base = "$l\BraveSoftware\Brave-Browser\User Data" }
}
$itensCache = 'Cache', 'Code Cache', 'GPUCache', 'Service Worker\CacheStorage', 'DawnCache', 'DawnGraphiteCache', 'DawnWebGPUCache'
$itensHistorico = 'History', 'History-journal', 'Visited Links', 'Top Sites', 'Top Sites-journal', 'Shortcuts', 'Shortcuts-journal',
    'Network Action Predictor', 'Network Action Predictor-journal', 'Favicons', 'Favicons-journal',
    'Current Session', 'Current Tabs', 'Last Session', 'Last Tabs', 'Sessions'
$itensCookies = 'Cookies', 'Cookies-journal', 'Network\Cookies', 'Network\Cookies-journal', 'Local Storage', 'Session Storage',
    'IndexedDB', 'Service Worker', 'Storage', 'File System', 'WebStorage', 'blob_storage'
$itens = @()
if ($C.BrowserCache) { $itens += $itensCache }
if ($C.BrowserHistory) { $itens += $itensHistorico }
if ($C.BrowserCookies) { $itens += $itensCookies }
$pulados = @()
if ($itens.Count) {
    foreach ($nomeNav in $C.Browsers) {
        $n = $baseNav[$nomeNav]
        if (-not $n -or -not (Test-Path -LiteralPath $n.Base)) { continue }
        $procs = Get-Process -Name $n.Proc
        if ($procs) {
            # Aberto com janela -> pula hoje. Só em segundo plano -> encerra.
            if ($procs | Where-Object { $_.MainWindowHandle -ne 0 }) { $pulados += $nomeNav; continue }
            if (-not $Simular) { $procs | Stop-Process -Force; Start-Sleep -Seconds 2 }
        }
        $perfis = Get-ChildItem -LiteralPath $n.Base -Directory | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' -or $_.Name -eq 'Guest Profile' }
        Remove-Caminhos "Navegador $nomeNav" @(foreach ($pf in $perfis) { foreach ($i in $itens) { Join-Path $pf.FullName $i } })
    }
}

# ======================================================================
#  4) Fechamento da quarentena, expiração e Lixeira
# ======================================================================
if (-not $Simular -and (Test-Path -LiteralPath $script:staging)) {
    Save-LpcJson ([ordered]@{ Criado = (Get-Date).ToString('s'); Itens = $script:manifesto }) (Join-Path $script:staging 'manifest.json')
    $zip = Join-Path $P.Quarentena "$stamp.zip"
    try {
        [IO.Compression.ZipFile]::CreateFromDirectory($script:staging, $zip, [IO.Compression.CompressionLevel]::Fastest, $false)
        & cmd.exe /c "rd /s /q `"$($script:staging)`""
    } catch { $script:avisos += "Não consegui compactar a quarentena; os arquivos ficaram em $($script:staging)" }
}
$expirados = 0
if (-not $Simular) {
    foreach ($z in Get-ChildItem -LiteralPath $P.Quarentena -Filter *.zip -File | Where-Object { $_.CreationTime -lt (Get-Date).AddDays(-[int]$cfg.QuarantineDays) }) {
        Remove-Item -LiteralPath $z.FullName -Force; $expirados++
    }
}
if ($C.EmptyRecycleBin) {
    $lix = 0
    $bin = (New-Object -ComObject Shell.Application).Namespace(10)
    foreach ($i in $bin.Items()) { $lix += $i.ExtendedProperty('System.Size') }
    if (-not $Simular) { Clear-RecycleBin -Force -Confirm:$false }
    $script:resumo['Lixeira'] = $lix; $script:bytes += $lix
}

# ======================================================================
#  Relatório
# ======================================================================
$modoTxt = if ($forcado) { 'SIMULAÇÃO (exclusão ainda não ativada: rode com -Armar)' } elseif ($Simular) { 'SIMULAÇÃO (nada apagado)' } else { 'apagado' }
$msg = "{0}: {1:N1} MB em {2} arquivos | falhas (em uso): {3}" -f $modoTxt, ($script:bytes / 1MB), $script:arquivos, $script:falhas
if ($pulados) { $msg += " | navegadores abertos (pulados): " + ($pulados -join ', ') }
if ($expirados) { $msg += " | pacotes de quarentena expirados: $expirados" }
Write-LpcLog $P.LogLimpeza $msg

$linhas = @($msg)
foreach ($k in $script:resumo.Keys) { $linhas += "  {0,-32} {1,10:N1} MB" -f $k, ($script:resumo[$k] / 1MB) }
foreach ($a in $script:avisos) { $linhas += "  AVISO: $a" }
if ($script:pessoais.Count) {
    $destino = switch ($cfg.PersonalDeleteMode) { 'Permanent' { 'APAGADOS PERMANENTEMENTE' } 'RecycleBin' { 'enviados para a Lixeira' } default { "movidos para a quarentena por $($cfg.QuarantineDays) dias" } }
    $linhas += "  $($script:pessoais.Count) arquivos pessoais seriam/foram $destino."
}
if ($Simular) {
    $rel = @("Simulação de $(Get-Date -Format 'yyyy-MM-dd HH:mm')", '') + $linhas + @('', 'Arquivos pessoais afetados:') + @($script:pessoais | Select-Object -First 5000)
    New-Item -ItemType Directory -Path (Split-Path -Parent $P.UltimaSimulacao) -Force | Out-Null
    [IO.File]::WriteAllLines($P.UltimaSimulacao, [string[]]$rel, (New-Object Text.UTF8Encoding $true))
}
$linhas
