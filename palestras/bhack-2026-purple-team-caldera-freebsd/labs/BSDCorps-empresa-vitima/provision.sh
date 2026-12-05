#!/usr/bin/env bash
# provision.sh — prepara o host Docker da BSDCorp (Debian 13).
#
# Roda como root DENTRO da VM da BSDCorp. O ../../lab.sh copia este diretório para a VM
# e chama:  sudo bash provision.sh <ip-da-vm>
# Pode ser executado de novo: cada etapa verifica o que já existe antes de agir.
#
# Etapas: Docker CE -> stack em /opt/bsdcorp -> chave SSH do cenário -> docker compose up
#         -> instalação automática do TeamPass -> verificações.
set -Eeuo pipefail

CORP_IP="${1:?uso: provision.sh <ip-da-vm>}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST=/opt/bsdcorp
CRED=/root/bsdlab-credenciais.txt
TP=http://127.0.0.1:8081
# Senha do banco do TeamPass: a mesma do docker-compose.yml (MYSQL_PASSWORD do teampass-db).
TP_DB_PW='S3nh4_C0fr3_2026!'

log()  { printf '\n==> %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf '\nERRO: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "rode como root (sudo bash provision.sh $CORP_IP)"
export DEBIAN_FRONTEND=noninteractive

# Senha aleatória com maiúscula, minúscula e dígito (o instalador do TeamPass exige as três
# classes e recusa senhas que contenham "admin", o nome ou partes do e-mail do admin).
gen_pw() {
    python3 - <<'EOF'
import re, secrets, string
alfabeto = string.ascii_letters + string.digits
while True:
    pw = "".join(secrets.choice(alfabeto) for _ in range(20))
    if (re.search("[A-Z]", pw) and re.search("[a-z]", pw) and re.search("[0-9]", pw)
            and not re.search("admin|equipe|seguranca|bsdcorp", pw, re.I)):
        print(pw)
        break
EOF
}

# ---------------------------------------------------------------------------------------
log "1/6 Docker CE (repositório oficial: https://docs.docker.com/engine/install/debian/)"
if ! command -v docker >/dev/null 2>&1; then
    apt-get update -q
    apt-get install -y -q ca-certificates curl
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    cat > /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: $(. /etc/os-release && echo "$VERSION_CODENAME")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF
    apt-get update -q
    apt-get install -y -q docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
else
    info "Docker já instalado: $(docker --version)"
fi
systemctl enable --now docker >/dev/null
command -v python3 >/dev/null 2>&1 || apt-get install -y -q python3

# ---------------------------------------------------------------------------------------
log "2/6 Copiando a stack para $DEST"
mkdir -p "$DEST"
cp -a "$HERE/docker" "$DEST/"
cp -a "$HERE/provision.sh" "$DEST/"

# ---------------------------------------------------------------------------------------
log "3/6 Segredo do cenário: par de chaves da confiança workstation-ti -> servidor-backup"
# A chave privada é o vetor da etapa T1552.004 (fica sem passphrase de propósito). Ela é
# gerada aqui, em cada instalação, em vez de vir versionada no repositório.
S="$DEST/docker/secrets"
if [ ! -s "$S/backup_id_ed25519" ]; then
    ssh-keygen -q -t ed25519 -N '' -C backup-trust-bsdcorp -f "$S/backup_id_ed25519"
    info "chave nova gerada"
else
    info "chave já existe, mantida"
fi
# uid 1000 = "carlos" no workstation-ti e "backupadm" no servidor-backup (primeiro useradd
# das imagens debian:trixie-slim). O ssh recusa chave privada que não seja do usuário com 0600.
chown 1000:1000 "$S/backup_id_ed25519" "$S/backup_id_ed25519.pub"
chmod 600 "$S/backup_id_ed25519"
chmod 644 "$S/backup_id_ed25519.pub"

# ---------------------------------------------------------------------------------------
log "4/6 Build e subida da stack (docker compose up -d --build)"
cd "$DEST/docker"
docker compose pull -q --ignore-buildable
docker compose build -q
docker compose up -d
docker compose ps --format 'table {{.Name}}\t{{.Status}}'

# ---------------------------------------------------------------------------------------
log "5/6 TeamPass: instalação automática (o mesmo fluxo do wizard, via HTTP)"
# O container clona o TeamPass na tag 3.1.4.30 no primeiro start (teampass-docker-start.sh).
settings_ok() { docker exec teampass-web test -f /var/www/html/includes/config/settings.php; }

info "aguardando o clone do TeamPass e o php-fpm responderem..."
ready=0
for _ in $(seq 1 120); do
    if settings_ok; then ready=1; break; fi
    code=$(curl -s -o /dev/null -w '%{http_code}' "$TP/install/install.php" || true)
    if [ "$code" = 200 ]; then ready=1; break; fi
    sleep 5
done
[ "$ready" = 1 ] || die "TeamPass não respondeu em 10 min (veja: docker logs teampass-web)"

if settings_ok; then
    info "TeamPass já instalado, etapa pulada"
    TP_ADMIN_PW=$(sed -n 's/^TEAMPASS_ADMIN_PASSWORD=//p' "$CRED" 2>/dev/null || true)
    [ -n "$TP_ADMIN_PW" ] || TP_ADMIN_PW="(desconhecida: definida numa instalação anterior)"
else
    TP_ADMIN_PW=$(gen_pw)
    DB=(--data-urlencode dbHost=teampass-db --data-urlencode dbName=teampass
        --data-urlencode dbLogin=teampass --data-urlencode "dbPw=$TP_DB_PW"
        --data-urlencode dbPort=3306 --data-urlencode tablePrefix=teampass_)

    # step <n> <descrição> [opcional] -- args do curl
    step() {
        local n=$1 desc=$2 optional=$3; shift 4
        local out
        out=$(curl -sS -X POST "$TP/install/install-steps/run.step$n.php" "$@") \
            || die "instalador do TeamPass: falha HTTP no passo $n ($desc)"
        if python3 -c 'import sys,json; d=json.loads(sys.stdin.read().strip()); sys.exit(0 if d.get("success") else 1)' <<<"$out"; then
            return 0
        fi
        if [ "$optional" = opcional ]; then
            info "aviso: passo opcional '$desc' falhou: $out"
            return 0
        fi
        die "instalador do TeamPass, passo $n ($desc): $out"
    }

    step 1 "caminhos" obrigatorio -- --data-urlencode absolutePath=/var/www/html \
        --data-urlencode "urlPath=http://$CORP_IP:8081" --data-urlencode securePath=/var/www/html/sk
    step 3 "banco de dados" obrigatorio -- --data-urlencode teampassAbsolutePath=/var/www/html/ \
        --data-urlencode "teampassUrl=http://$CORP_IP:8081/" \
        --data-urlencode teampassSecurePath=/var/www/html/sk/ "${DB[@]}"
    step 4 "conta admin" obrigatorio -- --data-urlencode "adminPassword=$TP_ADMIN_PW" \
        --data-urlencode adminEmail=seguranca@bsdcorp.test --data-urlencode adminName=Equipe \
        --data-urlencode adminLastname=Seguranca "${DB[@]}"
    # Mesma lista (e ordem) de tabelas do install-steps/install.js da tag 3.1.4.30.
    for a in utf8 api automatic_del cache cache_tree categories categories_folders \
        categories_items defuse_passwords emails export files items items_change \
        items_edition items_otp kb kb_categories kb_items ldap_groups_roles languages \
        log_items log_system misc nested_tree notification otv background_tasks \
        background_subtasks background_tasks_logs restriction_to_roles rights roles_title \
        roles_values sharekeys_fields sharekeys_files sharekeys_items sharekeys_logs \
        sharekeys_suggestions suggestion tags templates tokens users auth_failures \
        items_importations; do
        step 5 "tabela $a" obrigatorio -- --data-urlencode "action=$a" "${DB[@]}"
    done
    for a in secureFile chmod settingsFile csrf; do
        step 6 "$a" obrigatorio -- --data-urlencode "action=$a" "${DB[@]}"
    done
    step 6 cronJob opcional -- --data-urlencode action=cronJob "${DB[@]}"
    step 6 cleanInstall obrigatorio -- --data-urlencode action=cleanInstall "${DB[@]}"

    # Reiniciar faz o script de start da imagem apagar a pasta install/ (comportamento oficial).
    docker restart teampass-web >/dev/null
    info "TeamPass instalado; conta admin criada"
fi

# ---------------------------------------------------------------------------------------
log "6/6 Verificações"
fail=0
check_http() {  # nome url
    local code
    for _ in $(seq 1 30); do
        code=$(curl -s -o /dev/null -w '%{http_code}' "$2" || true)
        case "$code" in 200|302) info "ok   $1 ($2 -> HTTP $code)"; return 0 ;; esac
        sleep 2
    done
    info "FALHA $1 ($2 -> HTTP $code)"; fail=1
}
check_http "TeamPass" "$TP/index.php"
check_http "VAmPI" "http://127.0.0.1:5000/"
curl -s -o /dev/null "http://127.0.0.1:5000/createdb" || true   # popula a base da VAmPI

# Do pivô, a rede interna tem que responder. Mesmo teste da ability de descoberta: o nc do
# busybox (Alpine) não tem -z, então conecta com stdin vazio.
for hp in 172.19.0.2:22 172.19.0.3:445 172.19.0.4:22 172.19.0.5:22 172.19.0.6:3306; do
    if docker exec teampass-web sh -c "nc -w 3 ${hp%:*} ${hp#*:} </dev/null >/dev/null 2>&1"; then
        info "ok   pivô alcança $hp"
    else
        info "FALHA pivô não alcança $hp"; fail=1
    fi
done
docker exec teampass-web sh -c 'command -v python3 >/dev/null' \
    && info "ok   python3 presente no pivô (usado pelos payloads .pyz)" \
    || { info "FALHA python3 ausente no pivô"; fail=1; }

umask 077
cat > "$CRED" <<EOF
# BSDCorp — credenciais geradas nesta instalação (lab, não reutilize em lugar nenhum)
TEAMPASS_URL=http://$CORP_IP:8081
TEAMPASS_ADMIN_USER=admin
TEAMPASS_ADMIN_PASSWORD=$TP_ADMIN_PW
VAMPI_URL=http://$CORP_IP:5000
EOF
[ "$fail" = 0 ] || die "verificações falharam (detalhes acima)"
log "BSDCorp pronta."
