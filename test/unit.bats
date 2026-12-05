#!/usr/bin/env bats
# Fonctions pures : .env, ordonnanceur, JSON, traductions, parsing de l'agent.

load helpers/common

setup() { load_lib; TMPD=$(mktemp -d); }
teardown() { rm -rf "$TMPD"; }

@test "env_load : guillemets, commentaires, export, ~, et rien n'est exécuté" {
  cat > "$TMPD/.env" <<'X'
# commentaire
export A1=un
A2="deux # pas un commentaire"
A3='trois'
A4=quatre   # commentaire
A5=~/dossier
A6=$(touch PWNED)
1BAD=x
X
  unset A1 A2 A3 A4 A5 A6
  cd "$TMPD"; env_load "$TMPD/.env"
  [ "$A1" = un ]
  [ "$A2" = "deux # pas un commentaire" ]
  [ "$A3" = trois ]
  [ "$A4" = quatre ]
  [ "$A5" = "$HOME/dossier" ]
  [ "$A6" = '$(touch PWNED)' ]
  [ ! -e "$TMPD/PWNED" ]
}

@test "env_load : l'environnement l'emporte sur le fichier, et rien n'est exporté" {
  printf 'B1=fichier\nB2=fichier\n' > "$TMPD/.env"
  B1=env; unset B2
  env_load "$TMPD/.env"
  [ "$B1" = env ]
  [ "$B2" = fichier ]
  run bash -c 'echo "${B2:-vide}"'
  [ "$output" = vide ]
}

@test "json_str échappe guillemets, retours, tabulations, antislash et contrôles" {
  s=$(json_str $'a"b\\c\nd\te\001f')
  [ "$(jq -r . <<<"$s")" = $'a"b\\c\nd\tef' ]
}

@test "sched_pick : périmètres disjoints en parallèle, même périmètre dans l'ordre" {
  run sched_pick 3 "" $'J-1 repo:a\nJ-2 repo:a\nJ-3 repo:b'
  [ "$output" = $'J-1\nJ-3' ]
}

@test "sched_pick : un job en cours bloque son périmètre ; plafond respecté" {
  run sched_pick 2 "repo:a" $'J-2 repo:a\nJ-3 repo:b\nJ-4 repo:c'
  [ "$output" = J-3 ]
}

@test "sched_pick : « * » attend que tout soit libre et bloque la suite" {
  run sched_pick 3 "repo:a" $'J-2 *\nJ-3 repo:b'
  [ "$output" = "" ]
  run sched_pick 3 "" $'J-2 *\nJ-3 repo:b'
  [ "$output" = J-2 ]
}

@test "traductions : mêmes clés en fr et en en" {
  diff <(grep -oE '^T\[[^]]+\]' "$DEVQ_ROOT/share/i18n/fr.sh" | sort) \
       <(grep -oE '^T\[[^]]+\]' "$DEVQ_ROOT/share/i18n/en.sh" | sort)
}

@test "traductions : toute clé appelée par le code existe" {
  local missing=0 k
  for k in $(grep -rhoE '\bt "?[a-z_]+\.[a-z_]+' "$DEVQ_ROOT/lib" | sed -E 's/^t "?//' | sort -u); do
    grep -q "^T\[$k\]=" "$DEVQ_ROOT/share/i18n/fr.sh" || { echo "manque : $k"; missing=1; }
  done
  [ "$missing" = 0 ]
}

@test "parsing Claude stream-json : types, compte de lignes, texte long en annexe" {
  out=$(cd "$TMPD" && "$BATS_TEST_DIRNAME/fake-agent" -p "Question :
Où ?" | jq -R -r -f "$DEVQ_ROOT/share/jq/claude.jq")
  run awk -F '\t' '{print $1}' <<<"$out"
  [ "${lines[0]}" = session ]
  [[ "$output" == *think*read*read*edit*bash*msg*session*cost*result* ]]
  grep -q $'^edit\t"Edit src/a.js (+3 −2)"' <<<"$out"
  long=$(grep '^msg' <<<"$out")
  [ -n "$(cut -f3 <<<"$long")" ]
  grep -q $'^cost\t0.0123' <<<"$out"
}

@test "parsing texte (copilot / generic) : une ligne non vide = un message, ANSI retiré" {
  out=$(printf '\033[1mUn\033[0m\n\n  \nDeux\n' | jq -R -r -f "$DEVQ_ROOT/share/jq/text.jq")
  [ "$out" = $'msg\t"Un"\t\nmsg\t"Deux"\t' ]
}

@test "fmt_dur" {
  [ "$(fmt_dur 42)" = "42 s" ]
  [ "$(fmt_dur 360)" = "6 min" ]
  [ "$(fmt_dur 7500)" = "2 h 05" ]
}

@test "when_parse : +Nm, +Nh, HH:MM, demain 7h, date complète, refus" {
  load_lib
  now=$(now_epoch)
  e=$(when_parse "+30m"); [ $((e - now)) -ge 1799 ] && [ $((e - now)) -le 1801 ]
  e=$(when_parse "+2h"); [ $((e - now)) -ge 7199 ] && [ $((e - now)) -le 7201 ]
  e=$(when_parse "2026-12-25 07:30"); [ "$(printf '%(%Y-%m-%d %H:%M)T' "$e")" = "2026-12-25 07:30" ]
  e=$(when_parse "demain 7h"); [ "$(printf '%(%H:%M)T' "$e")" = "07:00" ]; [ "$e" -gt "$now" ]
  e=$(when_parse "tomorrow 07:15"); [ "$(printf '%(%H:%M)T' "$e")" = "07:15" ]
  e=$(when_parse "23:59"); [ "$e" -gt "$now" ]
  ! when_parse "un jour"
  ! when_parse "25:00"
}

@test "recur_next : jours ouvrés, jours nommés, jour du mois" {
  load_lib
  # Vendredi 4 décembre 2026, 12:00 locale.
  fri=$(_date_epoch "2026-12-04 12:00")
  [ "$(printf '%(%Y-%m-%d %H:%M)T' "$(recur_next day 07:30 "$fri")")" = "2026-12-05 07:30" ]
  [ "$(printf '%(%Y-%m-%d)T' "$(recur_next weekdays 07:30 "$fri")")" = "2026-12-07" ]
  [ "$(printf '%(%Y-%m-%d)T' "$(recur_next week:mer 07:30 "$fri")")" = "2026-12-09" ]
  [ "$(printf '%(%Y-%m-%d)T' "$(recur_next week:wed,fri 13:00 "$fri")")" = "2026-12-04" ]
  [ "$(printf '%(%Y-%m-%d)T' "$(recur_next month:15 07:30 "$fri")")" = "2026-12-15" ]
  [ "$(printf '%(%Y-%m-%d)T' "$(recur_next month:1 07:30 "$fri")")" = "2027-01-01" ]
  recur_valid weekdays 07:30
  ! recur_valid hourly 07:30
  ! recur_valid day 7h
}

@test "score_of : dernière ligne stricte, décimale, virgule ; rien sinon" {
  load_lib
  f=$BATS_TEST_TMPDIR/r
  printf 'Note globale : 6/10\nblabla\nNote globale : 7,5 / 10\n' > "$f"; [ "$(score_of "$f")" = 7.5 ]
  printf '**Overall score: 9/10**\n' > "$f"; [ "$(score_of "$f")" = 9 ]
  printf 'Ma note globale : 8/10 je pense\n' > "$f"; [ -z "$(score_of "$f")" ]
  printf 'Note globale : 12/10\n' > "$f"; [ -z "$(score_of "$f")" ]
  [ "$(sparkline 0 5 8 10)" = "▁▄▇█" ]
}

@test "blocs à nonce : extraits seulement avec le bon nonce, retirés du texte" {
  load_lib
  f=$BATS_TEST_TMPDIR/a
  printf 'avant\n<<<QUESTIONS abc\n[1]\nQUESTIONS abc>>>\n<<<QUESTIONS zzz\n[2]\nQUESTIONS zzz>>>\naprès\n' > "$f"
  [ "$(block_extract "$f" QUESTIONS abc)" = "[1]" ]
  [ -z "$(block_extract "$f" QUESTIONS nope)" ]
  [ "$(block_remove "$f" QUESTIONS abc | tr '\n' ' ')" = "avant <<<QUESTIONS zzz [2] QUESTIONS zzz>>> après " ]
}

@test "work_steps : étapes selon les options et la saveur" {
  load_lib
  [ "$(work_steps '{"push":true,"mr":true}' code 0 | tr '\n' ,)" = "code,commit,push,mr," ]
  [ "$(work_steps '{"plan_first":true,"push":true,"mr":true,"converge":true,"chain":["u"],"tests":true}' code 0 | tr '\n' ,)" = "plan,code,commit,push,mr,converge,verify,tests,validated," ]
  [ "$(work_steps '{"push":false,"mr":true}' code 0 | tr '\n' ,)" = "code,commit," ]
  [ "$(work_steps '{"push":true,"mr":true}' local 0 | tr '\n' ,)" = "code," ]
  [ "$(work_steps '{"push":true,"mr":true}' local 1 | tr '\n' ,)" = "code,commit,push,mr," ]
}

@test "forge_resolve et url_host_path : ssh, https, GitHub Enterprise, fichier local" {
  load_lib
  GITLAB_URL=https://gitlab.acme.io; GITHUB_URL=''
  [ "$(forge_resolve git@gitlab.acme.io:fin/api.git)" = "gitlab	fin/api" ]
  [ "$(forge_resolve https://github.com/acme/site.git)" = "github	acme/site" ]
  [ "$(forge_resolve ssh://git@gitlab.acme.io:2222/a/b/c.git)" = "gitlab	a/b/c" ]
  [ "$(forge_resolve https://git.autre.io/x/y.git)" = "none	x/y" ]
  [ "$(forge_resolve file:///tmp/r.git)" = "none	" ]
  [ "$(forge_resolve file:///tmp/r.git gitlab grp/r)" = "gitlab	grp/r" ]
  GITHUB_URL=https://ghe.acme.io
  [ "$(forge_resolve git@ghe.acme.io:org/r.git)" = "github	org/r" ]
  [ "$(_gh_base)" = "https://ghe.acme.io/api/v3" ]
}

@test "Jira : jetons, lignes &&> / &&?, branche, clé, contexte sans les lignes spéciales" {
  load_lib
  i=$(jq -nc '{key: "PROJ-42", summary: "Échéancier à l’été !", url: "u", description: "Texte\n&&api:feature/x<dev et &&web\n&&> Fais ceci\n&&? Scénario A", tech: "&&> Plutôt cela"}')
  [ "$(jira_tokens "$i" | tr '\n' ' ')" = "api:feature/x<dev web " ]
  [ "$(jira_lines "$i" '>')" = "Plutôt cela" ]                 # le #tech l'emporte
  [ "$(jira_lines "$i" '?')" = "Scénario A" ]
  [ "$(jira_branch "$i")" = "feature/PROJ-42-echeancier-a-l-ete" ]
  [ "$(jira_key_in "fix/PROJ-42-truc")" = PROJ-42 ]
  ctx=$(jira_context "$i")
  [[ $ctx == *"PROJ-42 — Échéancier"* ]]; [[ $ctx != *"Fais ceci"* ]]; [[ $ctx != *"Scénario A"* ]]
}

@test "commit : trailers interdits retirés ; redact masque les jetons" {
  load_lib
  COMMIT_TRAILERS_FORBIDDEN='Co-authored-by: Copilot;Generated-by:'
  [ "$(_commit_msg_clean $'feat: x\n\nCo-authored-by: Copilot <a@b>\nGenerated-by: bot\nSigned-off-by: moi')" = $'feat: x\n\nSigned-off-by: moi' ]
  GITLAB_TOKEN=glpat-abcdefghijkl
  [ "$(redact 'url?token=glpat-abcdefghijkl et ghp_XYZ123456')" = 'url?token=*** et ghp_***' ]
}

@test "http_call : code et corps séparés, injoignable = 000" {
  load_lib
  export FAKE_FORGE=$BATS_TEST_TMPDIR/f DEVQ_CURL=$BATS_TEST_DIRNAME/fake-curl
  r=$(http_call GET https://gitlab.test/api/v4/user '' 'PRIVATE-TOKEN: x')
  [ "$(http_code "$r")" = 200 ]; [ "$(http_body "$r" | jq -r .username)" = tester ]
  r=$(http_call GET https://gitlab.test/api/v4/user)
  [ "$(http_code "$r")" = 401 ]; ! http_ok "$r"
  touch "$FAKE_FORGE/down"
  r=$(http_call GET https://gitlab.test/api/v4/user '' 'PRIVATE-TOKEN: x')
  [ "$(http_code "$r")" = 000 ]
}

@test "http_call : le jeton ne passe jamais dans les arguments de curl (visibles par ps), le fichier d'en-têtes est effacé" {
  load_lib
  export FAKE_FORGE=$BATS_TEST_TMPDIR/f TMPDIR=$BATS_TEST_TMPDIR/tmp; mkdir -p "$TMPDIR"
  cat > "$BATS_TEST_TMPDIR/spy" <<'X'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$FAKE_FORGE.args"
for a; do case $a in @*) [ -f "${a#@}" ] && stat -f %Lp "${a#@}" 2>/dev/null > "$FAKE_FORGE.mode" || stat -c %a "${a#@}" > "$FAKE_FORGE.mode" ;; esac; done
exec "$(dirname "$0")/../fake-curl-real" "$@"
X
  mkdir -p "$FAKE_FORGE"; ln -s "$BATS_TEST_DIRNAME/fake-curl" "$BATS_TEST_TMPDIR/fake-curl-real"
  mkdir -p "$BATS_TEST_TMPDIR/bin"; mv "$BATS_TEST_TMPDIR/spy" "$BATS_TEST_TMPDIR/bin/spy"; chmod +x "$BATS_TEST_TMPDIR/bin/spy"
  export DEVQ_CURL=$BATS_TEST_TMPDIR/bin/spy
  r=$(http_call GET https://gitlab.test/api/v4/user '' 'PRIVATE-TOKEN: glpat-secret-123456')
  [ "$(http_code "$r")" = 200 ]                        # l'en-tête est bien arrivé (la forge exige le jeton)
  ! grep -q 'glpat-secret' "$FAKE_FORGE.args"
  [ "$(cat "$FAKE_FORGE.mode")" = 600 ]
  [ -z "$(ls -A "$TMPDIR")" ]                          # rien ne traîne
}

@test "jetons : relevés dans la sortie des agents texte (Codex, Copilot), mis en forme" {
  printf 'Fait.\ntokens used\n12,345\n' > "$TMPD/raw.log"; : > "$TMPD/stderr.log"
  [ "$(text_tokens "$TMPD/raw.log" "$TMPD/stderr.log")" = $'tokens\t{"in":12345,"out":0,"cache":0}\t' ]
  printf 'Usage\n  model-a  12.3k input, 1.2k output, 0 cache read\n  model-b  700 input, 50 output\n' > "$TMPD/stderr.log"
  [ "$(text_tokens "$TMPD/raw.log" "$TMPD/stderr.log")" = $'tokens\t{"in":13000,"out":1250,"cache":0}\t' ]
  printf 'Trois input files, rien à compter.\n' > "$TMPD/raw.log"; : > "$TMPD/stderr.log"
  [ -z "$(text_tokens "$TMPD/raw.log" "$TMPD/stderr.log")" ]
  [ "$(fmt_tokens 850)" = 850 ]; [ "$(fmt_tokens 4249)" = "4,2 k" ]; [ "$(fmt_tokens 2000)" = "2 k" ]
  [ "$(fmt_tokens 37400)" = "37 k" ]; [ "$(fmt_tokens 1300000)" = "1,3 M" ]; [ "$(fmt_tokens x)" = 0 ]
  I18N_LANG=en; [ "$(fmt_tokens 4249)" = "4.2 k" ]
}
