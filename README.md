# Vokabeltrainer (Flutter)

    flutter create . --project-name vokabeltrainer   # einmalig im Projektordner
    flutter pub get
    flutter run

Android Release: in android/app/src/main/AndroidManifest.xml
`<uses-permission android:name="android.permission.INTERNET"/>` ergänzen.

## Pack-Format
{"id":"strandurlaub","name":"Strandurlaub","words":[{"es":"la playa","de":"der Strand"}]}

## Website
Lege die Pack-Dateien + eine index.json auf deinen Server
({"packs":[{"name":"Schule","url":"schule.json","count":8}]})
und trage die URL in main.dart bei `defaultIndexUrl` ein.
Die Website braucht CORS-Header, falls du die App als Web-App laufen lässt.
