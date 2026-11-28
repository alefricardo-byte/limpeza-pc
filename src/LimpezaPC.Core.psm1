# LimpezaPC.Core - funções compartilhadas (configuração, caminhos, proteções, heurísticas).
# Sem caminhos fixos: tudo é resolvido a partir de $PSScriptRoot e de variáveis de ambiente.

$script:AppRoot = Split-Path -Parent $PSScriptRoot          # pasta que contém src\ e config\
$script:Frase = 'CONFIRMAR EXCLUSAO'

# ----------------------------------------------------------------------
#  Caminhos
# ----------------------------------------------------------------------
function Get-LpcPaths {
    # LIMPEZAPC_DATA permite apontar os dados para outro lugar (ex.: testes).
    $dados = if ($env:LIMPEZAPC_DATA) { $env:LIMPEZAPC_DATA } else { Join-Path $env:LOCALAPPDATA 'LimpezaPC' }
    [pscustomobject]@{
        AppRoot          = $script:AppRoot
        Src              = Join-Path $script:AppRoot 'src'
        DefaultConfig    = Join-Path $script:AppRoot 'config\default-config.json'
        Blocklist        = Join-Path $script:AppRoot 'config\blocklist.json'
        DataRoot         = $dados
        UserConfig       = Join-Path $dados 'user-config.json'
        Logs             = Join-Path $dados 'logs'
        LogLimpeza       = Join-Path $dados 'logs\limpeza.log'
        LogDesinstalador = Join-Path $dados 'logs\desinstalador.log'
        Backups          = Join-Path $dados 'backups'
        Quarentena       = Join-Path $dados 'quarentena'
        UltimaSimulacao  = Join-Path $dados 'ultima-simulacao.txt'
    }
}

function Get-LpcFraseConfirmacao { $script:Frase }

function Write-LpcLog([string]$Arquivo, [string]$Mensagem) {
    $dir = Split-Path -Parent $Arquivo
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Add-Content -LiteralPath $Arquivo -Value ("{0} | {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Mensagem) -Encoding UTF8
}

# ----------------------------------------------------------------------
#  Configuração (default-config.json + user-config.json)
# ----------------------------------------------------------------------
function ConvertTo-LpcHashtable($Objeto) {
    if ($null -eq $Objeto) { return $null }
    if ($Objeto -is [System.Management.Automation.PSCustomObject]) {
        $h = [ordered]@{}
        foreach ($p in $Objeto.PSObject.Properties) { $h[$p.Name] = ConvertTo-LpcHashtable $p.Value }
        return $h
    }
    if ($Objeto -is [System.Collections.IDictionary]) {
        $h = [ordered]@{}
        foreach ($k in $Objeto.Keys) { $h[$k] = ConvertTo-LpcHashtable $Objeto[$k] }
        return $h
    }
    if ($Objeto -is [System.Collections.IEnumerable] -and $Objeto -isnot [string]) {
        return , @($Objeto | ForEach-Object { ConvertTo-LpcHashtable $_ })
    }
    return $Objeto
}

# Mescla $Sobre por cima de $Base (recursivo para dicionários; listas e valores são substituídos).
function Merge-LpcConfig($Base, $Sobre) {
    $r = [ordered]@{}
    foreach ($k in $Base.Keys) { $r[$k] = $Base[$k] }
    if ($Sobre) {
        foreach ($k in $Sobre.Keys) {
            if ($r.Contains($k) -and $r[$k] -is [System.Collections.IDictionary] -and $Sobre[$k] -is [System.Collections.IDictionary]) {
                $r[$k] = Merge-LpcConfig $r[$k] $Sobre[$k]
            } else {
                $r[$k] = $Sobre[$k]
            }
        }
    }
    $r
}

function Read-LpcJson([string]$Caminho) {
    if (-not (Test-Path -LiteralPath $Caminho)) { return $null }
    $txt = [IO.File]::ReadAllText($Caminho, [Text.Encoding]::UTF8)
    if (-not $txt.Trim()) { return $null }
    ConvertTo-LpcHashtable ($txt | ConvertFrom-Json)
}

function Save-LpcJson($Objeto, [string]$Caminho) {
    $dir = Split-Path -Parent $Caminho
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $json = $Objeto | ConvertTo-Json -Depth 10
    [IO.File]::WriteAllText($Caminho, $json, (New-Object Text.UTF8Encoding $false))
}

function Expand-LpcPath([string]$Caminho) {
    if (-not $Caminho) { return $null }
    $e = [Environment]::ExpandEnvironmentVariables($Caminho)
    if ($e -match '%[^%]+%') { return $null }   # variável inexistente (ex.: %OneDrive% sem OneDrive)
    $e.TrimEnd('\')
}

function Get-LpcConfig([string]$UserConfigPath, [string]$DefaultConfigPath) {
    $p = Get-LpcPaths
    if (-not $DefaultConfigPath) { $DefaultConfigPath = $p.DefaultConfig }
    if (-not $UserConfigPath) { $UserConfigPath = $p.UserConfig }
    $base = Read-LpcJson $DefaultConfigPath
    if (-not $base) { throw "Configuração padrão não encontrada: $DefaultConfigPath" }
    $cfg = Merge-LpcConfig $base (Read-LpcJson $UserConfigPath)
    # Caminhos protegidos já expandidos
    $cfg['ProtectedResolved'] = @($cfg.Protected | ForEach-Object { Expand-LpcPath $_ } | Where-Object { $_ })
    $cfg
}

# Grava só as chaves informadas no user-config.json (mantém o resto).
function Set-LpcUserConfig([hashtable]$Valores, [string]$UserConfigPath) {
    if (-not $UserConfigPath) { $UserConfigPath = (Get-LpcPaths).UserConfig }
    $atual = Read-LpcJson $UserConfigPath
    if (-not $atual) { $atual = [ordered]@{} }
    Save-LpcJson (Merge-LpcConfig $atual $Valores) $UserConfigPath
}

# ----------------------------------------------------------------------
#  Pastas conhecidas do Windows (respeita redirecionamento, ex.: OneDrive)
# ----------------------------------------------------------------------
$script:PastasConhecidas = [ordered]@{
    Desktop   = 'Desktop'
    Documents = 'Personal'
    Downloads = '{374DE290-123F-4565-9164-39C4925E467B}'
    Music     = 'My Music'
    Videos    = 'My Video'
    Pictures  = 'My Pictures'
}

function Get-LpcKnownFolder([string]$Nome) {
    $valor = $script:PastasConhecidas[$Nome]
    if (-not $valor) { return $null }
    $k = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction SilentlyContinue
    $c = $k.$valor
    if (-not $c) { return $null }
    Expand-LpcPath $c
}

# ----------------------------------------------------------------------
#  Proteções
# ----------------------------------------------------------------------
# Verdadeiro se $Caminho é igual a um dos $Lista ou fica dentro dele.
function Test-LpcDentroDe([string]$Caminho, [string[]]$Lista) {
    if (-not $Caminho) { return $false }
    $c = $Caminho.TrimEnd('\')
    foreach ($p in $Lista) {
        if (-not $p) { continue }
        $p = $p.TrimEnd('\')
        if ($c -eq $p -or $c.StartsWith("$p\", [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    $false
}

# Verdadeiro se algum item de $Lista fica DENTRO de $Caminho (apagar $Caminho inteiro levaria junto).
function Test-LpcContem([string]$Caminho, [string[]]$Lista) {
    if (-not $Caminho) { return $false }
    $c = $Caminho.TrimEnd('\')
    foreach ($p in $Lista) {
        if ($p -and $p.TrimEnd('\').StartsWith("$c\", [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    $false
}

function Get-LpcBlocklist([string]$Caminho) {
    if (-not $Caminho) { $Caminho = (Get-LpcPaths).Blocklist }
    $b = Read-LpcJson $Caminho
    if (-not $b) { throw "Lista de bloqueio não encontrada: $Caminho" }
    $b
}

# Decide se uma pasta pode ser oferecida como sobra de desinstalação.
function Test-LpcPastaSegura {
    param(
        [string]$Caminho,
        [string[]]$Raizes = @(),
        [string[]]$Outros = @(),       # pastas de instalação de OUTROS programas
        [string]$Local,                 # pasta de instalação do programa atual
        [string[]]$Intocaveis = @(),    # nomes de pasta nunca oferecidos
        [string[]]$Protegidos = @(),    # caminhos protegidos (config + sistema)
        [switch]$IgnorarExistencia      # para testes
    )
    if (-not $Caminho) { return $false }
    if (-not $IgnorarExistencia -and -not (Test-Path -LiteralPath $Caminho -PathType Container)) { return $false }
    $p = $Caminho.TrimEnd('\')
    if ($p -match '^[A-Za-z]:$') { return $false }
    foreach ($b in @($env:windir, $env:SystemDrive, $env:USERPROFILE, $env:PUBLIC) + $Raizes) {
        if ($b -and $p -eq $b.TrimEnd('\')) { return $false }
    }
    if ($env:windir -and (Test-LpcDentroDe $p @($env:windir))) { return $false }
    if (Test-LpcDentroDe $p $Protegidos) { return $false }
    if (Test-LpcContem $p $Protegidos) { return $false }
    if ($Intocaveis -contains (Split-Path $p -Leaf)) { return $false }
    foreach ($o in $Outros) {
        if (-not $o) { continue }
        $o = $o.TrimEnd('\')
        if ($o -eq $p -or $o.StartsWith("$p\", [StringComparison]::OrdinalIgnoreCase)) { return $false }
        if ($p.StartsWith("$o\", [StringComparison]::OrdinalIgnoreCase) -and -not ($Local -and (Test-LpcDentroDe $p @($Local)))) { return $false }
    }
    $true
}

# ----------------------------------------------------------------------
#  Heurísticas do desinstalador
# ----------------------------------------------------------------------
function Get-ExeDeComando([string]$c) {
    if (-not $c) { return $null }
    $c = [Environment]::ExpandEnvironmentVariables($c).Trim()
    if ($c.StartsWith('"')) {
        $i = $c.IndexOf('"', 1)
        if ($i -gt 1) { return $c.Substring(1, $i - 1) }
    }
    $m = [regex]::Match($c, '(?i)^(.+?\.(exe|cmd|bat|com|vbs|ps1|ico|dll))(\s|,|$)')
    if ($m.Success) { return $m.Groups[1].Value }
    ($c -split ' ')[0]
}

function Get-Tokens($Prog, [string[]]$Genericos = @()) {
    $nome = [string]$Prog.Nome
    if ($Prog.Tipo -eq 'Store') { $nome = ($nome -split '\.')[-1] }
    $limpo = $nome -replace '\(.*?\)', ' ' -replace '\[.*?\]', ' '
    $limpo = $limpo -replace '(?i)\b(v?\d+(\.\d+)+|\d{4}|x64|x86|amd64|arm64|64[- ]?bits?|32[- ]?bits?|version|vers[aã]o|edition|setup)\b', ' '
    $limpo = ($limpo -replace '[^\p{L}\p{N}\.\-\+ ]', ' ' -replace '\s+', ' ').Trim(' ', '-', '.')
    $editor = ([string]$Prog.Editor) -replace '(?i)[,\.]?\s*\b(inc|llc|ltd|limited|corp|corporation|co|gmbh|s\.?a|s\.?r\.?l|software|technologies|technology|group)\b\.?', ' '
    $editor = ($editor -replace '[^\p{L}\p{N}\.\- ]', ' ' -replace '\s+', ' ').Trim(' ', ',', '.')
    $palavras = @($limpo -split ' ' | Where-Object { $_.Length -ge 4 -and $Genericos -notcontains $_.ToLower() })
    $editorAlt = (([string]$Prog.Editor) -replace '(?i)[,\s]+(inc|llc|ltd|limited|corp|co|gmbh)\.?$', '').Trim(' ', ',', '.')
    $editores = @(@($editor, $editorAlt) | Where-Object { $_ -and $_.Length -ge 2 -and $_ -notmatch '^[0-9A-Fa-f\-]{36}$' } | Select-Object -Unique)
    [pscustomobject]@{
        Nome = $limpo; SemEspaco = ($limpo -replace ' ', ''); Editor = ($editores | Select-Object -First 1); Editores = $editores
        Principal = ($palavras | Select-Object -First 1); Palavras = $palavras
    }
}

# Um backup .reg é válido se existe, não está vazio e começa com o cabeçalho do Editor do Registro.
function Test-LpcRegBackup([string]$Arquivo) {
    if (-not (Test-Path -LiteralPath $Arquivo)) { return $false }
    if ((Get-Item -LiteralPath $Arquivo).Length -lt 40) { return $false }
    $primeira = Get-Content -LiteralPath $Arquivo -TotalCount 1
    [bool]($primeira -match '^﻿?(Windows Registry Editor Version 5\.00|REGEDIT4)\s*$')
}

# Disco do sistema é SSD? (para avisar sobre desgaste ao sobrescrever espaço livre)
function Test-LpcDiscoSsd([string]$Letra = $env:SystemDrive) {
    try {
        $l = $Letra.TrimEnd(':', '\')
        $num = (Get-Partition -DriveLetter $l -ErrorAction Stop).DiskNumber
        $d = Get-PhysicalDisk | Where-Object { $_.DeviceId -eq [string]$num }
        return ($d.MediaType -eq 'SSD')
    } catch { return $false }
}

Export-ModuleMember -Function *-Lpc*, Get-ExeDeComando, Get-Tokens
