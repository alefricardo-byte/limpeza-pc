# Testes do LimpezaPC. Compatíveis com Pester 3.4 (vem no Windows) e Pester 5 (CI do GitHub).
# As verificações usam Assert-* (lançam erro) em vez de "Should", cuja sintaxe mudou entre as versões.
#
#   Invoke-Pester .\tests

Describe 'LimpezaPC.Core' {
    BeforeAll {
        $raiz = Split-Path -Parent $PSScriptRoot
        Import-Module (Join-Path $raiz 'src\LimpezaPC.Core.psm1') -Force
        function Assert-True($v, [string]$m = 'esperado verdadeiro') { if (-not $v) { throw $m } }
        function Assert-False($v, [string]$m = 'esperado falso') { if ($v) { throw $m } }
        function Assert-Equal($esperado, $obtido) { if ($esperado -ne $obtido) { throw "esperado '$esperado', obtido '$obtido'" } }
        $Script:Raiz = $raiz
    }

    Context 'Configuração padrão é segura (opt-in)' {
        It 'vem com a exclusão real desativada' {
            $c = Get-LpcConfig -DefaultConfigPath (Join-Path $Script:Raiz 'config\default-config.json') -UserConfigPath 'C:\nao\existe.json'
            Assert-False $c.SafetyArmed 'SafetyArmed deveria ser false'
        }
        It 'não apaga pastas pessoais, cookies, histórico nem a Lixeira por padrão' {
            $c = Get-LpcConfig -DefaultConfigPath (Join-Path $Script:Raiz 'config\default-config.json') -UserConfigPath 'C:\nao\existe.json'
            Assert-False $c.Clean.WipePersonalFolders 'WipePersonalFolders'
            Assert-False $c.Clean.BrowserCookies 'BrowserCookies'
            Assert-False $c.Clean.BrowserHistory 'BrowserHistory'
            Assert-False $c.Clean.EmptyRecycleBin 'EmptyRecycleBin'
            Assert-Equal 'Quarantine' $c.PersonalDeleteMode
        }
        It 'protege o OneDrive por padrão' {
            $c = Get-LpcConfig -DefaultConfigPath (Join-Path $Script:Raiz 'config\default-config.json') -UserConfigPath 'C:\nao\existe.json'
            Assert-True (@($c.Protected) -contains '%OneDrive%')
        }
        It 'blocklist.json é válido e tem as listas esperadas' {
            $b = Get-LpcBlocklist (Join-Path $Script:Raiz 'config\blocklist.json')
            foreach ($k in 'GenericWords', 'ProtectedFolderNames', 'ProtectedRegistryKeys', 'HiddenStoreApps') { Assert-True (@($b[$k]).Count -gt 0) "lista $k vazia" }
            Assert-True (@($b.ProtectedRegistryKeys) -contains 'Microsoft')
        }
    }

    Context 'Mescla de configuração' {
        It 'sobrepõe só as chaves informadas, recursivamente' {
            $base = [ordered]@{ A = 1; Clean = [ordered]@{ X = $true; Y = $false } }
            $r = Merge-LpcConfig $base @{ Clean = @{ Y = $true } }
            Assert-Equal 1 $r.A; Assert-True $r.Clean.X; Assert-True $r.Clean.Y
        }
        It 'substitui listas inteiras' {
            $r = Merge-LpcConfig ([ordered]@{ L = @('a', 'b') }) @{ L = @('c') }
            Assert-Equal 1 @($r.L).Count; Assert-Equal 'c' $r.L[0]
        }
        It 'lê user-config.json por cima do padrão' {
            $d = Join-Path $TestDrive 'd.json'; $u = Join-Path $TestDrive 'u.json'
            Set-Content $d '{"SafetyArmed": false, "Clean": {"UserTemp": true, "BrowserCookies": false}}' -Encoding UTF8
            Set-Content $u '{"Clean": {"BrowserCookies": true}}' -Encoding UTF8
            $c = Get-LpcConfig -DefaultConfigPath $d -UserConfigPath $u
            Assert-True $c.Clean.UserTemp; Assert-True $c.Clean.BrowserCookies; Assert-False $c.SafetyArmed
        }
        It 'ignora variáveis de ambiente inexistentes nos caminhos protegidos' {
            Assert-Equal $null (Expand-LpcPath '%VARIAVEL_QUE_NAO_EXISTE_123%\x')
            Assert-Equal $env:USERPROFILE (Expand-LpcPath '%USERPROFILE%\')
        }
    }

    Context 'Proteção de caminhos' {
        It 'Test-LpcDentroDe reconhece igual e subpasta, sem confundir prefixo' {
            Assert-True (Test-LpcDentroDe 'C:\A\B' @('C:\A'))
            Assert-True (Test-LpcDentroDe 'c:\a' @('C:\A\'))
            Assert-False (Test-LpcDentroDe 'C:\AB' @('C:\A'))
        }
        It 'Test-LpcContem detecta protegido dentro da pasta' {
            Assert-True (Test-LpcContem 'C:\Users\x' @('C:\Users\x\OneDrive'))
            Assert-False (Test-LpcContem 'C:\Users\x\OneDrive\Fotos' @('C:\Users\x\OneDrive\Docs'))
        }
    }

    Context 'Test-LpcPastaSegura (sobras do desinstalador)' {
        BeforeAll {
            function Test-Pasta([string]$Caminho, [hashtable]$Extra = @{}) {
                $p = @{ Raizes = @('C:\Program Files', 'C:\ProgramData'); Intocaveis = @('Microsoft', 'Common Files'); IgnorarExistencia = $true }
                foreach ($k in $Extra.Keys) { $p[$k] = $Extra[$k] }
                Test-LpcPastaSegura -Caminho $Caminho @p
            }
        }
        It 'recusa raiz de disco, Windows e raízes' {
            Assert-False (Test-Pasta 'C:\')
            Assert-False (Test-Pasta "$env:windir\System32")
            Assert-False (Test-Pasta 'C:\Program Files')
        }
        It 'recusa nomes intocáveis' {
            Assert-False (Test-Pasta 'C:\ProgramData\Microsoft')
        }
        It 'recusa caminhos protegidos e pastas que contêm protegidos' {
            Assert-False (Test-Pasta 'C:\X\OneDrive\App' @{ Protegidos = @('C:\X\OneDrive') })
            Assert-False (Test-Pasta 'C:\X' @{ Protegidos = @('C:\X\OneDrive') })
        }
        It 'nunca oferece a instalação de OUTRO programa nem a pasta que a contém' {
            $o = @{ Outros = @('C:\Program Files\Adobe\Photoshop') }
            Assert-False (Test-Pasta 'C:\Program Files\Adobe' $o)
            Assert-False (Test-Pasta 'C:\Program Files\Adobe\Photoshop' $o)
            Assert-False (Test-Pasta 'C:\Program Files\Adobe\Photoshop\Plugins' $o)
        }
        It 'aceita a pasta do próprio programa' {
            Assert-True (Test-Pasta 'C:\Program Files\Adobe\Acrobat' @{ Local = 'C:\Program Files\Adobe\Acrobat'; Outros = @('C:\Program Files\Adobe\Photoshop') })
        }
    }

    Context 'Heurísticas do desinstalador' {
        It 'extrai o executável de comandos' {
            Assert-Equal 'C:\Program Files\X\unins000.exe' (Get-ExeDeComando '"C:\Program Files\X\unins000.exe" /SILENT')
            Assert-Equal 'C:\App\setup.exe' (Get-ExeDeComando 'C:\App\setup.exe --uninstall')
            Assert-Equal 'C:\App\app.exe' (Get-ExeDeComando 'C:\App\app.exe,0')
        }
        It 'limpa versão e sufixos do nome e do editor' {
            $t = Get-Tokens ([pscustomobject]@{ Nome = 'Contoso Cleaner 2.7.2'; Editor = 'Contoso Group, Ltd.'; Tipo = 'Win32' }) @('microsoft')
            Assert-Equal 'Contoso Cleaner' $t.Nome
            Assert-True (@($t.Editores) -contains 'Contoso Group')
            Assert-Equal 'Contoso' $t.Principal
        }
        It 'ignora palavras genéricas na palavra principal' {
            $t = Get-Tokens ([pscustomobject]@{ Nome = 'Google Chrome'; Editor = 'Google LLC'; Tipo = 'Win32' }) @('google')
            Assert-Equal 'Chrome' $t.Principal
        }
        It 'usa a última parte do nome de apps da Store e descarta editor em GUID' {
            $t = Get-Tokens ([pscustomobject]@{ Nome = 'SpotifyAB.SpotifyMusic'; Editor = '33F0F141-36F3-4EC2-A77D-51B53D0BA0E4'; Tipo = 'Store' }) @()
            Assert-Equal 'SpotifyMusic' $t.Nome
            Assert-Equal 0 @($t.Editores).Count
        }
    }

    Context 'Validação de backup .reg' {
        It 'aceita um .reg real exportado pelo reg.exe' {
            $f = Join-Path $TestDrive 'ok.reg'
            & reg.exe export 'HKCU\Control Panel\Desktop' $f /y | Out-Null
            Assert-True (Test-LpcRegBackup $f)
        }
        It 'recusa arquivo vazio, inexistente ou sem cabeçalho' {
            $v = Join-Path $TestDrive 'vazio.reg'; Set-Content $v ''
            $x = Join-Path $TestDrive 'lixo.reg'; Set-Content $x ('isto nao e um arquivo de registro ' * 5)
            Assert-False (Test-LpcRegBackup $v)
            Assert-False (Test-LpcRegBackup $x)
            Assert-False (Test-LpcRegBackup (Join-Path $TestDrive 'nao-existe.reg'))
        }
    }
}

Describe 'limpeza-diaria.ps1' {
    BeforeAll {
        $raiz = Split-Path -Parent $PSScriptRoot
        $Script:Limpeza = Join-Path $raiz 'src\limpeza-diaria.ps1'
        function Assert-True($v, [string]$m = 'esperado verdadeiro') { if (-not $v) { throw $m } }
        function Assert-Equal($esperado, $obtido) { if ($esperado -ne $obtido) { throw "esperado '$esperado', obtido '$obtido'" } }
        function Invoke-Limpeza([string]$Dados, [string[]]$Extra) {
            $env:LIMPEZAPC_DATA = $Dados
            try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script:Limpeza @Extra 2>&1 | Out-String }
            finally { Remove-Item Env:\LIMPEZAPC_DATA }
        }
        # Configuração de teste: só uma pasta falsa, nada do sistema
        function New-ConfigTeste([string]$Dados, [string]$Pasta, [bool]$Armada) {
            New-Item -ItemType Directory -Path $Dados -Force | Out-Null
            $cfg = [ordered]@{
                SafetyArmed = $Armada; PersonalDeleteMode = 'Quarantine'; QuarantineDays = 7; Protected = @()
                Clean = [ordered]@{
                    UserTemp = $false; CrashDumps = $false; ErrorReports = $false; InternetCache = $false; ShaderCache = $false
                    Thumbnails = $false; BrowserCache = $false; BrowserHistory = $false; BrowserCookies = $false; EmptyRecycleBin = $false
                    WipePersonalFolders = $true; PersonalFolders = @($Pasta); PersonalMinAgeDays = 0
                }
            }
            [IO.File]::WriteAllText((Join-Path $Dados 'user-config.json'), ($cfg | ConvertTo-Json -Depth 5))
        }
    }

    It 'sem a frase de confirmação, só simula e não apaga nada' {
        $dados = Join-Path $TestDrive 'dados1'; $pasta = Join-Path $TestDrive 'pessoal1'
        New-Item -ItemType Directory -Path "$pasta\sub" -Force | Out-Null
        Set-Content "$pasta\a.txt" 'a'; Set-Content "$pasta\sub\b.txt" 'b'
        New-ConfigTeste $dados $pasta $false
        $out = Invoke-Limpeza $dados @()
        Assert-True ($out -match 'SIMULA') "saída sem SIMULAÇÃO: $out"
        Assert-True (Test-Path "$pasta\a.txt") 'a.txt foi apagado'
        Assert-True (Test-Path "$pasta\sub\b.txt") 'b.txt foi apagado'
        Assert-True (Test-Path (Join-Path $dados 'ultima-simulacao.txt')) 'relatório não gerado'
    }

    It 'quarentena: move para um zip e restaura tudo de volta' {
        $dados = Join-Path $TestDrive 'dados2'; $pasta = Join-Path $TestDrive 'pessoal2'
        New-Item -ItemType Directory -Path "$pasta\sub" -Force | Out-Null
        Set-Content "$pasta\a.txt" 'conteudo-a'; Set-Content "$pasta\sub\b.txt" 'conteudo-b'; Set-Content "$pasta\desktop.ini" 'x'
        New-ConfigTeste $dados $pasta $true
        $out = Invoke-Limpeza $dados @()
        Assert-True (-not (Test-Path "$pasta\a.txt")) "a.txt continua lá: $out"
        Assert-True (-not (Test-Path "$pasta\sub")) 'subpasta vazia não foi removida'
        Assert-True (Test-Path "$pasta\desktop.ini") 'desktop.ini deveria ser mantido'
        $zips = @(Get-ChildItem (Join-Path $dados 'quarentena') -Filter *.zip)
        Assert-Equal 1 $zips.Count
        $out2 = Invoke-Limpeza $dados @('-Restaurar', 'ultimo')
        Assert-True ($out2 -match 'Restaurado') "restauração falhou: $out2"
        Assert-Equal 'conteudo-a' ((Get-Content "$pasta\a.txt") -join '')
        Assert-Equal 'conteudo-b' ((Get-Content "$pasta\sub\b.txt") -join '')
    }

    It 'pula pastas pessoais que ficam em local protegido' {
        $dados = Join-Path $TestDrive 'dados3'; $pasta = Join-Path $TestDrive 'protegida\pessoal3'
        New-Item -ItemType Directory -Path $pasta -Force | Out-Null
        Set-Content "$pasta\a.txt" 'a'
        New-ConfigTeste $dados $pasta $true
        $cfgPath = Join-Path $dados 'user-config.json'
        $j = Get-Content $cfgPath -Raw | ConvertFrom-Json; $j.Protected = @((Join-Path $TestDrive 'protegida'))
        [IO.File]::WriteAllText($cfgPath, ($j | ConvertTo-Json -Depth 5))
        $out = Invoke-Limpeza $dados @()
        Assert-True (Test-Path "$pasta\a.txt") 'arquivo em local protegido foi apagado'
        Assert-True ($out -match 'protegido') "sem aviso de proteção: $out"
    }
}
