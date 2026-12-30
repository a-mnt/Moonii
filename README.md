![Moonii, vos histoires sur votre boîte à histoires](docs/banniere.png)

# Moonii

Application Mac, iPhone et iPad pour créer des packs d'histoires, à partir de podcasts ou de vos MP3, et les copier sur une Flam ou une Lunii.

**macOS 26, iOS 26 ou iPadOS 26, ou plus récent · français · licence GPL v3**

> [!WARNING]
> Moonii est un projet jeune. Avant le premier essai, copiez tout le contenu de votre boîte sur votre Mac, fichiers cachés compris (⌘⇧. dans le Finder).

## Ce que fait Moonii

- **Podcasts** : collez un lien Apple Podcasts ou un flux RSS, choisissez les épisodes, leur ordre et leur titre. Suivez une émission pour voir les épisodes qui ne sont pas encore dans un pack.
- **MP3** : déposez vos fichiers ou un dossier, écoutez-les, regroupez-les en blocs. Les livres audio `.m4b` se découpent en chapitres.
- **Son** : même volume partout, coupe du début et de la fin.
- **Titres** : police et couleurs au choix, ou couleurs au hasard pour chaque chapitre.
- **Annonces vocales** : voix du Mac, texte lu différent du titre, ou votre propre voix au micro.
- **Audiothèque** : tous vos packs au même endroit, à modifier, essayer ou copier quand vous voulez.
- **Simulateur** : parcourez un pack avec les mêmes boutons que la boîte, avant de le copier.
- **Gestion de la boîte** : ordre, masquage, mode nuit, suppression, sauvegarde d'une histoire ou de toute la boîte, test de la connexion.
- **Suivi** : étapes, débit, temps écoulé et restant pour chaque création et chaque transfert, avec pause et annulation.

## Boîtes prises en charge

| Boîte | État |
| --- | --- |
| Flam | Firmware 2 pour les histoires au format Lunii |
| Lunii v3 | Oui |
| Lunii v1 et v2 | Oui |

Vos retours d'essai sont les bienvenus dans les [issues](../../issues). Ne joignez jamais les fichiers `.md` ou `.mdf` de votre boîte : ils contiennent ses clés.

## Installer

1. Téléchargez le fichier `.dmg` depuis la page [Releases](../../releases).
2. Ouvrez-le et glissez Moonii dans Applications.
3. Si macOS bloque le premier lancement : Réglages Système, Confidentialité et sécurité, puis « Ouvrir quand même ».

Moonii vérifie une fois par jour si une nouvelle version est publiée ici, et vous propose d'ouvrir la page de téléchargement. Ce contrôle se désactive dans les Paramètres.

## Formats

- **Import** : packs STUdio (`.zip`, `.7z`), `.plain.pk`, `.v2.pk`, sauvegardes de Flam, et sauvegardes de Lunii v3 sur leur boîte d'origine.
- **Modification et simulateur** : packs STUdio.
- **Audio** : MP3 mono, de 48 à 128 kbit/s au choix.

## Comment votre boîte est protégée

- Une histoire est copiée dans un dossier provisoire, relue et comparée à l'original, puis mise en place d'un coup. Une annulation ou un câble débranché ne laisse pas d'histoire incomplète dans le menu.
- La liste des histoires est sauvegardée sur le Mac à chaque branchement et avant chaque copie.
- Si cette liste est absente ou abîmée, Moonii refuse d'écrire.

## Sur iPhone et iPad

Ces versions sont nouvelles et se compilent avec Xcode. Il faut un appareil avec prise USB-C : iPhone 15 ou plus récent, ou iPad équivalent.

- La première fois, touchez « Choisir la boîte », puis LUNII ou FLAM, et « Ouvrir ». Le système n'ouvre un disque qu'après ce choix.
- Gardez Moonii à l'écran pendant une création ou un transfert.
- Les packs `.7z` et les voix de Siri ne sont pas disponibles sur iPhone et iPad.

## Compiler

Il faut macOS 26 et Xcode 26. Rien d'autre à installer.

1. Ouvrez `Moonii.xcodeproj`.
2. Dans l'onglet Signing & Capabilities, choisissez votre équipe si Xcode le demande.
3. À côté du nom du projet, choisissez « My Mac », votre iPhone ou votre iPad, puis lancez avec ⌘R.

`creer-dmg.command` fabrique le fichier d'installation pour Mac, et `creer-ipa.command` celui pour iPhone et iPad. Le `.ipa` signé ne s'installe que sur vos appareils enregistrés ; `./creer-ipa.command --sans-signature` en fait un à signer soi-même. Les tests du moteur se lancent avec `swift test` dans `Packages/MooniiCore`.

| Dossier | Contenu |
| --- | --- |
| `Moonii` | Interface SwiftUI et services macOS, iOS et iPadOS (image, son, voix) |
| `Packages/MooniiCore` | Moteur sans interface : boîtes, formats, podcasts, progression, et ses tests |

## Origine et licences

Moonii est distribué sous [licence GPL v3](LICENSE). Il s'appuie sur :

- [Lunii.QT](https://github.com/o-daneel/Lunii.QT) (GPL v3) : pilotes Flam et Lunii, formats de packs, portés en Swift.
- [lunii-podcast-pack](https://github.com/ptiyannou/lunii-podcast-pack), © 2026 ptiyannou ([licence MIT](LICENSES/lunii-podcast-pack.txt)) : création des packs.
- [LAME](https://lame.sourceforge.io) ([LGPL](Packages/MooniiCore/Sources/CLame/COPYING)) : encodage et décodage MP3.

Projet indépendant, sans lien avec Lunii. Lunii et Flam sont des marques de leur propriétaire. Moonii ne fournit aucune histoire : les packs créés à partir de contenus protégés sont réservés à votre usage personnel.
