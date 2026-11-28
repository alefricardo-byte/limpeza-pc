# LimpezaPC

[![tests](https://github.com/alefricardo-byte/limpeza-pc/actions/workflows/tests.yml/badge.svg)](https://github.com/alefricardo-byte/limpeza-pc/actions/workflows/tests.yml)
![Windows 10/11](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6)
![PowerShell 5.1](https://img.shields.io/badge/PowerShell-5.1-5391FE)
[![Licença MIT](https://img.shields.io/badge/licen%C3%A7a-MIT-green)](LICENSE)

**Português** · [English](README.en.md)

Limpeza automática e desinstalador com caça às sobras para Windows 10/11, feito em PowerShell puro: sem instalar nada além do que já vem no Windows.

- **Limpeza diária configurável:** temporários, caches do sistema e dos navegadores. Opcionalmente também histórico, cookies, Lixeira e pastas pessoais.
- **Desinstalador estilo Revo:** desinstala programas e procura as sobras em 3 níveis (Seguro, Moderado, Avançado). Inclui gerenciador de inicialização, modo caçador e restauração do registro.

> [!WARNING]
> Esta ferramenta **apaga arquivos**. Por isso, ela vem configurada para o mínimo e **só simula** até você ativar a exclusão com uma frase de confirmação. Leia a seção [Segurança](#segurança) antes de ligar as opções mais agressivas.

> **Isenção de responsabilidade:** os scripts podem apagar arquivos pessoais e alterar o Registro do Windows. Use por sua conta e risco, revise a configuração antes de ativar a exclusão e mantenha backups. O software é fornecido "como está", sem garantia (veja a [licença](LICENSE)).

---

## Pré-requisitos

- Windows 10 ou 11
- Windows PowerShell 5.1 (já vem no Windows)
- Administrador só para o **desinstalador**. A limpeza roda com o seu usuário.

## Instalação (um clique)

1. Baixe o repositório (**Code → Download ZIP**) e extraia em qualquer pasta, ou clone:
   ```powershell
   git clone https://github.com/alefricardo-byte/limpeza-pc.git
   ```
2. Dê duplo clique em **`Instalar.bat`**.
3. Responda às perguntas. Apertar Enter em todas deixa tudo no modo mais seguro.

O instalador:
- copia o programa para `%LOCALAPPDATA%\LimpezaPC\app` (não precisa de administrador);
- cria a sua configuração em `%LOCALAPPDATA%\LimpezaPC\user-config.json`;
- agenda a limpeza no Agendador de Tarefas (tarefa **`LimpezaPC`**, todo dia às 12h e ao entrar no Windows);
- cria atalhos em **Menu Iniciar → LimpezaPC**;
- roda uma **simulação** e oferece ativar a exclusão real.

Para remover: **Menu Iniciar → LimpezaPC → Remover LimpezaPC** (ou `Remover.bat`). A quarentena e os backups só são apagados se você confirmar.

### Atalhos criados

| Atalho | O que faz |
|---|---|
| Desinstalador | Abre o desinstalador com interface (pede administrador) |
| Simular limpeza | Mostra o que seria apagado, sem apagar nada |
| Ativar exclusão | Simula, mostra o resultado e pede a frase `CONFIRMAR EXCLUSAO` |
| Configurações | Abre o `user-config.json` no Bloco de Notas |
| Remover LimpezaPC | Desinstala o LimpezaPC |

---

## Segurança

| Proteção | Como funciona |
|---|---|
| **Só simula até ser ativada** | Com `"SafetyArmed": false` (o padrão), nem a tarefa agendada apaga nada: ela só gera o relatório `ultima-simulacao.txt`. Para ativar, você precisa digitar `CONFIRMAR EXCLUSAO`. |
| **Opt-in** | Por padrão, só são limpos temporários, caches do sistema e cache dos navegadores. Pastas pessoais, histórico, cookies e Lixeira ficam desligados. |
| **Quarentena** | Arquivos das pastas pessoais vão para um `.zip` em `%LOCALAPPDATA%\LimpezaPC\quarentena`, guardado por 7 dias (`QuarantineDays`). Dá para restaurar pela aba **Restaurar** do desinstalador ou com `limpeza-diaria.ps1 -Restaurar ultimo`. |
| **Caminhos protegidos** | O OneDrive é protegido por padrão. Uma pasta pessoal redirecionada para o OneDrive é pulada, a menos que você mude `Protected`. |
| **Links do sistema** | A limpeza nunca segue *junctions* nem links simbólicos e preserva `desktop.ini`. |
| **Navegador aberto** | Se o navegador estiver com janela aberta, ele é pulado naquele dia. A limpeza nunca fecha uma janela em uso. |

### Riscos que você deve conhecer

- **Modo `Permanent`:** sem quarentena e sem Lixeira, não há como recuperar os arquivos.
- **Sobras de registro:** apagar chaves erradas pode quebrar outros programas. O desinstalador só apaga uma chave depois de gerar e **validar** um backup `.reg`, e permite restaurar pela aba **Restaurar**. Mesmo assim, confira os itens do modo **Avançado**, que vêm desmarcados de propósito.
- **Ponto de restauração:** o Windows cria no máximo um a cada 24 horas e só se a Proteção do Sistema estiver ligada. Em desinstalações em lote, só a primeira ganha um ponto de restauração.
- **Removedor de evidências e SSD:** o botão usa `cipher /w`, que sobrescreve todo o espaço livre. **Em SSD isso não é recomendado:** gasta as células de memória flash (amplificação de escrita, que reduz a vida útil) e tem pouco efeito, porque o TRIM já descarta os blocos apagados. A ferramenta detecta SSD e avisa antes de rodar.

---

## Configuração

O padrão fica em [`config/default-config.json`](config/default-config.json). **Não edite esse arquivo.** Coloque só o que quiser mudar em `%LOCALAPPDATA%\LimpezaPC\user-config.json`. As chaves que você define sobrepõem as do padrão, e as listas são substituídas por inteiro.

| Chave | Padrão | Descrição |
|---|---|---|
| `SafetyArmed` | `false` | `true` permite apagar de verdade. Use o atalho *Ativar exclusão* em vez de editar à mão. |
| `Schedule.Enabled` / `DailyAt` / `AtLogon` | `true` / `"12:00"` / `true` | Agendamento. Rode o `Instalar.bat` de novo depois de mudar. |
| `Clean.UserTemp`, `TempMinAgeDays`, `TempExclusions` | `true`, `1`, `["claude"]` | Temporários do usuário com mais de N dias, menos as subpastas listadas |
| `Clean.CrashDumps`, `ErrorReports`, `InternetCache`, `ShaderCache`, `Thumbnails` | `true` | Lixo do sistema (nível usuário) |
| `Clean.BrowserCache` | `true` | Cache do Chrome, Edge e Brave (todos os perfis) |
| `Clean.BrowserHistory` | `false` | Histórico, sessões e abas abertas |
| `Clean.BrowserCookies` | `false` | Cookies e dados de sites (você sai dos sites; as senhas ficam) |
| `Clean.Browsers` | `["Chrome","Edge","Brave"]` | Quais navegadores limpar |
| `Clean.WipePersonalFolders` | `false` | Apagar o conteúdo das pastas pessoais |
| `Clean.PersonalFolders` | `Desktop, Downloads, Documents, Music, Videos, Pictures` | Nomes conhecidos ou caminhos completos (ex.: `"D:\\Rascunhos"`) |
| `Clean.PersonalMinAgeDays` | `0` | Só apaga arquivos pessoais sem alteração há mais de N dias |
| `Clean.EmptyRecycleBin` | `false` | Esvaziar a Lixeira no final |
| `PersonalDeleteMode` | `"Quarantine"` | `Quarantine`, `RecycleBin` ou `Permanent` |
| `QuarantineDays` | `7` | Dias que cada pacote da quarentena fica guardado |
| `Protected` | `["%OneDrive%", ...]` | Caminhos que nunca são tocados (aceita variáveis de ambiente) |

Exemplo (`user-config.json`): limpa histórico e Downloads, mantém tudo o mais recente de 30 dias e manda para a quarentena:

```json
{
  "Clean": {
    "BrowserHistory": true,
    "WipePersonalFolders": true,
    "PersonalFolders": ["Downloads"],
    "PersonalMinAgeDays": 30
  }
}
```

### Linha de comando

```powershell
$lpc = "$env:LOCALAPPDATA\LimpezaPC\app\src\limpeza-diaria.ps1"
powershell -ExecutionPolicy Bypass -File $lpc -Simular            # o que seria apagado
powershell -ExecutionPolicy Bypass -File $lpc -Armar              # ativa a exclusão (pede a frase)
powershell -ExecutionPolicy Bypass -File $lpc -Desarmar           # volta a só simular
powershell -ExecutionPolicy Bypass -File $lpc -ListarQuarentena
powershell -ExecutionPolicy Bypass -File $lpc -Restaurar ultimo   # ou o id do pacote
```

---

## Desinstalador

Abra pelo atalho **Desinstalador**.

![Lista de programas instalados](assets/programas.png)

<details>
<summary><b>Mais capturas de tela</b>: sobras, inicialização, restaurar e ferramentas</summary>

**Sobras encontradas depois de desinstalar** (o que vem marcado é com certeza do programa; os itens parecidos vêm desmarcados)

![Sobras do VLC no modo Moderado](assets/sobras.png)

**Inicialização** (desativar não apaga nada)

![Gerenciador de inicialização](assets/inicializacao.png)

**Restaurar** (backups do registro e quarentena)

![Aba Restaurar](assets/restaurar.png)

**Ferramentas**

![Aba Ferramentas](assets/ferramentas.png)

</details>

> As capturas usam dados de demonstração (`desinstalador.ps1 -Captura assets`): programas comuns e um usuário fictício.

- **Programas:** lista os programas instalados (tradicionais e da Store). O botão **Desinstalar** cria um ponto de restauração, abre o desinstalador oficial do programa e depois procura as sobras.

  | Varredura | Procura | Vem marcado? |
  |---|---|---|
  | Seguro | Pasta de instalação, entrada de desinstalação, Menu Iniciar, dados do app da Store | Sim |
  | Moderado | Também pastas e chaves com o nome exato do programa (ou `Editor\Programa`), atalhos, inicialização, serviços e tarefas que apontam para a instalação | Sim |
  | Avançado | Também nomes parecidos e a pasta do editor quando ela só tem sobras | **Não** |

  O desinstalador nunca oferece: a pasta do Windows, pastas-raiz, o OneDrive, a instalação de **outro** programa (ou a pasta que a contém), nem nada da [lista de bloqueio](config/blocklist.json).
- **Modo caçador:** você escolhe uma janela aberta e decide o que fazer: desinstalar, encerrar, tirar da inicialização ou abrir a pasta.
- **Inicialização:** ativa e desativa programas que abrem com o Windows, do mesmo jeito que o Gerenciador de Tarefas (sem apagar nada).
- **Ferramentas:** simular ou rodar a limpeza, editar a configuração, ver os logs e o removedor de evidências.
- **Restaurar:** devolve chaves de registro a partir dos backups `.reg` e restaura pacotes da quarentena.

---

## Estrutura

```
├── Instalar.bat / Remover.bat     # instalação e remoção em um clique
├── config/
│   ├── default-config.json        # configuração padrão (segura)
│   └── blocklist.json             # lista de bloqueio do desinstalador (comunidade)
├── src/
│   ├── LimpezaPC.Core.psm1        # funções compartilhadas (config, proteções, heurísticas)
│   ├── limpeza-diaria.ps1         # limpeza
│   ├── desinstalador.ps1          # desinstalador com interface (WinForms)
│   ├── install.ps1 / uninstall.ps1
├── tests/LimpezaPC.Tests.ps1      # testes Pester
└── .github/workflows/tests.yml    # CI
```

Dados locais (fora do repositório): `%LOCALAPPDATA%\LimpezaPC\` → `user-config.json`, `logs\`, `backups\`, `quarentena\`, `ultima-simulacao.txt`.

## Desenvolvimento

```powershell
Invoke-Pester .\tests
```

Os testes funcionam no Pester 3.4 (que vem no Windows) e no Pester 5 (usado no CI). Eles nunca apagam nada fora de uma pasta temporária do Pester. A variável `LIMPEZAPC_DATA` redireciona os dados para essa pasta.

> Arquivos `.ps1` precisam ficar em **UTF-8 com BOM**, porque o Windows PowerShell 5.1 lê arquivos sem BOM como ANSI e estraga os acentos. O instalador corrige isso automaticamente.

### Contribuindo

- **Falso positivo no desinstalador?** Adicione o nome da pasta ou da chave em [`config/blocklist.json`](config/blocklist.json) e abra um pull request.
- Toda mudança na limpeza precisa de um teste em `tests/` mostrando que **nada é apagado sem `SafetyArmed`**.

## Licença

[MIT](LICENSE). Sem garantia: você é responsável pelo que configurar para apagar.
