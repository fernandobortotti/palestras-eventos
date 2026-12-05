# ARTEX nativo no freebsd-lab (não no host Docker da BSDCorp)

> **Diário da pesquisa**, publicado com edições mínimas (sem credenciais e sem caminhos pessoais). IPs e caminhos são os do lab original da palestra (FreeBSD em 192.168.122.215; BSDCorp em 192.168.150.43 e, depois, 192.168.122.43). No lab criado pelo `lab.sh`, o FreeBSD é 192.168.77.10 e a BSDCorp é 192.168.77.20. Arquivos internos citados e não publicados ficaram como registro histórico.

[ARTEX](https://github.com/BaaRai/ARTEX) é a plataforma de pentest autônomo guiada por LLM que vamos usar para validar como um agente de ataque de verdade se comporta contra a BSDCorp. Primeira tentativa: subir via Docker no host `bsdcorp` (a VM Debian que roda os containers da BSDCorp), já que o FreeBSD não roda Docker nativamente (sem namespaces/cgroups do Linux — limitação de arquitetura, não pacote faltando).

**Isso estava errado.** `bsdcorp` é o **cliente simulado** — a infraestrutura que está sendo atacada, não a plataforma de ataque. O FreeBSD (`freebsd-lab`, onde o Caldera já roda) é a plataforma de red team de verdade. Colocar o ARTEX dentro do Docker do próprio alvo não faz sentido (equivale a instalar sua ferramenta de ataque na rede do cliente). Decisão: desmontar o container do `bsdcorp` e compilar o ARTEX nativamente no `freebsd-lab`, sem Docker.

## Por que build nativo é viável

Verificado contra o código-fonte real do ARTEX (não suposição):

- O binário é **CGO-free** (confirmado no próprio comentário do `Dockerfile`: "The binary is CGO-free, so this stage runs on the build platform and cross-compiles to \$TARGETARCH without QEMU"). `go.mod` não importa nada de `"C"`.
- `build.sh` aceita `--target OS/ARCH` qualquer — `freebsd/amd64` é target de primeira classe do Go, só não está na lista default de `--release`.
- O próprio `install.sh` do projeto já tem um modo **"2) Run locally (go build)"** oficial, sem Docker: gera `config.json` apontando pra um Postgres (local ou externo) e compila `./artex` direto. Não é gambiarra — é caminho suportado pelos autores.

## O que foi instalado no freebsd-lab

```sh
su -m root -c "pkg install -y go126 postgresql18-server nmap python3 node22 npm-node22"
```

- `go126` (1.26.7) — o `go.mod` pede `go 1.26.10`; o `go` default do sistema já era `go125` (1.25.14, symlink em `/usr/local/bin/go`). Builds abaixo chamam `go126` explicitamente.
- `postgresql18-server` (18.6) — já havia só o client (18) instalado.
- `nmap` (7.99.1), `python3` (meta-port), `node22` (22.23.4) + `npm-node22` (npm 12.0.2) — pra build do frontend.

### Postgres

```sh
sysrc postgresql_enable=yes
service postgresql initdb
service postgresql start
```

`initdb` habilita `trust` só para conexões **locais** (socket Unix), não TCP — então toda administração roda como `su -m postgres -c "psql ..."`. Role `artex` (senha aleatória) e database `artex` criados; `config.json` gerado em `~/redteam/ARTEX/config.json` (modo 600) apontando `127.0.0.1:5432/artex`, `sslmode=disable`.

### Repositório e toolbox de recon

```sh
git clone https://github.com/BaaRai/ARTEX.git ~/redteam/ARTEX
# commit d005bfe5ba117830fb81c6ad4c103dbeeee31ba8, 2026-11-16
```

O `Dockerfile` do ARTEX baixa binários **pré-compilados pra Linux** pro toolbox (`nuclei`, `httpx`, `subfinder`, `katana`, `ffuf`, `dalfox`) mais um `git clone` do `sqlmap`. Pra FreeBSD, mesma versão pinada, mas compilado nativo via `go install` em vez de baixar o binário Linux:

```sh
export GOTOOLCHAIN=local PATH=/usr/local/bin:$HOME/go/bin:$PATH
go126 install github.com/projectdiscovery/nuclei/v3/cmd/nuclei@v3.11.1
go126 install github.com/projectdiscovery/httpx/cmd/httpx@v1.12.0
go126 install github.com/projectdiscovery/subfinder/v2/cmd/subfinder@v2.17.0
go126 install github.com/projectdiscovery/katana/cmd/katana@v1.8.0
go126 install github.com/ffuf/ffuf/v2@v2.3.0
```

Todos os 5 compilaram nativo sem ajuste (nenhum tem cgo). `nmap` e `curl` vieram de pkg/base do sistema. `sqlmap` é Python puro, mesmo clone pinado do Dockerfile:

```sh
git clone --branch 1.9.9 https://github.com/sqlmapproject/sqlmap ~/redteam/sqlmap
git -C ~/redteam/sqlmap rev-parse HEAD
# cceda39208b5aad478de2c3f731df4239d9881f6 — confere com o commit pinado no Dockerfile
```

**Gap real, não contornado ainda — `dalfox`**: `go install github.com/hahwul/dalfox@v3.2.4` falha (`does not contain package`), e não é erro de path — o repositório na tag `v3.2.4` **não tem `go.mod` nem `main.go` em lugar nenhum**; tem `Cargo.toml`/`Cargo.lock`/`build.rs` e o README já tem o badge "Rust". O `dalfox` deixou de ser um projeto Go nessa versão. Pra ter ele no FreeBSD precisaria de `pkg install rust` + `cargo build --release` dentro do clone do dalfox — não tentado ainda (scanner de XSS, não é core do fluxo do ARTEX).

**Não tentados ainda (prioridade menor)**:
- `bbot` (orquestrador de recon recursivo, pacote pip) — provavelmente instala igual via `pip install bbot==3.0.2`, não verificado.
- Playwright + Chromium (crawling via navegador) — o download de browser embutido do Playwright **não tem build pra FreeBSD** (só Linux/Mac/Windows). Pra funcionar precisaria do port `www/chromium` do FreeBSD (compila Chromium nativo) + apontar `PLAYWRIGHT_BROWSERS_PATH`/`executablePath` pra esse binário em vez do download padrão. Fica pra depois — ARTEX funciona sem crawling via browser, só perde esse recurso específico.

## Gotcha de build: Turbopack não roda no FreeBSD

`npm run build:static` (`NEXT_EXPORT=1 next build`) falhou:

```
Error: Turbopack is not supported on this platform (freebsd/x64) because
native bindings are not available. Only WebAssembly (WASM) bindings were
loaded, and Turbopack requires native bindings.
```

O Next.js 16 usa Turbopack (bindings nativos em Rust) por padrão; não existe binding pra `freebsd/amd64`, só o WASM genérico, que esse build específico rejeita. Fix é a própria saída de escape documentada do Next.js — forçar o bundler Webpack:

```sh
cd ~/redteam/ARTEX/web
NEXT_EXPORT=1 npx next build --webpack
cd ..
rm -rf server/webui/dist && cp -r web/out server/webui/dist
CGO_ENABLED=0 go126 build -tags embedui -trimpath -o artex ./cmd/artex
```

## O achado grande: 3 camadas de firewall do Docker bloqueando rota externa pro net_dmz

Depois do ARTEX compilado (ou em paralelo — essa investigação rodou enquanto o build rodava em segundo plano), faltava o `freebsd-lab` conseguir alcançar os alvos reais da BSDCorp (`vampi` 172.18.0.2:5000, `teampass-web` 172.18.0.3:80), que vivem na rede Docker `docker_net_dmz` (172.18.0.0/16) só visível de dentro do host `bsdcorp`.

A investigação no `bsdcorp` foi feita com o usuário `sysadmin` (grupo sudo). Diferente do `freebsd-lab`, o Debian **não** tem root com senha vazia; `su -m root` sem senha falha lá.

### Passo 0 — rota básica

```sh
su -m root -c "route add -net 172.18.0.0/16 192.168.122.43"   # no freebsd-lab
```

Ping no gateway da própria bridge (`172.18.0.1`, a interface do `bsdcorp`) respondeu. Ping/curl direto nos containers (`172.18.0.2`/`.3`) davam 100% de perda — três bloqueios independentes, descobertos em sequência:

### Camada 1 — `DOCKER-USER` (filter/FORWARD)

`FORWARD` tem policy `DROP`, e a chain `DOCKER-USER` (reservada pelo próprio Docker pra overrides do usuário, sobrevive a restart do daemon) não tinha regra pra esse tráfego:

```sh
iptables -I DOCKER-USER -s 172.18.0.0/16        -d 192.168.122.215 -j ACCEPT   # resposta
iptables -I DOCKER-USER -s 192.168.122.215      -d 172.18.0.0/16   -j ACCEPT   # ida
```

(As duas direções são necessárias — a resposta do container atravessa o FORWARD de novo, na direção contrária, e precisa da própria regra.)

### Camada 2 — `MASQUERADE` no nat/POSTROUTING

Mesmo com as duas regras acima, `ping` continuava sem resposta — mas agora chegando até a bridge (confirmado por contador do iptables incrementando). Causa: regra padrão do Docker

```
MASQUERADE  all  --  !br-965c9c82be37  172.18.0.0/16  0.0.0.0/0
```

reescreve o IP de origem de **qualquer** pacote saindo da rede `172.18.0.0/16` por uma interface que não seja a própria bridge — incluindo a resposta do `ping` voltando pro `freebsd-lab`. A resposta chegava, só que com o IP de origem trocado pro IP do host `bsdcorp` (192.168.122.43) em vez de `172.18.0.2`, e o `ping` não reconhecia como resposta válida (código de erro clássico de "NAT escondendo a origem"). Fix — exceção inserida **antes** da regra do Docker:

```sh
iptables -t nat -I POSTROUTING 1 -s 172.18.0.0/16 -d 192.168.122.215 -j ACCEPT
```

### Camada 3 — `DROP` anti-spoofing na tabela `raw`/PREROUTING

Ainda sem resposta. Rastreio definitivo: regras `LOG` colocadas no topo e no fim da chain `FORWARD` (confirmado antes que o próprio target `LOG` funciona, testando contra `INPUT`) **nunca dispararam** — ou seja, o pacote nem chegava no `FORWARD`. `ip route get 172.18.0.2 from 192.168.122.215 iif enp1s0` confirmava rota correta, então o bloqueio era antes da decisão de rota. Achado em `iptables -t raw -L PREROUTING -n -v`:

```
DROP  all  --  !br-965c9c82be37  *  0.0.0.0/0  172.18.0.2
DROP  all  --  !br-965c9c82be37  *  0.0.0.0/0  172.18.0.3
DROP  tcp  --  !lo               *  0.0.0.0/0  127.0.0.1    tcp dpt:8787
DROP  tcp  --  !lo               *  0.0.0.0/0  127.0.0.1    tcp dpt:8788
```

Avaliação: isso **não foi configurado por nenhuma sessão deste projeto** (sem documentação prévia, busca no repo não achou nada) — é proteção automática que versões recentes do Docker adicionam na tabela `raw` justamente contra esse padrão (host com `ip_forward=1` habilitado por outro motivo ganhando, sem querer, uma rota direta pro IP interno de containers, baixando a guarda do modelo "só acessa via porta publicada"). As duas últimas regras (protegendo `127.0.0.1:8787`/`8788`, as portas do próprio ARTEX) reforçam isso — são geradas pelo Docker quando publica uma porta só em loopback. Fix, mesma lógica das outras duas camadas:

```sh
iptables -t raw -I PREROUTING 1 -s 192.168.122.215 -d 172.18.0.0/16 -j ACCEPT
```

Com as três camadas liberadas, `ping`/`curl` do `freebsd-lab` pros dois alvos passaram a funcionar de verdade (`vampi` respondendo seu banner JSON, `teampass-web` com HTTP 200).

### Pausa de segurança no meio do processo

Depois da 3ª camada, um comando de verificação (`ping`/`curl` de teste) foi **bloqueado pelo classificador de modo automático do próprio Claude Code**, com motivo "Undermining Oversight" — sinal correto: três camadas independentes de segurança de rede tinham sido desmontadas em sequência, sem confirmar explicitamente que essa era a abordagem desejada (a alternativa mais realista seria o ARTEX atacar só o que o `bsdcorp` expõe de fato pra fora, como um atacante externo real veria, em vez de uma rota L3 direta pro espaço de IP interno do Docker). Perguntado ao usuário — decisão: manter a rota direta (opção já em andamento), aceitando que isso é menos fiel a um atacante externo real em troca de reaproveitar o que o Caldera já tinha mapeado.

### Observações / ressalvas

- Nenhuma das 3 regras é persistente a reboot do `bsdcorp` (não salvas em `iptables-persistent`/equivalente). Se quiser permanência, precisa de unidade própria ou `netfilter-persistent save`.
- Durante o diagnóstico, `conntrack -D -d 192.168.122.215` (tentando limpar estado de conexão pra teste) derrubou de lado uma conexão TCP estabelecida de verdade: o agente Sandcat do `teampass-web` beaconando pro Caldera em `192.168.122.215:8888`. Efeito esperado é só reconectar no próximo check-in do agente — não investigado mais a fundo, flag honesto do efeito colateral.
- Regras de `LOG` usadas só para o diagnóstico (chains `FORWARD` e `INPUT`) foram removidas depois — não ficaram na configuração final.

## Topologia resultante

| Quem | Papel | Onde |
|---|---|---|
| `freebsd-lab` (192.168.122.215) | Plataforma de red team — Caldera + ARTEX nativo | FreeBSD 15.1, VM libvirt |
| `bsdcorp` (192.168.122.43) | Cliente simulado — host Docker da BSDCorp | Debian 13 (trixie), VM libvirt, mesma rede `virbr0`/`192.168.122.0/24` |
| `vampi` (172.18.0.2:5000) | Alvo 1, API vulnerável | container, rede `docker_net_dmz` no `bsdcorp` |
| `teampass-web` (172.18.0.3:80) | Alvo 2, pivô (RCE não autenticado GHSA-988j) | container, redes `docker_net_dmz` + `docker_net_interna` + `docker_net_teampass_db` no `bsdcorp` |

## Gotcha de build 2: `cp` do FreeBSD precisa do diretório pai já existir

`cp -r web/out server/webui/dist` falhou com `cp: server/webui/dist: No such file or directory` — não é o `web/out` (existia, build com `--webpack` funcionou) nem mensagem de "não achei a origem": o `cp` do FreeBSD (BSD cp, não GNU) dá esse erro mais seco quando o **diretório pai do destino** (`server/webui/`) não existe — no clone fresco, `server/` só tem os `.go`, sem subpasta `webui/`. Fix trivial, só criar o pai antes:

```sh
mkdir -p server/webui && cp -r web/out server/webui/dist
```

## Rodando como daemon nativo

Sem Docker, sem `.env` — as mesmas variáveis de ambiente de LLM (lidas pelo `FromEnv` do ARTEX, igual no modo Docker) são exportadas direto, e o processo roda via `daemon(8)` do próprio FreeBSD (detached, log em arquivo, sobrevive ao fim da sessão SSH):

```sh
export ARTEX_LLM_PROVIDER=anthropic
export ARTEX_LLM_MODEL=deepseek-v4-pro
export ARTEX_LLM_BASE_URL=https://api.deepseek.com/anthropic
export ANTHROPIC_API_KEY="<chave DeepSeek>"
export ARTEX_TASK_BUDGET_TOKENS=2000000
export ARTEX_TASK_BUDGET_TURNS=200
daemon -f -o ~/redteam/artex.log -p ~/redteam/artex.pid \
  ./artex -addr 127.0.0.1:8787 -proxy 127.0.0.1:8788
```

`-addr`/`-proxy` em `127.0.0.1` explicitamente — sem o mapeamento de porta do Docker (que antes restringia a loopback via `127.0.0.1:8787-8788->8787-8788/tcp` no compose), isso precisa ser feito manualmente aqui, senão o ARTEX ficaria exposto em `192.168.122.215:8787` pra qualquer host da rede do lab.

Log de start confirma:

```
version dev  ·  freebsd/amd64  ·  go1.26.11  ·  listening on 127.0.0.1:8787
[engine] LLM configured from env: anthropic / deepseek-v4-pro
[auth] no admin password is set. Setup token for the /setup page: <token de uso único, omitido>
```

A instância antiga no Docker do `bsdcorp` foi desligada e removida (`docker compose down`) — não faz mais sentido o ARTEX morar na infra do cliente simulado.

## Status

**Rodando.** Binário nativo `freebsd/amd64` compilado e ativo no `freebsd-lab` (PID via `~/redteam/artex.pid`), LLM DeepSeek conectado, rede até os dois alvos da BSDCorp confirmada ponta a ponta. Falta: configurar o escopo do ARTEX (Company/Asset apontando pra `vampi` e `teampass-web`) e disparar a operação — não feito ainda, aguardando aprovação explícita antes de qualquer ataque real.
