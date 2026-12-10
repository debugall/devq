<img src="demo/devq-logo.svg" width="96" alt="devq" align="right">

# devq

**A work queue for AI coding agents, in your terminal.** Describe a task and pick repositories. devq
prepares the branch, lets the agent work in the background, commits, pushes and opens the merge
request. You follow everything live, and devq only interrupts you when a decision is yours to make.

100 % bash, no server, no database: state lives in files, settings in a `.env`.
Works with **Claude Code**, **Copilot CLI**, **Codex** and **Gemini** · English or French interface · [MIT](LICENSE) licence.

> 🇫🇷 *[Version française](README.fr.md)*

![devq: a task launched, the live dashboard, then v (diff), ⏎ (answer), R (repositories), D (health)](demo/devq-features.gif)

🎬 Walkthrough (in French): [7 min, narrated](demo/devq-presentation-v2.mp4) · [4 min, silent](demo/devq-presentation.mp4)

## What devq does

- **Code on your repositories**: branch, commit, push and MR/PR (GitLab, GitHub), or straight in a local folder.
  Across several repositories, `--shared-agent` hands everything to **one agent** that sees them all
  (consistent changes from one repository to the next); each changed repository gets its commit, push and MR.
- **Explore read-only** and ask questions about the code, or ask a free question with no repository.
- **Aim for quality**: scored review in a loop until the target is reached (`--converge`), verifiers
  (tests, lint) before and after, diagnosis on failure, tests written by the agent. A chain can also be
  added afterwards: `devq verify <id> --verify NAME`.
- **Stay in control**: approve a plan first, answer the agent's questions, add follow-up instructions
  along the way. A failed follow-up is kept: `devq continue` replays it.
- **Attach files** (screenshot, PDF, log…) to a task, a question, an answer or a follow-up:
  `--attach FILE`, or `:a FILE` / drop a file into the terminal while typing.
- **Start from a Jira ticket**, or launch your whole day with one command (one session per ticket).
- **Schedule** a task for tonight, or repeat it every working day.
- **As a team**: AI review of an MR posted as a comment, "`/devq …`" webhook on an MR, state shared through git.
- **No runaway**: timeouts, hourly call quota, circuit breaker, tokens never passed to the agent.

## Installation

Requirements: `bash ≥ 4.2`, `git`, `curl`, `jq`, and an agent (`claude`, `copilot`, `codex` or `gemini`).
On macOS the bundled bash is too old: `brew install bash jq` (devq finds the right bash by itself).

```bash
git clone https://github.com/debugall/devq.git && cd devq
./install.sh                    # installs into ~/.local/share/devq, command ~/.local/bin/devq
cd ~/my-workspace && devq init  # wizard: language, agent, model → .env (mode 600)
devq doctor                     # checks the install, the agent and the accesses
```

Update: `devq update --pull` (fetches the sources, reinstalls, restarts the daemon). The dashboard
tells you when a new version is ready.

## Getting started

```bash
devq repo add git@gitlab.example.com:finance/api-billing.git --default develop
devq code                                      # wizard: task → repositories → options → launch
devq new code -r api-billing -p "Add the reduced VAT rate" --converge
devq new explore -p "Where is VAT computed in &&api-billing?" --wait   # "&&name" refers to a repository
devq q "Difference between rebase and merge?"  # free question, answer printed
devq q --attach error.png "What does this error mean?"   # with an attachment
devq                                           # the dashboard
```

## The dashboard

`devq` with no argument opens the real-time dashboard: what is running, what is waiting for you, what
is done (every finished session stays reachable), with each session's stage timeline and a summary of the last 7 days. The `❯ ▰▰▱` logo at the
top is the queue itself: one solid block per running session, one light block per queued session.

| Key | On the selected session | | Key | Anywhere |
|---|---|---|---|---|
| `⏎` | details and answer | | `c` `e` `n` | code, explore, question |
| `l` | follow live / log | | `d` `L` | my day, local folder |
| `a` | answer, approve the plan, resume | | `t` | what is waiting for you |
| `r` | run, run now, rerun | | `P` | recurrences (pause, resume) |
| `f` | ask for a follow-up, add an instruction | | `R` | repositories and local folders |
| `v` | diff | | `D` | health (`devq doctor`) |
| `o` | open the MR in the browser | | `?` | help |
| `s` `x` | stop, delete | | `/` | search (finished sessions included), Esc to clear |
| | | | `q` | quit (sessions keep running) |

Only the actions possible for the selected session are shown. A card taller than the screen opens in
`less`: mouse wheel or arrows to scroll, `/` to search, `q` to go back.

## Commands

```
devq                         dashboard                devq show <id> [--answer]   details
devq code | local | explore  wizards                  devq logs <id> [-f] [--full]
devq q "…"                   free question            devq ps | watch | ls | todo | diff
devq new code|local|explore|ask …   non-interactive   devq run | continue | stop | rm | rerun <id>
devq plan | answer | follow  talk with the agent      devq push | mr | converge | verify | review
devq day [TICKETS…]          one session per ticket   devq recur ls|now|pause|resume|rm
devq repo | verifier | daemon                         devq attach <id>   take over in the terminal
devq review-mr | hook | share
devq init | doctor | config | update | gc | completion bash|zsh|fish
```

`<id>`: `S-0042`, `42` or `.` (the latest). `devq help <command>` details each command and its options.
With `--wait`, the exit code is usable in CI: 0 ok, 2 error, 3 your turn, 4 stopped.
`devq show <id>` (or `⏎` on the dashboard) also shows the tokens used and the **follow-ups**: pending
(saved, or sent when the work ends) and sent (time, project, text, attachments, outcome).

**Taking over in the terminal**: `devq attach <id> [project]` opens the agent interactively in the
session's working folder, on the same conversation (`--resume` for Claude and Copilot; Codex and Gemini
start in the folder, without the history). The session must not be running (`devq stop <id>` first);
forge and Jira tokens are still not passed to the agent. What you change there stays in the folder:
commit it yourself then `devq push <id>`, or ask the agent instead with `devq follow <id> -m "…"`,
which commits and pushes on its own.

## In the background: the daemon

Sessions run in a **daemon**, one process per workspace, detached from the terminal. It starts by
itself when first needed and works through the queue (`DEVQ_MAX_PARALLEL` sessions at a time).

- **Closing the dashboard** (`q`, Ctrl-C, closing the window) stops nothing: sessions keep running
  and a notification tells you when one finishes or needs you.
- **Stopping a session**: `s` on the dashboard, or `devq stop <id>` (resume: `devq continue <id>`).
- **Stopping the daemon**: `devq daemon stop`. Nothing new starts, but sessions already running
  finish their work; the command lists them.

```bash
devq daemon status      # running? how many jobs in progress / queued
devq daemon restart     # after a manual update (devq update already does it)
devq daemon logs        # its latest log lines
devq daemon install     # user service (launchd / systemd --user), restarted at login
```

## Customising

Everything lives in the workspace, the folder of `devq init`:

```
.env                     settings and tokens (never versioned)   devq config | config set KEY VALUE
devq.d/repos.conf        repositories (versionable)              devq repo add | import | ls | rm
devq.d/prompts/*.md      your versions of the prompts            devq config prompt [NAME]
devq.d/standing.md       standing instructions, in every prompt  devq config prompt standing
devq.d/verifiers/*.conf  verifiers (tests, lint…)                devq verifier add | ls | test | rm
```

**Repositories**: one section per repository in `devq.d/repos.conf`, editable by hand.
`devq repo import --gitlab-group finance` declares a whole group at once.

```ini
[api-billing]
url     = git@gitlab.example.com:finance/api-billing.git
default = develop          # starting branch; empty = the remote's default
group   = finance
```

**Prompts**: each pass (code, review, fix, plan, tests, diag, explore…) is a **frame** owned by devq
(`share/prompts/`: the `[devq:…]` marker, data fenced with a nonce, the blocks and lines devq reads back,
such as the review's "Overall score: X/10") plus **instructions** that you can customise.
`devq config prompt review` copies the shipped instructions into `devq.d/prompts/` and opens them: write
anything there (role, criteria, report format, tone; `{{task}}`, `{{branch}}`, `{{base}}`… are available,
`--vars` lists them with their content, an unknown variable is flagged),
nothing can break the frame, and the frame keeps following devq updates. `--print` shows the assembled
prompt, `--reset` goes back to the shipped instructions. The default review is a detailed report
(findings by severity with file:line and a fix, strengths, calibrated score, merge checklist).
A customisation in the old format (a full prompt starting with `[devq:…]`) is still used as is;
`devq doctor` flags it.

## Security and safeguards

- Tokens (`GITLAB_TOKEN`, `GITHUB_TOKEN`, `JIRA_TOKEN`) are never passed to the agent, written to
  logs or put on the `curl` command line; the `.env` is read line by line, never executed.
- An exploration is **read-only**: write tools are denied to the agent.
- Repositories are cloned into `.devq/clones/`: your own folders are only touched if you give them (`-d`).
- The "`/devq …`" webhook is closed by default: it requires the shared secret (`DEVQ_HOOK_SECRET`), an
  allowed author (`DEVQ_HOOK_USERS`) and a comment coming from the session's repository.
- Against runaways (tunable in the `.env`): timeout per agent call (`AGENT_CALL_TIMEOUT_MIN`, 20 min)
  and per job (`AGENT_TIMEOUT_MIN`, 60 min), max turns for Claude (`AGENT_MAX_TURNS`), calls per hour
  (`AGENT_MAX_CALLS_PER_HOUR`), and a circuit breaker (`AGENT_BREAKER`): convergence stops after 2 fixes
  with no change, a session that hits the same error twice is no longer retried automatically, and a
  recurrence that fails 3 times in a row is paused.

## Development

```bash
make check      # shellcheck + tests (unit and end-to-end)
make coverage   # tests + check that every command, option and .env setting is covered
make gif        # the GIF in this README (demo/features.tape)
make demo       # the walkthrough videos (make demo-v2: narrated version, macOS)
```

Tests run with no AI and no network: `test/fake-agent` plays the agent, `test/fake-curl` simulates
GitLab, GitHub, Jira and the webhook, `test/helpers/pty-drive` drives the wizards in a pseudo-terminal.

Architecture (`lib/`): `core → ui · store → agents · git → flow → daemon → cmd`. Adding an agent means
one file `lib/agents/<name>.sh` implementing `<name>_run`. Every displayed string lives in
`share/i18n/{fr,en}.sh`. Full specification (in French): [`spec.md`](spec.md).

<sub>Formerly **ai52**: the first time `devq` runs in an old workspace, everything is converted
automatically (`.ai52/` → `.devq/`, `ai52.d/` → `devq.d/`, `AI52_*` settings → `DEVQ_*`). Stop the
old daemon first (`ai52 daemon stop`).</sub>

## Licence

[MIT](LICENSE) © 2026 amady
