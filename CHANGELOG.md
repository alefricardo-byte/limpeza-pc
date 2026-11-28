# Changelog

## Não lançado

### Mudado
- CI: `actions/checkout` atualizado de v4 para v7 (Node.js 24; a v4 usava o Node.js 20, que foi descontinuado).

## 1.0.0 — 2026-11-28

Primeira versão pronta para publicação.

### Adicionado
- `Instalar.bat` / `Remover.bat`: instalação e remoção com um clique (copia para `%LOCALAPPDATA%\LimpezaPC\app`, agenda a tarefa e cria os atalhos no Menu Iniciar).
- Configuração em JSON: `config/default-config.json` (padrão seguro) + `user-config.json` (só as mudanças do usuário).
- Modo **só simulação** até a exclusão ser ativada com a frase `CONFIRMAR EXCLUSAO`; relatório `ultima-simulacao.txt`.
- **Quarentena** das pastas pessoais em `.zip`, com expiração (`QuarantineDays`) e restauração.
- `PersonalFolders` aceita caminhos completos; `PersonalMinAgeDays`.
- Desinstalador: lista de bloqueio da comunidade (`config/blocklist.json`), validação do backup `.reg` antes de apagar chaves, aba **Restaurar** (registro e quarentena), aviso de SSD no removedor de evidências.
- Módulo `LimpezaPC.Core.psm1` com as funções compartilhadas; testes Pester (compatíveis com 3.4 e 5) e CI no GitHub Actions.
- README em português e inglês, licença MIT.

### Mudado
- Sem caminhos fixos: tudo é resolvido por `$PSScriptRoot` e variáveis de ambiente.
- Por padrão, pastas pessoais, histórico, cookies e Lixeira ficam **desligados** (opt-in).
- Tarefa agendada renomeada para `LimpezaPC` e com gatilho opcional ao entrar no Windows.

### Corrigido
- Atalhos de compatibilidade de Documentos (`Minhas Imagens` etc.) não são mais apagados.
- O relatório mostrava 0 MB liberados.
- A varredura escondia a pasta de instalação quando havia uma pasta-pai desmarcada.
