# OpenOL Duo no Windows

O mesmo `Jogar_OpenOL_Duo.bat` serve para os dois jogadores.

1. Tenham o Outlast e a DLC instalados na Steam, com a Steam online.
2. O anfitrião abre o BAT, escolhe **Criar partida**, confirma seu nome e clica em **Criar partida**. A sala aceita amigos da Steam e tem duas vagas, incluindo o anfitrião. Quando o código aparecer, clique em **Copiar código** e envie ao amigo.
3. O convidado abre o BAT, escolhe **Entrar com código**, cola o código e clica em **Entrar na partida**. O Duo guarda o último código usado.
4. Os dois abrem **Multiplayer > Connect**, com `127.0.0.1:7777` e sala `PUBLIC` já preenchidos. Cada jogador precisa de um nome próprio. O BAT reaproveita o nome do perfil de voz, do jogo ou da Steam. Se a janela de voz solicitar o nome, confirme o sugerido com Enter. Ele precisa coincidir com o campo **Username** no jogo.
5. Mantenham a janela do Duo aberta. **Abrir Outlast** inicia o jogo novamente e **Encerrar partida** encerra a conexão. Para verificar os arquivos sem iniciar uma sessão, escolha **Atualizar** e clique em **Verificar e atualizar**.

O BAT verifica o cliente oficial 2.2.0, restaura arquivos modificados com uma cópia de segurança, instala o relay Duo no anfitrião e usa o Porthole Standalone para transportar a porta UDP 7777.

Se aparecer o aviso de sala restrita a convidados, o anfitrião precisa encerrar a sala antiga e criar outra com o BAT atualizado. Confiram se vocês são amigos na Steam antes de tentar entrar novamente.

## Versões do relay

| Versão | Melhoria |
|---|---|
| 0.7.0-preview | Entrada no mundo do parceiro pelos dois jogadores e prioridade ao jogador que permaneceu na partida. |
| 0.6.1-preview | O relay preserva o destino quando os dois saem e evita redirecionar a dupla para a tela inicial sem checkpoint. |
| 0.6.0-preview | Ganho do microfone, volume da voz recebida e carregamento de checkpoints registrados pelo anfitrião. |
| 0.5.0-preview | Painel de conexão ao vivo e reunião manual no checkpoint compartilhado. |
| 0.4.1-preview | Voz automática por sensibilidade, calibração em duas etapas e limiar manual. |
| 0.4.0-preview | Voz por proximidade, áudio direcional, microfone calibrado e eventos de ruído para a IA. |
| 0.3.0-preview | Checkpoint compartilhado. Quem morrer ou reconectar retorna ao último checkpoint válido da dupla. O jogador que continua vivo permanece na partida. |
| 0.2.0-preview | Tentativas automáticas de ressincronização após uma reconexão. |

No Duo 0.6.1, o checkpoint ativo permanece na memória enquanto a janela do anfitrião mantém o relay aberto, mesmo se os dois voltarem ao menu. Para retomar, usem **Multiplayer > Connect**. Se o anfitrião encerrar a partida no Duo, a nova sala começa sem destino ativo. Use **Carregar checkpoint** para retomar um ponto salvo. A partir da versão 0.6.0, o Duo mantém também uma lista local de checkpoints visitados. Um jogador que ainda está alcançando o checkpoint atual não pode fazer o progresso da dupla voltar a um ponto anterior. A detecção de mundos divergentes durante uma conexão silenciosa exige o cliente compilado a partir da branch `feature/automatic-resync`.

O BAT consulta `release.json` ao iniciar, baixa a versão mais recente e verifica o SHA-256. Para voltar a uma versão anterior, escolha-a em **Versão do relay** na aba **Criar partida**. O painel de conexão está disponível a partir do relay 0.5.0.

## Painel de conexão e reunião da dupla

O painel aparece automaticamente na janela do anfitrião depois que o Porthole cria a partida. A janela do convidado mostra a conexão local, o código usado e o estado da voz. O painel do anfitrião se atualiza a cada segundo.

O painel mostra o mapa e o checkpoint da sala, o último mapa e checkpoint informados por cada jogador, a idade do último pacote e da última atualização do personagem. A voz aparece como vinculada quando o relay identifica o jogador. O indicador de fala depende da chegada de áudio. O silêncio e o microfone em mudo podem aparecer como “sem fala”.

Clique em **Reunir dupla** quando os dois jogadores estiverem conectados e houver um checkpoint compartilhado. Se exatamente um jogador confirmou o checkpoint, o relay pede ao outro que carregue esse ponto. O painel mostra o nome de quem confirmou a chegada. Se as tentativas se esgotarem, o botão permite tentar de novo.

O cliente 2.2.0 informa o mapa ao entrar ou chegar a um checkpoint. Se os dois já confirmaram o mesmo checkpoint e o jogo não comunicou uma mudança de mapa, o painel pode mostrar os dois no mesmo lugar mesmo que estejam separados. Nesse caso, a reunião manual não força um novo carregamento.

## Entrar no mundo do parceiro

Com o anfitrião usando o Duo 0.7.0 ou mais recente, o relay prioriza o último checkpoint confirmado pelo jogador que permaneceu na partida. Isso vale para o convidado e para o anfitrião. Após entrar pelo **Multiplayer > Connect**, clique em **Entrar no mundo do parceiro** na sua janela do Duo para pedir o carregamento manual. Quem clica precisa usar o BAT atualizado. O recurso funciona com a voz desligada.

O parceiro precisa estar em um mundo ativo e ter informado um checkpoint. O pedido carrega esse ponto para quem clicou. Se o jogo já informou o mesmo checkpoint para os dois jogadores, ele pode ignorar uma nova carga. A posição exata do parceiro não está disponível como destino de teleporte.

## Carregar checkpoint

Com o relay 0.6.0, o anfitrião pode escolher um ponto que o Duo já registrou neste PC. Depois que os jogadores entrarem pelo Multiplayer, escolha o destino na lista, clique em **Carregar checkpoint** e confirme. A ordem vai para todos os jogadores conectados, inclusive o anfitrião. O painel acompanha a confirmação de cada um. Voltar a um ponto anterior pode descartar o progresso posterior.

O Duo registra os pontos a partir da primeira partida com a versão 0.6.0. A lista fica em `%LOCALAPPDATA%/OpenOL-Duo/Relay/duo-checkpoints.txt` e continua disponível na próxima sessão. Para trazer um parceiro atrasado ao checkpoint atual, use **Reunir dupla**.

## Voz por proximidade

Na janela da partida, os dois jogadores podem ajustar **Microfone** (ganho da fala enviada) e **Voz do parceiro** (volume ouvido) de 0% a 200%. O padrão é 100%. O valor 0% silencia apenas aquele canal. Os ajustes ficam em `%LOCALAPPDATA%/OpenOL-Duo/Voice/voice-mix.txt` e não alteram a calibração, o limiar de ativação ou o alcance da voz.

A opção **Ativar voz por proximidade** vem marcada. Na primeira execução, confirmem o nome exibido no OpenOL e façam a calibração em duas etapas. Fiquem em silêncio por 5 segundos e falem normalmente por 4 segundos. As medidas são reaproveitadas no mesmo microfone. O áudio da calibração fica apenas na memória local.

| Controles | Ação |
|---|---|
| F8 | Alternar entre voz automática e mudo. Inicia em modo automático. |
| T, na janela de voz | Digitar um limiar de -90 a -1 dBFS ou `A` para voltar ao automático. |
| C, na janela de voz | Recalibrar o microfone. |
| N, na janela de voz | Corrigir o nome do jogador. |
| **Abrir voz**, na janela do Duo | Reabrir a voz se ela tiver sido fechada. |

O limiar é salvo no perfil local. Se o microfone captar demais o ambiente, subam o limiar de -40 para -35 dBFS. Para captar uma voz mais baixa, reduzam para -45 dBFS. A intensidade é estimada em relação à voz normal. Os alcances iniciais são 2 m (sussurro), 8 m (conversa), 15 m (voz alta) e 25 m (grito). O volume diminui com a distância e o áudio muda de lado de acordo com a posição do parceiro. Usem fones para evitar retorno de áudio pelo microfone.

O chat por proximidade funciona com o cliente oficial OpenOL 2.2.0. O código experimental para os inimigos reagirem à voz está na branch `feature/proximity-voice`; ele depende da compilação do cliente com o código-fonte original do Outlast e de testes da IA. Na instalação atual, a classificação e os eventos de ruído funcionam no relay, mas os inimigos ainda não reagem a eles.

Os backups dos arquivos do jogo ficam em `Outlast/OpenOL_Backups`. Os binários, o estado do relay e os logs da sessão ficam em `%LOCALAPPDATA%/OpenOL-Duo`.
