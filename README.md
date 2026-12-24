<div align="center">

<img src=".github/folio.png" alt="Folio" width="160">

# Folio

**Lightweight native macOS menu bar library for apps distributed via GitHub Releases. Track local versions, spot new releases with a clean badge, and install or update in one click with SHA-256 verification and automatic quarantine cleanup.**

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
[![CI](https://github.com/infinition/folio/actions/workflows/ci.yml/badge.svg)](https://github.com/infinition/folio/actions/workflows/ci.yml)
[![Release](https://github.com/infinition/folio/releases/latest)](https://github.com/infinition/folio/releases)

[English](#english) | [Français](#francais)

</div>

---

<a name="english"></a>

## English

Managing open-source macOS apps published on GitHub Releases normally means checking repositories by hand, downloading `.dmg` or `.zip` packages, dragging `.app` bundles into `/Applications`, and running `xattr -cr` on ad-hoc signed builds every single time.

Folio keeps a single unobtrusive icon in your menu bar and centralizes your own GitHub macOS apps alongside any third-party `owner/repo` into one visual library. When a new macOS release is published, a compact badge appears and you can update in one click.

<div align="center">
<img src="docs/screenshots/popover_library.png" alt="Folio GitHub macOS app library" width="330">
&nbsp;&nbsp;
<img src="docs/screenshots/popover_discover.png" alt="Folio GitHub repository discovery" width="330">
</div>

<p align="center"><i>Compare installed and published versions in Library. Follow any public GitHub account in Discover.</i></p>

<div align="center">
<img src="docs/screenshots/popover_permissions.png" alt="Folio permissions tab" width="330">
</div>

<p align="center"><i>Wipe every privacy permission recorded for a macOS app, or one category at a time.</i></p>

### Features

- **Visual GitHub app library**: add any public or private repository (`owner/repo` or GitHub URL). Folio reads the installed version directly from `/Applications/<App>.app/Contents/Info.plist`, displays the real app icon, shows whether each installed app is running, and highlights available updates with a red badge on the menu bar icon and card.
- **One-click install and update**: automatically picks the best macOS package for your architecture (`arm64` / `universal` / `x86_64`, `.zip` or `.dmg`), verifies `SHA-256` against `checksums-sha256.txt` when provided, extracts or mounts cleanly, gracefully closes running instances before replacing in `/Applications`, clears quarantine (`xattr -cr`) for ad-hoc builds, and optionally relaunches the updated app.
- **Follow a public account without signing in.** Type `infinition`, `@infinition` or a GitHub profile URL in Library or Discover. Folio tracks the account’s public macOS releases and checks for new apps during refreshes. It never installs an app just because you followed an account. Use `owner/repo` for one app.
- **Manage sources in Settings.** The built-in `@infinition` source is on by default. Turning it off removes its automatic entries and keeps manually added repositories and installed apps. Removing a card hides it from future scans. Add its exact `owner/repo` to restore it.
- **Discovery uses GitHub’s public API.** Folio checks DMGs and ZIPs with macOS filename hints. For a generic ZIP, add the repository directly. Large scans resume at the next check, subject to GitHub’s quota. Authentication via GitHub CLI or a Keychain token remains optional for a higher quota and access to your private repositories.
- **Update Folio from Library.** Track `infinition/folio` through the built-in source or add it manually. Update All handles Folio last. Folio checks the official asset URLs, SHA-256, bundle identifier, version and code signature before an atomic swap. A helper waits for the old process to exit before reopening the app. Install 1.1.0 manually once if upgrading from an earlier version.
- **Wipe privacy permissions for dev builds.** The Permissions tab reads the macOS privacy database (TCC) and lists each app with recorded Camera, Microphone, Screen Recording, Accessibility, Input Monitoring, Full Disk Access, Automation and other decisions. Wipe every category for an app in one click (`tccutil reset All <bundleID>`), or click a single category to revoke only that permission. A manual bundle identifier field covers uninstalled apps or restricted setups. Full Disk Access lets Folio list records; wiping by bundle ID works without it, and Accessibility, Screen Recording, Input Monitoring or Full Disk Access apply after the target app is relaunched.
- **Conditional checks.** Folio sends cached ETags with update requests to reduce data transfers.
- **Zero-clutter native design**: pure AppKit `NSStatusBarButton` with lazy SwiftUI popover teardown, coalesced check timer (`Manual`, `3 h`, `6 h`, `12 h`, `24 h`), sleep/lock pause, Launch at Login (`SMAppService`), and bilingual English and French interface (`locales/en.json`, `locales/fr.json`).
- **iCloud Drive storage**: settings and library are saved in the `Folio` folder at the root of iCloud Drive when it is available. Existing local library data is copied on first launch. GitHub tokens remain in the macOS Keychain.

### Resource Efficiency

| Mechanism | Behavior |
| :--- | :--- |
| **Pure AppKit menu bar** | Native `NSStatusBarButton` and `NSMenu` with zero SwiftUI views retained while closed. |
| **Lazy popover teardown** | The `NSHostingController` and discovery list are released as soon as the popover closes. |
| **On-demand local scan** | `/Applications` is scanned only when opening the library or checking updates (zero FSEvents watchers). |
| **On-demand permission read** | The TCC database is read only when the Permissions tab opens, and the list is released when the popover closes. |
| **Coalesced ETag timer** | Single spaced timer (default 6 hours) with 10% leeway and automatic pause during display sleep, system sleep, or screen lock. |
| **No token leaks** | GitHub tokens live strictly in macOS Keychain or in-memory `gh auth token` output, never written to JSON or logs. |

<div align="center">
<img src="docs/screenshots/popover_settings.png" alt="Folio settings" width="330">
</div>

<p align="center"><i>Check frequency, quarantine cleanup, SHA-256 verification, optional GitHub authentication, and live self-footprint display.</i></p>

### Installation (macOS 14+)

1. Download the latest `Folio-x.y.z-macos-arm64.dmg` (or `.zip`) from the [Releases](https://github.com/infinition/folio/releases) page.
2. Drag `Folio.app` into `/Applications`.
3. Because open-source release builds are ad-hoc signed without a paid Apple Developer certificate, clear the macOS quarantine attribute once in Terminal:
   ```bash
   xattr -cr /Applications/Folio.app
   ```
4. Launch `Folio.app`. No permission is required for library, discovery and updates. To list privacy records in the Permissions tab, grant Folio Full Disk Access in System Settings; wiping by bundle identifier works without it.

### Build from source

Requires macOS 14+ and Xcode Command Line Tools (`swift` 6+).

```bash
git clone https://github.com/infinition/folio.git
cd folio
swift test
./scripts/build_app.sh --install
open /Applications/Folio.app
```

To package a distributable `.dmg`, `.zip`, and SHA-256 checksums:

```bash
./scripts/build_app.sh --dmg
```

### Architecture

- `Sources/FolioCore/Models`: persisted preferences (`FolioSettings`), tracked repository models (`TrackedRepo`, `RepoSlug`), and semantic version comparator (`VersionComparator`).
- `Sources/FolioCore/Services`: `ReleaseAssetSelector` (architecture scoring and SHA-256 parser), `LocalAppScanner` (`/Applications` Info.plist reader), `GitHubReleasesService` (ETag REST + GraphQL discovery), `AppInstallerService` (download, CryptoKit SHA-256 verification, `ditto`/`hdiutil` extraction, `xattr -cr`, graceful stop/relaunch), `PrivacyPermissionService` (read-only TCC database query and `tccutil reset` per app or category), `KeychainTokenStore`, and `LibraryStore`.
- `Sources/FolioRelaunch` waits for the previous Folio process to exit, opens the replacement and restores the backup if macOS refuses to open it.
- `Sources/FolioCore/Engine`: `PowerStateMonitor` and `FolioCoordinator`.
- `Sources/FolioCore/UI`: native AppKit `FolioStatusBarController` and lazy SwiftUI `FolioPopoverView`.
- `Sources/FolioCore/Localization` & `locales/`: externalized `en.json` and `fr.json` tables with unit-tested parity.

### Legal Notice

Folio is an independent open-source project licensed under the [MIT License](LICENSE). It is not affiliated with, endorsed by, or sponsored by Apple Inc. or GitHub, Inc. macOS is a trademark of Apple Inc. GitHub is a trademark of GitHub, Inc.

---

<a name="francais"></a>

## Français

Gérer ses applications macOS open source distribuées via GitHub Releases oblige habituellement à surveiller les dépôts à la main, télécharger le `.dmg` ou `.zip`, copier le `.app` dans `/Applications`, puis relancer `xattr -cr` sur chaque build signé en ad-hoc.

Folio place une icône discrète dans la barre des menus et centralise vos propres applications macOS GitHub ainsi que n'importe quel dépôt tiers `owner/repo` dans une bibliothèque visuelle. Dès qu'une nouvelle release macOS est publiée, un badge discret s'affiche et la mise à jour se fait en un clic.

### Fonctionnalités

- **Bibliothèque visuelle GitHub** : ajoutez n'importe quel dépôt public ou privé (`owner/repo` ou URL GitHub). Folio lit directement la version installée dans `/Applications/<App>.app/Contents/Info.plist`, affiche la vraie icône de l'app, indique si chaque app installée est en cours d'exécution et signale les mises à jour par un badge rouge sur la barre des menus et la carte.
- **Installation et mise à jour en un clic** : sélectionne automatiquement le meilleur paquet macOS pour votre architecture (`arm64` / `universal` / `x86_64`, `.zip` ou `.dmg`), vérifie le `SHA-256` via `checksums-sha256.txt` s'il est présent, extrait ou monte proprement l'archive, ferme proprement l'app si elle tourne avant de remplacer `/Applications/<App>.app`, retire la quarantaine (`xattr -cr`) pour les builds ad-hoc et relance automatiquement l'app si elle était ouverte.
- **Suivre un compte sans connexion.** Saisissez `infinition`, `@infinition` ou l’URL d’un profil GitHub dans Bibliothèque ou Découvrir. Folio ajoute les apps macOS publiques et cherche les nouveautés à chaque vérification. Le suivi ne déclenche aucune installation. Pour une seule app, utilisez `propriétaire/dépôt`.
- **Gérer les comptes dans Réglages.** Le compte intégré `@infinition` est activé par défaut. Décochez-le pour retirer ses entrées automatiques. Les ajouts manuels et les apps installées sont conservés. Une app retirée de la bibliothèque reste exclue des vérifications du compte. Pour la rétablir, saisissez son dépôt complet.
- **Découverte via l’API publique de GitHub.** Folio recherche les DMG et les ZIP dont le nom indique macOS. Pour un ZIP générique, ajoutez le dépôt directement. Les scans volumineux reprennent à la vérification suivante selon le quota disponible. La connexion par GitHub CLI ou par jeton dans le Trousseau reste facultative pour augmenter le quota ou consulter vos dépôts privés.
- **Mettre à jour Folio depuis la bibliothèque.** Gardez le compte intégré actif ou ajoutez `infinition/folio` manuellement. Lors d’une mise à jour groupée, Folio passe en dernier. L’app vérifie les URL officielles, la somme SHA-256, l’identifiant du paquet, la version et la signature avant le remplacement atomique. Un processus auxiliaire attend la fermeture de l’ancienne version avant de relancer Folio. Depuis une version antérieure, installez la 1.1.0 manuellement une fois.
- **Effacer les autorisations pour les builds de dev.** L'onglet Autorisations lit la base de confidentialité macOS (TCC) et liste chaque app avec ses décisions Caméra, Microphone, Enregistrement d'écran, Accessibilité, Surveillance des entrées, Accès complet au disque, Automation et autres. Effacez toutes les catégories d'une app en un clic (`tccutil reset All <bundleID>`), ou cliquez une catégorie pour révoquer uniquement celle-ci. Un champ par identifiant de bundle couvre les apps désinstallées ou les configurations restreintes. L'Accès complet au disque permet à Folio de lister les entrées ; l'effacement par identifiant fonctionne sans ce droit, et Accessibilité, Enregistrement d'écran, Surveillance des entrées ou Accès complet au disque prennent effet après relance de l'app ciblée.
- **Vérifications conditionnelles.** Folio utilise les ETag des versions déjà consultées pour réduire les transferts.
- **Design natif sobre** : `NSStatusBarButton` AppKit pur, libération immédiate du popover SwiftUI à la fermeture, vérification espacée (`Manuel`, `3 h`, `6 h`, `12 h`, `24 h`), pause sur veille/verrouillage, lancement au démarrage (`SMAppService`) et interface complète français et anglais (`locales/fr.json`, `locales/en.json`).
- **Stockage iCloud Drive** : les réglages et la bibliothèque sont sauvegardés dans le dossier `Folio` à la racine d'iCloud Drive lorsqu'il est disponible. L'ancienne bibliothèque locale est copiée au premier lancement. Les tokens GitHub restent dans le Trousseau macOS.

### Sobriété et efficacité

| Mécanisme | Comportement |
| :--- | :--- |
| **Barre des menus AppKit pure** | `NSStatusBarButton` et `NSMenu` natifs, aucune vue SwiftUI conservée au repos. |
| **Libération à la fermeture** | Le `NSHostingController` et la liste de découverte sont libérés dès la fermeture du popover. |
| **Scan local à la demande** | `/Applications` n'est lu qu'à l'ouverture de la bibliothèque ou lors d'une vérification (zéro watcher continu). |
| **Lecture TCC à la demande** | La base des autorisations n'est lue qu'à l'ouverture de l'onglet Autorisations, et la liste est libérée à la fermeture du popover. |
| **Timer ETag espacé** | Un seul timer (6 h par défaut) avec 10 % de tolérance et mise en pause automatique en veille ou écran verrouillé. |
| **Zéro fuite de token** | Les tokens GitHub restent strictement dans le Trousseau macOS ou en mémoire (`gh auth token`), jamais écrits en clair. |

### Installation (macOS 14+)

1. Téléchargez `Folio-x.y.z-macos-arm64.dmg` (ou `.zip`) depuis la page [Releases](https://github.com/infinition/folio/releases).
2. Glissez `Folio.app` dans `/Applications`.
3. L'application open source étant signée en ad-hoc sans certificat Apple Developer payant, retirez l'attribut de quarantaine macOS une seule fois dans le Terminal :
   ```bash
   xattr -cr /Applications/Folio.app
   ```
4. Lancez `Folio.app`. Aucune autorisation n'est requise pour la bibliothèque, la découverte et les mises à jour. Pour lister les entrées dans l'onglet Autorisations, accordez l'Accès complet au disque à Folio dans Réglages Système ; l'effacement par identifiant de bundle fonctionne sans ce droit.

### Compiler depuis les sources

```bash
git clone https://github.com/infinition/folio.git
cd folio
swift test
./scripts/build_app.sh --install
open /Applications/Folio.app
```

### Architecture

Le module Swift `FolioCore` regroupe les modèles, les services GitHub, d’installation et de permissions (`PrivacyPermissionService` : lecture seule de la base TCC et `tccutil reset` par app ou catégorie), la coordination et les vues SwiftUI. `FolioApp` démarre l’app de barre des menus. `FolioRelaunch` assure la relance après remplacement. Les traductions sont dans `locales/`.

### Mention légale

Folio est un projet open source indépendant sous [licence MIT](LICENSE). Il n'est ni affilié, ni approuvé, ni sponsorisé par Apple Inc. ni GitHub, Inc. macOS est une marque déposée d'Apple Inc. GitHub est une marque déposée de GitHub, Inc.
