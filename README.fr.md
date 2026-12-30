<div align="center">

<img src="docs/images/icon.png" width="120" alt="Icône de Myactivities : un cadran">

# Myactivities

**Le Mac ralentit. Myactivities nomme le responsable et permet de l'arrêter en un clic.**

Une app native de la barre des menus pour celles et ceux qui développent, avec une ligne de commande et un serveur MCP pour les assistants IA.

[Télécharger](https://github.com/maxenceleberpro-hash/myactivities/releases/latest) · [Installer](#installer) · [Avec une IA](#avec-une-ia) · [Contribuer](CONTRIBUTING.md) · [English](README.md)

<img src="docs/images/app.gif" width="420" alt="Le menu dans trois états : fonctionnement normal, processeur très sollicité, mémoire sous pression">

</div>

## Le Moniteur d'activité montre des processus. Myactivities montre des causes.

Neuf sessions Claude Code, deux simulateurs, un projet Docker oublié depuis deux jours, un serveur resté sur le port 3000 : dans le Moniteur d'activité, cela donne des centaines de lignes nommées `node`, `claude` ou `com.apple.Virtualization`.

Myactivities les regroupe sous ce qui a vraiment été lancé, indique la ressource qui manque et nomme ce qui l'occupe. Un bouton apparaît quand l'arrêt est possible sans risque. Sinon, l'app explique pourquoi.

- **Reconnus :** sessions Claude Code, simulateurs, serveurs de développement, projets Docker, apps, navigateurs invisibles oubliés, travaux de macOS (Spotlight, photos, iCloud, sauvegardes).
- **Pas de fausse alerte :** une charge doit durer une minute avant que l'icône change.
- **Journal sur sept jours :** ce qui a consommé, et si cela a servi.
- **Fenêtre Stockage :** où est passée la place, sans rien pouvoir supprimer.

<img src="docs/images/memory-dark.png" width="420" alt="Mémoire sous pression : les éléments sans activité sont proposés en premier">

## Avec une IA

```bash
claude mcp add --scope user myactivities -- /Applications/Myactivities.app/Contents/Helpers/myactivities mcp
```

Demander ensuite « pourquoi mon Mac est lent ? ». Sans MCP, n'importe quel outil en ligne de commande convient :

```bash
myactivities status --observe 60 --json | claude -p "Que fermer en premier, et pourquoi ?"
```

La ligne de commande et le serveur MCP sont en **lecture seule** : l'assistant conseille, seule la personne arrête. Il voit en revanche les noms des projets, des apps et des dossiers. Détails dans [docs/AI.md](docs/AI.md) (en anglais).

## Installer

Il faut **macOS 27**.

**[Télécharger Myactivities](https://github.com/maxenceleberpro-hash/myactivities/releases/latest)**, ouvrir l'image disque et glisser l'app dans Applications. L'app est signée et validée par Apple, et contient la commande `myactivities`. Ni Xcode ni compte ne sont nécessaires.

L'app n'annonce pas les nouvelles versions : elles paraissent sur la [page des versions](https://github.com/maxenceleberpro-hash/myactivities/releases/latest).

Pour taper `myactivities` dans un terminal, créer un lien une seule fois :

```bash
mkdir -p ~/.local/bin && ln -sf /Applications/Myactivities.app/Contents/Helpers/myactivities ~/.local/bin/myactivities
```

Si le terminal ne la trouve pas, ajouter `~/.local/bin` au `PATH`.

<details>
<summary><b>Compiler depuis les sources</b></summary>

Il faut Xcode 27, sans compte Apple.

```bash
git clone https://github.com/maxenceleberpro-hash/myactivities.git && cd myactivities
```

```bash
brew install xcodegen
```

```bash
scripts/installer-app.sh
```

Pour installer seulement la commande, dans `~/.local/bin` :

```bash
scripts/installer-cli.sh
```

</details>

## Confidentialité

Rien ne quitte le Mac : ni compte, ni statistiques, ni requête réseau. L'app ne demande jamais le mot de passe administrateur et n'efface aucun fichier, sauf son propre journal après sept jours et sa version précédente lors d'une mise à jour.

## Contribuer

Les pull requests sont bienvenues, en français ou en anglais : voir [CONTRIBUTING.md](CONTRIBUTING.md). Licence [MIT](LICENSE).
