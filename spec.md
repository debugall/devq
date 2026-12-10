# devq — spécification v0.2

> Une usine à code IA **en ligne de commande, 100 % bash** : sessions de codage, exploration,
> codage sur dépôt local, question libre, récurrences et supervision — du ticket à la merge request
> relue, vérifiée et testée — sans serveur, sans base de données, sans navigateur.
>
> Licence : **MIT**. Cible : les entreprises qui veulent poser des **workflows IA** de développement
> sur leurs propres machines, avec leurs propres agents (Claude Code, Codex, Copilot CLI, Gemini CLI).

Statut : **v0.2 — décisions du § 24 actées** ; lots 0 à 5 implémentés.

---

## Sommaire

1. [Vision et périmètre](#1-vision-et-périmètre)
2. [Fonctionnalités → commandes](#2-fonctionnalités--commandes)
3. [Principes directeurs](#3-principes-directeurs)
4. [Installation et prérequis](#4-installation-et-prérequis)
5. [Configuration : `.env` et fichiers](#5-configuration--env-et-fichiers)
6. [Concepts](#6-concepts)
7. [Le déroulé (workflow) et ses états](#7-le-déroulé-workflow-et-ses-états)
8. [Commandes](#8-commandes)
9. [Écrans — à quoi ça ressemble](#9-écrans--à-quoi-ça-ressemble)
10. [Arrière-plan : démon, file, suivi temps réel](#10-arrière-plan--démon-file-suivi-temps-réel)
11. [Agents IA (backends)](#11-agents-ia-backends)
12. [Git et forge (GitLab / GitHub)](#12-git-et-forge-gitlab--github)
13. [Jira](#13-jira)
14. [Planifier d'abord, questions de l'IA, suivis](#14-planifier-dabord-questions-de-lia-suivis)
15. [Convergence (review ⇄ correction)](#15-convergence-review--correction)
16. [Chaîne de validation, diagnostic, tests](#16-chaîne-de-validation-diagnostic-tests)
17. [Programmation et récurrence](#17-programmation-et-récurrence)
18. [Notifications](#18-notifications)
19. [Stockage : la « base » en fichiers](#19-stockage--la--base--en-fichiers)
20. [Sécurité et usage en entreprise](#20-sécurité-et-usage-en-entreprise)
21. [Architecture du code](#21-architecture-du-code)
22. [Mode machine : `--json`, codes de sortie, CI](#22-mode-machine----json-codes-de-sortie-ci)
23. [Lots de livraison (roadmap)](#23-lots-de-livraison-roadmap)
24. [Décisions actées (v0.2)](#24-décisions-actées-v02)

---

## 1. Vision et périmètre

**Le geste de base** : on décrit une tâche (ou on donne un ticket Jira), on choisit un ou plusieurs
dépôts, on lance. Le travail part **en arrière-plan** ; on peut fermer le terminal. À tout moment,
`devq` montre **où en est chaque session**, étape par étape, en temps réel, et ce qui attend
une décision humaine (« **À toi** »).

```
 ticket / demande ─► Plan ─► Code ─► Commit ─► Push ─► MR ─► Convergence ─► Validation ─► Tests ─► ✔ Validée
                     (opt.)                                  review⇄fix      vérificateurs   (opt.)
```

**Dans le périmètre (v1)**

- Six modes de travail : **Codage** (sur dépôt, avec branche/MR), **Exploration** (lecture seule
  sur des dépôts, l'IA répond), **Codage sur dépôt local** (en place, dans des dossiers),
  **Question libre** (sans dépôt, fil de discussion repris), **Récurrentes** (modèles qui créent une
  session à chaque échéance), **Supervision** (le tableau de bord de ce qui tourne et de ce qui attend).
- Le déroulé complet : plan à approuver, questions de l'IA, suivis (file, brouillon, auto-envoi),
  `continuer`, `relancer`, convergence notée, chaîne de vérificateurs base/branche, diagnostic,
  écriture des tests, MR de tests.
- Jira (lecture du ticket, jetons `&&dépôt:branche<départ`, `&&>` demande, `&&?` scénario,
  « prévenir Jira »), **Lancer ma journée**.
- Programmation (« lancer à 22 h ») et récurrence (chaque jour / semaine / mois).
- Plusieurs agents : Claude Code, Codex, Copilot CLI, Gemini CLI, et un **agent générique**.

**Hors périmètre (v1)** : la review de MR existantes hors session, **les pipelines** (éditeur ou fichier
déclaratif : écartés pour l'instant, le déroulé est fixe, § 7),
notes/todos, intégrations CI (Jenkins…), multi-utilisateur synchronisé par git (voir § 23, lot 5).

---

## 2. Fonctionnalités → commandes

| Fonctionnalité | Commande |
|---|---|
| Accueil : tout ce qui tourne et attend | `devq` (sans argument) → tableau de bord interactif |
| **Codage** sur dépôt (branche, commit, push, MR) | `devq code` (assistant) · `devq new code …` (non interactif) |
| **Exploration** (lecture seule, une réponse) | `devq explore` · `devq new explore …` ; `devq to-code <id>` la transforme en codage dans la même session d'agent |
| **Codage sur dépôt local** (en place) | `devq local` · `devq new local …` |
| **Question libre** (sans dépôt) | `devq q "…"` · suite du fil : `devq q <id> "…"` |
| **Pièces jointes** (image, PDF, log…) | `--attach FICHIER` sur `new`, `q`, `follow`, `answer` ; « :a FICHIER » ou glisser un fichier dans toute saisie de tâche, question ou suivi. Recopiées dans `attachments/` de la session (nom déjà pris → `2-nom`), le dossier est donné à l'agent (`--add-dir`) |
| **Récurrentes** | `devq recur` (liste, ▶ maintenant, pause, reprendre) · `devq new … --every …` |
| **Supervision** + compteur « À toi » | `devq watch` (plein écran, rafraîchi) + compteur `⚑ 2` dans l'invite (§ 9.12) |
| Ce qui tourne, d'un coup d'œil | `devq ps` / la barre d'état de `watch` |
| Carte de session + **frise du déroulé** | `devq show <id>` (frise par dépôt, dépliable) |
| Journal en direct | `devq logs -f <id>` (suivi en continu, `tail -F` structuré) |
| **Continuer** / **Relancer** | `devq continue <id>` / `devq rerun <id>` |
| **Lire le plan** / Approuver / Régénérer | `devq plan <id>` (lecture + `a`pprouver / `r`égénérer) |
| Répondre à une question de l'IA | `devq answer <id>` (ou `--answered-in-terminal`) |
| **Suivi** : envoyer / enregistrer / auto-envoi | `devq follow <id> [--project p] [--save] [--when-done]` |
| **Stopper et reprendre avec cette consigne** | `devq follow <id> --interrupt "…"` |
| **Voir le diff** + retour de l'IA | `devq diff <id> [projet]` |
| **Reprendre au terminal** | `devq attach <id> [projet]` (ouvre l'agent sur sa session) |
| **Mettre à jour avec la base** (rebase, conflits résolus par l'IA, sans push) | `devq update-base <id> [projet]` |
| **Vérifier l'état des branches** (réconcilier sans IA) | `devq reconcile <id>` |
| **Lancer ma journée** | `devq day` |
| Prêt à lancer | `devq ls --ready` · section « Prêt à lancer » de `watch` |
| Exporter une session en script autonome | `devq export <id> > run.sh` (bash, sans devq, pour la CI ou un collègue) |
| Réglages (agent, Jira, forge, vérificateurs) | `.env` + `devq config` (assistant) + `devq doctor` |
| Persistance | dossier `.devq/` (fichiers JSON + journaux) |
| Exécution en fond | démon bash `devqd` + file de jobs en fichiers |

---

## 3. Principes directeurs

1. **Bash pur, dépendances minimales.** `bash ≥ 4.2`, `git`, `curl`, `jq`. C'est tout. `fzf` est
   **optionnel** (s'il est là, les sélecteurs l'utilisent ; sinon, sélecteur intégré). Pas de Python,
   pas de Node.
2. **Interactif par défaut, scriptable toujours.** Toute commande sans ses arguments ouvre un
   assistant ; toute commande avec ses arguments (ou `--yes`) ne pose aucune question. Même code
   derrière.
3. **Rien ne bloque le terminal.** Tout travail d'agent part dans le démon ; l'utilisateur garde la
   main et regarde quand il veut.
4. **On voit toujours où on en est.** Chaque session a une frise ; chaque étape a un état, une durée,
   un journal. « À toi » est toujours visible et compté.
5. **L'IA propose, l'outil dispose.** L'agent écrit du code ; c'est `devq` qui commite, pousse, ouvre
   la MR, appelle Jira. **Les jetons ne sont jamais transmis à l'agent**.
6. **Fichiers lisibles = base de données.** Tout l'état est dans `.devq/`, en JSON et texte, lisible
   avec `cat`/`jq`, sauvegardable avec `tar`, versionnable si on veut.
7. **Rattrapable.** Un arrêt (Ctrl-C, reboot, crash) ne perd rien : au redémarrage le démon marque les
   étapes coupées en échec, et `continuer` repart de là.
8. **Agréable.** Couleurs (désactivables par `NO_COLOR`), Unicode avec repli ASCII (`DEVQ_ASCII=1`),
   messages courts et en français/anglais (`DEVQ_LANG`), aide contextuelle `?` partout, raccourcis
   clavier constants d'un écran à l'autre.

---

## 4. Installation et prérequis

```bash
# Installation (tarball autonome, aucune compilation)
curl -fsSL https://…/install.sh | bash          # installe dans ~/.local/share/devq + lien ~/.local/bin/devq
# ou
git clone https://github.com/debugall/devq.git && cd devq && ./install.sh --prefix /opt/devq
# ou (lot 4) : brew install …/devq · paquet .deb/.rpm

devq init        # crée .env (assistant) et .devq/ dans le dossier courant (= « espace de travail »)
devq doctor      # vérifie tout (voir capture § 9.13)
devq update      # réinstalle depuis les sources (--pull : git pull d'abord), relance le démon
```

`install.sh` note dans `PREFIX/.source` le dossier des sources et celui du lien. Le tableau de bord
signale « ⬆ Nouvelle version de devq prête : devq update » dès qu'un fichier des sources est plus
récent que l'installation ; `devq update --check` le dit en code de sortie (3). La mise à jour refuse
de remplacer les fichiers sous une passe en cours (`--force` pour passer outre).

| Prérequis | Pourquoi | Si absent |
|---|---|---|
| bash ≥ 4.2 | tableaux associatifs, `printf -v`, `read -t` fractionnaire | macOS : `brew install bash` ; `doctor` le dit et le script relance sous le bon bash s'il le trouve |
| git ≥ 2.20 | worktrees, `--force-with-lease` | bloquant |
| curl | API GitLab / GitHub / Jira | bloquant |
| jq ≥ 1.6 | lire/écrire le JSON (état, API) | bloquant |
| un agent CLI | `claude`, `codex`, `copilot`, `gemini` ou autre | bloquant pour lancer, pas pour consulter |
| fzf | sélecteurs flous plus confortables | sélecteur intégré |
| `notify-send` / `osascript` | notifications bureau | silencieux |

Plateformes : **Linux** (cible n° 1, serveurs et postes), **macOS**, **WSL2**. Pas de Windows natif.

---

## 5. Configuration : `.env` et fichiers

### 5.1 Où

L'**espace de travail** est le dossier où l'on a fait `devq init` (retrouvé en remontant depuis le
dossier courant, comme `git`, ou fixé par `DEVQ_HOME`). Il contient :

```
mon-espace/
├── .env                  ← paramètres + jetons (chmod 600, jamais commité)
├── .env.example          ← généré par `devq config --example`, commitable
├── devq.d/               ← configuration partageable (commitable)
│   ├── repos.conf        ← dépôts connus (nom → url, forge, branche par défaut)
│   ├── verifiers/        ← un fichier par vérificateur
│   ├── prompts/          ← gabarits de prompts surchargeables
│   └── policy.conf       ← outils autorisés / interdits à l'agent
└── .devq/                ← état (la « base ») — voir § 19
```

Priorité : **option de ligne de commande > variable d'environnement > `.env` > défaut**.

### 5.2 Le `.env` (exemple complet généré par `devq config --example`)

```dotenv
# ── Général ───────────────────────────────────────────────────────────────
DEVQ_LANG=fr                       # fr | en
DEVQ_WORKSPACE_DIR=~/workspace     # où chercher les dossiers « dépôt local »
DEVQ_CLONES_DIR=.devq/clones       # clones gérés par devq (mode Codage sur dépôt)
DEVQ_MAX_PARALLEL=3                # jobs simultanés max (dépôts différents)
DEVQ_RETENTION_DAYS=30             # au-delà, sessions masquées puis archivées

# ── Agent ─────────────────────────────────────────────────────────────────
AGENT=claude                       # claude | codex | copilot | gemini | generic
AGENT_BIN=                         # vide = trouvé dans le PATH
AGENT_MODEL=claude-sonnet-5-5      # transmis tel quel au backend
AGENT_MODE=safe                    # safe (outils filtrés par policy.conf) | yolo
AGENT_TIMEOUT_MIN=60               # un job plus long (toutes ses passes) est arrêté
AGENT_CALL_TIMEOUT_MIN=20          # un appel d'agent plus long est arrêté (0 = aucun délai)
AGENT_MAX_TURNS=                   # Claude : tours max par appel (--max-turns) ; vide = sans limite
AGENT_MAX_CALLS_PER_HOUR=          # appels d'agent par heure pour l'espace ; au-delà, on attend (vide = sans limite)
AGENT_BREAKER=2                    # disjoncteur : coupe après N corrections sans changement ou N fois la même erreur
AGENT_EXTRA_ARGS=                  # ajoutés à chaque appel (séparés par des espaces)

# ── Forge ─────────────────────────────────────────────────────────────────
GITLAB_URL=https://gitlab.example.com
GITLAB_TOKEN=                      # vide = demandé, masqué, au premier besoin (non stocké)
GITHUB_URL=                        # vide = github.com ; sinon GitHub Enterprise
GITHUB_TOKEN=
NO_PROXY_GITLAB=0                  # 1 = ajoute l'hôte GitLab à no_proxy

# ── Jira ──────────────────────────────────────────────────────────────────
JIRA_URL=https://societe.atlassian.net
JIRA_EMAIL=                        # rempli = Jira Cloud (Basic) ; vide = PAT (Bearer)
JIRA_TOKEN=
JIRA_TECH_MARKER=#tech
JIRA_NOTIFY_ON_MR=0                # 1 = commente le ticket + transition à la création de MR
JIRA_COMMENT_TEMPLATE="MR ouverte : {url} ({branch} → {target})"

# ── Session : valeurs par défaut ──────────────────────────────────────────
DEFAULT_PUSH=1
DEFAULT_CREATE_MR=1
DEFAULT_PLAN_FIRST=0
DEFAULT_ALLOW_QUESTIONS=1
DEFAULT_CONVERGE=0
CONVERGE_TARGET=8                  # note visée /10
CONVERGE_MAX_PASSES=3
COMMIT_TRAILERS_FORBIDDEN="Co-authored-by: Copilot"

# ── Notifications ─────────────────────────────────────────────────────────
NOTIFY_DESKTOP=1
NOTIFY_WEBHOOK_URL=                # Slack / Teams / Mattermost (payload JSON simple)
NOTIFY_ON=question,plan,error,validated
```

Règles : lecture ligne à ligne **sans `source`** (pas d'exécution de code
arbitraire), `export` ignoré, guillemets retirés, variables **non exportées** sauf la liste blanche
nécessaire à l'agent (`TMPDIR`, proxies). Un jeton absent est **demandé masqué** (`read -s`) au moment où
il sert, gardé en mémoire du démon le temps de la session, jamais écrit sur disque.

### 5.3 `devq.d/repos.conf`

```ini
[api-billing]
url     = git@gitlab.example.com:finance/api-billing.git
forge   = gitlab            # déduit de l'URL si absent
default = develop
group   = finance           # groupes de dépôts (filtre dans les sélecteurs)

[front-web]
url     = https://github.com/acme/front-web.git
default = main
```

`devq repo add <url>` / `devq repo import --gitlab-group finance` remplissent ce fichier.

### 5.4 `devq.d/verifiers/<nom>.conf`

```ini
name     = e2e-paiement
covers   = api-billing,front-web     # dépôts couverts
mode     = clone                     # clone (devq clone) | inplace (dossier local de l'utilisateur)
dir      =                           # pour inplace
command  = make test-e2e             # code de sortie 0 = vert ; TAP/JUnit lus si présents
timeout  = 20m
tests_repo = qa-scenarios            # dépôt de tests (facultatif)
diag_skill = qa-scenarios:skills/diagnostic/SKILL.md
```

---

## 6. Concepts

| Terme | Définition |
|---|---|
| **Session** | Une demande (prompt) appliquée à **un ou plusieurs projets**. Identifiant court lisible : `S-0042`. A une **saveur**, un libellé facultatif, des options. |
| **Saveur** | `code` (dépôt cloné par devq, branche, MR), `explore` (lecture seule, une réponse), `local` (dossiers de l'utilisateur, en place, branche facultative). |
| **Projet** | Un dépôt (saveurs `code`, `explore`) ou un dossier (saveur `local`) de la session, avec sa **branche de travail** et sa **branche de départ**. Chaque projet a son propre état et sa propre session d'agent. |
| **Passe** | Un appel d'agent sur un projet : `plan`, `code`, `follow`, `answer`, `review`, `fix`, `diag`, `tests`. |
| **Job** | Une unité de travail mise en file pour le démon (une passe, un push, un vérificateur…). |
| **Étape** | Ce que la frise affiche : Plan, Code, Commit, Push, MR, Review, Correction n, Vérif base/branche, Diag, Tests, Validée. |
| **Phase** | Regroupement d'étapes dans la frise : **Plan · Code & push · Convergence · Validation · Tests · Validée**. |
| **À toi** | Toute étape qui attend un humain : plan à approuver, question, échec, chaîne arrêtée. |
| **Suivi** | Une consigne envoyée à une session existante, dans la même session d'agent. Peut être envoyé, mis **en file**, **enregistré** (brouillon) ou **auto-envoyé** à la fin du travail en cours. |
| **Vérificateur** | Une commande qui dit vert/rouge sur un ou plusieurs dépôts. La **chaîne** en enchaîne plusieurs, sur la **base** puis sur la **branche**. |

**Jetons dans la demande** :

| Jeton | Effet |
|---|---|
| `&&tarif` | ajoute le dépôt dont le nom contient « tarif » (≥ 4 lettres, sinon signalé) |
| `&&tarif:feature/x` | … avec sa branche de travail |
| `&&tarif:feature/x<develop` | … créée depuis `develop` |
| `&&tarif<develop` | … branche de départ seule |
| `&&*:feature/x<develop` | cette branche / ce départ pour **tous** les projets |
| `&&> texte` | (dans un ticket) une ligne de la demande |
| `&&? texte` | (dans un ticket) une ligne du **scénario attendu** des tests |

Un jeton ambigu n'est **jamais deviné** : l'assistant propose les candidats, la ligne de commande échoue
avec la liste.

---

## 7. Le déroulé (workflow) et ses états

### 7.1 Machine d'états d'un projet (saveur `code`)

```
                ┌──────────┐ plan_first
   created ───► │ planning │──────────► plan_ready ──(approve)──┐
      │         └──────────┘               │  ▲                 │
      │                                    └──┘ (regenerate)    │
      ▼                                                         ▼
   queued ─────────────────────────────────────────────────► coding ──► asked ──(answer)──► coding
                                                                │
                              ┌──────────── no_change ◄─────────┤ (l'IA a répondu sans coder → erreur lisible)
                              │                                 ▼
                              │                            committed ──► pushed ──► mr_open
                              │                                                       │
                              │              ┌──────────── converging (review ⇄ fix) ◄┘ (si converge)
                              │              ▼
                              │          verifying (base → branche → diag) ──► testing ──► validated ✔
                              ▼
                           error ✗  ── `continue` reprend à l'étape en échec, `rerun` repart de zéro
```

États terminaux affichés : `validated` (✔ vert), `done` (poussé, sans chaîne : vert),
`answered` (exploration), `error` (✗ rouge), `stopped` (■ gris, arrêt manuel).
États « **À toi** » (◆ orange) : `plan_ready`, `asked`, `error`, `chain_blocked`.

### 7.2 Ce que `continue` fait, selon l'étape

| Arrêt sur… | `devq continue` |
|---|---|
| Code en échec | recode **seulement** les projets en échec |
| Suivi en échec | **rejoue ce suivi** (texte gardé dans `.failed_follow`, pièces jointes comprises) sur son projet, pas la demande initiale ; le projet reste en erreur jusque-là |
| Push refusé | pousse ce qui est commité |
| Convergence coupée | reprend la convergence (code déjà fait conservé, MR reprise) |
| Vérificateur / diag / scénario | relance ce qui n'est pas vert |
| Chaîne jamais partie, code poussé | démarre la chaîne |
| Question / plan à approuver | refuse et propose `answer` / `plan` (« Répondre pour continuer ») |

`devq rerun` demande confirmation dès qu'une session a déjà tourné ; un projet dont le plan approuvé a
échoué au codage est recodé avec ce plan, sans réapprobation.

### 7.3 Saveur `local`

Même frise, par **dossier** : Plan (opt.) → Code → (si branche) Commit → Push → MR → Convergence.
L'agent travaille **en place** ; sans branche, pas de commit : les modifications restent dans le
dossier. Option `--restore-branch` : remet chaque dossier sur sa
branche d'origine à la fin. Un dossier avec du travail non commité est refusé avant de commencer (sauf
`--dirty-ok`).

### 7.4 Saveur `explore`

Une seule passe en lecture seule sur tous les dépôts ; résultat = **réponse** (Markdown), lisible avec
`devq show S-0042 --answer`, copiable (`--copy`), exportable (`> rapport.md`). Questions de l'IA et
suivis possibles.

---

## 8. Commandes

Forme : `devq <commande> [cible] [options]`. Toute commande accepte `-h`, `--json`, `--no-color`,
`--yes`. `<id>` accepte `S-0042`, `42`, ou `.` (= la dernière session touchée).

### 8.1 Créer et lancer

| Commande | Rôle |
|---|---|
| `devq` | tableau de bord interactif (§ 9.1) |
| `devq code` | assistant « nouvelle session de codage » (§ 9.2) |
| `devq explore` | assistant « exploration » |
| `devq local` | assistant « codage sur dépôt local » |
| `devq q "…"` · `devq q <id> "…"` | **question libre** sans dépôt ; la suite garde le fil (même session d'agent) |
| `devq recur` | **récurrentes** : liste, `▶` maintenant, pause, reprendre, modifier, supprimer |
| `devq new <saveur> -p "…" -r repo[:branche[<départ]] … [options]` | création non interactive |
| `devq new code --jira PROJ-123` | session préparée depuis le ticket (jetons, demande, branche `feature/PROJ-123-titre`) |
| `devq day [PROJ-1 PROJ-2 …]` | **Lancer ma journée** (§ 9.10) |
| `devq dup <id>` | duplique une session (assistant pré-rempli) |
| `devq to-code <id>` | transforme une exploration ou une question en session de codage, **dans la même session d'agent** |
| `devq edit <id>` | modifie prompt, projets, options (projets figés tant qu'un job tourne) |

Options de `new` (toutes ont un équivalent dans l'assistant) :

```
-p, --prompt TEXT | -f, --prompt-file FILE|-     demande
-r, --repo SPEC (répétable)                      dépôt[:branche[<départ]]   (saveur code/explore)
-d, --dir SPEC  (répétable)                      dossier[:branche[<départ]] (saveur local)
    --context-repo SPEC                          dépôt lié en lecture seule
-l, --label TEXT                                 libellé (propose la branche ai/<libellé>)
    --jira KEY                                   ticket : contexte + jetons
    --plan-first / --no-plan-first
    --questions  / --no-questions                l'IA peut s'arrêter pour demander
    --push / --no-push      --mr / --no-mr       --draft-mr
    --converge [--target 8 --max-passes 3]
    --verify NAME (répétable, ordonné)           chaîne de validation
    --shared-agent / --no-shared-agent           un seul agent pour tous les projets (§ 11.2)
    --tests [--scenario TEXT|FILE]               écrire les tests en fin de chaîne
    --commit-message TEXT   --mr-title TEXT
    --agent NAME --model NAME --mode safe|yolo
    --resume-agent-session ID                    reprendre une session d'agent existante
    --profile NAME                               profil d'agent (modèle, prompt système, outils, skills)
    --skill NAME (répétable)                     skill / sous-agent à utiliser
    --attach FILE (répétable)                    pièce jointe (image, PDF, docx…) transmise à l'agent
                                                 (aussi sur q, follow, answer ; dans les saisies de texte :
                                                 « :a FICHIER » ou un fichier glissé dans le terminal)
    --only-if-commits                            (récurrence) sauter l'échéance si la base n'a pas bougé
    --keep N                                     (récurrence) garder les N dernières sessions
    --at "2026-12-05 22:00"                      programmer
    --every day|week[:lun,mer]|month[:15] [--at 07:30]   récurrence
    --save                                       créer sans lancer (→ Prêt à lancer)
    --wait                                       rester au premier plan et suivre (= new … && watch id)
```

### 8.2 Suivre

| Commande | Rôle |
|---|---|
| `devq watch [id]` | **Supervision** plein écran temps réel ; avec `id`, la frise de cette session en direct |
| `devq ls [--all] [--hidden] [--ready] [--mine] [-q filtre]` | liste des sessions (en cours en tête, puis fin d'exécution la plus récente) |
| `devq show <id> [--answer] [--plan] [--feedback projet]` | carte de session + frise ; plus haute que l'écran : dans `$PAGER` (`less -RFX`), `DEVQ_NO_PAGER=1` pour s'en passer |
| `devq logs <id> [projet] [-f] [--full] [--raw]` | journal ; `-f` suit en direct ; `--full` déplie les messages tronqués |
| `devq ps` | jobs en cours / en file (≈ icône d'activité) |
| `devq diff <id> [projet]` | diff de la branche + retour de l'IA, dans `$PAGER` / `delta` si présent |
| `devq todo` | tout ce qui est « À toi », avec la commande à taper pour chacun |

### 8.3 Agir

| Commande | Rôle |
|---|---|
| `devq run <id>` | lance une session enregistrée / programmée maintenant |
| `devq continue <id> [projet]` | reprend à l'étape arrêtée (§ 7.2) |
| `devq rerun <id> [projet]` | relance depuis zéro (confirmation) |
| `devq stop <id> [projet]` | arrête proprement (SIGTERM au groupe de process, état `stopped`) |
| `devq plan <id> [projet]` | lire le plan → `approve` / `regenerate "retours"` |
| `devq answer <id> [projet]` | répondre aux questions de l'IA |
| `devq follow <id> [projet] [-m TEXT] [--save] [--when-done] [--interrupt]` | suivi |
| `devq follow <id> --send-saved` | envoie les suivis enregistrés (un job par projet) |
| `devq push <id> [projet]` · `devq mr <id> [projet]` | gestes manuels |
| `devq converge <id> [projet]` | lance/relance la convergence |
| `devq verify <id> [--only NAME] [--verify NAME…]` | lance/relance la chaîne (seuls les côtés non verts) ; `--verify` en ajoute une (ou des vérificateurs) à une session déjà lancée |
| `devq attach <id> [projet]` | ouvre l'agent en interactif sur sa session (« Reprendre au terminal ») |
| `devq update-base <id> [projet]` | rebase sur la branche de départ, conflits résolus par l'IA (5 passes max), sans push |
| `devq reconcile <id>` | relit l'état réel des branches et MR (sans IA) et corrige l'état local |
| `devq review <id> [projet]` | review IA de la MR de la session (sans boucle de convergence) |
| `devq export <id>` | imprime un **script bash autonome** qui rejoue la session sans devq (CI, collègue sans l'outil) |
| `devq notify-jira <id>` | commente le ticket + transition (confirmation qui nomme le ticket) |
| `devq hide <id>` / `unhide` / `rm <id>` | ranger / supprimer (rm : confirmation, refus si en cours) |

### 8.4 Administrer

| Commande | Rôle |
|---|---|
| `devq init` | crée l'espace de travail (assistant `.env`) |
| `devq config [get|set|edit|--example]` | réglages (assistant par sections) |
| `devq doctor` | diagnostic complet (§ 9.13) |
| `devq update [--pull] [--check] [--force]` | réinstalle depuis les sources, relance le démon (§ 4) |
| `devq repo add|ls|rm|import` | dépôts connus |
| `devq verifier add|ls|test NAME` | vérificateurs |
| `devq daemon start|stop|status|restart|logs` | démon (démarré automatiquement au premier besoin) |
| `devq schedule ls|pause|resume|rm` | programmations et récurrences |
| `devq gc [--dry-run]` | archive / purge selon la rétention |
| `devq completion bash|zsh|fish` | complétion (ids de session, dépôts, branches, vérificateurs) |

---

## 9. Écrans — à quoi ça ressemble

> Captures « terminal » en texte. Couleurs indiquées en commentaire : **vert** ✔ fait, **cyan** ⟳ en cours,
> **orange** ◆ à toi, **rouge** ✗ échec, **gris** ○ à venir / ◌ conditionnel.
> Largeur de référence : 100 colonnes ; tout s'adapte (`tput cols`), et passe en vertical sous 80.

### 9.1 `devq` — tableau de bord (accueil)

Principe : un coup d'œil suffit. La première ligne dit en clair si tout va bien ; l'écran ne
montre que ce qui compte, et le pied propose les gestes possibles **pour la session choisie**.

```
 ❯ ▰▱▱ devq  ·  Bonjour Camille                                        ● démon actif   10:42

   ◆ Une session attend ta réponse — appuie sur a, elle repart aussitôt.
   Pendant ce temps, 2 autres continuent de travailler.
   ○ une prête à lancer   ⏱ une programmée
   7 derniers jours  14 sessions · 6 MR ouvertes · note moyenne 8,6/10 · 3 h 40 de travail · 1,2 M jetons

 ◆ À TOI · 1
  ▸ S-0042  TVA réduite 5,5 %  api-billing   a une question pour…   ✔ Code ━ ◆ Commit ┄ ○ Push ┄ ○ MR

 ⠹ EN COURS · 2
    S-0044  Endpoint /installm…  api-core      Convergence · 6 min    ✔ ━ ✔ ━ ✔ ━ ✔ MR ━ ⠹ Convergence ┄ ○ Tests ┄ ○
             └ Edit src/installments.js (+12 −3)
    S-0045  Audit dépendances            3 projets       en file, démarre dans un instant

 ✔ TERMINÉ · 9
    S-0041  Arrondis au centime  api-billing   terminée ✨ à l’instant ✔ Code ━ ✔ Commit ━ ✔ Push ━ ✔ MR
    S-0040  Où est la TVA ?      api-billing   répondu · 09:12        ✔ Préparation ━ ✔ Exploration ━ ✔ Réponse
     … et 3 de plus · devq ls --all
 ─────────────────────────────────────────────────────────────────────────────────────────────
 ▸ S-0042  TVA réduite 5,5 %
   ✔ Code ━━ ◆ Commit ┄┄ ○ Push ┄┄ ○ MR ┄┄ ○ Convergence ┄┄ ○ Validation ┄┄ ○ Tests ┄┄ ○ Validée
   étape 2 sur 8 · Commit · attend ta réponse · MR !214
   a  répondre    ⏎  détails    l  journal
 Nouveau  c  coder   e  explorer   n  question   d  ma journée   L  dossier local
 ↑↓ choisir    t  à toi    P  programmées    R  dépôts    D  santé    ?  aide    q  quitter
```

- **Phrase d'humeur**, par priorité : « à toi » (jaune) → « Tout roule : N sessions travaillent pour
  toi » (sablier animé) → « Tout est bouclé ✨ » → « Tout est calme ». Ce qui attend sans urgence
  (prêtes, programmées, erreurs déjà vues) tient sur une ligne discrète.
- **Frise nommée** sur chaque ligne : chaque étape avec son nom, l'étape en cours en gras et en
  couleur. Si la place manque, seuls l'étape en cours et ses voisines gardent leur nom, puis l'étape
  en cours seule ; sous 120 colonnes, la frise cède la place au titre.
- **Logo vivant** : `❯ ▰▰▱` en tête — trois places, pleines pour les sessions en cours, claires pour
  celles en file, vides sinon (`> ##.` en ASCII). Le même dessin en grand : `demo/devq-logo.svg`.
- **Bilan des 7 derniers jours** : sessions créées, MR ouvertes, note moyenne (dernière review de
  chaque projet), temps de travail (début → fin des sessions), jetons consommés (entrée + sortie).
- **Vivant** : sablier animé (~8 images/s, seules les lignes qui changent sont réécrites) sur la section et l'étape en cours, chronos qui avancent,
  dernière action de l'agent en direct, « ✨ à l'instant » pendant 30 s après une fin.
- **Gestes contextuels** : `a` répondre / voir le plan / reprendre selon l'état, `r` lancer une session
  prête, lancer maintenant une session programmée ou relancer une session finie (confirmation), `l` suivre en direct, `s` arrêter, `f` demander une suite (en cours : ajouter une consigne), `⏎` détails (pager si long),
  `v` diff (codage), `o` ouvrir la MR dans le navigateur (`open` / `xdg-open`, `DEVQ_OPEN`), `x` supprimer
  (confirmation ; pas une session en cours).
- **Gestes globaux** : `t` tout ce qui attend une réponse, `P` récurrences et programmations (menu
  pause / reprise), `R` dépôts déclarés puis dossiers locaux déjà donnés à une session (`-d`, dernier
  usage, dossier disparu signalé), `D` santé (`devq doctor`), `?` aide.
- **Stable** : la sélection suit la session (pas la position) ; `↑↓`/`jk`, `Début`/`Fin`. Au plus
  6 terminées affichées ; fenêtre défilante si l'écran est court ; en largeur réduite, la frise cède
  sa place au titre. Si du travail attend et que le démon dort, il est relancé sans rien demander.
- **Déroulé de la session choisie**, toujours visible en bas : toutes les étapes nommées (faites,
  en cours animée, à venir), « étape k sur n », depuis quand, la note de l'étape (passe, score) et le
  lien de la MR. Une ligne par projet. En largeur réduite, seules l'étape en cours et ses voisines
  gardent leur nom. Le suivi en direct (`--wait`, `logs -f`) affiche le même déroulé au départ puis
  à chaque changement d'étape.
- **Terminaux modernes** (amélioration progressive, jamais requise) : sortie synchronisée (mode 2026,
  aucun scintillement), titre d'onglet vivant (`devq · ◆ 1 · ⟳ 2`), progression dans l'onglet
  (OSC 9;4 : Ghostty, WezTerm — tourne quand une session travaille, orange quand une attend),
  liens MR cliquables (OSC 8 : Ghostty, kitty, WezTerm, iTerm2, VS Code).
- **Premier lancement** : « Bienvenue ! Par quoi commence-t-on ? » et les trois gestes de départ.

### 9.2 `devq code` — assistant de création (pas à pas, toujours annulable avec Échap)

```
 Nouvelle session de codage                                                     étape 2/5 · Projets
 ─────────────────────────────────────────────────────────────────────────────────────────────────
 ✔ Demande       Ajouter le taux réduit de TVA à 5,5 % sur les produits alimentaires…  (3 lignes)
                 ↳ ticket PROJ-1234 récupéré : « TVA réduite produits alimentaires » (+ #tech)

 ▸ Projets et branches                       (jetons trouvés dans le ticket : &&api-billing<develop)

   #  Dépôt              Branche de travail                 Départ        Infos
   1  api-billing        feature/PROJ-1234-tva-reduite      develop       2 MR ouvertes touchent src/tax/ (!214, !219)
   2  front-web          feature/PROJ-1234-tva-reduite      main          —

   [+] ajouter un dépôt   [⏎] modifier la ligne   [⌫] retirer   [*] même branche pour tous
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  Dépôt ›  bill▌
           ▸ api-billing          finance   GitLab
             billing-legacy       finance   GitLab      (filtre flou, 312 dépôts)
```

```
 Nouvelle session de codage                                                    étape 4/5 · Options
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  [x] Planifier d'abord (lire et approuver le plan avant de coder)
  [x] L'IA peut me poser des questions
  [x] Pousser             [x] Ouvrir la merge request        [ ] en brouillon
  [x] Converger           note visée 8/10 · 3 passes max
  [x] Chaîne de validation   1. unit-api-billing   2. e2e-paiement        (couvre tous les dépôts ✔)
  [ ] Écrire les tests à la fin de la chaîne
  [ ] Prévenir Jira à la création de la MR

  ▸ Avancé   agent claude · modèle sonnet-5-5 · mode safe · contexte : (aucun dépôt lié)
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  [espace] cocher   [⏎] valider   [←] précédent   [Échap] annuler
```

```
 Récapitulatif                                                                     étape 5/5
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  S-0046 · « TVA réduite » · codage · 2 dépôts · plan d'abord · converge (8/10) · chaîne ×2
  Écritures hors de ta machine : push ×2, merge request ×2 (GitLab, GitHub)        jetons : ✔ ✔

  ▸ Lancer maintenant      Enregistrer sans lancer      Programmer…      Voir la commande
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  Commande équivalente :
  devq new code -l "TVA réduite" --jira PROJ-1234 -r api-billing:feature/PROJ-1234-tva-reduite<develop \
       -r front-web:feature/PROJ-1234-tva-reduite<main --plan-first --converge --verify unit-api-billing \
       --verify e2e-paiement
```

« Voir la commande » apprend la ligne de commande en passant : l'assistant est aussi un **tutoriel**.

### 9.3 `devq show S-0044` — carte de session et frise du déroulé

```
 S-0044 · Endpoint /installments/quote                         codage · créée hier 17:02 · claude
 ─────────────────────────────────────────────────────────────────────────────────────────────────
 Demande  Ajouter l'endpoint /installments/quote qui renvoie un devis en N échéances…   [v] voir tout

 api-core  feature/PROJ-12-installments ← develop                              MR !231 ↗ · 2 tests modifiés
   Plan ─────── Code & push ─────── Convergence ──────── Validation ──────── Tests ─────── Validée
    ✔              ✔                    ⟳                    ○                  ○             ◎
                MR !231              7.5 /10  ▁▃▅▆        0/2
                                   objectif 8 · passe 2/3 · correction · depuis 6 min

   ▾ Convergence
       ✔ Review initiale               6.0   3 remarques bloquantes          12:04
       ✔ Passe 1 · correction                 Edit src/quote.ts (+40 −12) …   12:09
       ✔ Passe 1 · review              7.5                                    12:13
       ⟳ Passe 2 · correction                 en cours · 6 min
       ◌ Passe 2 · review                     (si la note reste sous 8)
       ◌ Passe 3 · …
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  [⏎] déplier une phase  [l] journal  [d] diff  [f] suivi  [s] stop  [o] ouvrir la MR  [r] retour IA
```

Multi-dépôts : **une frise par dépôt**, repliables ; repliées, une ligne d'aperçu chacune :

```
 api-billing   ●━━●━━◆┄┄○┄┄○       Plan à approuver · à toi depuis 14 min      [a] lire le plan
 front-web     ●━━●━━●━━⟳┄┄○       Validation 1/2 · e2e-paiement branche ⟳
```

### 9.4 Grille de validation (phase dépliée)

```
   ▾ Validation   1/2 vert                          base      branche    diag.    avec tests
       unit-api-billing                              ✔ 1m12    ✔ 1m30     —        ○
       e2e-paiement                                  ✔ 4m02    ✗ ×2       ⟳        ○
         ↳ diagnostic en cours (session de codage reprise, dépôt qa-scenarios en lecture)
  [⏎] ouvrir le rapport de la case   [R] relancer les côtés non verts
```

### 9.5 `devq watch` — Supervision temps réel

Rafraîchie chaque seconde depuis les fichiers d'état (aucun appel réseau), sans scintillement
(écran alterné, réécriture des seules lignes changées).

La carte d'une session (`⏎`, `devq show`) a une section « Suivis » : en attente (enregistrés, ou à envoyer
à la fin du travail, avec la commande `--send-saved`) puis envoyés (suivis et réponses : heure, projet,
première ligne, pièces jointes, issue ✔ / ✗), tirés des jobs de la session.

« TERMINÉ » liste toutes les sessions finies, les plus récentes d'abord : six affichées, les suivantes
apparaissent quand la sélection descend jusqu'à elles. `/` recherche (identifiant, titre, demande,
projet, sans casse) dans toutes les sections ; Échap efface la recherche ; `devq watch -q TEXTE` ouvre
le tableau de bord déjà filtré.

```
 devq · Supervision                                 12:19:04 · ⟳ 3 en cours · ◆ 2 à toi · file: 1
 ═════════════════════════════════════════════════════════════════════════════════════════════════
 ◆ À TOI
   S-0042  api-billing   ●━━◆┄┄○┄┄○      plan à approuver                14 min   [a]
   S-0039  front-web     ●━━●━━◆┄┄○      question : « 3 services timeout, lequel ? »  3 min  [a]

 ⟳ EN COURS
   S-0044  api-core      ●━━●━━⟳┄┄○┄┄○   passe 2/3 · correction          6 min
           └ Edit src/quote.ts (+40 −12)
   S-0045  3 dépôts      ⟳                exploration                     1 min
           └ ∴ lit infra/terraform/modules/db/…
   S-0046  api-billing   ⟳┄┄○             plan · en file derrière S-0042 (même dépôt)

 ⏱ PROGRAMMÉ        S-0031  « Audit deps hebdo »    chaque lundi 07:30 → prochaine : lun. 07/12
 ▢ PRÊT À LANCER    S-0047  PROJ-1301 Export CSV     api-reports                 [⏎] lancer
 ✔ TERMINÉ   S-0040 ✔ validée · S-0041 ✔ poussée · S-0038 ✗ erreur push (front-web)
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  [↑↓] choisir [⏎] ouvrir [a] répondre [l] journal [f] suivi [c] continuer [s] stop [/] filtre [q]
```

### 9.6 `devq logs -f S-0044` — journal en direct

Journal court, lisible ; l'intégral est dans l'annexe (`--full`, ou `v` sur une ligne en mode interactif).

```
 12:09:02  ▶ passe 1 · correction · api-core · claude (session a1f3…)
 12:09:05  ∴ Les remarques portent sur la validation du nombre d'échéances et l'arrondi…   … voir
 12:09:31  ⚙ Read src/quote.ts
 12:09:40  ✎ Edit src/quote.ts (+40 −12)                                                 … diff
 12:10:02  ⚙ Bash npm test -- quote            ✔ 14 tests
 12:10:15  ✎ Edit test/quote.spec.ts (+22 −0)                                            … diff
 12:10:44  ● Commit 3e1a9c2  fix(quote): arrondi au centime, 2 ≤ n ≤ 12
 12:10:47  ↑ Push feature/PROJ-12-installments → origin                         MR !231 mise à jour
 12:10:48  ▶ passe 1 · review
 12:13:20  ★ note 7.5/10 (objectif 8) · 1 remarque bloquante restante
 12:13:21  ▶ passe 2 · correction                                                     ⟳ …
```

### 9.7 `devq plan S-0042` — lire et approuver un plan

```
 Plan · S-0042 · api-billing                                       itération 2 · généré il y a 14 min
 ─────────────────────────────────────────────────────────────────────────────────────────────────
 ## Fichiers
 - src/tax/rates.ts — ajouter REDUCED_FOOD = 0.055
 - src/tax/compute.ts — choisir le taux selon product.category
 ## Étapes
 1. …
 ## Risques
 - les factures déjà émises ne doivent pas être recalculées
 ## Questions ouvertes
 - faut-il un flag de migration ?
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  Remarque (facultative) › garde l'API publique telle quelle▌

  [a] Approuver et coder    [r] Régénérer avec mes retours    [e] ouvrir dans $EDITOR    [q] plus tard
```

### 9.8 `devq answer S-0039` — répondre à l'IA

```
 L'IA a une question · S-0039 · front-web                                           depuis 3 min
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  1/2  Trois services ont un timeout configurable : payment-gateway, fraud-check, ledger.
       Lequel est concerné par le ticket ?
         ▸ payment-gateway
           fraud-check
           ledger
           Autre (texte libre)

  2/2  Valeur cible du timeout ?   › 8s▌
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  [⏎] envoyer et reprendre la session        [Échap] plus tard (une todo reste dans « À toi »)
```

### 9.9 `devq follow` — envoyer un suivi pendant que ça tourne

```
 Suivi · S-0044 · api-core est en cours (passe 2/3 · correction)
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  › Utilise plutôt Decimal.js pour l'arrondi, pas Math.round▌

   ▸ Mettre en file (part juste après la passe en cours)
     Enregistrer pour plus tard
     Envoyer automatiquement à la fin du travail en cours
     Stopper et reprendre avec cette consigne
```

### 9.10 `devq day` — Lancer ma journée

```
 Lancer ma journée                                               modèle : S-0040 (chaîne ×2, converge)
 ─────────────────────────────────────────────────────────────────────────────────────────────────
  Mes tickets (Jira, non terminés)   [espace] cocher  [/] filtrer
   [x] PROJ-1301  Export CSV des factures              En cours
   [x] PROJ-1307  Pagination /invoices                 À faire
   [ ] PROJ-1299  Refonte page compte                  À faire
                                                          ▸ Préparer (2 appels Jira)

 ┌ PROJ-1301 Export CSV des factures ─────────────────────────────────────────────────────────────┐
 │ api-reports : feature/PROJ-1301-export-csv ← develop          (lu dans #tech)                 │
 │ Demande : Ajouter GET /invoices/export.csv …                                                  │
 │ [L]ancer   [E]nregistrer sans lancer   [É]diter   [v] voir le ticket                          │
 └────────────────────────────────────────────────────────────────────────────────────────────────┘
 ┌ PROJ-1307 Pagination /invoices ────────────────────────────────────────────────────────────────┐
 │ ⚠ aucun dépôt nommé dans le ticket — cités dans le texte : (api-billing) (api-reports)         │
 │ Dépôt › ▌                                                                                     │
 └────────────────────────────────────────────────────────────────────────────────────────────────┘
  [T] Tout lancer   [S] Tout enregistrer sans lancer   [q] quitter
```

### 9.11 `devq diff S-0044 api-core`

Le diff de la branche (pager, coloré, `delta`/`diff-so-fancy` si présents) précédé du **retour de
l'IA**, pour comparer ce qu'elle dit avoir fait et ce qu'elle a écrit :

```
 ── Retour de l'IA ────────────────────────────────────────────────────────────────────────────────
 J'ai ajouté l'endpoint, validé 2 ≤ n ≤ 12 et arrondi au centime ; la dernière échéance absorbe…
 ── 4 fichiers · +128 −12 · 2 tests modifiés · 0 dépendance ajoutée ───────────────────────────────
 src/quote.ts
 @@ -10,6 +10,46 @@ …
```

### 9.12 Dans l'invite du shell (facultatif)

`devq prompt-segment` imprime en quelques ms (lecture d'un seul fichier) : `⚑2 ⟳3` — à intégrer
au `PS1` / starship / powerlevel10k. Le compteur « À toi », partout.

### 9.13 `devq doctor`

```
 devq doctor
  ✔ bash 5.2.37              ✔ git 2.47            ✔ curl 8.7          ✔ jq 1.7
  ✔ agent claude 2.3.1  (modèle claude-sonnet-5-5 accepté)
  ○ fzf absent — sélecteur intégré utilisé
  ✔ .env lisible, droits 600
  ✔ GitLab  gitlab.example.com   jeton valide (api, write_repository), proxy : direct
  ✗ GitHub  jeton absent — sera demandé au premier push vers github.com
  ✔ Jira    societe.atlassian.net  connecté en tant que « a.dupont »
  ✔ démon   pid 48211 · up 2 h · 1 job en file
  ⚠ vérificateur e2e-paiement : dossier inplace ~/qa absent
```

### 9.14 Notifications

Bureau : `devq · S-0042 · plan à approuver (api-billing)` → au clic (macOS/Linux qui le permettent),
ouvre un terminal sur `devq plan S-0042`. Webhook : `{"text":"◆ S-0042 plan à approuver — devq plan S-0042"}`.

---

## 10. Arrière-plan : démon, file, suivi temps réel

### 10.1 Le démon `devqd`

- Un seul par espace de travail. Démarré **automatiquement** par la première commande qui en a
  besoin (`nohup … & disown`, `setsid` sous Linux), PID dans `.devq/run/daemon.pid`, journal dans
  `.devq/run/daemon.log`. `devq daemon stop|status|restart`. Option systemd `--user` / launchd fournie
  (lot 4) pour un poste ou un serveur partagé.
- Boucle : toutes les **1 s**, il lit `.devq/queue/`, l'horloge des programmations, et lance ce qui
  peut l'être. Réveil immédiat par un **FIFO** (`.devq/run/wake`) quand une commande ajoute un job.
- Chaque job tourne dans **son propre process group** (`setsid`), avec PID, heure de début et heure
  de dernière activité (heartbeat) dans son fichier. `stop` = `kill -TERM -<pgid>`, puis `-KILL` après 10 s.
- **Reprise après arrêt** : au démarrage, tout job « en cours » dont le PID n'existe plus est marqué
  en échec, l'étape aussi (« interrompu : redémarrage »), et `continue` est proposé. Une convergence
  coupée est arrêtée, pas reprise toute seule.

### 10.2 La file et le parallélisme

- Un job déclare son **périmètre** (dépôts/dossiers qu'il touche). Deux jobs sur des périmètres
  **disjoints** tournent en parallèle (jusqu'à `DEVQ_MAX_PARALLEL`) ; sur le **même** dépôt, ils gardent
  leur ordre ; un job au périmètre inconnu attend que tout soit libre.
- Les jobs **lancés à la main** passent devant les automatiques (récurrences, rejeux de chaîne).
- Un même **vérificateur** ne tourne jamais deux fois en même temps ; un dépôt de tests ne joue qu'une
  vérification à la fois (« en attente : les tests de qa-scenarios tournent déjà (S-0040) »).
- Verrous : `mkdir` atomique (`.devq/locks/<clé>.lock/` contenant le PID) — portable macOS/Linux,
  pas besoin de `flock`. Verrou orphelin (PID mort) récupéré automatiquement.

### 10.3 Temps réel sans serveur

- Chaque job **ajoute** (append-only) ses événements à `sessions/S-0044/events.jsonl` :
  `{"t":"…","proj":"api-core","step":"converge.fix.2","kind":"edit","msg":"src/quote.ts (+40 −12)","ref":"a/0007"}`.
- `state.json` de la session est réécrit **atomiquement** (`tmp` + `mv`) à chaque changement d'étape.
- `watch` relit les `state.json` (petits) ; `logs -f` fait un `tail -F` de `events.jsonl` et le met en
  forme. Les gros contenus (message complet, diff d'un Edit, réflexion) vont dans
  `sessions/S-0044/annex/0007.txt`, le journal ne porte qu'une ligne et une référence (« … voir »).
- Coût : aucune API appelée par l'affichage ; tout est local.

---

## 11. Agents IA (backends)

### 11.1 Contrat d'un backend (`lib/agents/<nom>.sh`)

Chaque backend fournit les mêmes fonctions ; le reste du code ne connaît qu'elles :

| Fonction | Rôle |
|---|---|
| `agent_version` | version, pour `doctor` |
| `agent_run <cwd> <prompt_file> <mode> <out_dir> [session_id]` | lance une passe (nouvelle ou reprise) ; écrit le flux brut dans `out_dir/raw.log` |
| `agent_parse_stream` | filtre stdin → événements normalisés (`think`, `read`, `edit`, `bash`, `msg`, `cost`, `session_id`, `question`) |
| `agent_session_id <out_dir>` | l'identifiant **après** la passe (il change à chaque reprise chez Claude : on garde toujours le dernier) |
| `agent_plan_flags` | options pour une passe « plan » (Claude : `--permission-mode plan`) |
| `agent_policy_flags <policy>` | traduit `policy.conf` en options (`--allowedTools`/`--disallowedTools`, `--allow-tool`/`--deny-tool`…) |
| `agent_attach <cwd> <session_id>` | commande interactive pour « Reprendre au terminal » |

Backends livrés : **claude** (stream-json, reprise `--resume`, mode plan natif), **codex**
(`codex exec --json`, `--sandbox read-only|workspace-write`), **copilot** (`copilot -p`,
`--allow-tool/--deny-tool/--allow-url`, `COPILOT_HOME` isolé par session pour pouvoir `--continue`),
**gemini** (`--approval-mode`), et **generic** (n'importe quel CLI : `AGENT_BIN`, `AGENT_ARGS`,
`AGENT_PROMPT_FORM`, sortie texte brute ; reprise simulée en réinjectant la transcription des passes
précédentes, plafonnée à 24 000 caractères). Un backend tiers = un fichier `.sh` déposé dans
`devq.d/agents/`. Garde-fous communs : stdin fermé, environnement en liste blanche, **budget
journalier** (`AGENT_DAILY_BUDGET_USD`, au-delà les nouvelles passes attendent « À toi »), et :

| Garde-fou | Réglage (défaut) | Effet |
|---|---|---|
| Délai par job | `AGENT_TIMEOUT_MIN` (60) | le job entier (toutes ses passes) est arrêté ; l'attente de la limite horaire ne compte pas |
| Délai par appel | `AGENT_CALL_TIMEOUT_MIN` (20 ; 0 = aucun) | `bin/devq-timeout` arrête l'agent **et ses enfants** (groupe de process : TERM puis KILL 5 s après) ; erreur « appel d'agent arrêté : plus de N min » |
| Tours par appel | `AGENT_MAX_TURNS` (vide) | Claude : `--max-turns N` |
| Appels par heure | `AGENT_MAX_CALLS_PER_HOUR` (vide) | compteur à fenêtre glissante pour l'espace (`.devq/run/calls.log`, sous verrou) ; au-delà, la passe attend sa place : « en pause · reprise 14:05 » au tableau de bord |
| Disjoncteur | `AGENT_BREAKER` (2) | convergence arrêtée après N corrections d'affilée sans changement de code ; même erreur N fois de suite (empreinte du message, chiffres ignorés) → disjoncteur ouvert (⚡) : plus de relance automatique (webhook, suivis en attente) tant qu'une relance à la main ne l'a pas refermé ; récurrence mise en pause après 3 échecs d'affilée (⚡ dans `recur ls`, `recur resume` la relance) |

Les **skills** (`.claude/skills/<n>/SKILL.md`) et **sous-agents** (`.claude/agents/*.md`) trouvés dans
les dépôts et dans `~/.claude` sont listés dans l'assistant (Avancé) ; un skill coché ajoute une ligne
`/nom` en tête du prompt. Des **profils d'agent** (`devq.d/agents-profiles/<nom>.conf` : modèle,
prompt système, outils, skills) se choisissent à la création (`--profile`).

### 11.2 Prompts

Chaque prompt = un **cadre** livré, non surchargeable (`share/prompts/NOM.<lang>.md` : repère `[devq:NOM]`
en 1re ligne, données encadrées par le nonce, blocs QUESTIONS / DIAGNOSTIC, ligne de note de la review,
« sans commit ni push »…) avec un emplacement `{{instructions}}`, rempli par les **consignes** :
`devq.d/prompts/NOM.<lang>.md` (ou `NOM.md`) de l'espace, sinon `share/prompts/instructions/NOM.<lang>.md`.
Les consignes sont du texte libre et peuvent utiliser les variables ; le cadre suit les mises à jour.
Compatibilité : un fichier de l'espace qui commence par `[devq:` est un ancien prompt complet, utilisé tel
quel et signalé par `doctor` et `config prompt`. Pour `review-mr`, le titre et la description de la MR
sont transmis à la review comme des données encadrées (`{{mr}}`), hors de la tâche.
Variables : chaque prompt a les siennes (`prompt_vars`), listées avec leur contenu par
`devq config prompt NOM --vars`, rappelées à l'édition et dans l'en-tête de `--print` : `{{task}}`,
`{{project}}`, `{{branch}}`, `{{base}}`, `{{others}}`, `{{context}}` pour les passes de travail, plus
`{{feedback}}` (plan), `{{plan}}` `{{remark}}` (approve), `{{answers}}`, `{{text}}` (follow, conflict),
`{{review}}` (fix), `{{scenario}}` `{{failure}}` (tests), `{{diff}}` `{{mr}}` (review), `{{verifier}}`
`{{skill}}` `{{log}}` (diag), `{{projects}}` (explore) ; `{{standing}}` (consignes permanentes) partout.
Une variable des consignes que le prompt ne reçoit pas est signalée après l'édition (elle resterait telle
quelle).
Multi-projets : chaque passe dit **lequel est le sien** et cite les autres comme traités ailleurs
(chacun son périmètre). Avec l'**agent partagé** (`--shared-agent`), le premier projet **mène** : ses
passes plan, code, answer et follow reçoivent les dossiers des autres projets (`--add-dir`) et leur liste
(chemin, branche) à la place de `{{others}}` ; plan et code des autres projets sont marqués faits « par
l'agent partagé ». Commit, push, MR, convergence restent par projet ; un projet que l'agent n'a pas touché
saute commit, push, MR et convergence (« inchangé »). Un suivi visant n'importe quel projet passe par cet
agent, dans sa conversation, et relance commit → push → MR de chaque projet qu'il a changé. `devq attach`
ouvre la conversation du projet qui mène, les autres dossiers ajoutés.

### 11.3 Protocole questions / plan / réponse

L'agent n'a pas d'API vers devq, et en lecture seule (plan, review, exploration) il ne peut même pas
écrire de fichier. Il répond donc par des **blocs balisés dans sa sortie**, avec un **nonce** propre à
la session (HMAC de l'id : stable d'une passe reprise à l'autre, impossible à produire par hasard ou
par un texte du dépôt) :

```
<<<QUESTIONS 7f3a9c
[{"id":"q1","question":"Lequel des 3 services ?","context":"…","options":["payment-gateway","fraud-check","ledger"]}]
QUESTIONS 7f3a9c>>>
```

| Bloc | Effet |
|---|---|
| `QUESTIONS` (5 max) | étape `asked`, notification, todo ; la réponse repart dans la **même** session d'agent |
| `PLAN` | étape `plan_ready` (le plan est aussi la sortie de la passe « plan ») |
| `DIAGNOSTIC` | `cause: branche|base|environnement|instable` + preuve |
| ligne stricte `Note globale : X/10` / `Overall score: X/10` | la note d'une review (aucune autre forme n'est lue) |

Le texte final de la passe = le « retour de l'IA » (`show --feedback`, `diff`). Un bloc illisible est
redemandé une fois, puis « À toi ». Toute donnée venue de l'extérieur (ticket, diff, commentaire de MR)
est elle aussi encadrée par un bloc à nonce marqué **non fiable** dans le prompt : l'agent la lit
comme une donnée, pas comme une consigne.

---

## 12. Git et forge (GitLab / GitHub)

- **Saveur `code`** : un clone miroir par dépôt dans `.devq/clones/<repo>.git` (fetch avant chaque
  passe), et un **worktree par projet de session** dans `.devq/work/S-0044/<repo>/`. Deux sessions
  sur le même dépôt ne se marchent pas dessus ; aucun dossier de l'utilisateur n'est touché. Le dossier
  interne de travail (`.devq-internal/`, consignes, dépôts liés) est ajouté à `.git/info/exclude`.
- **Dépôts liés en lecture seule** (`--context-repo`) : montés en liens symboliques sous
  `.devq-internal/context/<repo>`, remis à zéro après la passe ; l'agent les lit, n'y écrit jamais.
- **Saveur `local`** : travail en place ; verrou sur le dossier ; refus si travail non commité.
- Branche de travail : créée depuis la branche de départ (locale, sinon `origin/…`), reprise si elle
  existe. **Changement de branche de départ** après un premier run : la branche est reconstruite et
  poussée en `--force-with-lease` — `run` le dit et demande confirmation.
- Le **commit est fait par devq**, pas par l'agent (message choisi pour tous les commits de la session,
  sinon généré : `feat(PROJ-12): …`). Trailers interdits filtrés (`COMMIT_TRAILERS_FORBIDDEN`).
  `git push` est **interdit à l'agent** par la policy par défaut ; si l'agent a commité lui-même, ses
  commits sont repris (`reset --soft`) dans le commit de devq. Les fichiers non suivis qui existaient avant
  la passe ne sont jamais ajoutés.
- **Config d'agent dans le diff** (`CLAUDE.md`, `.claude/`, `.mcp.json`, `AGENTS.md`) sur une branche
  déjà poussée : la passe attend une approbation explicite (« À toi ») — garde-fou contre l'injection.
- **Aucun changement** après une passe de code : si la branche porte déjà le travail → état
  « commit prêt » ; sinon, la réponse de l'agent est remontée comme erreur lisible (« l'IA a répondu au
  lieu de coder : … »).
- Forge déduite du remote (`github.com` ou `GITHUB_URL` → GitHub, sinon GitLab). `lib/forge/{gitlab,github}.sh`
  exposent la même interface : `forge_mr_find`, `forge_mr_create`, `forge_mr_update`, `forge_mr_ready`,
  `forge_mr_status`, `forge_comment`. Le reste du code ne connaît que `lib/forge/index.sh`.
- Remède proposés sur erreur : « rattraper la base et réessayer », « résoudre le conflit » (passe
  d'agent dédiée), « repartir d'une session d'agent neuve », « re-cloner le dépôt ».
- Indicateurs sur la ligne d'un projet commité : `N tests modifiés` (motifs de test par langage),
  `N dépendances ajoutées` (diff des manifestes : `package.json`, `composer.json`, `go.mod`,
  `requirements*.txt`, `pom.xml`…), `N MR ouvertes touchent <chemin>`.

---

## 13. Jira

- Lecture (API v2/v3, Cloud en Basic e-mail+jeton, Data Center en Bearer) : titre, description, statut,
  premier commentaire `#tech` (marqueur configurable). Conversion ADF/wiki → texte en `jq`.
- Le contexte est **mis en tête de la demande**, éditable dans l'assistant (`$EDITOR`) avant lancement.
- Jetons `&&…` lus dans la description puis le `#tech` (le `#tech` l'emporte, la saisie l'emporte sur
  tout). `&&>` → demande, `&&?` → scénario attendu (jamais envoyé à l'agent sauf à l'étape tests).
- Branche proposée : `feature/<KEY>-<titre-slugifié>` ; clé reconnue dans une branche existante.
- `devq notify-jira` / `JIRA_NOTIFY_ON_MR=1` : commentaire depuis le gabarit (`{url} {iid} {project}
  {title} {branch} {target} {key}`) + transition « en revue » si disponible.
- Un Jira injoignable **n'empêche pas** de lancer : la session part sans le ticket, et le dit.

---

## 14. Planifier d'abord, questions de l'IA, suivis

- **Plan d'abord** : première passe en lecture seule → bloc `PLAN` → `plan_ready` (à toi).
  `regenerate "retours"` réécrit le plan dans **la même** session d'agent ; `approve ["remarque"]`
  reprend la session qui code. Multi-projets : chaque projet est approuvé **indépendamment** et
  avance sans attendre les autres.
- **Questions** : si autorisées, l'agent peut s'arrêter (§ 11.3) ; la réponse reprend la même session
  d'agent. Une question posée pendant une correction de convergence, une fois répondue, permet
  `continue` qui reprend la convergence.
- **Suivis** : par projet ou pour tous ; un suivi en échec est gardé, le projet passe en erreur, `devq show`
  le signale et `devq continue` le rejoue ; si le projet travaille → **en file**, **enregistré** (brouillon
  modifiable : `devq follow --edit`), ou **auto-envoi** à la fin du travail en cours. `--interrupt` =
  « Stopper et reprendre avec cette consigne » (même session d'agent si l'id est connu, sinon session
  neuve avec la tâche + la transcription).
- **Modifier une session lancée** : changer le prompt garde tout (vaut pour les passes suivantes) ;
  ajouter/retirer un projet ne touche que lui.

---

## 15. Convergence (review ⇄ correction)

1. **Review initiale** de la MR (diff + ticket + demande) par une passe d'agent en lecture seule →
   la ligne `Note globale : X/10` et des remarques bloquantes.
2. Note < objectif → **correction** (la session de codage reprise reçoit les remarques) → commit →
   push → **review n**.
3. Arrêt sur : **seuil atteint** ✔, **plafond** de passes atteint, **note en baisse** (on garde le
   meilleur, à toi). La courbe des notes est affichée (`▁▃▅▆`).
4. La review peut utiliser un **autre agent/modèle** que le codage (`CONVERGE_AGENT`, `CONVERGE_MODEL`)
   pour un regard indépendant. Option `--post-review` : publie la review en commentaire de MR.

---

## 16. Chaîne de validation, diagnostic, tests

Vérification objective :

- Chaîne ordonnée de vérificateurs ; chacun d'abord sur la **base**, puis — vert — sur la **branche**.
  **Deux essais par côté.** Rouge ×2 sur la base : ce vérificateur s'arrête (« base cassée »), les
  suivants continuent. Exige du code poussé (choisir une chaîne coche le push).
- **Après coup** : `devq verify <id> --verify NOM…` ajoute des vérificateurs (sans doublon) à une session
  déjà lancée, coche le push, ajoute les étapes manquantes (push, Validation, Validée) et lance la chaîne.
- Rouge ×2 sur la **branche** → **diagnostic** : la session qui a écrit le code est reprise, dépôt de
  tests en lecture, skill de diagnostic du dépôt de tests (`SKILL.md`) recopié dans la consigne →
  bloc `DIAGNOSTIC` : `branche` (elle corrige, commite, pousse, la chaîne rejoue la branche), sinon
  `base`/`environnement`/`instable` (rien n'est touché, à toi). **Deux tours max.**
- Un correctif poussé rejoue la **branche** de chaque vérificateur (un vert ne vaut que pour les
  commits qu'il a vus).
- **Tests** (option) : quand tout est vert, passe d'écriture des tests (session reprise pour ses dépôts,
  passe neuve dans le dépôt de tests séparé), devq constate, commite, pousse ; **MR de tests en
  brouillon**, rejeu de toute la chaîne côté branche, 2 corrections max, **vert → MR de tests prête**.
  L'agent peut citer un test existant (`par: dépôt:chemin`, vérifié sur disque) → « couvert par un test
  existant ».
- Rapport de chaque case : `.devq/sessions/S-0044/verify/<verif>/<side>-<n>.log` (+ TAP/JUnit résumés).

---

## 17. Programmation et récurrence

- `--at "2026-12-05 22:00"` (ou `"demain 7h"`, `"+2h"` — formats documentés, pas de NLP) → état
  `scheduled`, visible dans `watch`, annulable (`devq schedule rm`).
- `--every day|week:lun,mer|month:15 --at 07:30` → **session récurrente** : chaque occurrence crée une
  exécution datée, branche suffixée (`ai/deps` → `ai/deps-2026-12-07`, `-2` si relancée le même jour ;
  `{date}` pour placer la date ailleurs). `▶ maintenant`, `pause`, `resume`.
- C'est **le démon** qui déclenche (pas cron) : un seul endroit, visible, et « rattrapage » d'une
  occurrence manquée pendant un arrêt (une seule, signalée).
- L'aperçu affiche les **3 prochaines occurrences** avant validation.

---

## 18. Notifications

Événements : `question`, `plan`, `error`, `chain_blocked`, `validated`, `done`. Canaux : bureau
(`osascript` / `notify-send` / `terminal-notifier`), cloche terminal dans `watch`, **webhook**
(Slack/Teams/Mattermost/Google Chat, JSON simple ; gabarit dans `devq.d/notify.tpl`), et une todo dans
« À toi ». Silence configurable par événement (`NOTIFY_ON`) et plages horaires (`NOTIFY_QUIET=20:00-08:00`).

---

## 19. Stockage : la « base » en fichiers

```
.devq/
├── VERSION                          ← version du format (migrations au démarrage)
├── seq                              ← compteur d'ids (S-0001…), incrémenté sous verrou
├── index.tsv                        ← 1 ligne / session : id, saveur, statut, à-toi, maj, libellé (pour ls/watch rapides)
├── sessions/
│   └── S-0044/
│       ├── session.json             ← définition : saveur, prompt, projets, options, ticket, agent
│       ├── state.json               ← état vivant : par projet, étape, statut, mr, note, session_id agent
│       ├── events.jsonl             ← journal append-only (source de `logs`)
│       ├── annex/0007.txt           ← contenus longs référencés par le journal
│       ├── passes/003-code-api-core/
│       │   ├── prompt.md  raw.log  out/{plan.md,questions.json,feedback.md,score}  (blocs extraits)
│       │   └── meta.json            ← agent, modèle, durée, coût, jetons, code de sortie, session_id
│       ├── followups/*.json         ← suivis en file / enregistrés
│       └── verify/<verif>/{base,branch,diag,tests}-<n>.log
├── queue/   0001700000-J-0182.json  ← jobs en attente (nom triable = ordre)
├── jobs/    J-0182.json             ← jobs en cours / finis (pid, pgid, début, heartbeat, rc)
├── schedules/ R-0003.json
├── clones/  <repo>.git              ← miroirs
├── work/    S-0044/<repo>/          ← worktrees
├── locks/   <clé>.lock/
├── run/     daemon.pid  daemon.log  wake (FIFO)
└── archive/ 2026-11/S-0012.tar.gz   ← `devq gc`
```

Extrait de `state.json` :

```json
{
  "id": "S-0044", "flavor": "code", "status": "running", "attention": false,
  "updated": "2026-12-04T12:13:21Z", "last_run_end": "2026-12-04T11:58:00Z",
  "projects": {
    "api-core": {
      "branch": "feature/PROJ-12-installments", "base": "develop",
      "phase": "converge", "step": "converge.fix.2", "status": "running",
      "since": "2026-12-04T12:13:21Z", "commit": "3e1a9c2",
      "mr": {"iid": 231, "url": "https://gitlab…/merge_requests/231", "draft": false},
      "agent_session": "a1f3…", "scores": [6.0, 7.5], "target": 8, "pass": 2, "max_passes": 3,
      "chain": {"unit-api-core": {"base": "green", "branch": "pending"}}
    }
  }
}
```

Écritures : toujours `tmp` + `mv` (atomique), sous verrou de session. Lectures sans verrou.
Format versionné ; `devq` migre au démarrage (scripts `lib/migrate/NNN.sh`), sauvegarde avant.

---

## 20. Sécurité et usage en entreprise

- **Jetons** : uniquement dans `.env` (chmod 600 vérifié par `doctor`) ou demandés masqués ; jamais
  dans l'environnement de l'agent, jamais dans les journaux (filtrage `***` des motifs connus :
  `glpat-`, `ghp_`, `github_pat_`, valeur exacte des jetons chargés). Option : lecture depuis
  `pass`, `security` (trousseau macOS), `secret-tool`, ou une commande (`GITLAB_TOKEN_CMD="vault kv get …"`).
  Vers curl, les en-têtes passent par un fichier temporaire en droits 600 (`-H @fichier`), jamais en
  argument de ligne de commande (visible de tous par `ps`).
- **Webhook entrant (`devq hook`) fermé par défaut** : un commentaire « /devq … » fait modifier et pousser
  la branche, donc il faut à la fois le secret partagé (`DEVQ_HOOK_SECRET`, reçu dans `DEVQ_HOOK_TOKEN`,
  comparé par empreintes), un auteur de la liste `DEVQ_HOOK_USERS`, et le dépôt de la charge
  (`project.web_url` / `repository.html_url`) identique à celui de la session. Sinon : refus, code 2.
- **Policy agent** (`devq.d/policy.conf`) : outils autorisés / interdits, URL autorisées, mode `safe`
  par défaut. Par défaut interdits : `git push`, `ssh`, `scp`, `nc`, `wget`, `curl` hors liste.
  `yolo` exige `AGENT_MODE=yolo` explicite et s'affiche en rouge dans la carte.
- **Ce qui sort de la machine** est toujours annoncé avant lancement (push, MR, commentaires Jira,
  webhooks) — récapitulatif de l'assistant (§ 9.2).
- **Proxy d'entreprise** : `http(s)_proxy`, `no_proxy` (normalisation `*.domaine` → `.domaine`,
  que curl exige), CA d'entreprise (`DEVQ_CA_BUNDLE` → `curl --cacert`, `GIT_SSL_CAINFO`).
- **Traçabilité** : `events.jsonl` + `passes/*/meta.json` = qui a lancé quoi, avec quel agent/modèle,
  quel prompt, quel coût, quel commit. `devq audit --since 30d --csv` (lot 3).
- **Consommation en jetons** : chaque passe note ses jetons (`tokens: {in, out, cache}` dans
  `meta.json`) et la session les cumule (`state.json`). Claude : `usage` du résultat stream-json
  (entrée = entrée + écriture en cache ; `cache` = relus en cache, affichés à part). Agents texte :
  le décompte qu'ils impriment s'il existe (Codex « tokens used: N », Copilot « Xk input, Yk output ») ;
  sinon rien n'est compté. `devq show` : « jetons : 3,9 k (3 k en entrée, 900 en sortie) · 16 k relus
  en cache ». Le plafond journalier reste en USD (`AGENT_DAILY_BUDGET_USD`, quand l'agent donne le coût).
- **Distribution** : MIT, un seul dossier, aucune dépendance non standard, aucun appel réseau autre que
  forge/Jira/agent/webhook configurés ; pas de télémétrie.
- **Personnalisation entreprise** : `devq.d/` est commitable dans un dépôt « config IA » partagé par
  l'équipe (dépôts, vérificateurs, prompts, policy, consignes permanentes) ; seul `.env` reste personnel.

---

## 21. Architecture du code

```
devq/
├── bin/devq                      ← point d'entrée : vérifie bash ≥ 4.2, charge lib/, distribue la commande
├── bin/devqd                     ← démon
├── lib/
│   ├── core/    env.sh log.sh json.sh lock.sh ids.sh time.sh i18n.sh redact.sh
│   ├── ui/      term.sh (tput, couleurs, Unicode/ASCII) picker.sh (fzf ou intégré) form.sh
│   │            frise.sh table.sh pager.sh keys.sh (lecture des touches, flèches, Échap)
│   ├── store/   session.sh state.sh events.sh queue.sh index.sh migrate/
│   ├── agents/  index.sh claude.sh codex.sh copilot.sh gemini.sh generic.sh
│   ├── forge/   index.sh gitlab.sh github.sh
│   ├── git/     clone.sh worktree.sh branch.sh commit.sh stats.sh
│   ├── jira/    client.sh tokens.sh
│   ├── flow/    code.sh explore.sh local.sh plan.sh questions.sh followup.sh
│   │            converge.sh chain.sh diag.sh tests.sh continue.sh schedule.sh
│   ├── notify/  desktop.sh webhook.sh
│   └── cmd/     un fichier par commande (new.sh watch.sh logs.sh …), interface seulement
├── share/  prompts/*.md  i18n/{fr,en}.sh  completions/
├── test/   bats (unitaires + scénarios avec un faux agent et une fausse forge)
├── install.sh   LICENSE (MIT)   README.md   CHANGELOG.md
```

Règles :

- Couches : `cmd → flow → agents · forge · git · jira · notify → store → core` ; `ui` n'est utilisé que
  par `cmd`. Vérifié par `scripts/check-deps.sh` (grep des `source`).
- Le code n'appelle **jamais** `gitlab.sh`/`github.sh` directement, toujours `forge/index.sh` ; idem
  pour les agents.
- `set -Eeuo pipefail`, `shellcheck` sans avertissement en CI, fichier > 400 lignes = avertissement.
- **Tests** : `bats-core` ; un **faux agent** (`test/fake-agent`) qui joue des scénarios (code, plan,
  question, note de review…) et une **fausse forge** (serveur `nc`/fichiers) → tout le déroulé est
  testable sans IA ni réseau. Matrice CI : bash 4.2 / 5.x, Ubuntu / macOS.
- Toutes les chaînes affichées dans `share/i18n/{fr,en}.sh` ; un test vérifie la parité des clés.

---

## 22. Mode machine : `--json`, codes de sortie, CI

- `--json` sur toute commande de lecture (`ls`, `show`, `ps`, `todo`, `doctor`) et de création (renvoie
  l'id). `logs --json` = les événements bruts.
- `devq new … --wait --json` : bloque jusqu'à l'état terminal et sort avec un code :

| Code | Sens |
|---|---|
| 0 | validée / terminée |
| 1 | erreur d'usage ou de configuration |
| 2 | session en erreur |
| 3 | à toi (question, plan, chaîne arrêtée) — en CI, = échec « humain requis » |
| 4 | arrêtée / délai dépassé |

- Utilisable dans un job GitLab CI / GitHub Actions (`devq new code --jira $KEY --yes --wait`) : c'est
  le pont vers des **workflows IA d'entreprise** déclenchés par la CI ou un webhook.

---

## 23. Lots de livraison (roadmap)

| Lot | Contenu | Critère de fin |
|---|---|---|
| **0 — Socle** | `init`, `.env`, `doctor`, store fichiers, démon + file + verrous, `ls`/`show`/`logs -f`, backends **`claude` + `copilot`** + `generic`, **i18n fr/en** (parité des clés testée), faux agent, CI shellcheck+bats | une session `explore` part en fond et se suit en direct |
| **1 — Codage (MVP)** | saveur `code` (clones, worktrees, branches, commit, push, MR GitLab+GitHub), assistant `devq code`, frise, `watch`, `continue`/`rerun`/`stop`, suivis, `diff`, Jira (contexte + jetons) | du ticket à la MR, multi-dépôts, suivi temps réel |
| **2 — Humain dans la boucle** | plan d'abord, questions, `answer`, suivis en file/enregistrés/auto, `--interrupt`, `attach`, notifications, `prompt-segment`, saveur `local` | plus jamais besoin de surveiller : on est appelé |
| **3 — Qualité** | convergence, chaîne de validation base/branche, diagnostic, tests + MR de tests, backends codex/gemini, coûts, audit | « Validée » a un sens objectif |
| **4 — Équipe & distribution** | `day`, programmation/récurrence, `repo import`, systemd/launchd, paquets brew/deb/rpm, complétions, doc site | installable en 1 commande dans une entreprise |
| **5 — Plus tard** | état partagé par git entre collègues, reviews de MR hors session, mode serveur (webhook entrant) | — |

---

## 24. Décisions actées (v0.2)

| # | Sujet | Décision |
|---|---|---|
| 1 | Nom | **`devq`**, définitif (commande, dossier `.devq/`, configuration `devq.d/`, variables `DEVQ_*`). |
| 2 | Shell | **bash ≥ 4.2** ; sur macOS, `brew install bash` (`doctor` le détecte et relance sous le bon bash). |
| 3 | JSON | **`jq` obligatoire**. |
| 4 | Saveur `code` | **clones gérés par devq** (`.devq/clones/` + un worktree par projet de session) ; les dossiers de l'utilisateur restent réservés à la saveur `local`. |
| 5 | Exécution en fond | **démon permanent `devqd`** (file, priorités, récurrences, reprise après arrêt). |
| 6 | Agents au départ | **Claude Code et Copilot CLI** dès le lot 0, avec `generic` ; codex et gemini au lot 3. |
| 7 | Langue | **fr/en dès le lot 0** (`DEVQ_LANG`, toutes les chaînes dans `share/i18n/{fr,en}.sh`). |
| 8 | Pipelines | **Pas de pipelines pour l'instant** : déroulé fixe (§ 7), rien de prévu dans la roadmap. |
