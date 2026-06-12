# SKILL - Deploy Android su un'altra macchina (Windows)

Questa guida serve per eseguire il deploy su Google Play (`beta`) con gli stessi sorgenti del progetto, su una macchina nuova.

## Obiettivo

Eseguire con successo:

```bash
cd fastlane
C:/Ruby33-x64/bin/ridk.cmd exec fastlane android deploy
```

## 1) Prerequisiti macchina

Installa questi componenti prima di tutto:

1. Android Studio (con SDK, Build-Tools, cmdline-tools, NDK se richiesto dal progetto).
2. JDK 21 (consigliato: JBR di Android Studio).
3. Flutter SDK (stessa major/minor usata dal progetto).
4. RubyInstaller 3.3 x64 (path atteso: `C:\Ruby33-x64`).
5. Git.

## 2) Clona e prepara il progetto

Dal root repository:

```bash
flutter clean
flutter pub get
```

Verifica che l'app Android sia configurata correttamente:

1. `android/app/build.gradle.kts` deve avere `targetSdk = 35`.
2. `android/app/build.gradle.kts` deve includere:

```kotlin
implementation("androidx.fragment:fragment-ktx:1.6.2")
```

## 3) Configurazione credenziali Play Store

Assicurati che esista:

- `fastlane/google-play-service-account.json`

La service account deve avere i permessi Play Console necessari al rilascio sulla track `beta`.

## 4) Setup Ruby + MSYS2 (solo prima volta)

In PowerShell (Admin consigliato):

```powershell
C:\Ruby33-x64\bin\ridk.cmd version
C:\Ruby33-x64\bin\ridk.cmd install 3
```

Se `ridk install 3` fallisce per SSL aziendale, vedi la sezione "Ambiente corporate (proxy/SSL inspection)".

## 5) Install dipendenze Ruby/Fastlane

Vai nella cartella `fastlane`:

```bash
cd fastlane
```

Se il progetto contiene `Gemfile`, usa Bundler:

```bash
C:/Ruby33-x64/bin/ridk.cmd exec bundle install
C:/Ruby33-x64/bin/ridk.cmd exec bundle exec fastlane android deploy
```

Se non c'e `Gemfile`, usa Fastlane diretto:

```bash
C:/Ruby33-x64/bin/ridk.cmd exec fastlane android deploy
```

## 6) Verifica output build

A build completata deve esistere:

- `build/app/outputs/bundle/release/app-release.aab`

## 7) Ambiente corporate (proxy/SSL inspection)

Se compaiono errori come:

- `certificate verify failed (self-signed certificate in certificate chain)`

allora devi usare un bundle CA che includa anche la root aziendale.

### 7.1 Esporta il certificato root aziendale

Esporta la root aziendale (es. Netskope/Zscaler) in PEM da Windows Certificate Store e salvala, ad esempio, come:

- `fastlane/corp-root.pem`

### 7.2 Crea un bundle CA combinato per Ruby

Da `fastlane`:

```bash
cp /c/Ruby33-x64/bin/etc/ssl/cert.pem ./ruby-combined-ca.pem
cat ./corp-root.pem >> ./ruby-combined-ca.pem
```

### 7.3 Usa il bundle CA durante i comandi

In PowerShell:

```powershell
$env:SSL_CERT_FILE=(Resolve-Path .\ruby-combined-ca.pem)
C:\Ruby33-x64\bin\ridk.cmd exec bundle install
C:\Ruby33-x64\bin\ridk.cmd exec bundle exec fastlane android deploy
```

Se `ridk install 3` fallisce su `pacman` (MSYS2), potrebbe essere necessario aggiungere la root aziendale anche al CA bundle di MSYS2:

- `C:\Ruby33-x64\msys64\usr\ssl\certs\ca-bundle.crt`

Esempio (con backup):

```powershell
Copy-Item C:\Ruby33-x64\msys64\usr\ssl\certs\ca-bundle.crt C:\Ruby33-x64\msys64\usr\ssl\certs\ca-bundle.crt.bak
Get-Content .\corp-root.pem | Add-Content C:\Ruby33-x64\msys64\usr\ssl\certs\ca-bundle.crt
```

## 8) Problemi noti e fix rapidi

1. Build OK ma upload KO con SSL error:
- Causa: CA aziendale non trusted da Ruby/Faraday.
- Fix: usa `SSL_CERT_FILE` con bundle combinato.

2. Errore lint su Activity Result / Fragment:
- Fix: `androidx.fragment:fragment-ktx:1.6.2` in `android/app/build.gradle.kts`.

3. Crash/instabilita Gradle su macchina limitata:
- Usa impostazioni conservative in `android/gradle.properties`:
- `org.gradle.daemon=false`
- `org.gradle.workers.max=2`

4. Upload rifiutato da Play a commit time (Foreground Service):
- Non e un errore di build.
- Completa in Play Console la dichiarazione "Foreground Service permissions" per l'app.

## 9) Pulizia file temporanei

Non committare certificati temporanei locali. Rimuovi eventuali file come:

- `corp-root.pem`
- `ruby-combined-ca.pem`
- export `.cer/.pem` temporanei

## 10) Comando finale standard

Da `fastlane`:

```powershell
$env:SSL_CERT_FILE=(Resolve-Path .\ruby-combined-ca.pem)
C:\Ruby33-x64\bin\ridk.cmd exec bundle exec fastlane android deploy
```

Se non usi Bundler/Gemfile:

```powershell
$env:SSL_CERT_FILE=(Resolve-Path .\ruby-combined-ca.pem)
C:\Ruby33-x64\bin\ridk.cmd exec fastlane android deploy
```
