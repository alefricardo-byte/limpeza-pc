# Desinstalador estilo Revo: programas + caça às sobras, inicialização, modo caçador e ferramentas.
#
# Uso normal: abra pelo atalho "Desinstalador" no Menu Iniciar (pede administrador).
# Testes sem interface (não apagam nada):
#   desinstalador.ps1 -Teste                       -> lista programas e itens de inicialização
#   desinstalador.ps1 -Sobras "nome" -Modo Avancado -> mostra as sobras que seriam encontradas
#   desinstalador.ps1 -TesteGui                    -> monta a janela e fecha (verifica erros)
#   desinstalador.ps1 -Captura <pasta>             -> salva capturas de tela com DADOS DE DEMONSTRAÇÃO (para o README)

param(
    [switch]$Teste,
    [string]$Sobras,
    [ValidateSet('Seguro', 'Moderado', 'Avancado')][string]$Modo = 'Moderado',
    [switch]$TesteGui,
    [string]$Captura
)

$ErrorActionPreference = 'SilentlyContinue'
Import-Module (Join-Path $PSScriptRoot 'LimpezaPC.Core.psm1') -Force -ErrorAction Stop
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic

$Paths = Get-LpcPaths
$BackupDir = $Paths.Backups
$LogDesinst = $Paths.LogDesinstalador
$ScriptLimpeza = Join-Path $PSScriptRoot 'limpeza-diaria.ps1'
$Cfg = Get-LpcConfig

# ======================================================================
#  Configuração da varredura (config\blocklist.json, mantida pela comunidade)
# ======================================================================
$Bloqueio = Get-LpcBlocklist
$Genericos = @($Bloqueio.GenericWords)
$Intocaveis = @($Bloqueio.ProtectedFolderNames)
$RegIntocaveis = @($Bloqueio.ProtectedRegistryKeys)
# Caminhos que o desinstalador nunca oferece: os protegidos da configuração + os dados e o próprio LimpezaPC
#  (o OneDrive inteiro é sempre protegido aqui, qualquer que seja a configuração da limpeza)
$Protegidos = @($Cfg.ProtectedResolved) + @($Paths.DataRoot, $Paths.AppRoot, $env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial) | Where-Object { $_ }

$Hives = @('HKEY_CURRENT_USER\Software', 'HKEY_LOCAL_MACHINE\SOFTWARE', 'HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node')

$FontesRun = @(
    @{ Origem = 'Registro (usuário)'; Chave = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run'; Aprov = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' },
    @{ Origem = 'Registro (todos)'; Chave = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Aprov = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' },
    @{ Origem = 'Registro (todos, 32 bits)'; Chave = 'HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Aprov = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32' }
)
$FontesPasta = @(
    @{ Origem = 'Pasta Inicializar (usuário)'; Pasta = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup"; Aprov = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder' },
    @{ Origem = 'Pasta Inicializar (todos)'; Pasta = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp"; Aprov = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder' }
)

$script:Raizes = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:APPDATA, $env:LOCALAPPDATA,
    "$env:USERPROFILE\AppData\LocalLow", "$env:LOCALAPPDATA\Programs",
    "$env:ProgramData\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Windows\Start Menu\Programs") |
    Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique

$Menus = @("$env:ProgramData\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Windows\Start Menu\Programs")

# ======================================================================
#  Utilidades
# ======================================================================
function Write-Log([string]$m) { Write-LpcLog $LogDesinst $m }

function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ======================================================================
#  Programas instalados
# ======================================================================
function Get-Programas {
    $fontes = @(
        @{ P = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'; Tipo = 'Win32' },
        @{ P = 'HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'; Tipo = 'Win32 (32 bits)' },
        @{ P = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Uninstall'; Tipo = 'Win32 (usuário)' }
    )
    $lista = foreach ($f in $fontes) {
        foreach ($k in Get-ChildItem -LiteralPath "Registry::$($f.P)") {
            $p = Get-ItemProperty -LiteralPath $k.PSPath
            if (-not $p.DisplayName -or $p.SystemComponent -eq 1 -or $p.ParentKeyName -or $p.ReleaseType -match 'Update|Hotfix') { continue }
            if (-not $p.UninstallString -and -not $p.QuietUninstallString) { continue }

            $local = ([string]$p.InstallLocation).Trim().Trim('"').TrimEnd('\')
            if (-not $local) {
                foreach ($c in @($p.DisplayIcon, $p.UninstallString)) {
                    $e = Get-ExeDeComando ([string]$c)
                    if ($e -and $e -notmatch '(?i)\\(windows|system32|installer|package cache)\\|msiexec' -and (Test-Path -LiteralPath $e)) {
                        $dd = Split-Path $e
                        if ($script:Raizes -notcontains $dd) { $local = $dd; break }
                    }
                }
            }
            $data = $null
            if ($p.InstallDate -match '^\d{8}$') { try { $data = [datetime]::ParseExact($p.InstallDate, 'yyyyMMdd', $null) } catch {} }
            [pscustomobject]@{
                Nome = [string]$p.DisplayName; Editor = [string]$p.Publisher; Versao = [string]$p.DisplayVersion
                TamanhoMB = [math]::Round(([double]$p.EstimatedSize) / 1024, 1); Data = $data; Local = $local
                Desinstalar = [string]$(if ($p.UninstallString) { $p.UninstallString } else { $p.QuietUninstallString })
                Chave = $k.Name; Icone = [string]$p.DisplayIcon; Tipo = $f.Tipo; Pacote = $null; Familia = $null
            }
        }
    }
    # Apps da Store que fazem parte do Windows ficam fora da lista (config\blocklist.json)
    $sistema = @($Bloqueio.HiddenStoreApps)
    $padrao = [string]$Bloqueio.HiddenStoreAppsPattern
    $store = Get-AppxPackage | Where-Object {
        -not $_.IsFramework -and -not $_.NonRemovable -and $_.SignatureKind -eq 'Store' -and $sistema -notcontains $_.Name -and
        -not ($padrao -and $_.Name -match $padrao)
    } | ForEach-Object {
        [pscustomobject]@{
            Nome = $_.Name; Editor = ($_.Publisher -replace '^CN=([^,]+).*', '$1'); Versao = [string]$_.Version
            TamanhoMB = 0; Data = $null; Local = $null; Desinstalar = $null
            Chave = "appx:$($_.PackageFullName)"; Icone = $null; Tipo = 'Store'; Pacote = $_.PackageFullName; Familia = $_.PackageFamilyName
        }
    }
    @($lista) + @($store) | Group-Object { "$($_.Nome)|$($_.Versao)" } | ForEach-Object { $_.Group[0] }
}

# ======================================================================
#  Varredura de sobras
# ======================================================================
function Add-Sobra([string]$Tipo, [string]$Caminho, [string]$Motivo, [bool]$Marcado = $true, $Extra = $null) {
    if (-not $Caminho) { return }
    $k = "$Tipo|$Caminho".ToLower()
    if ($script:vistos.ContainsKey($k)) { return }
    $script:vistos[$k] = 1
    [void]$script:res.Add([pscustomobject]@{ Marcado = $Marcado; Tipo = $Tipo; Caminho = $Caminho; Motivo = $Motivo; Extra = $Extra })
}

function Test-PastaSegura([string]$p) {
    Test-LpcPastaSegura -Caminho $p -Raizes $script:Raizes -Outros $script:outros -Local $script:local -Intocaveis $Intocaveis -Protegidos $Protegidos
}

function Test-RegSegura([string]$k) {
    if (-not $k) { return $false }
    if ($Hives -contains $k) { return $false }
    if ($RegIntocaveis -contains (Split-Path $k -Leaf)) { return $false }
    if ($k -match '(?i)\\Microsoft\\Windows\\CurrentVersion\\(Run|Explorer)') { return $false }
    return (Test-Path -LiteralPath "Registry::$k")
}

function Find-Sobras($Prog, [string]$Modo, $Todos) {
    $nivel = switch ($Modo) { 'Seguro' { 1 } 'Avancado' { 3 } default { 2 } }
    $script:res = New-Object System.Collections.ArrayList
    $script:vistos = @{}
    $script:local = $null
    if ($Prog.Local) { $script:local = $Prog.Local.TrimEnd('\') }
    $script:outros = @($Todos | Where-Object { $_.Chave -ne $Prog.Chave -and $_.Local } | ForEach-Object { $_.Local.TrimEnd('\') })
    $t = Get-Tokens $Prog $Genericos
    $nomes = @(@($t.Nome, $t.SemEspaco, $Prog.Nome) | Where-Object { $_ -and $_.Length -ge 3 } | Select-Object -Unique)

    # ---- Seguro: o que com certeza é do programa ----
    if ($script:local -and (Test-PastaSegura $script:local)) { Add-Sobra 'Pasta' $script:local 'Pasta de instalação' }
    if ($Prog.Tipo -like 'Win32*' -and (Test-Path -LiteralPath "Registry::$($Prog.Chave)")) { Add-Sobra 'Registro' $Prog.Chave 'Entrada de desinstalação' }
    if ($Prog.Tipo -eq 'Store' -and $Prog.Familia) {
        $pk = "$env:LOCALAPPDATA\Packages\$($Prog.Familia)"
        if (Test-Path -LiteralPath $pk) { Add-Sobra 'Pasta' $pk 'Dados do app da Store' }
    }
    foreach ($m in $Menus) {
        foreach ($n in $nomes) {
            $d = Join-Path $m $n
            if (Test-PastaSegura $d) { Add-Sobra 'Pasta' $d 'Pasta no Menu Iniciar' }
            $f = Join-Path $m "$n.lnk"
            if (Test-Path -LiteralPath $f) { Add-Sobra 'Atalho' $f 'Atalho no Menu Iniciar' }
        }
    }

    # ---- Moderado: nome exato do programa nos lugares comuns ----
    if ($nivel -ge 2) {
        foreach ($r in $script:Raizes) {
            foreach ($n in $nomes) {
                $cands = @(Join-Path $r $n)
                foreach ($ed in $t.Editores) { $cands += Join-Path (Join-Path $r $ed) $n }
                foreach ($d in $cands) { if (Test-PastaSegura $d) { Add-Sobra 'Pasta' $d 'Pasta com o nome do programa' } }
            }
        }
        foreach ($h in $Hives) {
            foreach ($n in $nomes) {
                $cands = @("$h\$n")
                foreach ($ed in $t.Editores) { $cands += "$h\$ed\$n" }
                foreach ($k in $cands) { if (Test-RegSegura $k) { Add-Sobra 'Registro' $k 'Chave com o nome do programa' } }
            }
        }
        if ($script:local) {
            $loc = $script:local
            $sh = New-Object -ComObject WScript.Shell
            $locaisAtalho = $Menus + @([Environment]::GetFolderPath('Desktop'), "$env:PUBLIC\Desktop")
            foreach ($la in $locaisAtalho) {
                foreach ($lnk in Get-ChildItem -LiteralPath $la -Recurse -Filter *.lnk -Force) {
                    $alvo = $sh.CreateShortcut($lnk.FullName).TargetPath
                    if ($alvo -and $alvo.StartsWith("$loc\", 'OrdinalIgnoreCase')) { Add-Sobra 'Atalho' $lnk.FullName "Aponta para $alvo" }
                }
            }
            foreach ($f in $FontesRun) {
                $key = Get-Item -LiteralPath "Registry::$($f.Chave)"
                if (-not $key) { continue }
                foreach ($vn in $key.GetValueNames()) {
                    if ($vn -and ([string]$key.GetValue($vn)) -like "*$loc*") {
                        Add-Sobra 'Inicialização' "$($f.Chave)\$vn" 'Abre junto com o Windows' $true @{ Chave = $f.Chave; Valor = $vn }
                    }
                }
            }
            foreach ($s in Get-CimInstance Win32_Service | Where-Object { $_.PathName -like "*$loc*" }) {
                Add-Sobra 'Serviço' $s.Name "Serviço: $($s.DisplayName)"
            }
            foreach ($tk in Get-ScheduledTask | Where-Object { $_.Actions | Where-Object { $_.Execute -like "*$loc*" } }) {
                Add-Sobra 'Tarefa' "$($tk.TaskPath)$($tk.TaskName)" 'Tarefa agendada do programa' $true @{ Caminho = $tk.TaskPath; Nome = $tk.TaskName }
            }
        }
    }

    # ---- Avançado: nomes parecidos (desmarcados por padrão) ----
    if ($nivel -ge 3 -and $t.Principal) {
        $pal = $t.Principal
        foreach ($r in $script:Raizes) {
            $nivel1 = @(Get-ChildItem -LiteralPath $r -Directory -Force | Where-Object { $Intocaveis -notcontains $_.Name })
            $cands = $nivel1 + @($nivel1 | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory -Force })
            foreach ($d in $cands | Where-Object { $_.Name -like "*$pal*" }) {
                if (Test-PastaSegura $d.FullName) { Add-Sobra 'Pasta' $d.FullName "Nome parecido com '$pal'" $false }
            }
            foreach ($ed in $t.Editores) {
                $de = Join-Path $r $ed
                if (Test-PastaSegura $de) {
                    $filhos = @(Get-ChildItem -LiteralPath $de -Force)
                    $soSobras = -not ($filhos | Where-Object { -not $script:vistos.ContainsKey(("Pasta|" + $_.FullName).ToLower()) })
                    if ($soSobras) { Add-Sobra 'Pasta' $de 'Pasta do editor (só tem sobras)' $false }
                }
            }
        }
        foreach ($h in $Hives) {
            $k1 = @(Get-ChildItem -LiteralPath "Registry::$h" | Where-Object { $RegIntocaveis -notcontains $_.PSChildName })
            $cands = $k1 + @($k1 | ForEach-Object { Get-ChildItem -LiteralPath $_.PSPath })
            foreach ($k in $cands | Where-Object { $_.PSChildName -like "*$pal*" }) {
                if (Test-RegSegura $k.Name) { Add-Sobra 'Registro' $k.Name "Nome parecido com '$pal'" $false }
            }
        }
        foreach ($s in Get-CimInstance Win32_Service | Where-Object { $_.Name -like "*$pal*" -or $_.DisplayName -like "*$pal*" }) {
            if ($s.PathName -notmatch '(?i)\\windows\\') { Add-Sobra 'Serviço' $s.Name "Serviço com nome parecido: $($s.DisplayName)" $false }
        }
        foreach ($tk in Get-ScheduledTask | Where-Object { $_.TaskName -like "*$pal*" -and $_.TaskPath -notlike '\Microsoft\*' }) {
            Add-Sobra 'Tarefa' "$($tk.TaskPath)$($tk.TaskName)" 'Tarefa com nome parecido' $false @{ Caminho = $tk.TaskPath; Nome = $tk.TaskName }
        }
    }

    # Esconde itens que já estão dentro de uma pasta/chave listada, desde que a de cima
    # esteja marcada (ou o item de dentro também esteja desmarcado).
    $todosRes = @($script:res)
    $todosRes | Where-Object {
        $filho = $_
        $tiposPai = if ($filho.Tipo -in 'Pasta', 'Atalho') { @('Pasta') } elseif ($filho.Tipo -eq 'Registro') { @('Registro') } else { @() }
        -not ($todosRes | Where-Object {
            $_.Tipo -in $tiposPai -and ($_.Marcado -or -not $filho.Marcado) -and
            $filho.Caminho.StartsWith("$($_.Caminho)\", 'OrdinalIgnoreCase')
        })
    }
}

function Remove-Sobras($Itens, [bool]$Lixeira) {
    $dir = Join-Path $BackupDir (Get-Date -Format 'yyyyMMdd-HHmmss')
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $ok = 0; $erros = @(); $i = 0
    foreach ($it in $Itens) {
        $i++
        try {
            switch ($it.Tipo) {
                'Pasta' {
                    if ($Lixeira) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($it.Caminho, 'OnlyErrorDialogs', 'SendToRecycleBin') }
                    else { & cmd.exe /c "rd /s /q `"$($it.Caminho)`"" }
                    if (Test-Path -LiteralPath $it.Caminho) { throw 'arquivos em uso' }
                }
                { $_ -in 'Arquivo', 'Atalho' } {
                    if ($Lixeira) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($it.Caminho, 'OnlyErrorDialogs', 'SendToRecycleBin') }
                    else { Remove-Item -LiteralPath $it.Caminho -Force -ErrorAction Stop }
                    if (Test-Path -LiteralPath $it.Caminho) { throw 'em uso' }
                }
                'Registro' {
                    $bk = Join-Path $dir "registro-$i.reg"
                    & reg.exe export $it.Caminho $bk /y | Out-Null
                    # Só apaga se o backup foi gerado e é um .reg válido
                    if (-not (Test-LpcRegBackup $bk)) { throw 'backup do registro falhou; a chave NÃO foi apagada' }
                    Remove-Item -LiteralPath "Registry::$($it.Caminho)" -Recurse -Force -ErrorAction Stop
                }
                'Inicialização' {
                    $bk = Join-Path $dir "inicializacao-$i.reg"
                    & reg.exe export $it.Extra.Chave $bk /y | Out-Null
                    if (-not (Test-LpcRegBackup $bk)) { throw 'backup do registro falhou; a entrada NÃO foi apagada' }
                    Remove-ItemProperty -LiteralPath "Registry::$($it.Extra.Chave)" -Name $it.Extra.Valor -ErrorAction Stop
                }
                'Serviço' {
                    Stop-Service -Name $it.Caminho -Force
                    & sc.exe delete $it.Caminho | Out-Null
                    if (Get-Service -Name $it.Caminho) { throw 'o Windows não deixou remover agora (reinicie e tente de novo)' }
                }
                'Tarefa' { Unregister-ScheduledTask -TaskPath $it.Extra.Caminho -TaskName $it.Extra.Nome -Confirm:$false -ErrorAction Stop }
            }
            $ok++
            Write-Log "  apagado [$($it.Tipo)] $($it.Caminho)"
        } catch {
            $erros += "$($it.Tipo): $($it.Caminho) - $($_.Exception.Message)"
            Write-Log "  FALHOU [$($it.Tipo)] $($it.Caminho) - $($_.Exception.Message)"
        }
    }
    [pscustomobject]@{ Ok = $ok; Erros = $erros; Backup = $dir }
}

function New-PontoRestauracao([string]$d) {
    $antes = @(Get-ComputerRestorePoint).Count
    try { Checkpoint-Computer -Description $d -RestorePointType APPLICATION_UNINSTALL -ErrorAction Stop -WarningAction SilentlyContinue }
    catch { return "não criado ($($_.Exception.Message))" }
    if (@(Get-ComputerRestorePoint).Count -gt $antes) { 'criado' }
    else { 'não criado (o Windows só permite um a cada 24h, ou a Proteção do Sistema está desligada)' }
}

function Start-Desinstalador($Prog) {
    try {
        if ($Prog.Tipo -eq 'Store') { Remove-AppxPackage -Package $Prog.Pacote -ErrorAction Stop; return $null }
        $cmd = [Environment]::ExpandEnvironmentVariables($Prog.Desinstalar).Trim()
        if ($cmd -match '(?i)msiexec' -and $cmd -match '\{[0-9A-Fa-f\-]{36}\}') {
            Start-Process -FilePath msiexec.exe -ArgumentList "/x $($Matches[0])" -ErrorAction Stop
            return $null
        }
        if ($cmd.StartsWith('"')) {
            $i = $cmd.IndexOf('"', 1); $exe = $cmd.Substring(1, $i - 1); $argumentos = $cmd.Substring($i + 1).Trim()
        } else {
            $m = [regex]::Match($cmd, '(?i)^(.+?\.exe)\s*(.*)$')
            if ($m.Success) { $exe = $m.Groups[1].Value; $argumentos = $m.Groups[2].Value } else { $exe = $cmd; $argumentos = '' }
        }
        if ($argumentos) { Start-Process -FilePath $exe -ArgumentList $argumentos -ErrorAction Stop }
        else { Start-Process -FilePath $exe -ErrorAction Stop }
        return $null
    } catch { return $_.Exception.Message }
}

# ======================================================================
#  Inicialização
# ======================================================================
function Get-ItensInicio {
    $procs = @(Get-Process | ForEach-Object { $_.Path } | Where-Object { $_ })
    $sh = New-Object -ComObject WScript.Shell
    $novo = {
        param($Nome, $Cmd, $Exe, $Fonte, $Tipo, $Local)
        $ap = Get-Item -LiteralPath "Registry::$($Fonte.Aprov)"
        $b = if ($ap) { $ap.GetValue($Nome) } else { $null }
        $editor = if ($Exe -and (Test-Path -LiteralPath $Exe)) { (Get-Item -LiteralPath $Exe).VersionInfo.CompanyName } else { '' }
        [pscustomobject]@{
            Nome = $Nome; Comando = $Cmd; Exe = $Exe; Origem = $Fonte.Origem; Aprov = $Fonte.Aprov; Tipo = $Tipo; Local = $Local
            Status = $(if ($b -is [byte[]] -and $b.Length -gt 0 -and ($b[0] -band 1)) { 'Desativado' } else { 'Ativado' })
            EmExecucao = $(if ($Exe -and ($procs -contains $Exe)) { 'Sim' } else { 'Não' })
            Editor = [string]$editor
        }
    }
    foreach ($f in $FontesRun) {
        $k = Get-Item -LiteralPath "Registry::$($f.Chave)"
        if (-not $k) { continue }
        foreach ($n in $k.GetValueNames()) {
            if (-not $n) { continue }
            $cmd = [string]$k.GetValue($n)
            & $novo $n $cmd (Get-ExeDeComando $cmd) $f 'Registro' $f.Chave
        }
    }
    foreach ($f in $FontesPasta) {
        foreach ($a in Get-ChildItem -LiteralPath $f.Pasta -File -Force | Where-Object Name -ne 'desktop.ini') {
            $alvo = if ($a.Extension -eq '.lnk') { $sh.CreateShortcut($a.FullName).TargetPath } else { $a.FullName }
            & $novo $a.Name $a.FullName $alvo $f 'Pasta' $a.FullName
        }
    }
}

function Set-Inicio($Item, [bool]$Ativar) {
    $ap = "Registry::$($Item.Aprov)"
    if (-not (Test-Path -LiteralPath $ap)) { New-Item -Path $ap -ErrorAction Stop | Out-Null }
    if ($Ativar) { [byte[]]$v = 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
    else { [byte[]]$v = @(3, 0, 0, 0) + [BitConverter]::GetBytes((Get-Date).ToFileTime()) }
    New-ItemProperty -LiteralPath $ap -Name $Item.Nome -PropertyType Binary -Value $v -Force -ErrorAction Stop | Out-Null
    Write-Log ("Inicialização: {0} {1}" -f $(if ($Ativar) { 'ativado' } else { 'desativado' }), $Item.Nome)
}

function Find-ProgramaDoProcesso([string]$Caminho) {
    if (-not $Caminho) { return $null }
    $dir = Split-Path $Caminho
    $script:programas | Where-Object {
        ($_.Local -and $Caminho.StartsWith($_.Local.TrimEnd('\') + '\', 'OrdinalIgnoreCase')) -or
        ($_.Icone -and (Get-ExeDeComando $_.Icone) -eq $Caminho) -or
        ($_.Desinstalar -and (Split-Path (Get-ExeDeComando $_.Desinstalar)) -eq $dir)
    } | Sort-Object { ([string]$_.Local).Length } -Descending | Select-Object -First 1
}

# ======================================================================
#  Dados de demonstração (modo -Captura): nada do PC real aparece nas imagens
# ======================================================================
if ($Captura) {
    $script:DemoUsuario = 'C:\Users\usuario'
    function New-ProgDemo($Nome, $Editor, $Versao, $MB, $Data, $Tipo = 'Win32', $Local = $null) {
        [pscustomobject]@{ Nome = $Nome; Editor = $Editor; Versao = $Versao; TamanhoMB = [double]$MB; Data = [datetime]$Data
            Local = $Local; Desinstalar = $null; Chave = "demo:$Nome"; Icone = $null; Tipo = $Tipo; Pacote = $null; Familia = $null }
    }
    function Get-Programas {
        @(
            New-ProgDemo '7-Zip 24.08 (x64)' 'Igor Pavlov' '24.08' 5.8 '2026-03-14'
            New-ProgDemo 'Audacity 3.7.1' 'Audacity Team' '3.7.1' 98 '2026-05-02'
            New-ProgDemo 'Discord' 'Discord Inc.' '1.0.9175' 412 '2026-09-21' 'Win32 (usuário)'
            New-ProgDemo 'GIMP 2.10.38' 'The GIMP Team' '2.10.38' 1240 '2026-02-11'
            New-ProgDemo 'Git' 'The Git Development Community' '2.47.1' 336 '2026-10-03'
            New-ProgDemo 'LibreOffice 24.8.3.2' 'The Document Foundation' '24.8.3.2' 1580 '2026-01-28'
            New-ProgDemo 'Mozilla Firefox (x64 pt-BR)' 'Mozilla' '133.0' 245 '2026-11-20'
            New-ProgDemo 'Notepad++ (64-bit x64)' 'Notepad++ Team' '8.7.4' 16 '2026-08-09'
            New-ProgDemo 'OBS Studio' 'OBS Project' '31.0.0' 520 '2026-06-30'
            New-ProgDemo 'Python 3.13.1 (64-bit)' 'Python Software Foundation' '3.13.1' 104 '2026-07-15'
            New-ProgDemo 'Spotify' 'Spotify AB' '1.2.50' 380 '2026-11-02' 'Win32 (usuário)'
            New-ProgDemo 'Steam' 'Valve Corporation' '2.10.91.91' 690 '2026-04-18' 'Win32 (32 bits)'
            New-ProgDemo 'VLC media player' 'VideoLAN' '3.0.21' 178 '2026-03-30' 'Win32' 'C:\Program Files\VideoLAN\VLC'
            New-ProgDemo 'Zoom Workplace' 'Zoom Video Communications, Inc.' '6.3.1' 290 '2026-10-27' 'Win32 (usuário)'
            New-ProgDemo 'Microsoft.WindowsCalculator' 'Microsoft Corporation' '11.2409.0.0' 0 '2026-01-05' 'Store'
        )
    }
    function Get-ItensInicio {
        $u = $script:DemoUsuario
        function Item($Nome, $St, $Ex, $Ed, $Cmd, $Or) { [pscustomobject]@{ Nome = $Nome; Status = $St; EmExecucao = $Ex; Editor = $Ed; Comando = $Cmd; Origem = $Or; Exe = $null; Aprov = $null; Tipo = 'Registro'; Local = $null } }
        Item 'OneDrive' 'Ativado' 'Sim' 'Microsoft Corporation' "`"$u\AppData\Local\Microsoft\OneDrive\OneDrive.exe`" /background" 'Registro (usuário)'
        Item 'Discord' 'Desativado' 'Não' 'Discord Inc.' "$u\AppData\Local\Discord\Update.exe --processStart Discord.exe" 'Registro (usuário)'
        Item 'Spotify' 'Desativado' 'Não' 'Spotify AB' "$u\AppData\Roaming\Spotify\Spotify.exe /minimized" 'Registro (usuário)'
        Item 'Steam' 'Desativado' 'Não' 'Valve Corporation' '"C:\Program Files (x86)\Steam\steam.exe" -silent' 'Registro (usuário)'
        Item 'SecurityHealth' 'Ativado' 'Sim' 'Microsoft Corporation' '%windir%\system32\SecurityHealthSystray.exe' 'Registro (todos)'
        Item 'RtkAudUService' 'Ativado' 'Sim' 'Realtek Semiconductor' '"C:\Windows\System32\DriverStore\FileRepository\realtekservice.inf\RtkAudUService64.exe" -background' 'Registro (todos)'
        Item 'Zoom.lnk' 'Ativado' 'Não' 'Zoom Video Communications' "$u\AppData\Roaming\Zoom\bin\Zoom.exe" 'Pasta Inicializar (usuário)'
    }
    function Get-SobrasDemo {
        $u = $script:DemoUsuario
        function S($T, $C, $M, $Mk = $true) { [pscustomobject]@{ Marcado = $Mk; Tipo = $T; Caminho = $C; Motivo = $M; Extra = $null } }
        S 'Pasta' 'C:\Program Files\VideoLAN\VLC' 'Pasta de instalação'
        S 'Registro' 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\VLC media player' 'Entrada de desinstalação'
        S 'Pasta' 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\VideoLAN' 'Pasta no Menu Iniciar'
        S 'Pasta' "$u\AppData\Roaming\vlc" 'Pasta com o nome do programa'
        S 'Registro' 'HKEY_CURRENT_USER\Software\VideoLAN\VLC' 'Chave com o nome do programa'
        S 'Registro' 'HKEY_LOCAL_MACHINE\SOFTWARE\VideoLAN\VLC' 'Chave com o nome do programa'
        S 'Atalho' 'C:\Users\Public\Desktop\VLC media player.lnk' 'Aponta para C:\Program Files\VideoLAN\VLC\vlc.exe'
        S 'Pasta' 'C:\Program Files\VideoLAN' 'Pasta do editor (só tem sobras)' $false
        S 'Registro' 'HKEY_CURRENT_USER\Software\VideoLAN' "Nome parecido com 'VLC'" $false
    }
}

# ======================================================================
#  Modos de teste (sem interface, não apagam nada)
# ======================================================================
if ($Teste) {
    $p = @(Get-Programas)
    "Programas encontrados: $($p.Count)"
    $p | Sort-Object Nome | Format-Table Nome, Editor, Versao, TamanhoMB, Tipo, Local -AutoSize | Out-String -Width 250
    "Itens de inicialização:"
    Get-ItensInicio | Format-Table Nome, Status, EmExecucao, Editor, Origem -AutoSize | Out-String -Width 250
    return
}
if ($Sobras) {
    $todos = @(Get-Programas)
    $p = $todos | Where-Object Nome -like "*$Sobras*" | Select-Object -First 1
    if (-not $p) { "Programa '$Sobras' não encontrado."; return }
    "Programa: $($p.Nome) | Local: $($p.Local) | Tokens: $((Get-Tokens $p $Genericos) | ConvertTo-Json -Compress)"
    "Modo: $Modo (SIMULAÇÃO - nada é apagado)"
    Find-Sobras $p $Modo $todos | Format-Table Marcado, Tipo, Caminho, Motivo -AutoSize | Out-String -Width 300
    return
}

# Interface precisa de administrador (ponto de restauração, Arquivos de Programas, registro do sistema)
if (-not $TesteGui -and -not $Captura -and -not (Test-Admin)) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
    return
}

# ======================================================================
#  Interface
# ======================================================================
[System.Windows.Forms.Application]::EnableVisualStyles()
$fonte = New-Object System.Drawing.Font('Segoe UI', 9)

# Salva uma janela como PNG (desenha o próprio controle: não pega nada que esteja atrás na tela)
function Save-Imagem($Janela, [string]$Arquivo) {
    for ($i = 0; $i -lt 10; $i++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    $bmp = New-Object System.Drawing.Bitmap($Janela.Width, $Janela.Height)
    $Janela.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $Janela.Width, $Janela.Height)))
    # Recorta só a área interna (sem a barra de título, que o DrawToBitmap desenha no estilo antigo)
    $orig = $Janela.PointToScreen([System.Drawing.Point]::Empty)
    $area = New-Object System.Drawing.Rectangle(($orig.X - $Janela.Left), ($orig.Y - $Janela.Top), $Janela.ClientSize.Width, $Janela.ClientSize.Height)
    $corte = $bmp.Clone($area, $bmp.PixelFormat)
    $corte.Save($Arquivo, [System.Drawing.Imaging.ImageFormat]::Png)
    $corte.Dispose(); $bmp.Dispose()
}

function New-Botao([string]$Texto, [scriptblock]$Acao) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Texto; $b.AutoSize = $true; $b.Height = 30; $b.Margin = New-Object System.Windows.Forms.Padding(3, 3, 3, 3)
    $b.Add_Click($Acao)
    $b
}
function New-Rotulo([string]$Texto) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Texto; $l.AutoSize = $true; $l.Margin = New-Object System.Windows.Forms.Padding(6, 10, 3, 3)
    $l
}
function New-Lista([string[]]$Colunas, [int[]]$Larguras, [bool]$Check = $false) {
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.HideSelection = $false; $lv.MultiSelect = $false
    $lv.CheckBoxes = $Check; $lv.Dock = 'Fill'
    for ($i = 0; $i -lt $Colunas.Count; $i++) { [void]$lv.Columns.Add($Colunas[$i], $Larguras[$i]) }
    , $lv
}
function New-Barra {
    $p = New-Object System.Windows.Forms.FlowLayoutPanel
    $p.Dock = 'Top'; $p.Height = 42; $p.WrapContents = $false; $p.Padding = New-Object System.Windows.Forms.Padding(4)
    , $p
}
function New-Status {
    $l = New-Object System.Windows.Forms.Label
    $l.Dock = 'Bottom'; $l.Height = 24; $l.Padding = New-Object System.Windows.Forms.Padding(6, 4, 0, 0)
    , $l
}
function Show-Msg([string]$Texto, [string]$Botoes = 'OK', [string]$Icone = 'Information') {
    [System.Windows.Forms.MessageBox]::Show($form, $Texto, 'Desinstalador', $Botoes, $Icone)
}

function Show-Escolha([string]$Titulo, [string]$Texto, [string[]]$Opcoes) {
    $script:escolha = $null
    $d = New-Object System.Windows.Forms.Form
    $d.Text = $Titulo; $d.Size = New-Object System.Drawing.Size(680, 240); $d.StartPosition = 'CenterParent'; $d.Font = $fonte
    $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Texto; $l.Dock = 'Fill'; $l.Padding = New-Object System.Windows.Forms.Padding(12)
    $fp = New-Object System.Windows.Forms.FlowLayoutPanel
    $fp.Dock = 'Bottom'; $fp.Height = 48; $fp.Padding = New-Object System.Windows.Forms.Padding(8)
    foreach ($o in $Opcoes) { $fp.Controls.Add((New-Botao $o { $script:escolha = $this.Text; $this.FindForm().Close() })) }
    $d.Controls.AddRange(@($l, $fp))
    [void]$d.ShowDialog($form)
    $script:escolha
}

# ---------------------------- Janela ----------------------------
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Desinstalador e limpeza'
$form.Size = New-Object System.Drawing.Size(1180, 700)
$form.StartPosition = 'CenterScreen'
$form.Font = $fonte
$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Dock = 'Fill'

# ============================ Aba Programas ============================
$tabProg = New-Object System.Windows.Forms.TabPage 'Programas'
$barraProg = New-Barra
$txtBusca = New-Object System.Windows.Forms.TextBox
$txtBusca.Width = 220; $txtBusca.Margin = New-Object System.Windows.Forms.Padding(3, 7, 3, 3)
$cbModo = New-Object System.Windows.Forms.ComboBox
$cbModo.DropDownStyle = 'DropDownList'; $cbModo.Width = 110; $cbModo.Margin = New-Object System.Windows.Forms.Padding(3, 7, 3, 3)
[void]$cbModo.Items.AddRange(@('Seguro', 'Moderado', 'Avançado')); $cbModo.SelectedIndex = 1
$lvProg = New-Lista @('Nome', 'Editor', 'Versão', 'Tamanho', 'Instalado em', 'Tipo') @(360, 230, 120, 85, 95, 120)
$stProg = New-Status
$script:programas = @()
$script:colProg = 0; $script:descProg = $false

function Get-ModoAtual { if ($cbModo.SelectedIndex -eq 2) { 'Avancado' } elseif ($cbModo.SelectedIndex -eq 0) { 'Seguro' } else { 'Moderado' } }
function Get-ProgSelecionado { if ($lvProg.SelectedItems.Count) { $lvProg.SelectedItems[0].Tag } }

function Show-Programas([switch]$Recarregar) {
    if ($Recarregar -or -not $script:programas.Count) {
        $stProg.Text = 'Lendo programas instalados...'; $form.Refresh()
        $script:programas = @(Get-Programas)
    }
    $f = $txtBusca.Text
    $props = @('Nome', 'Editor', 'Versao', 'TamanhoMB', 'Data', 'Tipo')
    $dados = $script:programas | Where-Object { -not $f -or $_.Nome -like "*$f*" -or $_.Editor -like "*$f*" } |
        Sort-Object -Property $props[$script:colProg] -Descending:$script:descProg
    $lvProg.BeginUpdate(); $lvProg.Items.Clear()
    foreach ($p in $dados) {
        $it = New-Object System.Windows.Forms.ListViewItem([string]$p.Nome)
        [void]$it.SubItems.Add([string]$p.Editor)
        [void]$it.SubItems.Add([string]$p.Versao)
        [void]$it.SubItems.Add($(if ($p.TamanhoMB -gt 0) { '{0:N0} MB' -f $p.TamanhoMB } else { '' }))
        [void]$it.SubItems.Add($(if ($p.Data) { $p.Data.ToString('dd/MM/yyyy') } else { '' }))
        [void]$it.SubItems.Add([string]$p.Tipo)
        $it.Tag = $p
        [void]$lvProg.Items.Add($it)
    }
    $lvProg.EndUpdate()
    $stProg.Text = "$($lvProg.Items.Count) programas. Clique no título de uma coluna para ordenar."
}

function Show-Sobras($Prog, $Itens, [string]$ModoV) {
    $itens = @($Itens)
    $modoTxt = $ModoV -replace 'Avancado', 'Avançado'
    if (-not $itens.Count) {
        [void](Show-Msg "Nenhuma sobra de '$($Prog.Nome)' encontrada no modo $modoTxt.`nSe quiser, tente um modo mais profundo.")
        return
    }
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "Sobras de $($Prog.Nome) (modo $modoTxt)"; $dlg.Size = New-Object System.Drawing.Size(1100, 580)
    $dlg.StartPosition = 'CenterParent'; $dlg.Font = $fonte
    $info = New-Object System.Windows.Forms.Label
    $info.Dock = 'Top'; $info.Height = 40; $info.Padding = New-Object System.Windows.Forms.Padding(8, 6, 8, 0)
    $info.Text = "Marcados: com certeza são do programa. Desmarcados: nome parecido (modo Avançado), confira antes de marcar.`nChaves de registro ganham backup (.reg) antes de serem apagadas."
    $lv = New-Lista @('Tipo', 'Caminho', 'Motivo') @(95, 680, 280) $true
    foreach ($s in $itens) {
        $it = New-Object System.Windows.Forms.ListViewItem([string]$s.Tipo)
        [void]$it.SubItems.Add([string]$s.Caminho); [void]$it.SubItems.Add([string]$s.Motivo)
        $it.Checked = $s.Marcado; $it.Tag = $s
        [void]$lv.Items.Add($it)
    }
    $baixo = New-Object System.Windows.Forms.FlowLayoutPanel
    $baixo.Dock = 'Bottom'; $baixo.Height = 46; $baixo.Padding = New-Object System.Windows.Forms.Padding(6)
    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Text = 'Mandar arquivos e pastas para a Lixeira'; $chk.Checked = $true; $chk.AutoSize = $true
    $chk.Margin = New-Object System.Windows.Forms.Padding(3, 9, 12, 3)
    $baixo.Controls.Add($chk)
    $baixo.Controls.Add((New-Botao 'Marcar todos' { foreach ($i in $lv.Items) { $i.Checked = $true } }))
    $baixo.Controls.Add((New-Botao 'Desmarcar todos' { foreach ($i in $lv.Items) { $i.Checked = $false } }))
    $baixo.Controls.Add((New-Botao 'Apagar marcados' {
        $sel = @($lv.CheckedItems | ForEach-Object { $_.Tag })
        if (-not $sel.Count) { [void](Show-Msg 'Nenhum item marcado.'); return }
        $destino = if ($chk.Checked) { 'Arquivos e pastas vão para a Lixeira.' } else { 'Arquivos e pastas serão apagados PERMANENTEMENTE.' }
        if ((Show-Msg "Apagar $($sel.Count) itens?`n$destino" 'YesNo' 'Warning') -ne 'Yes') { return }
        $dlg.Cursor = 'WaitCursor'
        Write-Log "Apagando $($sel.Count) sobras de $($Prog.Nome)"
        $r = Remove-Sobras $sel $chk.Checked
        $dlg.Cursor = 'Default'
        $txt = "$($r.Ok) itens apagados."
        if ($r.Erros.Count) { $txt += "`n`nNão consegui apagar $($r.Erros.Count):`n" + (($r.Erros | Select-Object -First 12) -join "`n") }
        $txt += "`n`nBackup do registro: $($r.Backup)"
        [void](Show-Msg $txt)
        $dlg.Close()
    }))
    $baixo.Controls.Add((New-Botao 'Fechar' { $dlg.Close() }))
    $dlg.Controls.AddRange(@($lv, $info, $baixo))
    if ($script:CapturaDlg) {
        $dlg.StartPosition = 'Manual'; $dlg.Location = $form.Location; $dlg.ShowInTaskbar = $false
        $dlg.Show(); Save-Imagem $dlg $script:CapturaDlg; $dlg.Close()
        return
    }
    [void]$dlg.ShowDialog($form)
}

function Invoke-Desinstalar($p) {
    $modoV = Get-ModoAtual
    $modoTxt = $modoV -replace 'Avancado', 'Avançado'
    $msg = "Desinstalar '$($p.Nome)'?`n`n1. Crio um ponto de restauração do Windows.`n2. Abro o desinstalador do próprio programa.`n3. Procuro sobras (modo $modoTxt) e você escolhe o que apagar."
    if ((Show-Msg $msg 'YesNo' 'Question') -ne 'Yes') { return }
    $stProg.Text = 'Criando ponto de restauração...'; $form.Cursor = 'WaitCursor'; $form.Refresh()
    $pr = New-PontoRestauracao "Antes de desinstalar $($p.Nome)"
    Write-Log "Desinstalar: $($p.Nome) | ponto de restauração: $pr"
    $stProg.Text = "Ponto de restauração: $pr"; $form.Cursor = 'Default'
    $erro = Start-Desinstalador $p
    if ($erro) { [void](Show-Msg "Não consegui abrir o desinstalador: $erro`n`nVou procurar as sobras mesmo assim." 'OK' 'Warning') }
    elseif ($p.Tipo -ne 'Store') { [void](Show-Msg "Ponto de restauração: $pr.`n`nO desinstalador de '$($p.Nome)' foi aberto.`nQuando ele TERMINAR, clique OK para procurar as sobras.") }
    Invoke-ProcurarSobras $p $modoV -DepoisDeDesinstalar
}

function Invoke-ProcurarSobras($p, [string]$modoV, [switch]$DepoisDeDesinstalar) {
    $stProg.Text = 'Procurando sobras...'; $form.Cursor = 'WaitCursor'; $form.Refresh()
    $script:programas = @(Get-Programas)
    $form.Cursor = 'Default'
    if ($script:programas | Where-Object Chave -eq $p.Chave) {
        $aviso = if ($DepoisDeDesinstalar) { "'$($p.Nome)' ainda aparece como instalado (o desinstalador foi cancelado ou ainda não terminou)." } else { "'$($p.Nome)' está instalado." }
        if ((Show-Msg "$aviso`n`nSe eu procurar sobras agora, a lista vai incluir os arquivos do programa em uso. Continuar?" 'YesNo' 'Warning') -ne 'Yes') { Show-Programas; return }
    }
    $form.Cursor = 'WaitCursor'; $form.Refresh()
    $s = Find-Sobras $p $modoV $script:programas
    $form.Cursor = 'Default'
    Show-Sobras $p $s $modoV
    Show-Programas -Recarregar
}

$barraProg.Controls.Add((New-Rotulo 'Buscar:'))
$barraProg.Controls.Add($txtBusca)
$barraProg.Controls.Add((New-Rotulo 'Varredura:'))
$barraProg.Controls.Add($cbModo)
$barraProg.Controls.Add((New-Botao 'Desinstalar' {
    $p = Get-ProgSelecionado
    if (-not $p) { [void](Show-Msg 'Selecione um programa na lista.'); return }
    Invoke-Desinstalar $p
}))
$barraProg.Controls.Add((New-Botao 'Só procurar sobras' {
    $p = Get-ProgSelecionado
    if (-not $p) { [void](Show-Msg 'Selecione um programa na lista.'); return }
    Invoke-ProcurarSobras $p (Get-ModoAtual)
}))
$barraProg.Controls.Add((New-Botao 'Modo caçador' {
    $jan = @(Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -and $_.Id -ne $PID } | Sort-Object Name)
    $d = New-Object System.Windows.Forms.Form
    $d.Text = 'Modo caçador: escolha a janela do programa'; $d.Size = New-Object System.Drawing.Size(950, 460)
    $d.StartPosition = 'CenterParent'; $d.Font = $fonte
    $lv = New-Lista @('Processo', 'Janela', 'Arquivo') @(140, 330, 440)
    foreach ($pr in $jan) {
        $it = New-Object System.Windows.Forms.ListViewItem([string]$pr.Name)
        [void]$it.SubItems.Add([string]$pr.MainWindowTitle); [void]$it.SubItems.Add([string]$pr.Path)
        $it.Tag = $pr; [void]$lv.Items.Add($it)
    }
    $script:procEscolhido = $null
    $escolher = { if ($lv.SelectedItems.Count) { $script:procEscolhido = $lv.SelectedItems[0].Tag; $d.Close() } }
    $lv.Add_DoubleClick($escolher)
    $fp = New-Object System.Windows.Forms.FlowLayoutPanel
    $fp.Dock = 'Bottom'; $fp.Height = 46; $fp.Padding = New-Object System.Windows.Forms.Padding(6)
    $fp.Controls.Add((New-Botao 'Escolher' $escolher))
    $fp.Controls.Add((New-Botao 'Cancelar' { $d.Close() }))
    $d.Controls.AddRange(@($lv, $fp))
    [void]$d.ShowDialog($form)
    $pr = $script:procEscolhido
    if (-not $pr) { return }
    $prog = Find-ProgramaDoProcesso $pr.Path
    $ops = @()
    if ($prog) { $ops += 'Desinstalar' }
    $ops += 'Encerrar', 'Tirar da inicialização', 'Abrir pasta', 'Cancelar'
    $nomeProg = if ($prog) { $prog.Nome } else { 'não identificado na lista de instalados' }
    $esc = Show-Escolha 'Modo caçador' "Janela: $($pr.MainWindowTitle)`nArquivo: $($pr.Path)`nPrograma: $nomeProg`n`nO que fazer?" $ops
    switch ($esc) {
        'Desinstalar' { Invoke-Desinstalar $prog }
        'Encerrar' { Stop-Process -Id $pr.Id -Force; Write-Log "Modo caçador: encerrado $($pr.Path)" }
        'Tirar da inicialização' {
            $itens = @(Get-ItensInicio | Where-Object { $_.Exe -eq $pr.Path -and $_.Status -eq 'Ativado' })
            if (-not $itens.Count) { [void](Show-Msg 'Esse programa não está configurado para abrir com o Windows.') }
            else {
                $falhas = 0
                foreach ($i in $itens) { try { Set-Inicio $i $false } catch { $falhas++ } }
                [void](Show-Msg "$($itens.Count - $falhas) item(ns) desativado(s) da inicialização.")
                Show-Inicio
            }
        }
        'Abrir pasta' { Start-Process explorer.exe "/select,`"$($pr.Path)`"" }
    }
}))
$barraProg.Controls.Add((New-Botao 'Atualizar' { Show-Programas -Recarregar }))
$txtBusca.Add_TextChanged({ Show-Programas })
$lvProg.Add_ColumnClick({
    if ($script:colProg -eq $_.Column) { $script:descProg = -not $script:descProg } else { $script:colProg = $_.Column; $script:descProg = ($_.Column -in 3, 4) }
    Show-Programas
})
$lvProg.Add_DoubleClick({ $p = Get-ProgSelecionado; if ($p) { Invoke-Desinstalar $p } })
$tabProg.Controls.AddRange(@($lvProg, $barraProg, $stProg))

# ============================ Aba Inicialização ============================
$tabIni = New-Object System.Windows.Forms.TabPage 'Inicialização'
$barraIni = New-Barra
$lvIni = New-Lista @('Nome', 'Status', 'Em execução', 'Editor', 'Comando', 'Origem') @(210, 90, 90, 180, 420, 180)
$stIni = New-Status

function Show-Inicio {
    $script:inicio = @(Get-ItensInicio)
    $lvIni.BeginUpdate(); $lvIni.Items.Clear()
    foreach ($i in $script:inicio | Sort-Object Nome) {
        $it = New-Object System.Windows.Forms.ListViewItem([string]$i.Nome)
        foreach ($c in @($i.Status, $i.EmExecucao, $i.Editor, $i.Comando, $i.Origem)) { [void]$it.SubItems.Add([string]$c) }
        if ($i.Status -eq 'Desativado') { $it.ForeColor = [System.Drawing.Color]::Gray }
        $it.Tag = $i; [void]$lvIni.Items.Add($it)
    }
    $lvIni.EndUpdate()
    $at = @($script:inicio | Where-Object Status -eq 'Ativado').Count
    $stIni.Text = "$($script:inicio.Count) itens, $at ativados. Desativar não apaga nada: dá para reativar quando quiser."
}
function Get-IniSelecionado { if ($lvIni.SelectedItems.Count) { $lvIni.SelectedItems[0].Tag } }
$alterarIni = {
    param([bool]$ativar)
    $i = Get-IniSelecionado
    if (-not $i) { [void](Show-Msg 'Selecione um item da lista.'); return }
    try { Set-Inicio $i $ativar } catch { [void](Show-Msg "Não consegui alterar: $($_.Exception.Message)" 'OK' 'Error') }
    Show-Inicio
}
$barraIni.Controls.Add((New-Botao 'Ativar' { & $alterarIni $true }))
$barraIni.Controls.Add((New-Botao 'Desativar' { & $alterarIni $false }))
$barraIni.Controls.Add((New-Botao 'Abrir local do arquivo' {
    $i = Get-IniSelecionado
    if ($i -and $i.Exe -and (Test-Path -LiteralPath $i.Exe)) { Start-Process explorer.exe "/select,`"$($i.Exe)`"" }
    else { [void](Show-Msg 'Arquivo não encontrado.') }
}))
$barraIni.Controls.Add((New-Botao 'Abrir o Gerenciador de Tarefas' { Start-Process taskmgr.exe '/7 /startup' }))
$barraIni.Controls.Add((New-Botao 'Atualizar' { Show-Inicio }))
$tabIni.Controls.AddRange(@($lvIni, $barraIni, $stIni))

# ============================ Aba Ferramentas ============================
$tabFer = New-Object System.Windows.Forms.TabPage 'Ferramentas'
$barraFer = New-Barra
$barraFer.WrapContents = $true; $barraFer.Height = 80
$saida = New-Object System.Windows.Forms.TextBox
$saida.Multiline = $true; $saida.ReadOnly = $true; $saida.ScrollBars = 'Vertical'; $saida.Dock = 'Fill'
$saida.Font = New-Object System.Drawing.Font('Consolas', 9)
$saida.Add_GotFocus({ $this.SelectionStart = $this.TextLength; $this.SelectionLength = 0 })   # não selecionar tudo ao abrir a aba
$saida.Text = "Limpeza diária: segue a sua configuração ($($Paths.UserConfig)).`r`n" +
    "  Enquanto a exclusão não for ativada (frase de confirmação), a limpeza só simula.`r`n" +
    "Removedor de evidências: sobrescreve o espaço livre do disco para que arquivos JÁ apagados não possam ser recuperados.`r`n" +
    "  Não apaga arquivos existentes. NÃO é recomendado em SSD (desgaste das células e pouco efeito por causa do TRIM).`r`n" +
    "Backups do registro e quarentena: aba Restaurar."

function Invoke-Limpeza([string[]]$Extra) {
    $saida.Text = 'Rodando...'; $form.Cursor = 'WaitCursor'; $form.Refresh()
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptLimpeza) + $Extra
    $saida.Text = ((& powershell.exe @a 2>&1 | Out-String) -replace "`r?`n", "`r`n")
    $form.Cursor = 'Default'
}
function Get-ResumoConfig {
    $c = Get-LpcConfig
    $itens = @('temporários e caches do sistema')
    if ($c.Clean.BrowserCache) { $itens += 'cache dos navegadores' }
    if ($c.Clean.BrowserHistory) { $itens += 'histórico e sessões dos navegadores' }
    if ($c.Clean.BrowserCookies) { $itens += 'cookies (você sai dos sites)' }
    if ($c.Clean.WipePersonalFolders) {
        $modo = switch ($c.PersonalDeleteMode) { 'Permanent' { 'PERMANENTEMENTE' } 'RecycleBin' { 'para a Lixeira' } default { "para a quarentena ($($c.QuarantineDays) dias)" } }
        $itens += "pastas pessoais ($($c.Clean.PersonalFolders -join ', ')) $modo"
    }
    if ($c.Clean.EmptyRecycleBin) { $itens += 'esvaziar a Lixeira' }
    [pscustomobject]@{ Armada = [bool]$c.SafetyArmed; Texto = ($itens -join "`n - ") }
}
$barraFer.Controls.Add((New-Botao 'Simular limpeza' { Invoke-Limpeza @('-Simular') }))
$barraFer.Controls.Add((New-Botao 'Rodar limpeza agora' {
    $r = Get-ResumoConfig
    if (-not $r.Armada) { [void](Show-Msg "A exclusão ainda não foi ativada, então a limpeza só vai SIMULAR.`nPara ativar, use o atalho 'LimpezaPC - Ativar exclusão' no Menu Iniciar."); Invoke-Limpeza @(); return }
    if ((Show-Msg "Rodar a limpeza agora? Ela vai apagar:`n - $($r.Texto)" 'YesNo' 'Warning') -eq 'Yes') { Invoke-Limpeza @() }
}))
$barraFer.Controls.Add((New-Botao 'Ver última simulação' { if (Test-Path -LiteralPath $Paths.UltimaSimulacao) { Start-Process notepad.exe $Paths.UltimaSimulacao } else { [void](Show-Msg 'Ainda não há simulação.') } }))
$barraFer.Controls.Add((New-Botao 'Editar configuração' {
    if (-not (Test-Path -LiteralPath $Paths.UserConfig)) { Set-LpcUserConfig @{} }
    Start-Process notepad.exe $Paths.UserConfig
}))
$barraFer.Controls.Add((New-Botao 'Log da limpeza' { Start-Process notepad.exe $Paths.LogLimpeza }))
$barraFer.Controls.Add((New-Botao 'Log do desinstalador' { Start-Process notepad.exe $LogDesinst }))
$barraFer.Controls.Add((New-Botao 'Removedor de evidências' {
    $ssd = Test-LpcDiscoSsd $env:SystemDrive
    $aviso = "Sobrescrever o espaço livre de $($env:SystemDrive)?`n`nDepois disso, NENHUM arquivo já apagado poderá ser recuperado. Arquivos existentes não são afetados.`nPode levar mais de uma hora; uma janela preta mostra o progresso."
    if ($ssd) {
        $aviso = "ATENÇÃO: $($env:SystemDrive) é um SSD.`n`nSobrescrever o espaço livre de um SSD gasta as células de memória (amplificação de escrita) e reduz a vida útil do disco. Por causa do TRIM, o próprio SSD já descarta os blocos apagados, então o ganho de privacidade é pequeno.`n`nNão é recomendado. Continuar mesmo assim?"
    }
    if ((Show-Msg $aviso 'YesNo' 'Warning') -eq 'Yes') {
        Start-Process cmd.exe -ArgumentList '/k', "cipher /w:$($env:SystemDrive)\"
        Write-Log "Removedor de evidências iniciado (cipher /w:$($env:SystemDrive)\) | SSD: $ssd"
    }
}))
$tabFer.Controls.AddRange(@($saida, $barraFer))

# ============================ Aba Restaurar ============================
$tabRest = New-Object System.Windows.Forms.TabPage 'Restaurar'
$split = New-Object System.Windows.Forms.SplitContainer
$split.Dock = 'Fill'; $split.Orientation = 'Horizontal'; $split.SplitterDistance = 300

# --- Registro (backups .reg feitos antes de cada exclusão) ---
$lvReg = New-Lista @('Data', 'Chave', 'Arquivo') @(140, 650, 300) $true
$barraReg = New-Barra
$barraReg.Controls.Add((New-Rotulo 'Backups do registro:'))
function Show-Backups {
    $lvReg.BeginUpdate(); $lvReg.Items.Clear()
    foreach ($f in Get-ChildItem -LiteralPath $BackupDir -Recurse -Filter *.reg -File | Sort-Object FullName -Descending) {
        $chave = (Get-Content -LiteralPath $f.FullName -TotalCount 6 | Where-Object { $_ -match '^\[(.+)\]$' } | Select-Object -First 1) -replace '^\[|\]$', ''
        $it = New-Object System.Windows.Forms.ListViewItem($f.Directory.Name)
        [void]$it.SubItems.Add([string]$chave); [void]$it.SubItems.Add($f.Name)
        $it.Tag = $f.FullName; [void]$lvReg.Items.Add($it)
    }
    $lvReg.EndUpdate()
}
$barraReg.Controls.Add((New-Botao 'Restaurar marcados' {
    $sel = @($lvReg.CheckedItems | ForEach-Object { $_.Tag })
    if (-not $sel.Count) { [void](Show-Msg 'Marque os backups que quer restaurar.'); return }
    if ((Show-Msg "Restaurar $($sel.Count) backup(s) do registro? As chaves voltam como estavam antes de serem apagadas." 'YesNo' 'Question') -ne 'Yes') { return }
    $ok = 0; $erros = @()
    foreach ($f in $sel) {
        if (-not (Test-LpcRegBackup $f)) { $erros += "$f (arquivo inválido)"; continue }
        & reg.exe import $f 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { $ok++; Write-Log "Registro restaurado: $f" } else { $erros += $f }
    }
    $txt = "$ok backup(s) restaurado(s)."
    if ($erros.Count) { $txt += "`n`nFalharam:`n" + ($erros -join "`n") }
    [void](Show-Msg $txt)
}))
$barraReg.Controls.Add((New-Botao 'Abrir pasta' { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null; Start-Process explorer.exe $BackupDir }))
$barraReg.Controls.Add((New-Botao 'Atualizar' { Show-Backups; Show-Quarentena }))
$split.Panel1.Controls.AddRange(@($lvReg, $barraReg))

# --- Quarentena (pastas pessoais apagadas no modo Quarentena) ---
$lvQua = New-Lista @('Pacote', 'Tamanho', 'Apagado em', 'Expira em') @(220, 110, 160, 160)
$barraQua = New-Barra
$barraQua.Controls.Add((New-Rotulo 'Quarentena:'))
function Show-Quarentena {
    $dias = [int](Get-LpcConfig).QuarantineDays
    $lvQua.BeginUpdate(); $lvQua.Items.Clear()
    foreach ($z in Get-ChildItem -LiteralPath $Paths.Quarentena -Filter *.zip -File | Sort-Object Name -Descending) {
        $it = New-Object System.Windows.Forms.ListViewItem($z.BaseName)
        [void]$it.SubItems.Add(('{0:N1} MB' -f ($z.Length / 1MB)))
        [void]$it.SubItems.Add($z.CreationTime.ToString('dd/MM/yyyy HH:mm'))
        [void]$it.SubItems.Add($z.CreationTime.AddDays($dias).ToString('dd/MM/yyyy'))
        $it.Tag = $z.BaseName; [void]$lvQua.Items.Add($it)
    }
    $lvQua.EndUpdate()
}
$barraQua.Controls.Add((New-Botao 'Restaurar pacote selecionado' {
    if (-not $lvQua.SelectedItems.Count) { [void](Show-Msg 'Selecione um pacote.'); return }
    $id = $lvQua.SelectedItems[0].Tag
    if ((Show-Msg "Devolver os arquivos do pacote $id para os lugares de origem?`nArquivos que já existem não são sobrescritos." 'YesNo' 'Question') -ne 'Yes') { return }
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ScriptLimpeza -Restaurar $id 2>&1 | Out-String
    [void](Show-Msg $out.Trim())
}))
$split.Panel2.Controls.AddRange(@($lvQua, $barraQua))
$tabRest.Controls.Add($split)

# ---------------------------- Montagem ----------------------------
$tabs.TabPages.AddRange(@($tabProg, $tabIni, $tabFer, $tabRest))
$tabs.Add_SelectedIndexChanged({ if ($tabs.SelectedTab -eq $tabRest) { Show-Backups; Show-Quarentena } })
$form.Controls.Add($tabs)
$form.Add_Shown({ Show-Programas -Recarregar; Show-Inicio })

if ($Captura) {
    # Backups e quarentena de demonstração
    function Show-Backups {
        $lvReg.Items.Clear()
        foreach ($r in @(@('20261128-101512', 'HKEY_CURRENT_USER\Software\VideoLAN\VLC', 'registro-5.reg'),
                         @('20261128-101512', 'HKEY_LOCAL_MACHINE\SOFTWARE\VideoLAN\VLC', 'registro-6.reg'),
                         @('20261127-183044', 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run', 'inicializacao-3.reg'),
                         @('20261127-183044', 'HKEY_CURRENT_USER\Software\Spotify', 'registro-1.reg'))) {
            $it = New-Object System.Windows.Forms.ListViewItem($r[0]); [void]$it.SubItems.Add($r[1]); [void]$it.SubItems.Add($r[2])
            [void]$lvReg.Items.Add($it)
        }
        $lvReg.Items[0].Checked = $true
    }
    function Show-Quarentena {
        $lvQua.Items.Clear()
        foreach ($q in @(@('20261128-120004', '84,2 MB', '28/11/2026 12:00', '05/12/2026'), @('20261127-120011', '312,7 MB', '27/11/2026 12:00', '04/12/2026'))) {
            $it = New-Object System.Windows.Forms.ListViewItem($q[0]); foreach ($c in $q[1..3]) { [void]$it.SubItems.Add($c) }
            [void]$lvQua.Items.Add($it)
        }
    }
    $saida.Text = $saida.Text.Replace($env:USERPROFILE, $script:DemoUsuario)
    New-Item -ItemType Directory -Path $Captura -Force | Out-Null
    $form.StartPosition = 'Manual'; $form.Location = New-Object System.Drawing.Point(0, 0); $form.ShowInTaskbar = $false
    $form.Show()
    Show-Programas -Recarregar; Show-Inicio; Show-Backups; Show-Quarentena
    $alvo = $lvProg.Items | Where-Object { $_.Text -eq 'VLC media player' } | Select-Object -First 1
    if ($alvo) { $alvo.Selected = $true; $alvo.Focused = $true; $alvo.EnsureVisible() }
    $abas = @('programas', 'inicializacao', 'ferramentas', 'restaurar')
    for ($i = 0; $i -lt $abas.Count; $i++) {
        $tabs.SelectedIndex = $i
        Save-Imagem $form (Join-Path $Captura "$($abas[$i]).png")
    }
    $tabs.SelectedIndex = 0
    $script:CapturaDlg = Join-Path $Captura 'sobras.png'
    Show-Sobras ($script:programas | Where-Object Nome -eq 'VLC media player') (Get-SobrasDemo) 'Moderado'
    $form.Close(); $form.Dispose()
    "Capturas salvas em $Captura"
} elseif ($TesteGui) {
    Show-Programas -Recarregar; Show-Inicio; Show-Backups; Show-Quarentena
    "Interface OK: $($lvProg.Items.Count) programas, $($lvIni.Items.Count) itens de inicialização, $($lvReg.Items.Count) backups, $($lvQua.Items.Count) pacotes"
    $form.Dispose()
} else {
    [void]$form.ShowDialog()
}
