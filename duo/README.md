# OpenOL Duo no Windows

O mesmo `Jogar_OpenOL_Duo.bat` serve para os dois jogadores.

1. Tenham o Outlast e a DLC instalados na Steam, com a Steam online.
2. O anfitrião abre o BAT, escolhe `1` e aguarda o código.
3. O convidado abre o BAT, escolhe `2` e digita esse código. O BAT lembra o código nos próximos usos.
4. Os dois abrem **Multiplayer > Connect**, com `127.0.0.1:7777` e sala `PUBLIC` já preenchidos.
5. Mantenham a janela do BAT aberta. `R` reabre o jogo caso seja fechado. `Q` encerra a sessão.

O BAT verifica o cliente oficial 2.2.0, restaura arquivos modificados com uma cópia de segurança, instala o relay Duo no anfitrião e usa o Porthole Standalone para transportar a porta UDP 7777.

## Versões do relay

| Versão | Melhoria |
|---|---|
| 0.4.0-preview | Voz por proximidade, áudio direcional, microfone calibrado e eventos de ruído para a IA. |
| 0.3.0-preview | Checkpoint compartilhado. Quem morrer ou reconectar retorna ao último checkpoint válido da dupla. O jogador que continua vivo permanece na partida. |
| 0.2.0-preview | Tentativas automáticas de ressincronização após uma reconexão. |

O checkpoint compartilhado fica na memória do relay enquanto a sala está ativa. Um jogador que ainda está alcançando o checkpoint atual não pode fazer o progresso da dupla voltar a um ponto anterior. A detecção de mundos divergentes durante uma conexão silenciosa exige o cliente compilado a partir da branch `feature/automatic-resync`.

O BAT consulta `release.json` ao iniciar, baixa a versão mais recente e verifica o SHA-256. Se uma atualização apresentar problemas, o anfitrião pode escolher a opção `4`, selecionar a versão anterior e então usar `1` para criar a partida. O cliente original da Steam e sua DLC são necessários.

## Voz por proximidade

Na versão 0.4.0-preview, os dois jogadores devem escolher `S` quando o BAT perguntar se desejam ativar a voz. Na primeira execução, confirmem o nome exibido no OpenOL e calibrem o microfone em quatro etapas. Os níveis e o nome do dispositivo são guardados localmente; o áudio da calibração não é transmitido nem gravado em arquivo.

| Controles | Ação |
|---|---|
| F8 | Alternar microfone aberto/mudo. Inicia mudo. |
| F9 | Segurar para falar enquanto estiver mudo. |
| C, na janela de voz | Recalibrar o microfone. |
| N, na janela de voz | Corrigir o nome do jogador. |
| V, na janela do BAT | Reabrir a voz se ela tiver sido fechada. |

Os alcances iniciais são 2 m (sussurro), 8 m (conversa), 15 m (voz alta) e 25 m (grito), sujeitos a ajuste após testes. O volume diminui com a distância e o áudio muda de lado de acordo com a posição do parceiro. Usem fones para evitar retorno de áudio pelo microfone.

O chat por proximidade funciona com o cliente oficial OpenOL 2.2.0. O código experimental para os inimigos reagirem à voz está na branch `feature/proximity-voice`; ele depende da compilação do cliente com o código-fonte original do Outlast e de testes da IA. Na instalação atual, a classificação e os eventos de ruído funcionam no relay, mas os inimigos ainda não reagem a eles.

Os backups dos arquivos do jogo ficam em `Outlast/OpenOL_Backups`. Os binários, o estado do relay e os logs da sessão ficam em `%LOCALAPPDATA%/OpenOL-Duo`.
