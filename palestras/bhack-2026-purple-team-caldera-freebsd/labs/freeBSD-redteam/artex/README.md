# ARTEX no laboratório: o que fizemos e como fazer com mais segurança

O [ARTEX](https://github.com/BaaRai/ARTEX) é uma plataforma de pentest autônomo guiada por LLM, publicada sob AGPL-3.0 (o repositório se apresenta como continuação comunitária de `Autumn-27/ARTEX`). Na palestra ele rodou contra a BSDCorp ao lado do Caldera: o Caldera executou a cadeia planejada, e o ARTEX explorou por conta própria, montou o mapa da rede e chegou a decifrar o cofre do TeamPass.

**O ARTEX não está neste repositório e o `lab.sh` não o instala.** Abaixo está, com honestidade, como ele rodou no nosso lab, por que isso não é um bom modelo, e a configuração que recomendamos para quem quiser repetir.

## Como ele rodou na palestra

- Clone do repositório no commit `d005bfe5ba117830fb81c6ad4c103dbeeee31ba8` (15/11/2026), compilado nativamente para `freebsd/amd64`, sem Docker. O passo a passo, com os dois problemas de build no FreeBSD, está em [`build-nativo-freebsd.md`](build-nativo-freebsd.md).
- Na **mesma VM do Caldera**, como o usuário `redteam`, com PostgreSQL 18 local e a interface em `127.0.0.1:8787`, acessada por túnel SSH.
- LLM: DeepSeek (`deepseek-v4-pro`) pela API em formato Anthropic, com a chave num arquivo 0600 e limites de 2.000.000 tokens e 200 turnos por tarefa.
- **Sem sandbox.** Naquele commit o projeto ainda não tinha o sandbox de containers; os comandos que o modelo decidia rodavam direto na VM, com saída de rede irrestrita.
- **Sem auditoria do código.** Não revisamos dependências, não procuramos backdoor nem chamadas de rede inesperadas antes de rodar.
- Para alcançar os containers da DMZ, abrimos uma rota do FreeBSD para a rede Docker e três exceções de iptables no host da BSDCorp. Isso aproxima o agente da rede interna mais do que um atacante externo estaria.
- **Tudo que o agente viu foi para o provedor do LLM**: IPs, saídas de ferramentas, credenciais encontradas e a chave privada recuperada do cofre do TeamPass. Num lab com dados fictícios isso é aceitável; com dados reais, não é.

## Por que vale o cuidado

- É software ofensivo autônomo: executa o que um modelo decide, com as ferramentas e a rede que você der a ele.
- O conteúdo que ele lê (páginas, banners, saídas de ferramentas dos alvos) pode carregar prompt injection. O ARTEX tem uma fronteira de saída não confiável, ligada por padrão, mas ela reduz o risco, não elimina.
- A cadeia de fornecimento é grande: dezenas de módulos Go e npm, além do toolbox de recon (o Dockerfile do projeto baixa binários prontos de terceiros).
- Segundo o BleepingComputer (05 e 10/out/2026), citando a CrowdStrike, o ARTEX foi usado em ataques a bancos sul-coreanos; até 05/out as autoridades locais não tinham confirmado o caso do Shinhan. Uma ferramenta com esse histórico merece ser tratada como não confiável até prova em contrário.

## Configuração recomendada

### 1. Antes de rodar: revise o que vai executar

- Use uma **tag de release** e anote o hash do commit. O `SECURITY.md` do projeto só dá suporte à última release; a `main` não é considerada estável.
- **Compile do código-fonte**, em vez de usar binário pronto, e verifique as dependências:

  ```sh
  go mod verify                      # o cache de módulos bate com o go.sum
  go run golang.org/x/vuln/cmd/govulncheck@latest ./...
  git diff <tag-auditada>..<tag-nova> -- go.mod go.sum   # o que entrou de novo
  ```
- **Procure endpoints embutidos.** Cada domínio precisa ter explicação (provedores de LLM, APIs de busca, checagem de atualização):

  ```sh
  grep -rhoE 'https?://[A-Za-z0-9._-]+' --include='*.go' . | sort | uniq -c | sort -rn
  grep -rhoE 'https?://[A-Za-z0-9._-]+' web --exclude-dir=node_modules | sort | uniq -c | sort -rn
  ```
- **Procure decodificação e execução fora do comum**: `grep -rnE 'base64\.(Std|Raw)Encoding\.DecodeString|hex\.DecodeString' --include='*.go' .` e funções `init()` que mexam com rede, arquivos ou processos.
- Leia `install.sh`, `start.sh`, `update.sh`, `build.sh` e os Dockerfiles antes de executar: downloads sem checksum e `curl | sh` são o ponto clássico de comprometimento.
- **Toolbox**: compile nuclei, httpx, subfinder, katana e ffuf nas versões fixadas (`go install ...@vX.Y.Z`, como fizemos), em vez de baixar os binários.
- Deixe `ARTEX_UPDATE_CHECK` desligado (é o padrão): sem ele, o ARTEX não faz nenhuma requisição de atualização.

### 2. Isolamento: escolha um nível

| Nível | Onde roda | Isolamento |
|---|---|---|
| **A, recomendado** | VM Linux dedicada, versão recente do ARTEX | o sandbox oficial: nas versões posteriores ao commit que usamos, `ARTEX_SANDBOX=required` é o padrão; cada tarefa roda em containers descartáveis (`artex-runner` / `artex-worker`), com rede interna própria e proxy de saída com allowlist (`artex-egress-proxy`). Precisa de Docker, então use uma VM só para isso, nunca o host Docker da vítima. Audite de novo: é bem mais código do que o que usamos. |
| **B, FreeBSD** | VM FreeBSD separada da do Caldera | usuário sem privilégio, allowlist de saída no `pf` (abaixo), snapshot ZFS antes e depois. Uma jail própria (dataset ZFS, IP próprio) acrescenta mais uma barreira. |
| **Mínimo** | a mesma VM do Caldera, como fizemos | ainda assim: usuário dedicado e allowlist de saída por usuário no `pf` (abaixo). |

Separar o ARTEX do Caldera importa: na mesma VM, um agente comprometido fica a um `localhost` do seu C2 e a um diretório das chaves do operador.

### 3. Allowlist de saída com `pf` (níveis B e mínimo)

O `pf` do FreeBSD filtra por usuário dono do socket (`user`, TCP e UDP), então dá para prender só o ARTEX e as ferramentas que ele dispara, sem mexer no resto da VM. Exemplo para o lab do `lab.sh`:

```
# /etc/pf.conf
ext_if = "vtnet0"
alvos  = "192.168.77.20"   # SÓ os alvos do exercício. Nunca libere a /24 inteira:
                           # o 192.168.77.1 é o seu computador (gateway do libvirt).
dns    = "192.168.77.1"
table <artex_llm> persist { api.deepseek.com }   # resolvido quando as regras carregam

set skip on lo0
pass all keep state

# Tudo que o usuário artex abrir para fora: só alvos, DNS e a API do LLM.
pass  out quick on $ext_if proto { tcp udp } from ($ext_if) to $alvos user artex keep state
pass  out quick on $ext_if proto { tcp udp } from ($ext_if) to $dns port 53 user artex keep state
pass  out quick on $ext_if proto tcp from ($ext_if) to <artex_llm> port 443 user artex keep state
block return out log quick on $ext_if proto { tcp udp } from ($ext_if) to any user artex
```

```sh
pw useradd artex -m -s /bin/sh           # sem wheel, sem sudo/doas
sysrc pf_enable=YES pflog_enable=YES
service pf start && service pflog start
tcpdump -n -e -ttt -i pflog0             # cada tentativa bloqueada aparece aqui
```

Notas: não escreva a allowlist como lista negada (`to ! { a b }`): o `pf` expande a lista em várias regras e o bloqueio passa a casar com tudo. A tabela `<artex_llm>` guarda os IPs resolvidos na carga; se o provedor mudar de IP, recarregue com `pfctl -f /etc/pf.conf`. DNS liberado ainda permite exfiltração por consultas DNS; para fechar isso, use um resolvedor local que só responda aos domínios do provedor.

### 4. Privilégio e segredos

- Usuário `artex` dedicado, fora do grupo `wheel`, sem `sudo`/`doas` e sem acesso às chaves SSH do operador. A configuração do Caldera já é `0750 caldera:caldera` e o `local.yml` é `0600`.
- PostgreSQL com senha (`scram-sha-256`) e escutando só em `127.0.0.1`.
- **Chave do LLM só para o lab**, com limite de gasto no provedor, num arquivo `0600` do usuário `artex`, carregada só no ambiente do serviço. Fora do histórico do shell e de qualquer repositório. Rotacione ao fim do exercício.
- Prefira um **modelo local** (o ARTEX aceita provedor "Ollama", por padrão em `http://127.0.0.1:11434/v1`): os dados do lab não saem da sua máquina. Com provedor externo, parta do princípio de que tudo que o agente vê vai para ele.

### 5. Controles do próprio ARTEX

- Interface só em `127.0.0.1` (o padrão), acessada por túnel SSH; não use `ARTEX_BIND_ADDR=0.0.0.0`.
- O token de `/setup` aparece no log de inicialização: trate esse log como segredo até concluir o setup, e use uma senha forte.
- **Escopo**: declare como escopo só os IPs e portas do lab e ligue o *target gate* (vem desligado), que recusa destinos não aprovados.
- **Aprovação humana** (*interception gate*) para comandos destrutivos, com regras por prefixo de argv, por exemplo `["rm"]`, `["dd"]`, `["mkfs"]`, `["curl"]`.
- **Orçamentos**: `ARTEX_TASK_BUDGET_TOKENS` e `ARTEX_TASK_BUDGET_TURNS` por tarefa, `ARTEX_INTENT_BUDGET_TOKENS` e `ARTEX_INTENT_BUDGET_TURNS` por execução de worker.
- `ARTEX_NOISE_PROFILE=quiet` ou `balanced` para não martelar os alvos.
- Não desligue a fronteira de saída não confiável (`ARTEX_UNTRUSTED_BOUNDARY`).

### 6. Durante e depois

- Snapshot da VM ou do ZFS (`zfs snapshot -r zroot@antes-artex`) antes de cada sessão; rollback depois.
- **Teste do canário**: com o `pf` acima, deixe o ARTEX ligado e ocioso, sem nenhuma tarefa, por alguns minutos, e olhe o `pflog0`. Qualquer tentativa de falar com algo que não seja o provedor do LLM é motivo para parar e investigar.
- Ao terminar: revise os relatórios, apague o que foi coletado que não precisa ficar, e rotacione a chave do LLM.

## Licença do ARTEX

O ARTEX é AGPL-3.0. Este repositório não inclui código dele. Se você modificar o ARTEX e oferecê-lo a outras pessoas pela rede, a AGPL exige disponibilizar o código-fonte modificado.
