# Derivado do Dockerfile oficial do TeamPass (© 2009-2025 Teampass.net), sob a licença GPL-3.0
# (texto em LICENSE-GPL-3.0, neste diretório); as modificações deste lab (2026) estão descritas abaixo.
#
# Container dual-homed (net_dmz + net_interna), o ponto de pivô da operação. Build baseado
# no Dockerfile oficial do próprio projeto TeamPass (richarvey/nginx-php-fpm + clone do repo
# via teampass-docker-start.sh), fixando deliberadamente GIT_TAG=3.1.4.30 — versao afetada
# pela GHSA-988j-pf6f-2m2r: RCE NAO AUTENTICADO (CVSS 9.8) por bypass de controle de acesso
# pre-auth + upload irrestrito. Anexar "?index.php" engana userAccessPage()/checkSession(),
# liberando as queries administrativas (save_option_change) para apontar path_to_files_folder
# a um diretorio servido pela web e ligar upload_all_extensions_file; dai um .php enviado a
# sources/upload.files.php executa pelo php-fpm (imagem nginx + php-fpm, location ~ \.php$).
# Nao precisa de login. Afeta >= 3.0.10, <= 3.2.3.0; corrigido na 3.2.3.1; sem CVE. Ver
# caso-de-uso.md, passo 2. (Correcao 07/11/2026: antes este comentario citava a
# GHSA-wwxq-c766-v93w / um path traversal autenticado corrigido na 3.1.5.24 — advisorio
# errado.) openssh-client/curl instalados de proposito: ferramentas de pivo pos-RCE, mesmo
# raciocinio do antigo container frontend que este substitui.
# Fixado na 3.1.6: em dez/2026 a tag "latest" aponta para o mesmo digest
# (sha256:fdaa086c8261..., publicado em 2023-06-10), então nada muda em relação ao lab da
# palestra, mas o build deixa de depender de uma tag móvel.
FROM richarvey/nginx-php-fpm:3.1.6

ARG VOL=/var/www/html
ENV VOL=${VOL}
VOLUME ${VOL}
ENV WEBROOT=${VOL}

RUN apk add --no-cache gnu-libiconv libldap gmp openssh-client curl
ENV LD_PRELOAD=/usr/lib/preloadable_libiconv.so

RUN /usr/local/bin/docker-php-ext-configure bcmath && \
    /usr/local/bin/docker-php-ext-install bcmath && \
    apk add --no-cache --virtual .docker-php-dependencies openldap-dev gmp-dev && \
    /usr/local/bin/docker-php-ext-configure ldap && \
    /usr/local/bin/docker-php-ext-install ldap gmp && \
    apk del .docker-php-dependencies && \
    echo "max_execution_time = 120" >> /usr/local/etc/php/conf.d/docker-vars.ini

# Fix 'Error when trying to read crontab' (mesmos ajustes do Dockerfile oficial)
RUN apk add --no-cache --update busybox-suid && \
    echo '* * * * * php /var/www/html/sources/scheduler.php #Teampass scheduler' > /var/spool/cron/crontabs/nginx

COPY teampass-docker-start.sh /teampass-docker-start.sh
RUN chmod +x /teampass-docker-start.sh

ENV REPO_URL=https://github.com/nilsteampassnet/TeamPass.git
ENV GIT_TAG=3.1.4.30

RUN mkdir -pv /etc/supervisor/conf.d && \
    printf '[program:crond]\ncommand=/usr/sbin/crond -f -L /dev/stdout\nautostart=true\nautorestart=true\npriority=15\nuser=root\nstdout_events_enabled=true\nstderr_events_enabled=true\nstdout_logfile=/dev/stdout\nstdout_logfile_maxbytes=0\nstderr_logfile=/dev/stderr\nstderr_logfile_maxbytes=0\nstopsignal=QUIT\n' > /etc/supervisor/conf.d/crond.conf

ENTRYPOINT ["/bin/sh"]
CMD ["/teampass-docker-start.sh"]
