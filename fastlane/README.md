fastlane Android deploy (traccar-client)
----

Questa configurazione replica la procedura di deploy Android Store usata in DigitalTrackApp, adattata al progetto Flutter `traccar-client`.

Prerequisiti
1. Gemma `fastlane` installata.
2. Service account Google Play con file JSON disponibile.
3. Firma release Android configurata in `environment/key.properties`.

Configurazione credenziali Play Store
1. Opzione consigliata: imposta variabile ambiente `SUPPLY_JSON_KEY` con path assoluto del JSON.
2. Opzione alternativa: copia il file in `fastlane/google-play-service-account.json`.

Lane disponibili
1. `fastlane android test`: esegue test Android via Gradle.
2. `fastlane android beta`: genera AAB release.
3. `fastlane android deploy`: genera AAB e pubblica su track `beta`.
4. `fastlane android internal`: genera AAB e pubblica su track `internal`.

Note
1. Il package name usato per Play Store e `com.digitaltrack.mywebview`.
2. Il Fastfile rileva automaticamente Android SDK da `ANDROID_SDK_ROOT`, `ANDROID_HOME` o path standard locale.