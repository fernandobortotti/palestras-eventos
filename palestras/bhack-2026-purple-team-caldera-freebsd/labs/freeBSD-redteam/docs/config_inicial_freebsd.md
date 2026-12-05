# Configuração inicial da VM FreeBSD (lab)

> **Diário da pesquisa**, publicado com edições mínimas (sem credenciais e sem caminhos pessoais). IPs e caminhos são os do lab original da palestra (FreeBSD em 192.168.122.215; BSDCorp em 192.168.150.43 e, depois, 192.168.122.43). No lab criado pelo `lab.sh`, o FreeBSD é 192.168.77.10 e a BSDCorp é 192.168.77.20. Arquivos internos citados e não publicados ficaram como registro histórico.

Guia prático do primeiro acesso à imagem `FreeBSD-*-RELEASE-amd64-zfs.qcow2` usada neste projeto: teclado BR, habilitar SSH, criar usuário e autenticar por chave pública a partir do cliente Linux. Os passos de instalação do Caldera continuam em `config_freebsd.md` e `config_caldera.md`.

Contexto validado na VM do lab (2026-09-27): o `pf` vinha descarregado (`service pf status` → `pf.ko is not loaded`), então não houve regra de firewall a liberar para a porta 22 — bastou subir o `sshd`. Se no seu ambiente o `pf`/`ipfw` estiver ativo, será preciso permitir TCP/22 além dos passos abaixo.

## 1. Teclado brasileiro (console local)

No console da VM (não via SSH — no SSH o layout é o do cliente), como root:

```sh
kbdcontrol -l br.kbd
sysrc keymap="br.kbd"
```

Se `br.kbd` não existir na imagem:

```sh
ls /usr/share/vt/keymaps/ | grep -i br
```

Use o nome exato do arquivo encontrado. Alternativa interativa: `kbdmap`.

## 2. Habilitar e iniciar o SSH

São **dois** comandos distintos. O primeiro grava a variável no `/etc/rc.conf` (sobe no boot); o segundo inicia o daemon agora:

```sh
sysrc sshd_enable="YES"
service sshd start
```

Verificar:

```sh
service sshd status
sockstat -4 -l | grep 22
ifconfig
```

Anote o IP da interface (ex.: `vtnet0` / `em0`) para o cliente Linux.

### Erro comum

```text
sshd_enable=YES does not exist in /etc/rc.d ...
```

Isso acontece ao rodar `service sshd_enable=YES`. O `service(8)` procura um script em `/etc/rc.d` com esse nome literal. O nome do serviço é `sshd`; a variável `sshd_enable` só entra via `sysrc` (ou edição manual de `/etc/rc.conf`).

### Firewall

Sem `pf` carregado, a porta 22 não precisa ser “aberta” no guest. Confirme:

```sh
service pf status
```

Se `pf.ko is not loaded` (ou equivalente “não habilitado”), siga para a rede do hypervisor (NAT com port-forward, bridged, etc.). Só adicione regra `pass in proto tcp to port 22` se o `pf` estiver de fato em uso.

## 3. Criar usuário no FreeBSD

Como root (ajuste o nome conforme o lab):

```sh
pw useradd redteam -m -s /bin/sh -G wheel
passwd redteam
```

`-m` cria o home; `wheel` facilita `su`/`sudo` depois, se configurado. A senha serve para o primeiro login ou recuperação; o fluxo preferido do lab é chave SSH (próxima seção).

## 4. Chave SSH no cliente Linux

### Gerar chave (se ainda não existir uma dedicada)

Se `~/.ssh/id_ed25519` **já existir** (outros hosts/usuários), **não** sobrescreva — use outro arquivo:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_freebsd -C "freebsd-lab"
```

Se não houver chave padrão e quiser usar o caminho default:

```bash
ssh-keygen -t ed25519 -C "freebsd-lab"
```

### Instalar a chave pública no FreeBSD

Com senha ainda disponível:

```bash
ssh-copy-id -i ~/.ssh/id_ed25519_freebsd.pub redteam@IP_DA_VM
```

Manual (se `ssh-copy-id` não estiver disponível): no FreeBSD, como o usuário criado:

```sh
mkdir -p ~/.ssh
chmod 700 ~/.ssh
# cole a linha do .pub no authorized_keys
chmod 600 ~/.ssh/authorized_keys
```

### Facilitar no cliente (`~/.ssh/config`)

```
Host freebsd-lab
    HostName IP_DA_VM
    User redteam
    IdentityFile ~/.ssh/id_ed25519_freebsd
    IdentitiesOnly yes
```

`IdentitiesOnly yes` evita “Too many authentication failures” quando há várias chaves no mesmo Linux. Conectar com: `ssh freebsd-lab`.

## 5. (Opcional) Desligar login por senha

Só depois de confirmar login só com chave:

Em `/etc/ssh/sshd_config`:

```
PubkeyAuthentication yes
PasswordAuthentication no
PermitRootLogin no
```

```sh
service sshd restart
```

## Ordem sugerida no lab

1. Console: teclado BR (`keymap`).
2. Console: `sysrc sshd_enable="YES"` + `service sshd start`.
3. Console: usuário + senha temporária; anotar IP.
4. Cliente Linux: chave + `ssh-copy-id` / `authorized_keys`.
5. Testar `ssh` sem senha; só então endurecer `sshd_config` se desejado.
6. Seguir `config_freebsd.md` (pkg / Caldera).

## Referências

- [sshd(8) / rc.conf](https://docs.freebsd.org/en/books/handbook/config/#configtuning-rcng) — FreeBSD Handbook — `*_enable` via `/etc/rc.conf` e `sysrc(8)`.
- [Chapter 14. Security — OpenSSH](https://docs.freebsd.org/en/books/handbook/security/#openssh) — FreeBSD Handbook — OpenSSH no FreeBSD.
- [kbdcontrol(1)](https://man.freebsd.org/cgi/man.cgi?query=kbdcontrol) — mapas de teclado do console (`vt`).
- Continuação do lab: [config_freebsd.md](config_freebsd.md), [config_caldera.md](config_caldera.md).
