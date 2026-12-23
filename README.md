# ONEXTOOL

**WINDOWS UTILITY TOOLKIT**

One Tool. One Windows. Better Performance.

OnexTool 2.0.10 est un utilitaire PowerShell en un seul fichier, pour Windows 10 et 11. Il utilise Windows PowerShell 5.1 et les composants intégrés à Windows. WinGet est nécessaire uniquement pour les opérations de gestion de paquets.

## Lancement

Dans Windows PowerShell 5.1, exécutez :

```powershell
irm https://raw.githubusercontent.com/Onnex240/OnexTool/main/win.ps1 | iex
```

Cette commande récupère directement la version actuellement publiée dans `main`; elle n’est pas épinglée à une ancienne release. Les tags GitHub restent des instantanés immuables. Le script demande les droits administrateur par UAC. Il peut aussi être enregistré sous `win.ps1` et lancé localement. Vérifiez tout script téléchargé avant de l’exécuter. Comme un script exécuté par `iex` n’a pas de chemin de fichier à relancer, la relance UAC récupère alors la même URL officielle GitHub dans un fichier temporaire et valide sa syntaxe et ses fonctions principales avant de l’ouvrir.

## Fonctionnalités

- Interface inspirée du style Fluent de Winhance : palette neutre sombre ou claire, navigation regroupée, accent bleu, tuiles d’action avec badges d’icônes, chevrons et survol animé; cartes système arrondies, titres hiérarchisés et interface responsive. Les groupes de navigation, menus, actions et cartes affichent une infobulle descriptive au survol. Mode compact et langues française/anglaise.
- Tableau de bord : version et build Windows, CPU, mémoire, GPU, disque système, BIOS, TPM, Secure Boot et état du service Windows Update.
- Tweaks : Game Mode, effets visuels, plans d’alimentation, démarrage, applications en arrière-plan, Explorer, suggestions, priorités temporaires, processus, diagnostics CPU/RAM/GPU, profils et restauration des valeurs de registre sauvegardées. Les actions avancées demandent confirmation.
- Personnaliser Windows : thème clair/sombre, transparence, couleurs d’accent, arrière-plan de connexion, écran de verrouillage, détails d’écran bleu, messages de connexion et Corbeille dans Explorer. Les valeurs sont sauvegardées et vérifiées après écriture; Explorer ou une reconnexion peut être nécessaire.
- Diagnostics de personnalisation : états de veille, options de mise en attente, noms courts NTFS et services de partage/stockage. Ces contrôles sont en lecture seule : les états de veille dépendent du matériel/firmware, et les noms courts ainsi que les services ne sont pas modifiés.
- Cleaner : estimation avant nettoyage, fichiers temporaires, miniatures, caches navigateurs et shaders, journaux/crash dumps utilisateur, Prefetch avec sauvegarde, Corbeille, téléchargements vers la Corbeille, recherche de gros fichiers, historique et tâche planifiée limitée aux fichiers TEMP utilisateur.
- Gaming : profils prudents, Game Bar/captures, réglages graphiques par jeu, diagnostic HAGS, overlays/processus, latence, alimentation et restauration. Les fonctions AMD/NVIDIA sont des diagnostics; OnexTool ne fait pas d’overclocking et ne modifie pas les pilotes.
- Network : ping/perte de paquets, DNS, DHCP, passerelle, interfaces, connexions actives, IP, mesure de débit Cloudflare, réglages TCP, IPv4/IPv6, profils DNS/catégorie réseau et export JSON. Les changements modifiants sont confirmés et sauvegardés quand c’est possible.
- System : inventaire Windows, CPU/GPU/RAM/carte mère/BIOS/stockage, compteurs SMART et températures ACPI disponibles, pilotes, partitions, programmes, démarrage, processus, services, SFC/DISM et points de restauration; export de rapport JSON.
- Outils : raccourcis réels vers les consoles Windows, diagnostic mémoire/disque, variables d’environnement, Planificateur de tâches, Moniteur de ressources, rapport d’énergie et PowerShell administrateur.
- Paramètres : thèmes, accents, animations, démarrage Windows, mise à jour OnexTool, journaux, sauvegardes JSON, profils, langues, densité, liens Windows Update/Confidentialité/Affichage/Stockage.
- Réparation Windows : SFC, DISM, vérification du disque, réinitialisation du cache Windows Update, du Microsoft Store, DNS et Winsock, et erreurs système récentes.
- Diagnostic gaming : runtimes Visual C++, DirectX, Media Foundation et Riot Vanguard/TPM/Secure Boot, avec consultation des événements Windows Vanguard récents. Les exigences Riot et les protections ne sont jamais contournées.
- WinGet : recherche, liste des paquets installés, installation/suppression/mise à jour d’un paquet, installation multiple du catalogue et mise à jour globale.
- Fonctionnalités facultatives Windows et raccourcis vers les outils d’administration du système.

## Sécurité et limites

Les actions qui modifient Windows demandent confirmation. Un point de restauration est créé avant les opérations importantes lorsque Windows le permet. Les valeurs de registre modifiées par OnexTool sont sauvegardées; les stratégies Windows Update modifiées sont sauvegardées. Le cache Windows Update est renommé, pas supprimé. Les fonctions de nettoyage n’effacent pas les journaux d’événements Windows globaux, et les éléments sélectionnés dans Téléchargements ou le nettoyage personnalisé sont envoyés à la Corbeille.

Certaines réparations nécessitent Internet, une source Windows Update, une édition Windows compatible ou un redémarrage. Pour rechercher les mises à jour Windows, OnexTool ouvre Paramètres afin que l’utilisateur lance la vérification. Pour le runtime DirectX hérité, il ouvre la page officielle Microsoft. Les services et tâches planifiées sont diagnostiqués, mais ne sont pas désactivés en masse. Les options de personnalisation de l’écran de verrouillage peuvent être ignorées par certaines éditions ou stratégies d’entreprise; la veille S3 et les paramètres de mise en attente sont diagnostiques, pas forcés. La vérification NTFS des noms courts ne les supprime pas. Les applications Appx retirées ne concernent que le compte actuel. Les indicateurs SMART/température dépendent des pilotes et capteurs exposés par Windows; leur absence n’est pas une panne. Le test de débit contacte explicitement `speed.cloudflare.com`. La disponibilité des fonctions varie selon l’édition Windows et le matériel. Windows Defender, Windows Update, l’UAC et les protections de sécurité ne sont jamais désactivés.

Les journaux et sauvegardes se trouvent dans `%LOCALAPPDATA%\OnexTool`.

## Vérification

Depuis Windows PowerShell 5.1, le test de syntaxe analyse `win.ps1` comme du texte UTF-8, pour détecter notamment les erreurs rencontrées avec `irm ... | iex` :

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-PowerShellSyntax.ps1
```

Le test WinForms construit chaque page, vérifie le minimum de 20 actions distinctes dans les sept onglets enrichis, contrôle le dispatch de chaque bouton et vérifie le centrage à plusieurs largeurs. Il ne lance pas les actions de réparation/nettoyage :

```powershell
$env:ONEXTOOL_SELFTEST = '1'
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\win.ps1
Remove-Item Env:\ONEXTOOL_SELFTEST
```
