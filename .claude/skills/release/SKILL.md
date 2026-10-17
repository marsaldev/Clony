---
name: release
description: Pubblica una nuova release di Clony su GitHub (marsaldev/Clony) - aggiorna VERSION, compila e notarizza l'app, crea lo zip, il tag e la release con le note. Usare quando l'utente chiede di pubblicare, rilasciare o fare una release/versione nuova di Clony.
argument-hint: "[patch|minor|major|X.Y.Z]"
---

# Pubblicare una release di Clony

Argomento: `$ARGUMENTS` — `patch` (predefinito), `minor`, `major` oppure una versione esplicita `X.Y.Z`.

Le note di rilascio sono in **italiano**, come il resto del progetto.

## 1. Controlli preliminari

```sh
git status --porcelain          # deve essere vuoto
git branch --show-current       # deve essere main
git fetch origin && git status -sb   # main non deve essere indietro rispetto a origin/main
gh auth status
security find-identity -v -p codesigning   # deve esserci "Developer ID Application: Marco Salvatore (4RN8CWQJLU)"
```

La notarizzazione usa il profilo `clony` del portachiavi (chiave API di App Store Connect salvata con `xcrun notarytool store-credentials`). Se manca il certificato o il profilo, fermati e chiedi all'utente: non pubblicare una build non notarizzata senza il suo consenso esplicito.

Se l'albero di lavoro non è pulito o il branch è indietro, fermati e chiedi all'utente come procedere. Non fare commit di modifiche altrui senza chiedere.

## 2. Calcolare la versione

- Versione attuale: `cat VERSION`. Ultimo tag: `git describe --tags --abbrev=0` (può non esistere alla prima release).
- Applica l'argomento: `patch` 0.2.0 → 0.2.1, `minor` → 0.3.0, `major` → 1.0.0; una versione esplicita si usa così com'è.
- Se `VERSION` non ha ancora un tag `v<VERSION>` (non è mai stata pubblicata), proponi di pubblicarla così com'è invece di incrementarla; in quel caso salta il commit di versione al passo 5.
- Il tag è `v<versione>`. Se esiste già (`git rev-parse -q --verify refs/tags/v<versione>`), fermati.

## 3. Scrivere le note di rilascio

Leggi i commit dall'ultimo tag (o tutti, alla prima release):

```sh
git log <ultimo-tag>..HEAD --pretty='- %s' --no-merges
```

Scrivi in un file temporaneo (nella scratchpad) note sintetiche in italiano, raggruppate per **Novità**, **Correzioni**, **Altro**, descrivendo l'effetto per l'utente e non i dettagli interni. Ometti le sezioni vuote. Chiudi sempre con:

```markdown
## Installazione

1. Scarica `Clony-<versione>.zip` e scompattalo.
2. Sposta `Clony.app` in `/Applicazioni` e aprila.

Richiede macOS 15 o successivo.
```

## 4. Conferma

Mostra all'utente versione, tag e note, e **chiedi conferma prima di proseguire**: i passi successivi pubblicano su GitHub.

## 5. Versione, build e pacchetto

```sh
echo "<versione>" > VERSION
git commit -am "Versione <versione>"
```

Se l'icona (`Resources/AppIcon.icon`) è cambiata dall'ultimo tag, rigenera prima i file compilati con `./scripts/build-icon.sh` e includili nel commit.

L'istanza reale dell'utente può girare da `build/Clony.app`: la build sostituisce il bundle mentre l'app resta in esecuzione, quindi va bene, ma non chiuderla senza chiedere.

```sh
./scripts/build-app.sh          # firma Developer ID con hardened runtime
/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" build/Clony.app/Contents/Info.plist   # deve dare <versione>
codesign --verify --deep --strict build/Clony.app
./scripts/notarize.sh           # invia ad Apple, attende, pinza il ticket e crea build/Clony-<versione>.zip
```

`notarize.sh` di solito impiega pochi minuti ma può superare i 10: lancialo in background e attendi la notifica. Se Apple rifiuta l'invio, leggi il motivo con `xcrun notarytool log <submission-id> --keychain-profile clony` e riferiscilo; non pubblicare.

Se la build o la notarizzazione falliscono, annulla il commit di versione (`git reset --hard HEAD~1`, solo se è il commit appena creato) e riferisci l'errore.

## 6. Tag e pubblicazione

```sh
git tag -a v<versione> -m "Clony <versione>"
git push origin main v<versione>
gh release create v<versione> build/Clony-<versione>.zip \
    --repo marsaldev/Clony --title "Clony <versione>" --notes-file <file-note>
```

## 7. Resoconto

Riporta il link della release (`gh release view v<versione> --repo marsaldev/Clony --json url -q .url`) e la dimensione dello zip. Se un passo è fallito a metà (es. tag pushato ma release non creata), dillo chiaramente e indica cosa resta da fare.
