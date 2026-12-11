# Clony

🇮🇹 Italiano · [🇬🇧 English](README.md) · [Sito web](https://marsaldev.github.io/Clony/)

[![Build](https://github.com/marsaldev/Clony/actions/workflows/build.yml/badge.svg)](https://github.com/marsaldev/Clony/actions/workflows/build.yml)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![Lingue](https://img.shields.io/badge/lingue-IT%20%C2%B7%20EN%20%C2%B7%20FR%20%C2%B7%20ES%20%C2%B7%20DE-blue)

App per macOS che tiene sincronizzate, in entrambe le direzioni, coppie di cartelle. Le cartelle possono stare sul Mac, su dischi esterni o su share di rete (NAS).

## Licenza

Clony è a codice disponibile con licenza [PolyForm Noncommercial 1.0.0](LICENSE): puoi usarlo, studiarlo e modificarlo per scopi personali e comunque non commerciali. L'uso commerciale richiede una licenza separata dall'autore.

## Compilare e avviare

Servono macOS 15 o successivo e gli strumenti Swift (bastano i Command Line Tools).

```sh
./scripts/build-app.sh
open build/Clony.app
```

Per l'avvio al login conviene spostare l'app in `/Applications` prima di attivare l'opzione.

La versione è nel file `VERSION`. L'icona è un file di Icon Composer (`Resources/AppIcon.icon`); dopo averla modificata si rigenerano `Resources/Assets.car` e `Resources/AppIcon.icns` con `./scripts/build-icon.sh`, che richiede Xcode 26 o successivo.

Le release si scaricano da [GitHub](https://github.com/marsaldev/Clony/releases).

## Interfaccia

- **Barra dei menu**: stato di ogni coppia a colpo d'occhio, "Sincronizza tutto", apertura della finestra.
- **Finestra principale** (dalla barra dei menu: "Apri Clony…"):
  - barra laterale con le coppie e il loro stato;
  - dettaglio di ogni coppia, con le due cartelle, dove si trovano (Mac, disco esterno, NAS), se sono disponibili, le azioni possibili e la cronologia con l'elenco dei file copiati o cestinati;
  - **Attività**: cronologia completa, filtrabile per soli problemi;
  - **Impostazioni**: avvio al login e frequenza del controllo periodico.

Mentre la finestra è aperta Clony compare nel Dock e in Cmd-Tab; chiusa la finestra, resta solo nella barra dei menu. Al primo avvio, senza coppie, la finestra si apre da sola.

## Regole di sincronizzazione

| Situazione | Risultato |
|---|---|
| File nuovo o modificato su un lato | Viene copiato sull'altro lato |
| File cancellato su un lato e invariato sull'altro | Viene spostato nel **Cestino** anche sull'altro lato |
| File cancellato su un lato ma modificato sull'altro | Vince la modifica: il file viene ricopiato |
| File cancellato su un lato, ma l'altro volume non ha il Cestino (tipico delle share di rete) | Non viene cancellato: compare tra gli elementi **da decidere** e scegli se ricopiarlo o eliminarlo definitivamente |
| File modificato su entrambi i lati | Vince il più recente; l'altra versione resta su entrambi i lati come `nome (copia in conflitto <data>).ext`. Con l'opzione «Chiedi cosa fare con i conflitti» (Impostazioni) scegli tu quale tenere: l'altra versione resta comunque come copia in conflitto |

Alla prima sincronizzazione di una coppia il contenuto delle due cartelle viene **unito**, senza cancellare nulla.

## Dischi esterni e NAS

Per ogni cartella Clony registra il volume su cui si trova:

- **Dischi esterni**: identificati dall'UUID del filesystem. Il disco viene ritrovato anche se macOS lo monta con un altro nome (es. `/Volumes/Backup 1`).
- **Share di rete**: identificate da server e nome della share (es. `smb://nas.local/Foto`), anche se montate con un altro utente.

Quando una cartella non è disponibile:

| Stato | Cosa succede | Cosa puoi fare |
|---|---|---|
| Disco non collegato / NAS non raggiungibile | La coppia è sospesa. Le modifiche fatte nel frattempo sull'altra cartella vengono sincronizzate al ricollegamento, comprese le cancellazioni. | Collega il disco. Per un NAS c'è il pulsante **Connetti**, che monta la share tramite Finder. |
| Cartella non trovata (volume presente, cartella no) | Sospesa | **Individua…** per indicare dove è stata spostata |
| Cartella non riconosciuta (manca il file `.clony`) | Sospesa | **Usa questa cartella** se è quella giusta, oppure **Individua…** |

In più:

- La sincronizzazione riparte da sola quando un volume viene montato. Per le share che tornano raggiungibili senza un nuovo montaggio interviene il controllo periodico.
- Quando un disco sta per essere espulso, la sincronizzazione in corso viene interrotta per non bloccare l'espulsione.
- Ogni coppia ha la sua coda di lavoro: un NAS che non risponde non blocca le altre coppie.
- Un punto di montaggio rimasto vuoto in `/Volumes` dopo una disconnessione brusca non viene scambiato per il disco svuotato.
- Dopo **Individua…** o **Usa questa cartella** la sincronizzazione successiva unisce i contenuti senza cancellare nulla.

### Il file `.clony`

Ogni cartella sincronizzata contiene un piccolo file nascosto `.clony`. Se manca, Clony non tocca la cartella. Protegge dal caso in cui la cartella venga ricreata vuota, o sostituita, e la sincronizzazione propaghi la "cancellazione" di tutto all'altro lato. Il file non viene sincronizzato. Quando si rimuove una coppia viene cancellato, a meno che la cartella non sia usata da un'altra coppia.

## Altre protezioni

- Nulla viene cancellato definitivamente senza che tu lo confermi: le cancellazioni finiscono nel Cestino e, dove il Cestino non c'è, decidi tu file per file.
- Se una sincronizzazione cestinerebbe 10 o più elementi, e più della metà di quelli sincronizzati, Clony si ferma e chiede conferma.
- Se una sottocartella non è leggibile, la sincronizzazione si interrompe invece di scambiare il contenuto illeggibile per un contenuto cancellato.
- I file vengono scritti in modo atomico: prima su un file temporaneo, poi rinominati.

Vengono ignorati `.DS_Store`, i file AppleDouble `._*`, i lock file di Office/LibreOffice e le cartelle di sistema dei volumi.

## Dati

Configurazione, stato e cronologia sono in `~/Library/Application Support/Clony/`. Per provare l'app senza toccarli:

```sh
CLONY_SUPPORT_DIR=/tmp/clony-test build/Clony.app/Contents/MacOS/Clony
```

## CLI

Lo stesso motore è disponibile da riga di comando:

```sh
swift run clony-cli ~/CartellaA ~/CartellaB --state /tmp/stato.json --dry-run
```

## Struttura

- `Sources/ClonyCore`:
  - `SyncEngine`: motore di sincronizzazione
  - `Scanner`: lettura delle cartelle
  - `FolderLocation`: riconoscimento di dischi e share
  - `FolderWatcher`: osservazione delle modifiche
- `Sources/Clony`: app SwiftUI (barra dei menu e finestra principale)
- `Sources/clony-cli`: interfaccia a riga di comando

Nota: con i soli Command Line Tools, se l'SDK predefinito è più nuovo del compilatore, le macro di SwiftUI (`@State`) non si trovano. `scripts/build-app.sh` in quel caso usa l'SDK di macOS 26. Con `swift build` a mano: `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk swift build`.
