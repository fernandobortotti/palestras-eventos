# O pivo central: por "precisar fazer backup de tudo", aceita a chave publica de
# secrets/backup_id_ed25519.pub (montada via docker-compose) para o usuario "backupadm",
# que tem sudo sem senha. E o padrao real mais comum de confianca implicita que vira
# desastre em incidente de verdade — quem chega aqui, chega em qualquer lugar da rede
# net_interna.
#
# NOTA: o nome de usuario NAO pode ser "backup" — o Debian ja reserva esse nome para
# uma conta de sistema padrao (uid 34, parte do base-passwd), e o "useradd" falha com
# "already exists" se tentarmos reusa-lo. Erro real encontrado ao testar este Dockerfile
# com "docker compose build" em 27/09/2026, antes de existir qualquer VM — corrigido
# trocando para "backupadm".
FROM debian:trixie-slim

RUN apt-get update && apt-get install -y --no-install-recommends openssh-server sudo openssh-client \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /run/sshd \
    && useradd -m -s /bin/bash backupadm \
    && mkdir -p /home/backupadm/.ssh \
    && chown backupadm:backupadm /home/backupadm/.ssh \
    && chmod 700 /home/backupadm/.ssh \
    && echo "backupadm ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/backupadm \
    && chmod 440 /etc/sudoers.d/backupadm

EXPOSE 22
CMD ["/usr/sbin/sshd", "-D"]
