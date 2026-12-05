# Estação de alguém do suporte/TI. O achado aqui é a chave privada sem senha em
# ~carlos/.ssh/id_ed25519 (montada via docker-compose a partir de secrets/, gerada pelo
# provision.sh em cada instalação), que
# autentica no servidor-backup (T1552.004, Unsecured Credentials: Private Keys;
# T1021.004, Remote Services: SSH).
FROM debian:trixie-slim

RUN apt-get update && apt-get install -y --no-install-recommends openssh-server openssh-client sudo \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /run/sshd \
    && useradd -m -s /bin/bash carlos \
    && echo "carlos:mudar123" | chpasswd \
    && mkdir -p /home/carlos/.ssh \
    && chown -R carlos:carlos /home/carlos/.ssh \
    && chmod 700 /home/carlos/.ssh

EXPOSE 22
CMD ["/usr/sbin/sshd", "-D"]
