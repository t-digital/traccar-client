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
