#!/bin/sh
# provision.sh — prepara a VM FreeBSD de red team: MITRE Caldera 5.3.0 (pkg security/caldera),
# com as correções que a pesquisa encontrou, e a cadeia de ataque da BSDCorp já carregada.
#
# Roda como root DENTRO da VM FreeBSD. O ../../lab.sh copia este diretório para a VM e chama:
#   sudo sh provision.sh <ip-da-vm>
# Pode ser executado de novo: cada etapa verifica o que já existe antes de agir.
#
# Cada correção aponta para o bug correspondente em docs/config_caldera_troubleshooting.md.
set -eu
export PATH=/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin
export ASSUME_ALWAYS_YES=yes

LAB_IP="${1:?uso: provision.sh <ip-da-vm>}"
HERE=$(cd "$(dirname "$0")" && pwd)
WWW=/usr/local/www/caldera
CRED=/root/bsdlab-credenciais.txt
ARSENAL="${LAB_ARSENAL:-basico}"

log()  { printf '\n==> %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf '\nERRO: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "rode como root (sudo sh provision.sh $LAB_IP)"

# -----------------------------------------------------------------------------------------
log "1/10 Disco: o pool ZFS precisa ocupar o disco inteiro (bug 1)"
# As imagens oficiais rodam growfs(8) no primeiro boot e o lab.sh já cria o disco grande.
# Isto é a rede de segurança: com o disco de fábrica (~6 GB) o pkg install do Caldera falha.
size=$(zpool list -Hp -o size zroot)
if [ "$size" -lt 15000000000 ]; then
    info "zroot com $size bytes; tentando crescer (growfs)"
    service growfs onestart || true
    size=$(zpool list -Hp -o size zroot)
fi
[ "$size" -ge 15000000000 ] || die "zroot com menos de 15 GB; aumente o disco da VM (LAB_FREEBSD_DISK)"
info "zroot: $(zpool list -H -o size,free zroot | awk '{print $1" total, "$2" livres"}')"

# -----------------------------------------------------------------------------------------
log "2/10 Pacotes: Caldera e a dependência que o port esquece (bug 3: py-rich)"
pkg update -q
PYV=$(pkg rquery '%dn' caldera | grep -Eo '^py3[0-9]+' | head -n1)
[ -n "$PYV" ] || die "pacote caldera não encontrado no repositório do pkg"
info "o Caldera usa o Python ${PYV#py}"
pkg install -q caldera git curl nmap "${PYV}-rich"
info "$(pkg query '%n %v' caldera)"
if [ "$ARSENAL" = completo ]; then
    info "arsenal completo (pode demorar): hydra, john, hashcat, sqlmap, metasploit, impacket, trivy"
    for o in security/hydra security/john security/hashcat security/sqlmap security/metasploit \
             net/py-impacket security/trivy; do
        pkg install -q "$o" || info "aviso: $o não instalado"
    done
fi

# -----------------------------------------------------------------------------------------
log "3/10 Go: o port instala goXYZ, mas os scripts do Caldera chamam 'go' (bug 2)"
if [ ! -e /usr/local/bin/go ]; then
    GOV=$(pkg query '%dn' caldera | grep -E '^go1[0-9]+$' | sort -V | tail -n1)
    [ -n "$GOV" ] && [ -x "/usr/local/bin/$GOV" ] || die "não achei o Go instalado pelo Caldera"
    ln -s "$GOV" /usr/local/bin/go
fi
info "$(/usr/local/bin/go version)"

# -----------------------------------------------------------------------------------------
log "4/10 Permissões: a árvore do Caldera para o usuário do serviço (bugs 8.3, 8.4 e 11)"
# O serviço roda como "caldera", mas o pacote instala diretórios como root:wheel. Em data/ isso
# esvazia a saída das abilities e dá HTTP 500 ao salvar adversaries (bugs 8.3 e 8.4). No pacote
# 5.3.0_33 (dez/2026) a árvore inteira veio root:wheel: falham também o clone do Atomic Red
# Team, o fieldmanual e a compilação dos agentes. Volta ao estado do lab da palestra:
# 0750 caldera:caldera (nem o usuário redteam lê conf/, data/ ou plugins/).
chown -R caldera:caldera "$WWW"
chmod 750 "$WWW"

# -----------------------------------------------------------------------------------------
log "5/10 Agentes Sandcat e Manx compilados no próprio FreeBSD (pkg-message do port)"
# O pacote traz binários prontos só para Windows, Linux e macOS; os scripts do próprio plugin
# compilam também o agente FreeBSD (e o darwin-arm64).
install -d -o caldera -g caldera /tmp/caldera /tmp/caldera/.cache /tmp/caldera/.vendor
build_agents() {  # plugin script
    su -m caldera -c "cd $WWW/plugins/$1 && env -i PATH=/usr/local/bin:/usr/bin:/bin \
        HOME=/tmp/caldera GOCACHE=/tmp/caldera/.cache GOMODCACHE=/tmp/caldera/.vendor sh ./$2"
}
[ -s "$WWW/plugins/sandcat/payloads/sandcat.go-freebsd" ] || build_agents sandcat update-agents.sh
[ -s "$WWW/plugins/manx/payloads/manx.go-freebsd" ] || build_agents manx update-shells.sh
[ -s "$WWW/plugins/sandcat/payloads/sandcat.go-linux" ] || die "o Sandcat para Linux não existe"
[ -s "$WWW/plugins/sandcat/payloads/sandcat.go-freebsd" ] || info "aviso: Sandcat FreeBSD não compilou"
count() { n=0; for f in "$@"; do [ -e "$f" ] && n=$((n + 1)); done; echo "$n"; }
info "$(count "$WWW"/plugins/sandcat/payloads/sandcat.go-*) binários do Sandcat, \
$(count "$WWW"/plugins/manx/payloads/manx.go-*) do Manx"

# -----------------------------------------------------------------------------------------
log "6/10 Correções de código: Debrief (bug 10) e aiohttp-security 0.5 (bug 12)"
GJ="$WWW/plugins/debrief/static/js/graph.js"
if [ -f "$GJ" ] && grep -q "getElementById('#unknown-img')" "$GJ"; then
    sed -i '' "s/getElementById('#unknown-img')/getElementById('unknown-img')/" "$GJ"
    info "graph.js corrigido (grafo preto com fact traits fora do vocabulário padrão)"
fi
# O aiohttp-security 0.5 guarda a política de identidade sob um web.AppKey, não mais sob a
# chave de texto que o Caldera 5.3.0 procura: todo endpoint que checa permissão devolve 500.
AS="$WWW/app/service/auth_svc.py"
if grep -q "config_dict.get('aiohttp_security_identity_policy')" "$AS"; then
    sed -i '' "s/config_dict.get('aiohttp_security_identity_policy')/config_dict.get(aiohttp_security_api.IDENTITY_KEY)/" "$AS"
    info "auth_svc.py corrigido (API v2 dava HTTP 500 com o aiohttp-security 0.5)"
fi

# -----------------------------------------------------------------------------------------
log "7/10 conf/local.yml: credenciais aleatórias, contato no IP do lab, websocket em loopback (bug 4)"
PYBIN=$(sed -n 's/^python_command="\(.*\)"$/\1/p' /usr/local/etc/rc.d/caldera)
[ -x "${PYBIN:-/nonexistent}" ] || PYBIN="/usr/local/bin/python$(echo "${PYV#py}" | sed 's/^3/3./')"
[ -x "$PYBIN" ] || die "não achei o Python do Caldera"
[ -s "$WWW/conf/local.yml" ] && novo="mantidas do local.yml existente" || novo="geradas agora"
( umask 077; "$PYBIN" "$HERE/caldera/gerar-local-yml.py" "$WWW/conf/default.yml" \
    "$WWW/conf/local.yml" "$LAB_IP" > /root/.bsdlab-caldera.env )
chown caldera:caldera "$WWW/conf/local.yml"
chmod 600 "$WWW/conf/local.yml"
info "senhas de red, admin e blue e api keys: $novo"

# -----------------------------------------------------------------------------------------
log "8/10 Conteúdo BSDCorp: 9 abilities, adversary, fact source e payloads"
for f in "$HERE"/caldera/abilities/*.yml; do
    tactic=$(awk '/^  tactic:/ {print $2; exit}' "$f")
    id=$(awk '/^- id:/ {print $3; exit}' "$f")
    [ -n "$tactic" ] && [ -n "$id" ] || die "ability malformada: $f"
    install -d -o caldera -g caldera -m 750 "$WWW/data/abilities/$tactic"
    install -o caldera -g caldera -m 640 "$f" "$WWW/data/abilities/$tactic/$id.yml"
done
for kind in adversaries sources; do
    for f in "$HERE"/caldera/$kind/*.yml; do
        id=$(awk '/^id:/ {print $2; exit}' "$f")
        install -o caldera -g caldera -m 640 "$f" "$WWW/data/$kind/$id.yml"
    done
done
"$PYBIN" "$HERE/caldera/payloads/build-payloads.py" "$HERE/caldera/payloads/fontes" "$WWW/data/payloads"
chown caldera:caldera "$WWW/data/payloads/mysqltool.pyz" "$WWW/data/payloads/smbtool.pyz"

# -----------------------------------------------------------------------------------------
log "9/10 Serviço: rc.d sem --insecure (passa a usar o conf/local.yml) e start"
sysrc -q caldera_enable=YES >/dev/null
sysrc -q caldera_flags="" >/dev/null
# Bug 13: stdin/stdout/stderr redirecionados: o daemon(8) do rc.d herda os descritores de quem chama
# e, numa sessão SSH, seguraria o canal aberto para sempre (o ssh nunca retornaria).
if [ -f /var/run/caldera.pid ]; then
    service caldera restart </dev/null >/dev/null 2>&1
else
    service caldera start </dev/null >/dev/null 2>&1
fi
info "aguardando o Caldera subir (no primeiro start o plugin atomic clona o Atomic Red Team)..."
i=0
until curl -fsS -o /dev/null -m 5 "http://127.0.0.1:8888/" 2>/dev/null; do
    i=$((i + 1))
    [ "$i" -le 180 ] || die "o Caldera não respondeu em 15 min; veja /var/log/caldera.log"
    sleep 5
done
RED_KEY=$(sed -n 's/^CALDERA_API_KEY_RED=//p' /root/.bsdlab-caldera.env)
api() { curl -fsS -m 20 -H "KEY: $RED_KEY" "http://127.0.0.1:8888/api/v2/$1"; }
i=0
until api "adversaries/5f3d8a2e-6b1c-4e7a-9d20-b5dc0a7e2026" >/dev/null 2>&1; do
    i=$((i + 1))
    [ "$i" -le 60 ] || die "a API não mostrou o adversary BSDCorp; veja /var/log/caldera.log"
    sleep 5
done

# -----------------------------------------------------------------------------------------
log "10/10 Verificações e endurecimento da VM"
fail=0
check() {  # descrição comando...
    d=$1; shift
    if "$@" >/dev/null 2>&1; then info "ok   $d"; else info "FALHA $d"; fail=1; fi
}
check "API v2 autenticada com a api key nova" api agents
# ADMIN123 é a api key PÚBLICA do default.yml do Caldera; o teste prova que ela não vale mais.
check "credencial padrão ADMIN123 recusada" sh -c \
    "! curl -fsS -m 10 -H 'KEY: ADMIN123' http://127.0.0.1:8888/api/v2/agents" # gitleaks:allow
check "fact source bsdcorp carregado" api "sources/a41c7e90-2b6d-4f1e-8c35-d7e2b0c42026"
for id in b57970e3-4c69-47e8-9865-13c62ae03936 c8a1f0d2-3b47-4e95-a6c1-9d2e7f4b8a30 \
          7c3e1a90-1b2c-4d3e-8f40-000000000003 7c3e1a90-1b2c-4d3e-8f40-000000000004 \
          7c3e1a90-1b2c-4d3e-8f40-000000000005 7c3e1a90-1b2c-4d3e-8f40-000000000006 \
          7c3e1a90-1b2c-4d3e-8f40-000000000007 7c3e1a90-1b2c-4d3e-8f40-000000000008 \
          9bfbb14d-3ec2-4a7c-8fa8-e9f336e9974a; do
    check "ability $id" api "abilities/$id"
done
check "payload smbtool.pyz servido" curl -fsS -m 20 -X POST -H 'file:smbtool.pyz' \
    -o /dev/null http://127.0.0.1:8888/file/download
check "payload mysqltool.pyz servido" curl -fsS -m 20 -X POST -H 'file:mysqltool.pyz' \
    -o /dev/null http://127.0.0.1:8888/file/download
check "Sandcat linux servido" curl -fsS -m 120 -X POST -H 'file:sandcat.go' \
    -H 'platform:linux' -o /dev/null http://127.0.0.1:8888/file/download

# A imagem cloud não define senha de root. Uma senha aleatória (guardada nas credenciais do
# lab) evita "su" sem senha e login de root sem senha no console.
if [ ! -s /root/.bsdlab-root.env ]; then
    ROOT_PW=$("$PYBIN" -c 'import secrets; print(secrets.token_urlsafe(12))')
    printf '%s\n' "$ROOT_PW" | pw usermod root -h 0
    ( umask 077; echo "FREEBSD_ROOT_PASSWORD=$ROOT_PW" > /root/.bsdlab-root.env )
fi
if pw usershow freebsd >/dev/null 2>&1; then
    pw lock freebsd 2>/dev/null || true   # usuário padrão do nuageinit (freebsd/freebsd)
    info "usuário padrão 'freebsd' bloqueado"
fi

( umask 077
  { echo "# FreeBSD red team — credenciais geradas nesta instalação (lab)"
    cat /root/.bsdlab-caldera.env /root/.bsdlab-root.env; } > "$CRED" )
[ "$fail" = 0 ] || die "verificações falharam (detalhes acima)"
log "FreeBSD red team pronto: Caldera em http://$LAB_IP:8888"
