# freeBSD-redteam: a máquina do atacante

Uma VM FreeBSD 15.1 (raiz em ZFS) no papel da VPS do operador. O C2 e a emulação de adversário ficam com o MITRE Caldera 5.3.0, instalado pelo pacote oficial `security/caldera`, rodando como serviço `rc.d` com usuário próprio. A operação da palestra (a cadeia de 8 abilities contra a BSDCorp) já vem carregada.

## O que o provisionamento faz

O [`provision.sh`](provision.sh) roda dentro da VM, como root, chamado pelo [`lab.sh`](../../lab.sh). Instalar o pacote não basta: cada correção abaixo foi encontrada rodando o Caldera de verdade no FreeBSD e está documentada, com comando e saída, no [diário de bordo](docs/config_caldera_troubleshooting.md).

| Etapa | Por quê | Diário |
|---|---|---|
| Garante que o `zroot` ocupa o disco todo | a imagem de fábrica tem ~6 GB e o `pkg install` do Caldera falha por falta de espaço | bug 1 |
| Instala `caldera` e também `py3xx-rich` | o `server.py` importa `rich` e o port não declara a dependência | bug 3 |
| Cria o symlink `/usr/local/bin/go` | o port instala `go1XX`, mas `update-agents.sh` e `update-shells.sh` chamam `go` | bug 2 |
| Devolve a árvore ao usuário do serviço (`0750 caldera:caldera`) | o pacote instala diretórios como `root:wheel`: a saída das abilities some, salvar adversaries dá HTTP 500 e, na revisão `5.3.0_33`, falham também o clone do Atomic Red Team e a compilação dos agentes | 8.3, 8.4 e 11 |
| Compila Sandcat e Manx no próprio FreeBSD | o pacote traz binários prontos só para Windows, Linux e macOS; os scripts do plugin geram também o agente FreeBSD | seção 2 e bug 11 |
| Corrige `getElementById('#unknown-img')` no `graph.js` do Debrief | o grafo fica preto quando há fact traits fora do vocabulário padrão | bug 10 |
| Corrige a busca da política de identidade no `auth_svc.py` | com o `aiohttp-security 0.5` do pacote atual, a API v2 devolve HTTP 500 em quase todo endpoint | bug 12 |
| Gera `conf/local.yml` e tira o `--insecure` do `rc.conf` | o `--insecure` força o `default.yml` (`admin/admin`, api key `ADMIN123`); o `local.yml` ganha senhas e chaves aleatórias, contato HTTP no IP do lab e websocket em `127.0.0.1:7012` (`0.0.0.0` derruba o servidor no FreeBSD) | bug 4 |
| Inicia o serviço com stdin/stdout/stderr redirecionados | o `daemon(8)` do `rc.d` herda os descritores e, por SSH, a sessão nunca fecha | bug 13 |
| Carrega abilities, adversary, fact source e payloads | a cadeia BSDCorp pronta para rodar | seção 9 |
| Põe senha aleatória no root e bloqueia o usuário padrão `freebsd`, se existir | a imagem cloud não define senha de root | |

No fim ele confere a API com a chave nova, recusa a chave padrão `ADMIN123`, procura as 9 abilities, o adversary e o fact source, e baixa o Sandcat e os payloads pelo próprio Caldera.

Com `LAB_ARSENAL=completo ./lab.sh subir` entram também hydra, john, hashcat, sqlmap, metasploit, impacket e trivy, todos pelo `pkg`. O padrão instala só `nmap` e `curl`.

## O conteúdo do Caldera

[`caldera/abilities/`](caldera/abilities) tem 9 abilities; 8 formam o adversary [`BSDCorp - cadeia completa v2`](caldera/adversaries/5f3d8a2e-6b1c-4e7a-9d20-b5dc0a7e2026.yml), na ordem da kill chain:

| # | Ability | Técnica | Consome | Produz |
|---|---|---|---|---|
| 1 | Descoberta de rede interna (varredura com `nc`) | T1046 | interfaces do agente | `remote.host.ip` |
| 2 | Dump de credenciais da VAmPI | T1589 | | `bsdcorp.cred.password` |
| 3 | Lateral SSH no financeiro (`ana`) | T1021.004 | `bsdcorp.cred.password` | acesso |
| 4 | Lateral SSH no TI (`carlos`) | T1021.004 | `bsdcorp.weakpass` | acesso |
| 5 | Coleta da chave privada SSH | T1552.004 | `bsdcorp.weakpass` | `bsdcorp.ssh.privatekey` |
| 6 | Lateral SSH no backup e root via sudo | T1021.004 | `bsdcorp.ssh.privatekey` | prova de root |
| 7 | Coleta SMB anônima do `backup_db.conf` | T1039 | | `bsdcorp.db.password` |
| 8 | Exfiltração da tabela `clientes` | T1005 | `bsdcorp.db.password` | os dados |

A nona, `recon-host-fingerprint` (T1082), é o reconhecimento cego do host do agente, útil antes de qualquer outra. O fact source [`bsdcorp`](caldera/sources/a41c7e90-2b6d-4f1e-8c35-d7e2b0c42026.yml) semeia só `bsdcorp.cidr` e `bsdcorp.weakpass`; a senha `pass1`, a chave e a senha do banco são coletadas pela própria operação.

Todo comando de ability está em uma linha só: o Caldera remove as quebras de linha antes de executar (`base_world.decode_bytes` e `Agent.replace` no código 5.3.0), então um comando multilinha vira linhas coladas sem separador. Ver a seção 9 do diário.

As abilities 7 e 8 usam dois payloads, `smbtool.pyz` e `mysqltool.pyz`: zipapps Python puro (o pivô é Alpine, tem `python3` mas não tem cliente SMB nem MySQL). O [`build-payloads.py`](caldera/payloads/build-payloads.py) monta os dois na instalação, com as mesmas versões do lab da palestra (pymysql 1.2.4, pysmb 1.2.15, pyasn1 0.6.5, tqdm 4.70.1), conferindo o SHA256 de cada wheel do PyPI. Nenhum binário fica versionado.

O [`sandcat_deploy.php`](caldera/payloads/sandcat_deploy.php) é o payload de deploy do agente pelo RCE do TeamPass (troque `CALDERA_IP` pelo endereço do seu Caldera antes de usar).

## Usando

- Interface: `http://192.168.77.10:8888`, usuário `red` (ou `admin`); senhas em `./lab.sh credenciais`.
- Agente no pivô: `./lab.sh agente`, ou o caminho real pelo RCE do TeamPass ([caso de uso](../BSDCorps-empresa-vitima/docs/caso-de-uso.md)).
- Operação: `./lab.sh operacao`, ou **Operations** na interface (adversary `BSDCorp - cadeia completa v2`, fact source `bsdcorp`, planner `atomic`).
- Depois da operação, o plugin **Debrief** desenha o caminho por tática e por técnica ATT&CK.
- Manual de uso do Caldera (agentes, abilities, operations, parsers): [`docs/manual_uso_caldera.md`](docs/manual_uso_caldera.md).

## Segurança da própria VM

O Caldera é um C2 de verdade. Neste lab ele fala HTTP sem TLS e abre os contatos padrão (HTTP 8888, TCP 7010, UDP 7011, DNS 8853, FTP 2222, túnel SSH 8022), o que só é aceitável porque a rede `bsdlab` é NAT e não é alcançável de fora do seu computador. Para ir além do lab: jail dedicada (dataset ZFS próprio, `pkg -j`), `pf` liberando só os contatos que a operação usa, plugin `ssl` do Caldera e login SSH só por chave (o `lab.sh` já desliga senha no SSH).

## Documentos

- [`docs/config_inicial_freebsd.md`](docs/config_inicial_freebsd.md): primeiro acesso à imagem, SSH e chave
- [`docs/config_freebsd.md`](docs/config_freebsd.md): preparar o FreeBSD para o Caldera
- [`docs/config_caldera.md`](docs/config_caldera.md): pós-instalação do Caldera
- [`docs/config_caldera_troubleshooting.md`](docs/config_caldera_troubleshooting.md): os bugs reais e as correções
- [`docs/manual_uso_caldera.md`](docs/manual_uso_caldera.md): como operar o Caldera
- [`docs/operacao-caldera.md`](docs/operacao-caldera.md): a cadeia BSDCorp traduzida em objetos do Caldera
- [`artex/`](artex/README.md): o ARTEX na palestra e uma configuração mais segura

Os documentos de `docs/` são o diário da pesquisa, publicados com edições mínimas. IPs e caminhos são os do lab original (FreeBSD em 192.168.122.215); no lab do `lab.sh`, o FreeBSD é 192.168.77.10 e a BSDCorp é 192.168.77.20.
