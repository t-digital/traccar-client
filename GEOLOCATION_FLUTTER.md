# GEOLOCATION_FLUTTER

## Obiettivo
Valutare una futura migrazione dal servizio nativo Android (Kotlin foreground service) a una soluzione Flutter cross-platform per tracking geolocalizzazione su Android e iOS.

## Stato attuale
- Android: tracking gestito da servizio nativo Kotlin foreground (`TrackingService`) con bridge `MethodChannel`.
- iOS: il tracker nativo Kotlin non e applicabile; chiamate Flutter su iOS restano no-op.
- Vantaggio attuale: massimo controllo su Android (notifica foreground, cadenza, invio verso server Traccar).

## Opzione cross-platform proposta
Stack consigliato:
1. `geolocator` per acquisizione posizione.
2. `flutter_foreground_task` per ciclo foreground/background (soprattutto Android).
3. `background_fetch` (oppure `workmanager`) per scheduling periodico e resilienza in background.

## Cosa cambierebbe
### Codice Flutter
- `GeolocationService` diventerebbe implementation-first in Dart (senza dipendere dal channel Android per la logica principale).
- La configurazione oggi mappata in `Preferences.buildConfig()` andrebbe trasformata nei parametri previsti dai plugin.
- Le chiamate correnti (`start`, `stop`, `requestPosition`, `isTracking`, log) restano API stabili da mantenere, ma cambierebbe il backend interno.

### Android
- Il foreground service Kotlin potrebbe essere ridotto o rimosso (in base al plugin scelto).
- Resterebbe comunque necessaria la corretta gestione permessi runtime e notifica persistente per tracking continuo.
- Minore codice custom ma minor controllo fine su alcuni comportamenti edge-case.

### iOS
- Abilitazione modalità background location in `Info.plist` (`UIBackgroundModes: location`).
- Gestione permessi Always/WhenInUse e relative descrizioni privacy.
- Vincoli Apple: frequenza update non garantita come Android; comportamento dipende da policy energetiche e review.

## Pro e contro
### Pro
- Un solo flusso applicativo principale in Flutter per entrambe le piattaforme.
- Supporto iOS reale senza riscrivere plugin nativo completo in Swift.
- Riduzione complessita di manutenzione nativa nel lungo periodo.

### Contro
- Introduzione dipendenze esterne aggiuntive.
- Minore controllo low-level rispetto al servizio Kotlin custom su Android.
- Richiede fase di tuning/test specifica iOS (permessi, frequenza, affidabilita in background).

## Impatti su rilascio e qualità
- Necessario un ciclo di test dedicato su dispositivi reali Android/iOS per validare:
  - avvio/stop tracking,
  - invio posizione periodico,
  - comportamento a schermo spento,
  - ripresa dopo kill/reboot,
  - consumo batteria,
  - compatibilita con policy store.
- Necessario aggiornare checklist release (permessi, background modes, note privacy).

## Strategia di migrazione consigliata
1. Introdurre feature flag (`trackingBackend = native|flutter`).
2. Implementare backend Flutter mantenendo API `GeolocationService` invariata.
3. Eseguire rollout progressivo interno (QA -> beta).
4. Valutare metriche affidabilita e batteria.
5. Solo dopo esito positivo, deprecare gradualmente il backend Kotlin.

## Raccomandazione attuale
Per il momento e corretto mantenere Kotlin + servizio nativo Android (controllo massimo e continuita operativa).
La migrazione cross-platform va pianificata come iniziativa dedicata, con focus primario sul supporto iOS e validazione runtime su campo.

## Roadmap operativa (proposta)
### Fase 0 - Preparazione e baseline
- Durata stimata: 0.5-1 giorno.
- Attivita:
  - Definire metriche baseline su backend nativo (stabilita tracking, invii/ora, crash, batteria).
  - Congelare API pubblica di `GeolocationService` (`start`, `stop`, `requestPosition`, `isTracking`, log).
  - Preparare piano test su dispositivi reali (Android + iOS).
- Exit criteria:
  - Dashboard baseline disponibile.
  - Casi test minimi approvati.

### Fase 1 - Introduzione backend Flutter dietro feature flag
- Durata stimata: 1-2 giorni.
- Attivita:
  - Aggiungere flag runtime/config (`trackingBackend = native|flutter`).
  - Implementare adapter Flutter mantenendo l'interfaccia corrente di `GeolocationService`.
  - Integrare plugin scelti (`geolocator` + `flutter_foreground_task` + eventuale `background_fetch/workmanager`).
- Exit criteria:
  - Build Android/iOS compilano con backend Flutter abilitabile/disabilitabile.
  - Nessuna regressione sui flussi UI principali.

### Fase 2 - Hardening Android
- Durata stimata: 1-2 giorni.
- Attivita:
  - Verificare comportamento foreground in app killata, reboot, schermo spento.
  - Confrontare frequenza invio e consumo batteria contro baseline nativa Kotlin.
  - Allineare notifiche e azioni rapide (start/stop/sos).
- Exit criteria:
  - Stabilita equivalente al backend nativo entro soglia concordata.
  - Deviazione batteria entro limite accettabile.

### Fase 3 - Hardening iOS
- Durata stimata: 2-3 giorni.
- Attivita:
  - Configurare `Info.plist` e background modes location.
  - Testare permessi Always/WhenInUse e flussi di denial/re-enable.
  - Verificare continuita tracking in background reale (non simulatore).
- Exit criteria:
  - Tracking iOS affidabile sui device target.
  - Nessun blocco noto rispetto alle policy Apple.

### Fase 4 - Beta interna e rollout controllato
- Durata stimata: 2-4 giorni.
- Attivita:
  - Attivare backend Flutter per QA interno e poi gruppo beta ristretto.
  - Monitorare crash, percentuale invii riusciti, latenza e consumo.
  - Raccolta feedback da casi d'uso reali (guida lunga, segnale scarso, multitasking).
- Exit criteria:
  - KPI stabili per almeno una finestra di osservazione concordata.
  - Nessun bug bloccante aperto.

### Fase 5 - Switch graduale e deprecazione Kotlin
- Durata stimata: 1-2 giorni + osservazione.
- Attivita:
  - Portare default su backend Flutter mantenendo fallback native.
  - Dopo stabilizzazione, pianificare rimozione del servizio Kotlin non piu usato.
  - Pulizia codice, dipendenze e documentazione finale.
- Exit criteria:
  - Backend Flutter default in produzione senza regressioni critiche.
  - Piano rollback documentato e verificato.

## Stima complessiva
- Implementazione tecnica: 6-10 giorni lavorativi.
- Con validazione reale e rollout: 2-3 settimane calendario (in base a QA/beta).

## Comandi operativi (Android Studio + run app)
Comandi usati per preparare ed avviare l'app su Android:

```bash
cd "c:/Users/finamore_alessio/workspace/minesql/traccar-client"
flutter --version
flutter devices
```

Avvio Android Studio sul modulo Android:

```bash
cmd.exe /c start "" "C:\Program Files\Android\Android Studio\bin\studio64.exe" "c:\Users\finamore_alessio\workspace\minesql\traccar-client\android"
```

Install dipendenze e run su device Android collegato:

```bash
cd "c:/Users/finamore_alessio/workspace/minesql/traccar-client"
flutter pub get
flutter run -d RZCX11YCZLA
```

Nota: sostituire `RZCX11YCZLA` con l'ID del proprio device (`flutter devices`).

Se il server web gira in locale (es. `localhost:8088`), abilitare il port forwarding ADB prima del run:

```bash
adb -s RZCX11YCZLA reverse tcp:8088 tcp:8088
adb -s RZCX11YCZLA reverse --list
```

Pulizia mapping (opzionale):

```bash
adb -s RZCX11YCZLA reverse --remove tcp:8088
```

Stop app sul device (per rilancio manuale):

```bash
adb -s RZCX11YCZLA shell am force-stop com.digitaltrack.mywebview
```

## Test funzionale guidato start/stop tracking (Android)
### 1) Start tracking via deep link

```bash
adb -s RZCX11YCZLA shell am start -a android.intent.action.VIEW -d "com.digitaltrack.mywebview://action/start" com.digitaltrack.mywebview
adb -s RZCX11YCZLA shell dumpsys activity services com.digitaltrack.mywebview | sed -n '1,220p'
```

Esito atteso:
- Presenza di `.TrackingService` nei servizi attivi.
- `isForeground=true` e `foregroundId=1` nel blocco del service.

### 2) Stop tracking via deep link

```bash
adb -s RZCX11YCZLA shell am start -a android.intent.action.VIEW -d "com.digitaltrack.mywebview://action/stop" com.digitaltrack.mywebview
adb -s RZCX11YCZLA shell dumpsys activity services com.digitaltrack.mywebview | sed -n '1,220p'
```

Esito atteso:
- Assenza di `.TrackingService` nei servizi attivi (restano eventuali altri service dell'app, ad es. Firebase messaging o WebView sandbox).
