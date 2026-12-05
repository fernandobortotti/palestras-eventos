#!/usr/bin/env python3
"""Gera (ou atualiza) o conf/local.yml do Caldera para o lab.

Uso: gerar-local-yml.py <default.yml> <local.yml> <ip-do-caldera>

Por que existe: o rc.d do port security/caldera roda o server.py com --insecure, que força o
uso do conf/default.yml (usuários admin/admin, red/admin, blue/admin e api keys ADMIN123).
Sem essa flag o Caldera usa o conf/local.yml. Este script parte do default.yml e troca:
  - senhas dos usuários, api_key_red/blue, encryption_key e crypt_salt por valores aleatórios;
  - senhas dos contatos SSH-tunnel e FTP (no default são s4ndc4t! e caldera);
  - app.contact.http para o IP real do lab (é o endereço que os one-liners de deploy usam);
  - app.contact.websocket para 127.0.0.1:7012 (no FreeBSD, connect() em 0.0.0.0 dá
    ENETUNREACH e o servidor cai ao subir; ver docs/config_caldera_troubleshooting.md, bug 4).
Se o local.yml já existe, as credenciais são mantidas e só o IP/websocket são reaplicados.
Imprime as credenciais em formato CHAVE=valor.
"""
import os
import secrets
import sys

import yaml  # py-yaml já é dependência do próprio Caldera


def token(n=18):
    return secrets.token_urlsafe(n)


def main():
    default_path, local_path, lab_ip = sys.argv[1:4]
    if os.path.exists(local_path):
        with open(local_path, encoding="utf-8") as f:
            cfg = yaml.safe_load(f)
    else:
        with open(default_path, encoding="utf-8") as f:
            cfg = yaml.safe_load(f)
        cfg["api_key_red"] = token(24)
        cfg["api_key_blue"] = token(24)
        cfg["encryption_key"] = token(24)
        cfg["crypt_salt"] = token(24)
        cfg["users"] = {"red": {"red": token(), "admin": token()}, "blue": {"blue": token()}}
        cfg["app.contact.tunnel.ssh.user_password"] = token()
        cfg["app.contact.ftp.pword"] = token()
    cfg["host"] = "0.0.0.0"
    cfg["app.contact.http"] = f"http://{lab_ip}:8888"
    cfg["app.contact.websocket"] = "127.0.0.1:7012"

    fd = os.open(local_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        yaml.safe_dump(cfg, f, default_flow_style=False, sort_keys=False)

    users = cfg["users"]
    print(f"CALDERA_URL=http://{lab_ip}:8888")
    print(f"CALDERA_RED_USER=red")
    print(f"CALDERA_RED_PASSWORD={users['red']['red']}")
    print(f"CALDERA_ADMIN_USER=admin")
    print(f"CALDERA_ADMIN_PASSWORD={users['red']['admin']}")
    print(f"CALDERA_BLUE_USER=blue")
    print(f"CALDERA_BLUE_PASSWORD={users['blue']['blue']}")
    print(f"CALDERA_API_KEY_RED={cfg['api_key_red']}")
    print(f"CALDERA_API_KEY_BLUE={cfg['api_key_blue']}")


if __name__ == "__main__":
    main()
