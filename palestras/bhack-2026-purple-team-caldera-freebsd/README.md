# Purple Team com MITRE Caldera no FreeBSD: laboratório BSDCorp

Material da palestra **"Purple Team - Mitre Caldera & BSD"** (BHack Conference 2026), de Gabriel Guedes e Fernando Bortotti (BSD TRUST). Aqui estão a apresentação e os dois laboratórios usados na parte 2, com um script que sobe tudo do zero.

> **Laboratório intencionalmente vulnerável.** A BSDCorp roda software com falhas reais (TeamPass com RCE não autenticado, Samba 4.6.3 vulnerável ao SambaCry, a API VAmPI) e credenciais fracas de propósito. Use só numa máquina sua, em rede isolada, para estudo. Nunca exponha essas VMs à internet ou a redes de terceiros, e não aponte nada daqui para sistemas sem autorização por escrito.

## O que tem aqui

```
.
├── apresentacao.pdf                 slides da palestra (partes 1 e 2)
├── lab.sh                           sobe, opera e apaga os dois laboratórios
└── labs/
    ├── freeBSD-redteam/             a máquina do atacante
    │   ├── provision.sh             MITRE Caldera 5.3.0 via pkg, correções e conteúdo da BSDCorp
    │   ├── caldera/                 9 abilities, adversary, fact source e payloads
    │   ├── artex/                   o que fizemos com o ARTEX e como fazer com mais segurança
    │   └── docs/                    diário de bordo do Caldera no FreeBSD (os bugs reais e as correções)
    └── BSDCorps-empresa-vitima/     a empresa vítima
        ├── provision.sh             Docker, stack e instalação automática do TeamPass
        ├── docker/                  docker-compose e Dockerfiles das 8 peças
        └── docs/                    caso de uso (cadeia de ataque) e plano da operação
```

## Arquitetura

```mermaid
flowchart LR
    subgraph HOST["Seu Linux com KVM/libvirt"]
        subgraph NET["rede libvirt bsdlab: 192.168.77.0/24 (NAT)"]
            FB["freebsd-redteam · 192.168.77.10<br/>FreeBSD 15.1 · MITRE Caldera 5.3.0"]
            subgraph CORP["bsdcorp · 192.168.77.20 · Debian 13 + Docker"]
                subgraph DMZ["net_dmz 172.18.0.0/16"]
                    TP["teampass-web :8081<br/>TeamPass 3.1.4.30 (pivô)"]
                    VA["vampi :5000"]
                end
                subgraph INT["net_interna 172.19.0.0/16 (sem porta publicada)"]
                    W1["workstation-financeiro"]
                    W2["workstation-ti"]
                    BK["servidor-backup"]
                    FS["servidor-arquivos"]
                    DB["banco-de-dados"]
                end
            end
        end
    end
    FB -- "exploração :8081 e :5000" --> TP
    TP -- "beacon C2 :8888" --> FB
    TP --> W1 & W2 & BK & FS & DB
```

O atacante (FreeBSD) só enxerga as duas portas publicadas pela BSDCorp. A VAmPI vaza uma senha; o TeamPass cai por um RCE não autenticado ([GHSA-988j-pf6f-2m2r](https://github.com/nilsteampassnet/TeamPass/security/advisories/GHSA-988j-pf6f-2m2r)); de dentro dele, a operação do Caldera anda pela rede interna até exfiltrar a tabela `clientes`. A cadeia completa, passo a passo, está em [`labs/BSDCorps-empresa-vitima/docs/caso-de-uso.md`](labs/BSDCorps-empresa-vitima/docs/caso-de-uso.md).

## Requisitos

- Linux com KVM (`/dev/kvm`), libvirt (`qemu:///system`) e `virt-install` 3.0 ou mais novo, com seu usuário no grupo `libvirt`;
- `xorriso` (ou `genisoimage`), que o `virt-install` usa para montar o ISO do cloud-init;
- `curl`, `xz`, `openssl`, `python3` e `ssh`;
- cerca de 8 GB de RAM livres (4 GB por VM; dá para reduzir com `LAB_FREEBSD_RAM` e `LAB_BSDCORP_RAM`), uns 20 GB livres no pool do libvirt (mais 3 GB de cache das imagens em `~/.cache/bsdlab`) e internet durante a instalação.

| Distro | Pacotes |
|---|---|
| Debian / Ubuntu | `sudo apt install qemu-system-x86 libvirt-daemon-system virtinst xorriso curl xz-utils openssl python3 openssh-client` |
| Fedora | `sudo dnf install @virtualization xorriso` |
| Arch | `sudo pacman -S libvirt qemu-base virt-install dnsmasq libisoburn` |

Depois: `sudo systemctl enable --now libvirtd`, `sudo usermod -aG libvirt $USER` e um novo login. Se o pool `default` não existir: `virsh -c qemu:///system pool-define-as default dir --target /var/lib/libvirt/images && virsh -c qemu:///system pool-build default && virsh -c qemu:///system pool-start default && virsh -c qemu:///system pool-autostart default`.

## Subindo

```sh
./lab.sh subir
```

O script:

1. baixa as imagens oficiais `FreeBSD-15.1-RELEASE-amd64-BASIC-CLOUDINIT-zfs` (download.freebsd.org) e `debian-13-genericcloud-amd64` (cloud.debian.org) e confere o SHA256/SHA512 publicado;
2. cria a rede `bsdlab` (192.168.77.0/24) e as duas VMs como clones ligados (overlay qcow2) dessas imagens;
3. no primeiro boot, o cloud-init (no FreeBSD, o `nuageinit` do sistema base) cria os usuários `redteam` e `sysadmin` com a chave SSH gerada em `.lab/`; a imagem do FreeBSD também atualiza o sistema base para o último patch (`firstboot_pkg_upgrade`, vem ligado na imagem oficial) e reinicia sozinha;
4. provisiona as duas VMs em paralelo: Caldera com as correções e a cadeia BSDCorp no FreeBSD; Docker, os 8 containers e a instalação do TeamPass na BSDCorp;
5. confere cada peça e imprime as credenciais geradas.

Na primeira vez leva de 20 a 40 minutos, conforme a internet: são cerca de 1 GB de imagens, o FreeBSD aplica as atualizações do sistema base no primeiro boot e o Caldera compila os agentes. Validado do zero em 05/12/2026 (FreeBSD 15.1-RELEASE-p8, Caldera 5.3.0_33, Debian 13), terminando com `./lab.sh operacao`: os 8 degraus da cadeia com sucesso e a tabela `clientes` exfiltrada. Tudo que é segredo (chave SSH, senhas do Caldera, do TeamPass e de console) é gerado na sua máquina e fica em `.lab/`, que está no `.gitignore`. Se algo falhar no meio, corrija e rode `./lab.sh subir` de novo: ele retoma de onde parou.

## Usando

1. Abra o Caldera em `http://192.168.77.10:8888` (usuário `red`, senha em `./lab.sh credenciais`).
2. Acesso inicial, por um destes caminhos:
   - atalho: `./lab.sh agente` planta o agente Sandcat dentro do pivô (`teampass-web`), como o usuário `nginx`, exatamente onde o RCE deixaria o atacante;
   - o caminho real: faça o ataque você mesmo, da VM FreeBSD (`./lab.sh ssh freebsd`), seguindo o [caso de uso](labs/BSDCorps-empresa-vitima/docs/caso-de-uso.md): vazamento na VAmPI, RCE no TeamPass e o [`sandcat_deploy.php`](labs/freeBSD-redteam/caldera/payloads/sandcat_deploy.php).
3. Rode a cadeia: `./lab.sh operacao`, ou pela interface em **Operations**: adversary `BSDCorp - cadeia completa v2`, fact source `bsdcorp`, planner `atomic`, grupo `red`.
4. Veja o caminho em táticas e técnicas ATT&CK no plugin **Debrief**.

| Comando | O que faz |
|---|---|
| `./lab.sh subir` | cria e provisiona tudo (pode rodar de novo) |
| `./lab.sh status` | estado das VMs e dos serviços |
| `./lab.sh credenciais` | senhas e chaves geradas nesta instalação |
| `./lab.sh agente` | planta o Sandcat no pivô (simula o acesso inicial) |
| `./lab.sh operacao` | roda a cadeia de 8 abilities pela API e mostra o resultado |
| `./lab.sh ssh freebsd` / `./lab.sh ssh bsdcorp` | shell nas VMs |
| `./lab.sh parar` / `./lab.sh iniciar` | desliga e liga as VMs |
| `./lab.sh destruir [--tudo]` | apaga VMs, discos e rede (`--tudo` também imagens-base, cache e `.lab/`) |

As variáveis de ambiente aceitas estão em `./lab.sh ajuda` (faixa de rede, RAM, disco, pool do libvirt, arsenal extra). Para ver a tela de uma VM: `virt-viewer -c qemu:///system bsdlab-freebsd` (o VNC escuta só em `127.0.0.1`), ou o console serial com `virsh -c qemu:///system console bsdlab-freebsd`.

## O que não está aqui, e por quê

- **Imagens ou clones das nossas VMs.** Carregariam segredos da nossa instalação (chave de API do LLM, senhas, chaves SSH, histórico de comandos) e pesam vários GB. O `lab.sh` faz o equivalente de forma auditável: parte das imagens oficiais, confere o checksum e gera segredos novos na sua máquina.
- **RedOps.** É a plataforma de pentest da BSD TRUST, e também rodou contra a BSDCorp (slide 31): com o painel acompanhando o teste em tempo real, cobriu 86% de um checklist de 257 testes e mapeou 30 vulnerabilidades, 3 delas críticas. Não é open source, por isso não faz parte deste laboratório; para conhecer, fale com a BSD TRUST em contato@bsdtrust.com.
- **ARTEX.** Na palestra usamos um clone do [ARTEX](https://github.com/BaaRai/ARTEX) (pentest autônomo guiado por LLM, licença AGPL-3.0), compilado nativamente no FreeBSD, rodando sem sandbox e sem termos auditado o código. Ele não é redistribuído aqui e o `lab.sh` não o instala. Em [`labs/freeBSD-redteam/artex/`](labs/freeBSD-redteam/artex/README.md) está o que fizemos e uma configuração mais segura para quem quiser repetir.
- **Desktop gráfico do FreeBSD** (bspwm) e a **camada blue team** (Wazuh, Suricata, Falco), que ainda estão em andamento.

## Diferenças em relação ao lab da palestra

| | Palestra | Este repositório |
|---|---|---|
| Rede | FreeBSD 192.168.122.215 e BSDCorp .43 na rede `default` do libvirt | rede própria `bsdlab`: 192.168.77.10 e .20 |
| IPs dos containers | atribuídos pelo Docker na ordem de subida | fixos no `docker-compose.yml` (as abilities dependem deles) |
| TeamPass | wizard de instalação feito à mão | instalação automática pelo mesmo fluxo HTTP do wizard; a conta `ana` e os itens do cofre não são criados |
| Chave SSH do cenário | versionada no repositório | gerada em cada instalação |
| Caldera | `--insecure` (usuários `admin/admin`, api key `ADMIN123`) | `conf/local.yml` com senhas e chaves aleatórias |
| Rota do FreeBSD para a DMZ Docker | configurada para o ARTEX (3 exceções de iptables) | não configurada: o atacante só vê as portas publicadas |

O que só apareceu ao automatizar (imagens cloud, pacote atual do Caldera, arquivos de ability que não eram os que rodaram): [`docs/notas-da-automacao.md`](docs/notas-da-automacao.md).

## Referências

- [MITRE Caldera](https://caldera.mitre.org/) e o port [`security/caldera`](https://www.freshports.org/security/caldera) do FreeBSD
- [TeamPass](https://github.com/nilsteampassnet/TeamPass) e o advisory [GHSA-988j-pf6f-2m2r](https://github.com/nilsteampassnet/TeamPass/security/advisories/GHSA-988j-pf6f-2m2r)
- [VAmPI](https://github.com/erev0s/VAmPI) e [Vulhub, samba/CVE-2017-7494](https://github.com/vulhub/vulhub/tree/master/samba/CVE-2017-7494)
- [MITRE ATT&CK](https://attack.mitre.org/)
- Bibliografia completa da pesquisa: [`docs/referencias.md`](docs/referencias.md)

## Licença

© 2026 Fernando Bortotti.

| Conteúdo | Licença |
|---|---|
| Código: `lab.sh`, os `provision.sh`, os scripts Python, os Dockerfiles próprios, o `docker-compose.yml` e o conteúdo do Caldera (abilities, adversary, fact source e payloads) | [MIT](LICENSE) |
| Textos: os READMEs e os documentos em Markdown (`docs/`, `labs/*/docs/` e `labs/freeBSD-redteam/artex/`) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.pt-br) |
| Slides: `apresentacao.pdf` | [CC BY-NC-ND 4.0](https://creativecommons.org/licenses/by-nc-nd/4.0/deed.pt-br) |

Arquivos de terceiros mantêm a licença original:

- `labs/BSDCorps-empresa-vitima/docker/teampass/`: o `teampass-docker-start.sh` é o script oficial do [TeamPass](https://github.com/nilsteampassnet/TeamPass) e o `Dockerfile` deriva do oficial; © 2009-2025 Teampass.net, [GPL-3.0](labs/BSDCorps-empresa-vitima/docker/teampass/LICENSE-GPL-3.0).
- `labs/BSDCorps-empresa-vitima/docker/servidor-arquivos/smb.conf`: copiado do [Vulhub](https://github.com/vulhub/vulhub/tree/master/samba/CVE-2017-7494); © 2017-present phith0n, [MIT](labs/BSDCorps-empresa-vitima/docker/servidor-arquivos/LICENSE-vulhub).

Marcas e logotipos (como BSD TRUST e RedOps) e as capturas de tela de ferramentas de terceiros que aparecem nos slides pertencem aos respectivos donos e não estão cobertos por essas licenças.
