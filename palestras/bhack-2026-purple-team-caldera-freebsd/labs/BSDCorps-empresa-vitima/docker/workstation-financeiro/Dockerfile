# Estação do funcionário do financeiro. Único ponto de entrada real na rede net_interna
# a partir do container do frontend/pivô: a senha do usuário "ana" abaixo e a MESMA senha
# extraída de verdade da VAmPI via GET /users/v1/_debug (Excessive Data Exposure,
# OWASP API3:2019, sem autenticação) — o endpoint devolve todos os usuários com senha em
# texto puro, incluindo o admin ("admin"/"pass1"). "pass1" foi confirmada rodando o
# exploit de fato contra o container vampi em 27/09/2026 (ver caso-de-uso.md) — ana
# reaproveitou a mesma senha do seu acesso web para o SSH da estação, um erro real e
# comum (T1078, Valid Accounts).
FROM debian:trixie-slim

RUN apt-get update && apt-get install -y --no-install-recommends openssh-server sudo \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /run/sshd \
    && useradd -m -s /bin/bash ana \
    && echo "ana:pass1" | chpasswd

EXPOSE 22
CMD ["/usr/sbin/sshd", "-D"]
