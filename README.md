# ReelStudio2 — repo sigillato

Tutto il contenuto (programma, stili, istruzioni estratte, chiavi, documentazione)
sta in `payload/`, cifrato con AES-256 e una chiave che **non** è qui dentro.
Senza la chiave il repository è illeggibile.

`payload/` ha un pezzo cifrato per voce e `payload.index` li elenca. Non è un
blob unico apposta: un push porta solo le voci cambiate, non 220 MB ogni volta.

## Sbloccare

Serve la chiave, che si riceve fuori da GitHub. Poi:

```sh
git clone https://github.com/luke30001/reelstudio2.git
cd reelstudio2
cp /percorso/della/chiave ~/.reelstudio2.key    # oppure export REELSTUDIO2_KEY=...
chmod 600 ~/.reelstudio2.key
sh decrypt.sh
```

`decrypt.sh` verifica la chiave, estrae tutto e ti lascia il repository normale:
da lì valgono `sh scripts/install.sh` e `docs/README.md`.

## Aggiornare

```sh
git pull
sh decrypt.sh          # sovrascrive col contenuto nuovo
```

Gli aggiornamenti del programma si fanno con `sh scripts/sync-upstream.sh`, poi
si richiude con `sh encrypt.sh` e si fa commit di `payload/` e `payload.index`.

## Aggiornamenti automatici (solo dal feed proprio)

Ogni istanza ha un feed nostro su questo stesso repo pubblico e resta sul
motore `1.9.32` (standalone, nessun account). Le tre release feed attive:

| istanza | feed | release |
|---|---|---|
| `reelstudio2porting` (Codex) | `porting-feed` | `porting-feed` |
| `reelstudio2` (Claude) | `reelstudio2-feed` | `reelstudio2-feed` |
| `cheapporting` (OpenCode) | `cheapporting-feed` | `cheapporting-feed` |

La variante OpenCode è `cheapporting`, rifatta da zero come fork del porting
(repo pubblico sigillato `luke30001/reelstudio2portingcheap`, clonato in
`~/Desktop/CHEAPPORTING`). Le release feed attive non vanno cancellate:
contengono solo `program-feed.txt`.
L'updater legge il feed 30 secondi dopo l'avvio e poi ogni 4 ore, e propone
l'aggiornamento al riavvio successivo.

Il pacchetto viaggia **cifrato** con la chiave condivisa: il repo e le release
sono pubblici, il codice no. Il motore decifra da solo con `~/.reelstudio2.key`
subito dopo il download e prima di estrarre; senza chiave l'aggiornamento si
ferma e non cambia niente.

Per pubblicare una versione, dalla cartella dell'istanza:

```sh
# Codex / porting (default)
sh scripts/publish-porting-release.sh 1.9.33

# Claude / reelstudio2
INSTANCE_HOME="$HOME/Library/Application Support/ReelStudio2 Program" \
FEED_TAG=reelstudio2-feed TAG_PREFIX=reelstudio2 BUNDLE_PREFIX=reelstudio2 \
sh scripts/publish-porting-release.sh 1.9.33

# OpenCode / cheapporting (dalla cartella ~/Desktop/CHEAPPORTING i default sono già questi)
INSTANCE_HOME="$HOME/Library/Application Support/CheapPorting Program" \
FEED_TAG=cheapporting-feed TAG_PREFIX=cheapporting BUNDLE_PREFIX=cheapporting \
sh scripts/publish-porting-release.sh 1.9.36
```

Tre cose da sapere:

- **Solo i primi tre numeri contano** (`1.9.33` > `1.9.32`; il suffisso `-x` è
  ignorato nei confronti), quindi ogni pubblicazione deve alzare il terzo
  numero. Lo script rifiuta una versione che non supera quella installata.
- Lo script impacchetta l'albero del motore **corrente**
  (`versions/<versione in current>`), così le modifiche viaggiano di release in
  release: ne cambia la versione e carica il `.tar.gz` (circa 230 MB) come
  asset, con lo SHA-256 nel feed. L'ancora Node resta `nodejs.org`. Se il
  motore non è del porting lo script si ferma.
- `install.json` di un'installazione nuova deve puntare a quel feed: ci pensa
  `scripts/install-codex.sh`.

## Se la chiave gira

Chiunque abbia la chiave legge tutto, comprese le chiavi API in `config/keys.env`.
Non è un vault: è una busta sigillata. Se serve ruotare, cambia la chiave,
rilancia `sh encrypt.sh`, e considera compromesse le chiavi API dentro.

## Cosa c'è dentro

Un programma per reel 9:16 con voce diretta su ElevenLabs, stili propri,
presentatori generati qui, pubblicazione Instagram diretta e istruzioni degli
agenti congelate sul disco. Gira senza server (`REELSTUDIO2_STANDALONE=1`). La
provenienza del motore sta in `NOTICE`; il resto in `docs/README.md`, che si
legge dopo aver sbloccato.
