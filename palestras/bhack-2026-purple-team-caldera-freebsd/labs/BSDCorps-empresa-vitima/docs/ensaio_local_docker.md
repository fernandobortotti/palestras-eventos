# Ensaio local do docker-compose (host de desenvolvimento, 27/09/2026)

> **Diário da pesquisa**, publicado com edições mínimas (sem credenciais e sem caminhos pessoais). IPs e caminhos são os do lab original da palestra (FreeBSD em 192.168.122.215; BSDCorp em 192.168.150.43 e, depois, 192.168.122.43). No lab criado pelo `lab.sh`, o FreeBSD é 192.168.77.10 e a BSDCorp é 192.168.77.20. Arquivos internos citados e não publicados ficaram como registro histórico.

> **Ressalva (19/10/2026):** este ensaio roda contra a arquitetura anterior, com o container `frontend` (removido e substituído pelo `teampass-web` — ver `readme.md`, "Atualização (19/10/2026)", e `caso-de-uso.md`, passo 2). Mantido como registro histórico; os achados sobre `internal: true`, alcançabilidade `net_interna` e DNS/build seguem válidos (não dependem do container específico), mas a parte específica do `frontend`/RCE está obsoleta.

Antes mesmo de a VM da BSDCorp existir, rodei a stack inteira de `docker/` no host onde este projeto é editado (não na VM final — só para validar que o desenho da rede e dos containers funciona de verdade, com `docker compose build`, `up`, e uma bateria de testes reais). Isso não substitui testar na VM real (falta a segmentação a nível de libvirt entre FreeBSD e a rede da BSDCorp, o encaminhamento de porta no host, e o exploit de verdade do CVE-2017-7494), mas já elimina uma boa parte do risco de a topologia estar errada.

## Bug real encontrado e corrigido: usuário `backup` colide com conta de sistema do Debian

`docker compose build` falhou em `servidor-backup` com `useradd: user 'backup' already exists` (exit code 9). Causa: o Debian já reserva o nome `backup` para uma conta de sistema padrão (uid 34, parte do pacote `base-passwd`, presente em qualquer instalação Debian desde sempre) — meu Dockerfile tentava criar um usuário com o mesmo nome. Corrigido renomeando para `backupadm` em `servidor-backup/Dockerfile` e no volume correspondente de `docker-compose.yml`. Depois da correção, as 4 imagens customizadas (`frontend`, `workstation-financeiro`, `workstation-ti`, `servidor-backup`) buildaram sem erro.

## Achado real sobre `internal: true` do Docker

A rede `net_interna` usa `internal: true`, que eu tinha documentado (em `readme.md`) como garantindo isolamento — isso precisa de uma correção de precisão:

- **Confirmado:** containers em `net_interna` **não têm rota de saída para a internet** — tentei `apt-get update` de dentro de `workstation-financeiro` e falhou com "Temporary failure resolving 'deb.debian.org'". `internal: true` funciona exatamente como documentado pela Docker para isso.
- **Não confirmado como eu tinha assumido:** `internal: true` **não impede o próprio host Docker** de alcançar containers dessa rede diretamente pelo IP do bridge — testei `bash -c 'cat < /dev/null > /dev/tcp/10.10.42.4/22'` direto do host contra o IP de `workstation-financeiro` na rede interna, e conectou. `internal: true` só remove a rota/NAT de saída da rede para fora, não isola a rede do próprio host que a criou.

Isso **não invalida** a arquitetura de isolamento do FreeBSD — no desenho real, o FreeBSD nunca é o host Docker; ele fica numa VM/rede libvirt totalmente separada, alcançando só o que for liberado por um encaminhamento de porta no host físico. Mas era uma afirmação imprecisa no `readme.md` (dizia que `internal: true` "deveria garantir" isolamento total, sem essa ressalva) — corrigida.

## O que já foi validado de ponta a ponta (local, fora da VM final)

1. **Host → `frontend:8080`**: `HTTP 200` — a porta publicada funciona.
2. **Host → `vampi` ou qualquer máquina interna diretamente**: `docker port vampi` e `docker port workstation-financeiro` não retornam nada — nenhuma porta publicada, como projetado (apesar da ressalva acima sobre acesso direto por IP a partir do próprio host Docker).
3. **De dentro do `frontend` → `vampi:5000`**: `status 200` — o container dual-homed alcança a API na `net_dmz`.
4. **De dentro do `frontend` → `workstation-financeiro` (porta 22, `net_interna`)**: conectou — confirma que o container do site serve de ponte entre as duas redes, como o cenário de ataque pressupõe.
5. **`workstation-ti` → `servidor-backup` via a chave privada montada**: `ssh -i /home/carlos/.ssh/id_ed25519 backupadm@servidor-backup` autenticou sem senha, e `sudo whoami` devolveu `root` — a relação de confiança do "servidor de backup" funciona como desenhado. A permissão do arquivo montado (`-rw------- carlos carlos`) ficou correta porque o UID do usuário `carlos` no container (1000, padrão do Debian para o primeiro usuário criado) coincide com o UID do usuário do host que fez o bind mount — **isso precisa ser reconferido na VM final**, onde o usuário `sysadmin` do preseed também deve ficar com uid 1000 (primeiro usuário criado), mas não é uma garantia formal do Docker, é uma coincidência de numeração que já aconteceu duas vezes (aqui e no host de desenvolvimento) mas não deveria ser tratada como fato até testar na VM real.
6. **`servidor-arquivos` (Samba real, `vulhub/samba:4.6.3`) → acesso anônimo (guest) ao compartilhamento `myshare`**: `smbclient -L //<ip> -N` lista o share; `smbclient //<ip>/myshare -N -c 'get backup_db.conf ...'` baixa o arquivo sem autenticação — o recipe do Vulhub se comporta como esperado restrito à `net_interna` (sem as portas 445/6699 publicadas ao host, diferente do recipe original standalone).
7. **Credencial do arquivo vazado bate com o banco de verdade**: o `backup_db.conf` baixado via Samba contém `db_password=Tr0car_D3p0is_2026!`, e uma query direta em `banco-de-dados` (`SELECT * FROM clientes`) confirma que é exatamente a senha de root configurada e que a tabela `clientes` com os 3 registros fictícios existe. A cadeia "achar a credencial no compartilhamento → usar no banco" funciona de fato, não só em teoria.

## O que continua sem testar

- Segmentação real a nível de libvirt entre a VM do FreeBSD e a rede da BSDCorp (esse ensaio rodou tudo no mesmo host, sem VMs separadas).
- O encaminhamento de porta (`iptables`/`nft` DNAT) do host físico para o `frontend`.
- O exploit de verdade do CVE-2017-7494 (só testei o acesso anônimo de leitura/escrita no compartilhamento, não a exploração via `is_known_pipename` do Metasploit para RCE).
- O preseed do Debian (a VM da BSDCorp ainda não existe — ISO ainda sendo baixada no momento em que este ensaio foi feito).
- A vulnerabilidade específica do `frontend` que dá RCE nele (marcada `TODO`, pendente de `caso-de-uso.md`).

## Referências

- Evidência: comandos e saídas reais deste ensaio, capturados no host de desenvolvimento em 2026-09-27 — teste próprio (ver `referencias.md`).
- [Docker networking overview — internal networks](https://docs.docker.com/engine/network/) — documentação oficial — usada para corrigir a afirmação sobre o alcance de `internal: true`.
