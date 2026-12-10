<img src="demo/devq-logo.svg" width="96" alt="devq" align="right">

# devq

**Une file de travail pour agents de code IA, dans ton terminal.** Tu décris une tâche et tu choisis
des dépôts. devq prépare la branche, fait travailler l'agent en arrière-plan, commite, pousse et
ouvre la merge request. Tu suis tout en direct, et devq ne te dérange que quand une décision t'appartient.

100 % bash, sans serveur ni base de données : l'état tient dans des fichiers, les réglages dans un `.env`.
Fonctionne avec **Claude Code**, **Copilot CLI**, **Codex** et **Gemini** · interface en français ou en anglais · licence [MIT](LICENSE).

> 🇬🇧 *[English version](README.md)*

![devq : une tâche lancée, le tableau de bord en direct, puis v (diff), ⏎ (réponse), R (dépôts), D (santé)](demo/devq-features.gif)

🎬 Présentation commentée en français : [7 min](demo/devq-presentation-v2.mp4) · version muette : [4 min](demo/devq-presentation.mp4)

## Ce que fait devq

- **Coder sur tes dépôts** : branche, commit, push et MR/PR (GitLab, GitHub), ou directement dans un dossier local.
  Sur plusieurs dépôts, `--shared-agent` confie tout à **un seul agent** qui les voit tous (changements
  cohérents d'un dépôt à l'autre) ; chaque dépôt modifié a son commit, son push et sa MR.
- **Explorer en lecture seule** et poser des questions sur le code, ou une question libre sans dépôt.
- **Viser la qualité** : review notée en boucle jusqu'à l'objectif (`--converge`), vérificateurs
  (tests, lint) avant et après, diagnostic en cas d'échec, tests écrits par l'agent. Une chaîne
  s'ajoute aussi après coup : `devq verify <id> --verify NOM`.
- **Garder la main** : plan à approuver d'abord, questions de l'agent auxquelles tu réponds, consignes
  de suite en cours de route. Un suivi en échec est gardé : `devq continue` le rejoue.
- **Joindre des fichiers** (capture, PDF, log…) à une tâche, une question, une réponse ou un suivi :
  `--attach FICHIER`, ou `:a FICHIER` / glisser un fichier dans le terminal pendant la saisie.
- **Partir d'un ticket Jira**, ou lancer toute ta journée en une commande (une session par ticket).
- **Programmer** une tâche cette nuit, ou la répéter chaque jour ouvré.
- **En équipe** : review IA d'une MR publiée en commentaire, webhook « `/devq …` » sur une MR, état partagé par git.
- **Sans emballement** : délais, quota d'appels par heure, disjoncteur, jetons jamais transmis à l'agent.

## Installation

Prérequis : `bash ≥ 4.2`, `git`, `curl`, `jq`, et un agent (`claude`, `copilot`, `codex` ou `gemini`).
Sur macOS, le bash livré est trop vieux : `brew install bash jq` (devq trouve tout seul le bon bash).

```bash
git clone https://github.com/debugall/devq.git && cd devq
./install.sh                    # installe dans ~/.local/share/devq, commande ~/.local/bin/devq
cd ~/mon-espace && devq init    # assistant : langue, agent, modèle → .env (droits 600)
devq doctor                     # vérifie l'installation, l'agent et les accès
```

Mettre à jour : `devq update --pull` (récupère les sources, réinstalle, relance le démon). Le tableau de
bord prévient quand une nouvelle version est prête.

## Prise en main

```bash
devq repo add git@gitlab.example.com:finance/api-billing.git --default develop
devq code                                      # assistant : tâche → dépôts → options → lancement
devq new code -r api-billing -p "Ajoute le taux de TVA réduit" --converge
devq new explore -p "Où est calculée la TVA dans &&api-billing ?" --wait   # « &&nom » désigne un dépôt
devq q "Différence entre rebase et merge ?"    # question libre, réponse imprimée
devq q --attach erreur.png "Que veut dire cette erreur ?"   # avec une pièce jointe
devq                                           # le tableau de bord
```

## Le tableau de bord

`devq` sans argument ouvre le tableau de bord en temps réel : ce qui tourne, ce qui t'attend, ce qui est
fini (toutes les sessions terminées restent accessibles), avec la frise des étapes de chaque session et le bilan des 7 derniers jours. Le logo `❯ ▰▰▱` en
tête est la file elle-même : un bloc plein par session en cours, un bloc clair par session en attente.

| Touche | Sur la session choisie | | Touche | Partout |
|---|---|---|---|---|
| `⏎` | détails et réponse | | `c` `e` `n` | coder, explorer, question |
| `l` | suivre en direct / journal | | `d` `L` | ma journée, dossier local |
| `a` | répondre, approuver le plan, reprendre | | `t` | ce qui t'attend |
| `r` | lancer, lancer maintenant, relancer | | `P` | récurrences (pause, reprise) |
| `f` | demander une suite, ajouter une consigne | | `R` | dépôts et dossiers locaux |
| `v` | diff | | `D` | santé (`devq doctor`) |
| `o` | ouvrir la MR dans le navigateur | | `?` | aide |
| `s` `x` | arrêter, supprimer | | `/` | rechercher (terminées comprises), Échap pour effacer |
| | | | `q` | quitter (les sessions continuent) |

Seules les actions possibles pour la session choisie sont affichées. Une fiche plus haute que l'écran
s'ouvre dans `less` : molette ou flèches pour défiler, `/` pour chercher, `q` pour revenir.

## Commandes

```
devq                         tableau de bord          devq show <id> [--answer]   détails
devq code | local | explore  assistants               devq logs <id> [-f] [--full]
devq q "…"                   question libre           devq ps | watch | ls | todo | diff
devq new code|local|explore|ask …   non interactif    devq run | continue | stop | rm | rerun <id>
devq plan | answer | follow  dialogue avec l'agent    devq push | mr | converge | verify | review
devq day [TICKETS…]          une session par ticket   devq recur ls|now|pause|resume|rm
devq repo | verifier | daemon                         devq attach <id>   reprendre au terminal
devq review-mr | hook | share
devq init | doctor | config | update | gc | completion bash|zsh|fish
```

`<id>` : `S-0042`, `42` ou `.` (la dernière). `devq help <commande>` détaille chaque commande et ses options.
Avec `--wait`, le code de sortie est utilisable en CI : 0 ok, 2 erreur, 3 à toi, 4 arrêtée.
`devq show <id>` (ou `⏎` au tableau de bord) donne aussi les jetons consommés et les **suivis** : en
attente (enregistrés, ou envoyés à la fin du travail) et envoyés (heure, projet, texte, pièces jointes, issue).

**Reprendre la main au terminal** : `devq attach <id> [projet]` ouvre l'agent en interactif dans le
dossier de travail de la session, sur la même conversation (`--resume` pour Claude et Copilot ; Codex
et Gemini s'ouvrent dans le dossier, sans l'historique). La session ne doit pas tourner (`devq stop <id>`
d'abord) ; les jetons de la forge et de Jira ne sont toujours pas transmis à l'agent. Ce que tu modifies
reste dans le dossier : commite toi-même puis `devq push <id>`, ou demande plutôt à l'agent avec
`devq follow <id> -m "…"`, qui commite et pousse tout seul.

## En arrière-plan : le démon

Les sessions tournent dans un **démon**, un process par espace de travail, détaché du terminal. Il
démarre tout seul au premier besoin et traite la file (`DEVQ_MAX_PARALLEL` sessions à la fois).

- **Fermer le tableau de bord** (`q`, Ctrl-C, fermer la fenêtre) n'arrête rien : les sessions continuent
  et une notification prévient quand l'une finit ou a besoin de toi.
- **Arrêter une session** : `s` au tableau de bord, ou `devq stop <id>` (reprise : `devq continue <id>`).
- **Arrêter le démon** : `devq daemon stop`. Plus rien ne démarre, mais les sessions déjà en cours
  finissent leur travail ; la commande les liste.

```bash
devq daemon status      # actif ? combien de jobs en cours / en file
devq daemon restart     # après une mise à jour manuelle (devq update le fait déjà)
devq daemon logs        # ses dernières lignes de journal
devq daemon install     # service utilisateur (launchd / systemd --user), relancé à l'ouverture de session
```

## Personnaliser

Tout vit dans l'espace de travail, le dossier de `devq init` :

```
.env                     réglages et jetons (jamais versionné)   devq config | config set CLÉ VALEUR
devq.d/repos.conf        les dépôts (versionnable)                devq repo add | import | ls | rm
devq.d/prompts/*.md      tes versions des prompts                 devq config prompt [NOM]
devq.d/standing.md       consignes permanentes, dans tous les prompts   devq config prompt standing
devq.d/verifiers/*.conf  vérificateurs (tests, lint…)             devq verifier add | ls | test | rm
```

**Dépôts** : une section par dépôt dans `devq.d/repos.conf`, éditable à la main.
`devq repo import --gitlab-group finance` déclare tout un groupe d'un coup.

```ini
[api-billing]
url     = git@gitlab.example.com:finance/api-billing.git
default = develop          # branche de départ ; vide = celle du distant
group   = finance
```

**Prompts** : chaque passe (code, review, fix, plan, tests, diag, explore…) est un **cadre** géré par
devq (`share/prompts/` : le repère `[devq:…]`, les données encadrées par un nonce, les blocs et lignes que
devq relit, comme « Note globale : X/10 » pour la review) plus des **consignes** que tu personnalises.
`devq config prompt review` copie les consignes livrées dans `devq.d/prompts/` et les ouvre : écris-y ce
que tu veux (rôle, critères, format du rapport, ton ; `{{task}}`, `{{branch}}`, `{{base}}`… sont
disponibles, `--vars` les liste avec leur contenu, une variable inconnue est signalée), rien ne peut casser le cadre, et le cadre suit les mises à jour de devq. `--print` montre le
prompt assemblé, `--reset` revient aux consignes livrées. La review par défaut est un rapport détaillé
(findings par sévérité avec fichier:ligne et correction, points positifs, note calibrée, checklist de merge).
Une personnalisation à l'ancien format (prompt complet commençant par `[devq:…]`) reste utilisée telle
quelle ; `devq doctor` la signale.

## Sécurité et garde-fous

- Les jetons (`GITLAB_TOKEN`, `GITHUB_TOKEN`, `JIRA_TOKEN`) ne sont jamais transmis à l'agent ni écrits
  dans les journaux ; le `.env` est lu ligne à ligne, jamais exécuté.
- Une exploration est en **lecture seule** : les outils d'écriture sont refusés à l'agent.
- Les dépôts sont clonés dans `.devq/clones/` : tes dossiers ne sont touchés que si tu les donnes (`-d`).
- Le webhook « `/devq …` » est fermé par défaut : il exige le secret partagé (`DEVQ_HOOK_SECRET`), un
  auteur autorisé (`DEVQ_HOOK_USERS`) et un commentaire venant du dépôt de la session.
- Contre l'emballement (réglable dans le `.env`) : délai par appel d'agent (`AGENT_CALL_TIMEOUT_MIN`,
  20 min) et par job (`AGENT_TIMEOUT_MIN`, 60 min), tours max pour Claude (`AGENT_MAX_TURNS`), appels
  par heure (`AGENT_MAX_CALLS_PER_HOUR`), et disjoncteur (`AGENT_BREAKER`) : la convergence s'arrête
  après 2 corrections sans changement, une session qui reprend 2 fois la même erreur n'est plus
  relancée automatiquement, une récurrence qui échoue 3 fois d'affilée est mise en pause.

## Développer

```bash
make check      # shellcheck + tests (unitaires et bout en bout)
make coverage   # tests + contrôle : chaque commande, option et réglage du .env est couvert
make gif        # le GIF du README (demo/features.tape)
make demo       # les vidéos de présentation (make demo-v2 : version commentée, macOS)
```

Les tests tournent sans IA ni réseau : `test/fake-agent` joue l'agent, `test/fake-curl` simule GitLab,
GitHub, Jira et le webhook, `test/helpers/pty-drive` pilote les assistants dans un pseudo-terminal.

Architecture (`lib/`) : `core → ui · store → agents · git → flow → daemon → cmd`. Ajouter un agent, c'est
un fichier `lib/agents/<nom>.sh` qui implémente `<nom>_run`. Toutes les chaînes affichées sont dans
`share/i18n/{fr,en}.sh`. Spécification complète : [`spec.md`](spec.md).

<sub>Anciennement **ai52** : au premier lancement de `devq` dans un ancien espace, tout est converti
automatiquement (`.ai52/` → `.devq/`, `ai52.d/` → `devq.d/`, réglages `AI52_*` → `DEVQ_*`). Arrête
d'abord l'ancien démon (`ai52 daemon stop`).</sub>

## Licence

[MIT](LICENSE) © 2026 amady
