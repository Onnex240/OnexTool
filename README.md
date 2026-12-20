# ONEXTOOL

**WINDOWS UTILITY TOOLKIT**

One Tool. One Windows. Better Performance.

OnexTool 2.0 est un utilitaire PowerShell en un seul fichier, pour Windows 10 et 11. Il utilise Windows PowerShell 5.1 et les composants intégrés à Windows. WinGet est nécessaire uniquement pour les opérations de gestion de paquets.

## Lancement

Dans Windows PowerShell 5.1, exécutez :

```powershell
irm https://raw.githubusercontent.com/Onnex240/OnexTool/main/win.ps1 | iex
```

Le script demande les droits administrateur par UAC. Il peut aussi être enregistré sous `win.ps1` et lancé localement. Vérifiez tout script téléchargé avant de l’exécuter.

## Fonctionnalités

- Interface sombre responsive, choix centrés et transitions discrètes à l’ouverture et au changement de page.
- Tableau de bord : version et build Windows, CPU, mémoire, GPU, disque système, BIOS, TPM, Secure Boot et état du service Windows Update.
- Tweaks : fichiers temporaires, Game Mode, effets visuels, plans d’alimentation et paramètres de démarrage; suppression sélective d’applications Appx pour le compte actuel; sauvegarde et restauration des valeurs de registre modifiées par OnexTool.
- Réparation Windows : SFC, DISM, vérification du disque, réinitialisation du cache Windows Update, du Microsoft Store, DNS et Winsock, et erreurs système récentes.
- Diagnostic gaming : pilotes graphiques, runtimes Visual C++, DirectX, Media Foundation et Riot Vanguard/TPM/Secure Boot. Les exigences Riot et les protections ne sont jamais contournées.
- WinGet : recherche, liste des paquets installés, installation/suppression/mise à jour d’un paquet, installation multiple du catalogue et mise à jour globale.
- Fonctionnalités facultatives Windows et raccourcis vers les outils d’administration du système.

## Sécurité et limites

Les actions qui modifient Windows demandent confirmation. Un point de restauration est créé avant les opérations importantes lorsque Windows le permet. Les valeurs de registre modifiées par OnexTool sont sauvegardées; les stratégies Windows Update supprimées sont exportées dans un fichier `.reg`. Le cache Windows Update est renommé, pas supprimé.

Certaines réparations nécessitent Internet, une source Windows Update, une édition Windows compatible ou un redémarrage. Pour rechercher les mises à jour Windows, OnexTool ouvre Paramètres afin que l’utilisateur lance la vérification. Pour le runtime DirectX hérité, il ouvre la page officielle Microsoft. Les services et tâches planifiées sont diagnostiqués, mais ne sont pas désactivés en masse. Les applications Appx retirées ne concernent que le compte actuel. La disponibilité des fonctionnalités varie selon l’édition de Windows et le matériel.

Les journaux et sauvegardes se trouvent dans `%LOCALAPPDATA%\OnexTool`.
