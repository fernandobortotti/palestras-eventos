# Operação Caldera — adversário "BSDCorp: cadeia interna"

> **Diário da pesquisa**, publicado com edições mínimas (sem credenciais e sem caminhos pessoais). IPs e caminhos são os do lab original da palestra (FreeBSD em 192.168.122.215; BSDCorp em 192.168.150.43 e, depois, 192.168.122.43). No lab criado pelo `lab.sh`, o FreeBSD é 192.168.77.10 e a BSDCorp é 192.168.77.20. Arquivos internos citados e não publicados ficaram como registro histórico.

Tradução do `plano-de-operacao.md` §5.5 em **objetos concretos do Caldera** (abilities,
adversary, fact source), aterrada nos containers reais (`docker/*/Dockerfile`,
`docker/docker-compose.yml`) — não no roteiro ideal. Cada comando aqui roda no agente do
**pivô** (`teampass-web`), que já está de pé.

> **Princípio:** nada entra aqui sem bater com o lab real. Onde um degrau já tem evidência,
> levo o selo (✅ validado / 🧩 a construir). O que ainda não foi provado na forma de ability
> entra como 🧩 e passa pelo *smoke test* antes de virar ability.

---

## 0. Decisões travadas (14/11/2026)

- **Modelo de C2 — ssh-a-partir-do-pivô.** Um único agente, no `teampass-web`. As abilities de
  lateral/coleta/exfil rodam a partir dele. **Motivo real:** `net_interna` é `internal: true`
  (`docker-compose.yml`) → `workstation-*`, `servidor-*` e `banco-de-dados` **não alcançam o
  servidor Caldera**; só o pivô (dual-homed `net_dmz`+`net_interna`) alcança. Logo, "um paw por
  hop" exigiria sandcat P2P relayando pelo pivô — adiado. Não há agente nos hosts internos.
- **Planner — `atomic`.** Executa a cadeia na ordem das abilities; é o que dá a narrativa de
  kill chain. (`batch` rodaria tudo de uma vez; `buckets` agruparia por tática.)
- **Tooling no pivô — pré-instalar (v1).** O pivô é Alpine e **não tem** `sshpass`, `smbclient`
  nem `mysql`. Decisão: `apk add sshpass samba-client mariadb-client` no
  `docker/teampass/Dockerfile`. Uma linha, robusto, coerente com o lab que já adiciona
  `openssh-client`/`curl` ao pivô de propósito. *Upgrade de fidelidade (deferível):* entregar cada
  binário como payload estático do Caldera ("bring your own tooling", `plano-de-operacao.md` §5.4b).

---

## 1. Terreno real (verificado nos Dockerfiles em 14/11/2026)

| Host | Imagem | Serviço | Credencial / achado | Como o pivô alcança |
|---|---|---|---|---|
| `teampass-web` (**pivô**) | `richarvey/nginx-php-fpm` (Alpine) | nginx+php-fpm | agente roda como `nginx` (não-root) | — (é o agente) |
| `workstation-financeiro` | debian trixie | sshd :22 | `ana:pass1` (reúso da senha web da VAmPI, T1078) | ssh (net_interna) |
| `workstation-ti` | debian trixie | sshd :22 | `carlos:mudar123`; chave `~/.ssh/id_ed25519` **sem passphrase** (T1552.004) | ssh |
| `servidor-backup` | debian trixie | sshd :22 | `backupadm` autentica pela chave + `sudo NOPASSWD:ALL` | ssh (chave) |
| `servidor-arquivos` | `vulhub/samba` | smb :445 `[myshare]` | `guest ok=yes` → `backup_db.conf` lido anônimo (T1039) | smbclient -N |
| `banco-de-dados` | `mariadb:11` | mysql :3306 | root=`Tr0car_D3p0is_2026!` (== valor no `backup_db.conf`); DB `bsdcorp`, tabela `clientes` | mysql |
| `teampass-db` | `mariadb:10.11` | mysql :3306 (`net_teampass_db`) | cofre do próprio TeamPass (objetivo secundário, fora deste plano) | mysql (pivô também está nessa rede) |

Ferramentas presentes no pivô hoje: `curl`, `ssh`, `scp`, `nc`, `ping`, `ip`, `nslookup`
(busybox + o que o Dockerfile adiciona). **Ausentes:** `nmap`, `sshpass`, `smbclient`, `mysql`,
`bash`, `python`.

---

## 2. Dois fios dentro de uma operação

- **Fio-objetivo (mínimo até o troféu):** `discovery` → **coleta SMB anônima** do `backup_db.conf`
  → **exfil MySQL** da tabela `clientes`. **Não precisa de nenhuma credencial SSH.**
- **Fio-lateral (cobertura ATT&CK + teses do workshop):** `discovery` → credenciais → `ssh` em
  financeiro/ti/backup → root via sudo. Prova TA0006 (Credential Access) e TA0008 (Lateral Movement).

Os dois fios **compartilham só a `discovery`** e rodam no mesmo adversário. Se um salto lateral
falhar, o objetivo ainda é atingido — isso é robustez, não acidente.

A rede interna é **plana** (o pivô alcança os 5 hosts direto): a "cadeia" financeiro→ti→backup é
um fio de *descoberta de credencial*, não uma barreira de rede. É a tese #3 do plano tornada
visível ("lateral é por credencial, não por falta de firewall").

---

## 3. O adversário — cadeia de abilities + grafo de facts

Adversary **"BSDCorp: cadeia interna"**, planner `atomic`, ordem = kill chain. O que faz a
cadeia andar **sozinha** não é a ordem — é o **grafo de facts**: cada ability só dispara quando os
facts que ela consome existem. (Trait dos facts em estilo Caldera; os `remote.host.ip` vêm da
descoberta, o resto é coletado ou semeado.)

| # | Ability | Tática / technique_id | Consome (fact) | Núcleo do comando (roda no pivô) | Produz (fact) | Status |
|---|---|---|---|---|---|---|
| 1 | `discovery-net-interna` | Discovery · T1046 | `bsdcorp.cidr` (seed) | varredura `nc -z -w1 <ip> 22/445/3306` no CIDR | `remote.host.ip` (hosts vivos) | 🧩 |
| 2 | `creds-dump-vampi` | Credential Access · T1589 | — (vampi em net_dmz) | `curl -s http://vampi:5000/users/v1/_debug` → parser `user:password` | `bsdcorp.cred.password` = `pass1` | 🧩 (cred ✅) |
| 3 | `lateral-ssh-financeiro` | Lateral · T1021.004 / T1078 | `remote.host.ip` + `bsdcorp.cred.password` | `sshpass -p #{...password} ssh ana@#{...ip} 'id; hostname'` | prova de acesso `ana` | 🧩 (cred ✅) |
| 4 | `lateral-ssh-ti` | Lateral · T1021.004 | `remote.host.ip` + `bsdcorp.weakpass` (seed) | `sshpass -p #{...weakpass} ssh carlos@#{...ip} 'id'` | acesso `carlos` | 🧩 (cred ✅) |
| 5 | `creds-read-privkey` | Credential Access · T1552.004 | `remote.host.ip` + `bsdcorp.weakpass` | `sshpass -p ... ssh carlos@#{...ip} 'cat ~/.ssh/id_ed25519'` → parser | `bsdcorp.ssh.privatekey` | 🧩 (chave montada ✅) |
| 6 | `lateral-ssh-backup` | Lateral · T1021.004 | `bsdcorp.ssh.privatekey` + `remote.host.ip` | grava a chave, `ssh -i key backupadm@#{...ip} 'sudo id'` → root | prova de root | 🧩 (✅ no ensaio) |
| 7 | `collect-smb-share` | Collection · T1039 | `remote.host.ip` | `smbclient //#{...ip}/myshare -N -c 'get backup_db.conf -'` → parser `db_password=` | `bsdcorp.db.password` | 🧩 (anon ✅; tooling §0) |
| 8 | `exfil-db-clientes` | Collection / Exfil · T1005 / T1041 | `remote.host.ip` + `bsdcorp.db.password` | `mysql -h #{...ip} -u root -p#{...db.password} bsdcorp -e 'SELECT * FROM clientes'` | **loot: `clientes`** | 🧩 (cred bate ✅; tooling §0) |

**Como as abilities de serviço se guiam sem saber "qual IP é qual host":** a descoberta (1)
produz só `remote.host.ip`. Cada ability seguinte tenta a sua técnica/credencial contra **todos**
os IPs vivos e **só tem sucesso onde o serviço/credencial casa** (ana/pass1 só autentica no
financeiro; `-N` só lê no samba; a senha do banco só vale no `banco-de-dados`). Isso é, na prática,
um *spray* em escopo — mais realista e mais simples que modelar fact por serviço. *Refinamento
futuro:* gravar a porta aberta como fact por host e filtrar cada ability por ela (menos ruído).

---

## 4. Fact Source `bsdcorp` (sementes)

Mínimo de seeds — quanto mais a operação **descobre**, mais fiel:

- `bsdcorp.cidr` = CIDR real da `net_interna` (obtido do census no pivô — ver §6, passo 0).
- `bsdcorp.weakpass` = `mudar123` (senha fraca do `carlos`). Não vem de nenhuma fonte do lab, então
  é semeada. *Upgrade de fidelidade:* trocar por uma ability de *password spray* (T1110.001) com
  uma wordlist curta contra os :22 descobertos — aí o `mudar123` vira fact **produzido**, não
  semeado.

Tudo o mais (`pass1`, a chave, a senha do banco) é **coletado** por ability, não semeado.

---

## 5. Payloads a produzir

- **Sandcat (pivô):** ✅ já deployado (agente #1 ativo).
- **Tooling:** com a decisão §0 (pré-instalar), **nenhum payload novo**. Se um dia migrar para
  "bring your own", produzir estáticos de `sshpass`, `smbclient` e `mysql`/`mariadb` client.

---

## 6. Ordem de construção (smoke test → ability → encadear)

A metodologia do `plano-de-operacao.md` §6 (validar o degrau à mão **uma vez**, depois empacotar):

- [ ] **Passo 0 — census do pivô** (Manual Command já passado no chat): descobrir o CIDR real da
      `net_interna` e confirmar `nc`. Alimenta `bsdcorp.cidr`.
- [ ] **Pré-instalar tooling** no `docker/teampass/Dockerfile` (`apk add sshpass samba-client
      mariadb-client`), rebuild do pivô. *Atenção:* rebuild do pivô derruba o agente atual — re-deploy
      do sandcat depois (via RCE ou re-exec).
- [ ] **Ability 1** `discovery-net-interna` → validar que lista os 5 IPs. **Degrau que destrava tudo.**
- [ ] **Ability 2** `creds-dump-vampi` → validar que extrai `pass1` como fact.
- [ ] **Abilities 3–6** (laterais) → smoke test de cada `ssh` à mão no pivô primeiro.
- [ ] **Abilities 7–8** (coleta/exfil) → smoke test `smbclient -N` e `mysql` à mão no pivô.
- [ ] **Montar o adversary** "BSDCorp: cadeia interna" na ordem 1→8 (aba **Adversaries**).
- [ ] **Start New Operation:** adversary = BSDCorp, Fact Source = `bsdcorp`, planner = `atomic`,
      Autonomous. Rodar ponta a ponta e baixar o report mapeado ao ATT&CK.

---

## 7. Pendências reais (ler antes de construir)

1. **Tooling (§0).** Pré-instalar no pivô é a escolha v1. Se preferir fidelidade, trocar por
   payloads estáticos — muda as abilities 3,4,5,7,8.
2. **`mudar123` semeado vs. spray (§4).** Semear é simples; spray (T1110) é mais fiel. Decidir ao
   construir a ability 4.
3. **Rebuild do pivô derruba o agente #1.** Pré-instalar tooling exige rebuild → re-deploy do
   sandcat. Planejar a janela (ou instalar via `apk add` em runtime no container atual, sem rebuild,
   se quiser preservar o agente para a demo).
4. **Ruído do spray por IP (§3).** As abilities de serviço tentam contra todos os IPs. No lab é
   inofensivo; o refinamento (fact de porta por host) reduz ruído se incomodar na apresentação.
5. **Captura de output:** já resolvida (permissões do dir de results do Caldera, 31/10/2026) — as
   abilities de discovery já capturam saída, então os parsers vão popular facts normalmente.

## Referências

- Narrativa e evidências: `caso-de-uso.md`, `plano-de-operacao.md` (§5.5 é a origem desta tabela).
- Como operar o Caldera (gerar agente, operation, parsers): `../manual_uso_caldera.md`.
- Config/bugs do Caldera na VM: `../config_caldera.md`, `../config_caldera_troubleshooting.md`.
