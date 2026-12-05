# O que apareceu ao automatizar o lab

Transformar o lab da palestra no `lab.sh` (dezembro de 2026) expôs problemas que não aparecem quando tudo é feito à mão, numa VM que já existe. Todos foram observados numa execução real, do zero, a partir das imagens oficiais; cada um tem a correção aplicada no repositório.

## Nas VMs

1. **`virt-install --cloud-init` desliga a VM no primeiro reboot.** Essa opção cria a VM numa "fase de instalação" com `on_reboot=destroy`. A imagem `FreeBSD-15.1-RELEASE-amd64-BASIC-CLOUDINIT-zfs` vem com `firstboot_pkg_upgrade_enable=YES` no `rc.conf`: no primeiro boot ela atualiza o sistema base pelo pkgbase (163 pacotes, até `15.1-RELEASE-p8`) e reinicia. Resultado: VM desligada no meio do caminho. Correção: o `lab.sh` gera o ISO `cidata` (NoCloud) e o anexa como CD-ROM comum, sem fase de instalação.
2. **A imagem cloud do Debian 13 entra em loop de boot sem dispositivo de vídeo.** Com `--graphics none`, o GRUB carrega o kernel e a máquina reseta em seguida (36 boots em 25 segundos). O modo de CPU não importa (testado `host-passthrough` e `host-model`); com um dispositivo de vídeo ela boota normalmente. Correção: VNC escutando só em `127.0.0.1`.
3. **O resto da imagem do FreeBSD ajudou:** `growfs_enable=YES` (o pool cresce sozinho para o tamanho do disco, então o bug 1 do diário some se o disco for criado grande), `sshd_enable=YES`, e o `nuageinit` não cria o usuário padrão `freebsd`/`freebsd` quando a lista `users` não inclui `default`.
4. **`virsh` imprime linhas em branco** na saída de `vol-upload` e `vol-path`, o que contaminava o caminho capturado do volume.

## No conteúdo do Caldera

5. **Os arquivos de ability versionados não eram os que rodaram.** As abilities da operação foram criadas pela API, dentro da VM; as cópias no repositório da pesquisa tinham YAML inválido em 4 arquivos (`name: Remote Services: SSH`, com dois-pontos sem aspas, que o PyYAML recusa) e comando multilinha em 2 (o Caldera junta as linhas sem separador antes de executar). O adversary e o fact source existiam só na VM. Tudo foi corrigido e versionado em `labs/freeBSD-redteam/caldera/`.
6. **IPs dos containers dependiam da ordem de subida.** As abilities apontam para `172.19.0.x`; o `docker-compose.yml` agora fixa sub-redes e IPs.

## No TeamPass

7. **O instalador dá para automatizar.** O wizard da 3.1.4.30 é uma sequência de POSTs sem sessão nem CSRF (`install/install-steps/run.step{1,3,4,5,6}.php`), com o estado guardado numa tabela `_install` do banco. O `provision.sh` da BSDCorp faz os mesmos POSTs, na mesma ordem.

## No pacote do Caldera

8. **A revisão `caldera-5.3.0_33` do port mudou em relação a novembro**: árvore instalada como `root:wheel`, binários prontos dos agentes sem a versão FreeBSD, API v2 quebrada pelo `aiohttp-security 0.5` e um travamento da sessão SSH ao iniciar o serviço. Detalhes e correções nas seções 11 a 13 de [`config_caldera_troubleshooting.md`](../labs/freeBSD-redteam/docs/config_caldera_troubleshooting.md).
