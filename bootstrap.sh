#!/bin/sh
# bootstrap.sh — installazione one-shot di un'istanza di ReelStudio2 nel suo harness.
#
#   sh bootstrap.sh            installa (non chiede mai niente)
#   sh bootstrap.sh --check    controlla tutto e dice cosa farebbe, senza scrivere
#
# Lo stesso file sta nei tre repo; l'istanza si riconosce dal remoto git:
#
#   reelstudio2         Claude Code   luke30001/reelstudio2
#   reelstudio2porting  Codex         luke30001/reelstudio2porting
#   cheapporting        OpenCode      luke30001/reelstudio2portingcheap
#
# La chiave di sblocco: variabile REELSTUDIO2_KEY, oppure ~/.reelstudio2.key.
# Se arriva dalla variabile viene salvata in ~/.reelstudio2.key (600).
#
# Il repo va aggiornato (git pull) prima di lanciarlo, non da qui: lo script
# non deve cambiare mentre gira.
#
# Cosa fa, in ordine: prerequisiti, chiave (provata su un pezzo prima di
# usarla), decrypt.sh, pulizia dell'harness, installer dell'istanza,
# verifica. La pulizia toglie dall'harness di questa istanza ogni altro
# ReelStudio/ReelFactory (plugin, marketplace, MCP, skill, regole, permessi) e
# i launcher dei prodotti vecchi; le altre due istanze restano installate e
# intatte nei loro harness. Niente si cancella: va nel Cestino, e ogni file di
# configurazione toccato ha una copia .bak accanto. Cartelle con reel e dati
# non si toccano mai.
set -eu

SRC=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
CHECK=
for a in "$@"; do
  case "$a" in
    --check) CHECK=1 ;;
    --yes|-y) ;;
    *) echo "opzione sconosciuta: $a" >&2; exit 2 ;;
  esac
done

STAMP=$(date +%Y%m%d-%H%M%S)
TRASH="$HOME/.Trash/reelstudio-cleanup-$STAMP"
REPORT=$(mktemp "${TMPDIR:-/tmp}/rs-bootstrap.XXXXXX")
trap 'rm -f "$REPORT"' EXIT
note() { printf '  · %s\n' "$*"; }
step() { printf '\n== %s\n' "$*"; }
die() { printf '\nERRORE: %s\n' "$*" >&2; exit 1; }
act() { # act "descrizione" comando...
  desc=$1; shift
  if [ -n "$CHECK" ]; then printf '  - %s\n' "$desc" >>"$REPORT"; note "farei: $desc"; return 0; fi
  if "$@" </dev/null >/dev/null 2>&1; then printf '  - %s\n' "$desc" >>"$REPORT"; note "$desc"; else note "non riuscito (continuo): $desc"; fi
}
to_trash() { # to_trash path
  [ -e "$1" ] || [ -L "$1" ] || return 0
  act "nel Cestino: $1" sh -c 'mkdir -p "$1" && mv "$2" "$1/$(basename "$2")-$(date +%s)"' _ "$TRASH" "$1"
}
backup() { [ -f "$1" ] && [ -z "$CHECK" ] && cp -p "$1" "$1.bak-$STAMP" || true; }

# ---------------------------------------------------------------- istanza
URL=$(git -C "$SRC" config --get remote.origin.url 2>/dev/null || true)
case "$URL" in
  *reelstudio2portingcheap*) INSTANCE=cheapporting ;;
  *reelstudio2porting*) INSTANCE=reelstudio2porting ;;
  *reelstudio2*) INSTANCE=reelstudio2 ;;
  *) INSTANCE=${BOOTSTRAP_INSTANCE:-}; [ -n "$INSTANCE" ] || die "non riconosco l'istanza dal remoto git ($URL): imposta BOOTSTRAP_INSTANCE" ;;
esac
case "$INSTANCE" in
  reelstudio2) HARNESS=claude; CMD=reelstudio2; INSTALLER=scripts/install.sh; NODE_MIN=20; PROGRAM="ReelStudio2 Program" ;;
  reelstudio2porting) HARNESS=codex; CMD=reelstudio2porting; INSTALLER=scripts/install-codex.sh; NODE_MIN=20; PROGRAM="ReelStudio2Porting Program" ;;
  cheapporting) HARNESS=opencode; CMD=cheapporting; INSTALLER=scripts/install-opencode.sh; NODE_MIN=22; PROGRAM="CheapPorting Program" ;;
  *) die "istanza sconosciuta: $INSTANCE" ;;
esac
# I nomi di ReelStudio/ReelFactory (anche vecchi) che la pulizia riconosce.
OURS='^(reel-?factory|reel-?studio|reel-?plugin|cheapporting)'
printf 'ReelStudio2 bootstrap — istanza %s su %s%s\n' "$INSTANCE" "$HARNESS" "${CHECK:+ (solo controllo)}"
export PATH="$HOME/.local/bin:$HOME/.opencode/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

# ---------------------------------------------------------------- prerequisiti
step "Prerequisiti"
[ "$(uname -s)" = Darwin ] || die "serve macOS"
for t in git openssl tar gzip shasum rsync; do command -v "$t" >/dev/null 2>&1 || die "manca $t (xcode-select --install)"; done
NODE=$(command -v node 2>/dev/null || true)
[ -n "$NODE" ] || die "manca Node $NODE_MIN+ (https://nodejs.org)"
nv=$("$NODE" -v | sed 's/^v//' | cut -d. -f1)
[ "$nv" -ge "$NODE_MIN" ] || die "serve Node $NODE_MIN+, c'è $("$NODE" -v)"
note "Node $("$NODE" -v)"
case "$HARNESS" in
  claude) command -v claude >/dev/null 2>&1 || die "manca Claude Code (claude)"; note "Claude Code $(claude --version 2>/dev/null | head -1)" ;;
  codex) command -v codex >/dev/null 2>&1 || die "manca Codex CLI (codex)"; note "$(codex --version 2>/dev/null | head -1)" ;;
  opencode)
    command -v opencode >/dev/null 2>&1 || die "manca OpenCode (opencode)"
    note "OpenCode $(opencode --version 2>/dev/null | head -1)"
    if ! opencode service status </dev/null 2>/dev/null | grep -q 'http'; then
      if [ -n "$CHECK" ]; then note "farei: opencode service start"; else opencode service start </dev/null >/dev/null 2>&1 || true; fi
    fi
    ;;
esac
free=$(df -k "$HOME" | awk 'NR==2{print int($4/1048576)}')
[ "$free" -ge 3 ] || die "servono almeno 3 GB liberi, ce ne sono $free"
note "spazio libero: ${free} GB"

# ---------------------------------------------------------------- chiave
step "Chiave di sblocco"
KEYFILE="$HOME/.reelstudio2.key"
KEY=${REELSTUDIO2_KEY:-${CHEAPPORTING_KEY:-${REELSTUDIO2PORTING_KEY:-}}}
FROM_ENV=1
if [ -z "$KEY" ]; then
  FROM_ENV=
  for f in "$KEYFILE" "$HOME/.$INSTANCE.key"; do [ -f "$f" ] && KEY=$(cat "$f") && break; done
fi
[ -n "$KEY" ] || die "nessuna chiave: passa REELSTUDIO2_KEY='...' oppure crea $KEYFILE"
# Prova la chiave sul pezzo più piccolo, prima di toccare niente.
first=$(awk -F'\t' '$2==1{print $1; exit}' "$SRC/payload.index" 2>/dev/null || true)
[ -n "$first" ] || die "payload.index mancante: questo non è un repo sigillato completo"
salt=$(printf '%s' "$first" | shasum -a 256 | cut -c1-32)
piece="$SRC/payload/$(printf '%s' "$first" | tr '/' '_').enc.p000"
if ! KEY="$KEY" openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -nosalt -S "$salt" -pass env:KEY -in "$piece" 2>/dev/null | gunzip -c 2>/dev/null | tar -tf - >/dev/null 2>&1; then
  die "la chiave non apre questo repo"
fi
note "la chiave apre il repo"
if [ -n "$FROM_ENV" ] && { [ ! -f "$KEYFILE" ] || [ "$(cat "$KEYFILE")" != "$KEY" ]; }; then
  if [ -n "$CHECK" ]; then note "farei: salvo la chiave in $KEYFILE (600)"; else
    backup "$KEYFILE"; umask 077; printf '%s\n' "$KEY" >"$KEYFILE"; chmod 600 "$KEYFILE"; note "chiave salvata in $KEYFILE (600)"; fi
fi
export REELSTUDIO2_KEY="$KEY"

# ---------------------------------------------------------------- aggiornamento e decifratura
step "Decifratura"
if [ -n "$CHECK" ]; then note "farei: sh decrypt.sh"; else
  (cd "$SRC" && sh decrypt.sh </dev/null) >/dev/null 2>&1 || die "decrypt.sh non è riuscito"
  [ -f "$SRC/$INSTALLER" ] || die "dopo decrypt.sh manca $INSTALLER"
  note "decifrato"
fi

# ---------------------------------------------------------------- pulizia
step "Pulizia di $HARNESS (tengo solo $INSTANCE)"
match() { printf '%s' "$1" | grep -qiE "$OURS"; }

# Prodotti vecchi, in qualunque harness: launcher e config di ReelFactory e del
# primo ReelStudio. Le tre istanze attuali non si toccano.
for f in "$HOME/.local/bin"/*; do
  [ -e "$f" ] || [ -L "$f" ] || continue
  n=$(basename "$f")
  case "$n" in reelstudio2|reelstudio2porting|reelstudio2porting-mcp|cheapporting|cheapporting-mcp) continue ;; esac
  match "$n" && to_trash "$f"
done
for d in "$HOME/Library/Application Support/ReelFactory Program" "$HOME/Library/Application Support/ReelStudio Program" "$HOME/.config/reelfactory"; do
  to_trash "$d"
done

case "$HARNESS" in
claude)
  KEEP_RE='^reelstudio2$'
  # plugin e marketplace
  claude plugin list --json </dev/null 2>/dev/null | "$NODE" -e '
    let s="";process.stdin.on("data",c=>s+=c).on("end",()=>{try{for(const p of JSON.parse(s))console.log(p.id)}catch{}})' |
  while IFS= read -r id; do
    name=${id%@*}; mk=${id#*@}
    if match "$name" || match "$mk"; then
      [ "$id" = "reelstudio2@reelstudio2" ] && continue
      act "plugin Claude $id" claude plugin uninstall "$id"
    fi
  done
  claude plugin marketplace list --json </dev/null 2>/dev/null | "$NODE" -e '
    let s="";process.stdin.on("data",c=>s+=c).on("end",()=>{try{for(const m of JSON.parse(s))console.log(m.name)}catch{}})' |
  while IFS= read -r m; do
    match "$m" && ! printf '%s' "$m" | grep -qE "$KEEP_RE" && act "marketplace Claude $m" claude plugin marketplace remove "$m"
  done
  # MCP a livello utente
  [ -f "$HOME/.claude.json" ] && "$NODE" -e '
    const j=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));for(const k of Object.keys(j.mcpServers||{}))console.log(k)' "$HOME/.claude.json" 2>/dev/null |
  while IFS= read -r m; do
    match "$m" && ! printf '%s' "$m" | grep -qE "$KEEP_RE" && act "MCP Claude $m" claude mcp remove -s user "$m"
  done
  # skill e comandi
  for d in "$HOME/.claude/skills"/* "$HOME/.claude/commands"/* "$HOME/.claude/agents"/*; do
    [ -e "$d" ] || continue
    n=$(basename "$d" .md)
    match "$n" && ! printf '%s' "$n" | grep -qE "$KEEP_RE" && to_trash "$d"
  done
  # permessi in settings.json: via quelli delle altre istanze e dei prodotti
  # vecchi, dentro quelli di reelstudio2 (così l'agente non chiede a ogni passo)
  SET="$HOME/.claude/settings.json"
  if [ -n "$CHECK" ]; then note "farei: permessi reelstudio2 in $SET"; else
    mkdir -p "$HOME/.claude"; [ -f "$SET" ] || echo '{}' >"$SET"; backup "$SET"
    "$NODE" - "$SET" "$HOME/.local/bin/reelstudio2" <<'JS' && note "permessi reelstudio2 in $SET"
const fs=require("fs");const [f,bin]=process.argv.slice(2);const j=JSON.parse(fs.readFileSync(f,"utf8"));
j.permissions??={};const p=j.permissions;
const foreign=(r)=>/reel-?factory|reelstudio2porting|cheapporting|\breelstudio\b(?!2)|mcp__reelstudio__|reel-?plugin/i.test(r);
for(const k of ["allow","ask","deny"]) if(Array.isArray(p[k])) p[k]=p[k].filter(r=>!foreign(r));
const add=(k,rs)=>{p[k]??=[];for(const r of rs) if(!p[k].includes(r)) p[k].push(r)};
add("allow",[`Bash(reelstudio2 *)`,`Bash(${bin} *)`,"mcp__reelstudio2__*","mcp__plugin_reelstudio2_reelstudio2__*"]);
add("ask",[`Bash(reelstudio2 upload library *--yes*)`,`Bash(reelstudio2 reel delete *)`,`Bash(reelstudio2 brand delete *)`,
  `Bash(${bin} upload library *--yes*)`,`Bash(${bin} reel delete *)`,`Bash(${bin} brand delete *)`]);
fs.writeFileSync(f,JSON.stringify(j,null,2)+"\n");
JS
  fi
  ;;
codex)
  KEEP_RE='^reelstudio2porting$'
  codex plugin list --json </dev/null 2>/dev/null | "$NODE" -e '
    let s="";process.stdin.on("data",c=>s+=c).on("end",()=>{try{for(const p of JSON.parse(s).installed||[])if(p.installed)console.log(p.pluginId)}catch{}})' |
  while IFS= read -r id; do
    name=${id%@*}; mk=${id#*@}
    if match "$name" || match "$mk"; then
      [ "$id" = "reelstudio2porting@reelstudio2porting" ] && continue
      act "plugin Codex $id" codex plugin remove "$id"
    fi
  done
  codex plugin marketplace list </dev/null 2>/dev/null | awk 'NR>1{print $1}' |
  while IFS= read -r m; do
    match "$m" && ! printf '%s' "$m" | grep -qE "$KEEP_RE" && act "marketplace Codex $m" codex plugin marketplace remove "$m"
  done
  codex mcp list --json </dev/null 2>/dev/null | "$NODE" -e '
    let s="";process.stdin.on("data",c=>s+=c).on("end",()=>{try{for(const m of JSON.parse(s))console.log(m.name)}catch{}})' |
  while IFS= read -r m; do
    match "$m" && ! printf '%s' "$m" | grep -qE "$KEEP_RE" && act "MCP Codex $m" codex mcp remove "$m"
  done
  for d in "$HOME/.codex/skills"/* "$HOME/.agents/skills"/* "$HOME/.codex/prompts"/*; do
    [ -e "$d" ] || continue
    n=$(basename "$d" .md)
    match "$n" && ! printf '%s' "$n" | grep -qE "$KEEP_RE" && to_trash "$d"
  done
  for r in "$HOME/.codex/rules"/*.rules; do
    [ -e "$r" ] || continue
    n=$(basename "$r" .rules)
    match "$n" && ! printf '%s' "$n" | grep -qE "$KEEP_RE" && to_trash "$r"
  done
  ;;
opencode)
  KEEP_RE='^cheapporting(-producer)?$'
  CONF="$HOME/.config/opencode/opencode.json"
  if [ -f "$CONF" ]; then
    list=$("$NODE" - "$CONF" <<'JS'
const c=JSON.parse(require("fs").readFileSync(process.argv[2],"utf8"));const re=/^(reel-?factory|reel-?studio|reel-?plugin|cheapporting)/i;
const out=[];for(const [k,v] of Object.entries(c.mcp||{})){if(k==="servers"&&v&&typeof v==="object"){for(const s of Object.keys(v))if(re.test(s)&&s!=="cheapporting")out.push("mcp.servers."+s)}else if(re.test(k)&&k!=="cheapporting")out.push("mcp."+k)}
for(const r of c.permissions||[])if(/reel-?factory|reelstudio2porting_|\breelstudio_|reel-?plugin/i.test(r.action)||(r.action!=="skill"&&/reelstudio2_/.test(r.action)))out.push("permesso "+r.action);
console.log(out.join("\n"));
JS
)
    if [ -n "$list" ]; then
      printf '%s\n' "$list" | while IFS= read -r x; do note "${CHECK:+farei: }togli da opencode.json: $x"; done
      if [ -z "$CHECK" ]; then
        backup "$CONF"
        "$NODE" - "$CONF" <<'JS' && printf '  - opencode.json: voci di altri ReelStudio tolte\n' >>"$REPORT"
const fs=require("fs");const f=process.argv[2];const c=JSON.parse(fs.readFileSync(f,"utf8"));const re=/^(reel-?factory|reel-?studio|reel-?plugin|cheapporting)/i;
for(const k of Object.keys(c.mcp||{})){if(k==="servers"){for(const s of Object.keys(c.mcp.servers||{}))if(re.test(s)&&s!=="cheapporting")delete c.mcp.servers[s]}else if(re.test(k)&&k!=="cheapporting")delete c.mcp[k]}
if(Array.isArray(c.permissions))c.permissions=c.permissions.filter(r=>!(/reel-?factory|reelstudio2porting_|\breelstudio_|reel-?plugin/i.test(r.action)||(r.action!=="skill"&&/reelstudio2_/.test(r.action))));
fs.writeFileSync(f,JSON.stringify(c,null,2)+"\n");
JS
      fi
    fi
  fi
  for d in "$HOME/.config/opencode/skills"/* "$HOME/.config/opencode/agents"/* "$HOME/.config/opencode/commands"/*; do
    [ -e "$d" ] || continue
    n=$(basename "$d" .md)
    match "$n" && ! printf '%s' "$n" | grep -qE "$KEEP_RE" && to_trash "$d"
  done
  note "le skill reelstudio2 e reelstudio2porting (lette da ~/.claude e ~/.agents) le nega install-opencode.sh"
  ;;
esac

# ---------------------------------------------------------------- installazione
step "Installazione di $INSTANCE"
if [ -n "$CHECK" ]; then
  note "farei: sh $INSTALLER"
else
  LOG="$HOME/Library/Logs/$INSTANCE-bootstrap-$STAMP.log"
  mkdir -p "$HOME/Library/Logs"
  (cd "$SRC" && sh "$INSTALLER" </dev/null) >"$LOG" 2>&1 || die "l'installer non è riuscito: vedi $LOG"
  note "installato (log: $LOG)"
  case "$INSTANCE" in
    reelstudio2) "$HOME/.local/bin/reelstudio2" provider claude </dev/null >/dev/null 2>&1 || true ;;
    reelstudio2porting) "$HOME/.local/bin/reelstudio2porting" provider codex </dev/null >/dev/null 2>&1 || true ;;
  esac
fi

# ---------------------------------------------------------------- verifica
step "Verifica"
FAIL=
if [ -n "$CHECK" ]; then
  [ -x "$HOME/.local/bin/$CMD" ] && note "già installato ora: $("$HOME/.local/bin/$CMD" status </dev/null 2>&1 | tail -1)" || note "$CMD non ancora installato"
else
  ST=$("$HOME/.local/bin/$CMD" status </dev/null 2>&1 || true)
  printf '%s\n' "$ST" | sed 's/^/    /'
  printf '%s' "$ST" | grep -q "Ready to make reels" || FAIL="$FAIL status"
  case "$HARNESS" in
    claude) claude plugin list --json </dev/null 2>/dev/null | grep -q '"reelstudio2@reelstudio2"' && note "plugin reelstudio2@reelstudio2 installato" || FAIL="$FAIL plugin" ;;
    codex) codex mcp list </dev/null 2>/dev/null | grep -q '^reelstudio2porting .*enabled' && note "MCP reelstudio2porting enabled" || FAIL="$FAIL mcp" ;;
    opencode) grep -q '"cheapporting"' "$HOME/.config/opencode/opencode.json" && note "MCP cheapporting in opencode.json" || FAIL="$FAIL mcp"
      [ -f "$HOME/.config/opencode/agents/cheapporting-producer.md" ] && note "agente cheapporting-producer presente" || FAIL="$FAIL agente" ;;
  esac
fi

step "Riepilogo"
if [ -n "$CHECK" ]; then
  printf 'Controllo riuscito: prerequisiti ok, la chiave apre il repo.\nCosa farei:\n'
  [ -s "$REPORT" ] && cat "$REPORT" || printf '  - nessuna pulizia necessaria\n'
  printf '  - decifrare e installare %s\n' "$INSTANCE"
  exit 0
fi
printf 'Pulizia:\n'
[ -s "$REPORT" ] && cat "$REPORT" || printf '  - niente da togliere\n'
[ -d "$TRASH" ] && printf 'Quello che ho tolto è in %s\n' "$TRASH"
if [ -n "$FAIL" ]; then
  printf '\n%s installato, ma la verifica non torna su:%s\n' "$INSTANCE" "$FAIL"
  exit 1
fi
case "$HARNESS" in
  claude) printf '\n%s pronto. Riavvia Claude Code per caricare plugin e skill.\n' "$INSTANCE" ;;
  codex) printf '\n%s pronto. Riavvia Codex per caricare plugin e skill.\n' "$INSTANCE" ;;
  opencode) opencode reload </dev/null >/dev/null 2>&1 || true; printf '\n%s pronto. OpenCode ha già ricaricato la configurazione.\n' "$INSTANCE" ;;
esac
