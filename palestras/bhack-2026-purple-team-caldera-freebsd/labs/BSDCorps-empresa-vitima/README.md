# BSDCorp: a empresa vítima

Empresa fictícia e pequena, com infraestrutura real: uma VM Debian 13 com Docker, três redes segmentadas e um único pivô entre a parte exposta e a rede interna. Cada máquina cobre uma técnica do MITRE ATT&CK, e o fio condutor entre elas são os dois erros de configuração mais comuns em incidentes reais: senha reaproveitada e confiança implícita de um servidor de backup.

> Intencionalmente vulnerável. Suba só pelo [`lab.sh`](../../lab.sh) (que isola tudo numa VM própria, em rede NAT) ou numa VM sua, isolada. Não rode esta stack direto no seu computador nem numa rede compartilhada.

## As peças

| Container | Imagem | Rede / IP | Papel e falha | ATT&CK |
|---|---|---|---|---|
| `vampi` | `erev0s/vampi` (fixada por digest) | dmz 172.18.0.2, porta 5000 publicada | API vulnerável; `/users/v1/_debug` vaza usuários e senhas sem autenticação | T1589 |
| `teampass-web` | build de `docker/teampass` (TeamPass 3.1.4.30) | dmz .3, interna .7, db .3; porta 8081 publicada | **pivô**: RCE não autenticado, GHSA-988j-pf6f-2m2r | T1190 |
| `teampass-db` | `mariadb:10.11` | db 172.20.0.2 | banco do próprio TeamPass | |
| `workstation-financeiro` | build (`debian:trixie-slim`) | interna 172.19.0.2 | `ana` reusa no SSH a senha que a VAmPI vaza | T1078, T1021.004 |
| `workstation-ti` | build (`debian:trixie-slim`) | interna 172.19.0.4 | senha fraca do `carlos` e chave privada sem passphrase | T1552.004 |
| `servidor-backup` | build (`debian:trixie-slim`) | interna 172.19.0.5 | aceita a chave do `carlos` e dá `sudo NOPASSWD` | T1021.004, T1548.003 |
| `servidor-arquivos` | `vulhub/samba:4.6.3` | interna 172.19.0.3 | share anônimo com `backup_db.conf` esquecido; Samba vulnerável ao SambaCry (CVE-2017-7494) | T1039, T1210 |
| `banco-de-dados` | `mariadb:11` | interna 172.19.0.6 | objetivo final: tabela `clientes` (dados fictícios) | T1005, T1041 |

As redes `net_interna` e `net_teampass_db` são `internal: true`: não têm porta publicada nem saída para a internet. Só o `teampass-web` está nas três redes, então qualquer coisa além da DMZ passa por ele. Os IPs são fixos no [`docker-compose.yml`](docker/docker-compose.yml) porque as abilities do Caldera apontam para eles.

## A cadeia de ataque

1. **Recon na VAmPI**: `GET /users/v1/_debug` devolve `admin` / `pass1` em texto puro.
2. **RCE no TeamPass** (sem login): o bypass de controle de acesso `?index.php` libera as queries administrativas, que apontam a pasta de upload para um diretório servido pelo PHP e liberam qualquer extensão; um `.php` enviado vira webshell. Daqui sobe o agente Sandcat.
3. **SSH no financeiro** com `ana` / `pass1` (a senha da VAmPI, reaproveitada).
4. **SSH no TI** com `carlos` / `mudar123` (senha fraca).
5. **Chave privada** `~carlos/.ssh/id_ed25519`, sem passphrase.
6. **Root no servidor-backup**: a chave entra como `backupadm`, que tem `sudo NOPASSWD`.
7. **Share anônimo** no servidor de arquivos: `backup_db.conf` traz a senha de root do banco.
8. **Exfiltração** da tabela `clientes` do `banco-de-dados`.

Comandos, evidências e o selo de validação de cada passo: [`docs/caso-de-uso.md`](docs/caso-de-uso.md). Como a cadeia virou uma operação do Caldera (abilities, adversary e grafo de facts): [`../freeBSD-redteam/docs/operacao-caldera.md`](../freeBSD-redteam/docs/operacao-caldera.md).

## Gabarito de credenciais do cenário

Tudo fictício, criado para o workshop. É o que o atacante vai descobrindo.

| Onde | Usuário | Segredo | De onde vaza |
|---|---|---|---|
| VAmPI (web) | `admin` | `pass1` | `/users/v1/_debug` |
| workstation-financeiro (SSH) | `ana` | `pass1` | reuso da senha da VAmPI |
| workstation-ti (SSH) | `carlos` | `mudar123` | senha fraca |
| chave de confiança | `carlos` | `~/.ssh/id_ed25519`, sem passphrase | gerada em cada instalação |
| servidor-backup (SSH) | `backupadm` | a chave acima + `sudo NOPASSWD` | `authorized_keys` |
| banco-de-dados (MySQL) | `root` | `Tr0car_D3p0is_2026!` | `backup_db.conf` no share do Samba |
| banco do TeamPass | `teampass` | `S3nh4_C0fr3_2026!` | config do TeamPass (alvo secundário) |

A conta `admin` do TeamPass e o usuário `sysadmin` da VM recebem senhas aleatórias na instalação (`./lab.sh credenciais`); não fazem parte do cenário.

## O que o provisionamento faz

O [`provision.sh`](provision.sh) roda dentro da VM, como root, chamado pelo `lab.sh`:

1. instala o Docker CE pelo repositório oficial da Docker;
2. copia a stack para `/opt/bsdcorp`;
3. gera o par de chaves SSH do cenário (`docker/secrets/`), com dono uid 1000 e modo 0600, para o `ssh` do `carlos` aceitar a chave montada;
4. faz `docker compose pull`, `build` e `up -d`;
5. instala o TeamPass sem navegador: aguarda o container clonar a tag 3.1.4.30 e faz os mesmos POSTs que o wizard faz (`install/install-steps/run.step{1,3,4,5,6}.php`), depois reinicia o container para ele apagar a pasta `install/`;
6. confere TeamPass e VAmPI no ar, o pivô alcançando os 5 hosts internos e o `python3` no pivô (usado pelos payloads do Caldera).

Pode rodar de novo: a chave SSH e a instalação do TeamPass são preservadas.

## Resetar o cenário

```sh
./lab.sh ssh bsdcorp
cd /opt/bsdcorp/docker && sudo docker compose down -v
sudo bash /opt/bsdcorp/provision.sh 192.168.77.20
```

`down -v` apaga também o volume do TeamPass (instalação e cofre); o provisionamento reinstala do zero. O agente Sandcat que estava no pivô morre junto: rode `./lab.sh agente` de novo.

## Notas

- O TeamPass não ganha usuários nem itens no cofre. Na palestra criamos à mão a conta `ana` / `pass1` (só realismo de cenário: o RCE não depende de login) e o ARTEX chegou a decifrar o cofre e recuperar uma chave guardada nele. Para repetir isso, crie usuários e itens pela interface com a conta `admin`.
- A exploração do SambaCry (`exploit/linux/samba/is_known_pipename` no Metasploit) precisa partir de dentro da `net_interna`, porque as portas 139/445 não são publicadas.
