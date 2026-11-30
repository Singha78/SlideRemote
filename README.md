# SlideRemote

Télécommande PowerPoint pour iPhone : changez de diapo depuis le téléphone et lisez **vos propres notes**, écrites dans l'app diapo par diapo.

```
iPhone (app SlideRemote)  ──Wi-Fi──►  PC Windows (Lancer_SlideRemote.bat)  ──COM──►  PowerPoint
```

## Fonctionnalités

- Diapo suivante / précédente : gros boutons, ou glisser sur l'aperçu
- Aperçu de la diapo en cours et de la suivante, compteur « 5 / 20 »
- Lancer le diaporama (depuis le début ou depuis la diapo en cours), le quitter, écran noir
- Grille des diapos pour aller directement à l'une d'elles
- **Notes personnelles par diapo**, enregistrées sur l'iPhone :
  - modifiables pendant la présentation (bouton ✎) ou à l'avance, même sans connexion (section « Mes notes »)
  - liées à l'identifiant interne de la diapo : elles suivent la diapo si vous la déplacez dans le fichier
  - import des notes du commentateur PowerPoint si vous en avez déjà, export en texte
  - taille du texte réglable (A− / A+)
- Chronomètre lancé automatiquement avec le diaporama (touchez-le pour le remettre à zéro)
- L'écran de l'iPhone reste allumé pendant la présentation
- Protection par code PIN

## 1. Côté PC (Windows)

1. Double-cliquez sur **`SlideRemote.exe`** (rien à installer, Python n'est pas nécessaire).
2. La fenêtre affiche **l'adresse IP**, le **port** (8765), le **code PIN** et un **QR code** :
   scannez-le avec l'appareil photo de l'iPhone pour ouvrir l'app et vous connecter directement.
   Elle montre aussi en direct la présentation ouverte, la diapo en cours, si l'iPhone est connecté
   et l'historique des commandes.
   - Bouton « Nouveau code PIN » pour en changer. Le réglage est conservé dans `%APPDATA%\SlideRemote\config.json`.
   - Windows peut afficher « Windows a protégé votre ordinateur » (exe non signé) : « Informations complémentaires » puis « Exécuter quand même ».
   - Pour recompiler l'exe après une modification : `pc-server/Compiler_exe.bat`.
   - Sans l'exe, `pc-server/Lancer_SlideRemote.bat` lance la même chose en mode console (nécessite Python).
3. Au premier lancement, Windows demande d'autoriser SlideRemote dans le pare-feu : cochez **Réseaux privés**.
   - Votre Wi-Fi doit être en profil « Privé » (Paramètres > Réseau et Internet > Wi-Fi > propriétés).
   - Si l'iPhone ne trouve pas le PC, ajoutez la règle à la main (PowerShell en administrateur) :
     ```powershell
     netsh advfirewall firewall add rule name="SlideRemote" dir=in action=allow protocol=TCP localport=8765 profile=private
     ```

## 2. Compiler le fichier .ipa (sans Mac, avec GitHub Actions)

Une app iOS ne peut être compilée que sous macOS. GitHub fournit gratuitement des Mac pour ça.

1. Créez un dépôt sur GitHub (privé, c'est possible), par exemple `SlideRemote`.
2. Envoyez-y le contenu de ce dossier `SlideRemote` :
   ```powershell
   cd "C:\Users\langl\OneDrive\03 - Projets code\TEST\SlideRemote"
   git init -b main
   git add .
   git commit -m "SlideRemote"
   git remote add origin https://github.com/<votre-compte>/SlideRemote.git
   git push -u origin main
   ```
3. Sur GitHub, onglet **Actions** : le workflow « Build IPA » démarre tout seul (environ 5 minutes).
4. Quand il est vert, ouvrez-le et téléchargez l'artefact **SlideRemote-ipa** (un .zip qui contient `SlideRemote.ipa`).

Ensuite, chaque `git push` produit un nouvel IPA. Le workflow est aussi lançable à la main (« Run workflow »).

## 3. Installer sur l'iPhone avec Sideloadly

1. Branchez l'iPhone, ouvrez Sideloadly, glissez `SlideRemote.ipa`, entrez votre identifiant Apple, puis **Start**.
2. Sur l'iPhone : Réglages > Général > VPN et gestion de l'appareil > faites confiance à votre identifiant.
3. Avec un compte Apple gratuit, l'app expire au bout de 7 jours : relancez Sideloadly pour la renouveler. Vos notes sont conservées si vous ne supprimez pas l'app.

## 4. Utilisation

1. PC et iPhone sur **le même Wi-Fi** (ou le PC branché sur le partage de connexion de l'iPhone).
2. Ouvrez la présentation dans PowerPoint et lancez `SlideRemote.exe`.
3. Scannez le QR code avec l'appareil photo de l'iPhone, puis touchez « Ouvrir dans SlideRemote ».
   Ou bien, dans l'app : **Rechercher le PC sur le Wi-Fi** (ou tapez l'adresse IP), saisissez le PIN, puis **Se connecter**.
   - Au premier lancement, iOS demande l'accès au **réseau local** : acceptez. Si vous refusez, réactivez-le dans Réglages > Confidentialité et sécurité > Réseau local.
4. Bouton **Diaporama** pour lancer la projection, puis « Suivante » pour avancer.
5. **Notes** : ✎ modifie la note de la diapo affichée ; « Notes » ouvre toutes les diapos pour les remplir à l'avance.
   Après une première connexion, la présentation apparaît dans « Mes notes » sur l'écran d'accueil et reste modifiable sans le PC.

## Structure

```
SlideRemote/
├─ SlideRemote.exe            App PC prête à lancer (non versionnée dans Git)
├─ pc-server/                 Code de l'app PC (Python + COM PowerPoint)
│  ├─ slideremote_app.py      Interface graphique (customtkinter)
│  ├─ slideremote_server.py   Serveur HTTP + pilotage PowerPoint
│  ├─ Compiler_exe.bat        Recompile SlideRemote.exe
│  └─ Lancer_SlideRemote.bat  Version console
├─ ios/                       App iPhone (SwiftUI, iOS 16+)
│  ├─ project.yml             Projet XcodeGen (le .xcodeproj est généré au build)
│  └─ SlideRemote/*.swift
└─ .github/workflows/build-ipa.yml   Compilation de l'IPA non signé
```

### API du serveur (HTTP, port 8765, en-tête `X-Pin`)

| Méthode | Chemin | Rôle |
|---|---|---|
| GET | `/api/info` | identification (sans PIN, sert à la recherche réseau) |
| GET | `/api/state` | diapo courante, total, diaporama en cours, écran noir |
| GET | `/api/slides` | liste des diapos (id, titre, masquée, notes PowerPoint) |
| GET | `/api/slide-image?id=…&w=960` | miniature JPEG |
| POST | `/api/command` | `{"action": "next" \| "prev" \| "goto" \| "start" \| "end" \| "black" \| "white" \| "refresh", "slide": n}` |
