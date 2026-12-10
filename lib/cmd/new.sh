# shellcheck shell=bash
# devq new SAVEUR [options] — création non interactive, toutes saveurs (§ 8.1).

_flag01() { [ "${1:-0}" = 1 ] && echo true || echo false; }

# cmd_new SAVEUR [options]
cmd_new() {
  local flavor=${1:-} prompt='' label='' agent='' model='' mode='' save=0 wait=0 json=0 spec m jira='' at='' every='' keep='' only_commits=0
  local resume='' scenario='' commit_msg='' mr_title='' profile=''
  local -a projects=() ctx=() chain=() skills=() attach=()
  local o_plan o_q o_push o_mr o_draft=0 o_conv o_target='' o_max='' o_post=0 o_tests=0 o_restore=0 o_dirty=0 o_njira o_ready=0 o_shared=0
  o_plan=${DEFAULT_PLAN_FIRST:-0}; o_q=${DEFAULT_ALLOW_QUESTIONS:-1}; o_push=${DEFAULT_PUSH:-1}; o_mr=${DEFAULT_CREATE_MR:-1}
  o_conv=${DEFAULT_CONVERGE:-0}; o_njira=${JIRA_NOTIFY_ON_MR:-0}
  [ -n "$flavor" ] || die "$(t err.need_flavor)"
  shift
  case $flavor in explore|ask|code|local) ;; *) die "$(t err.bad_flavor "$flavor")" ;; esac
  while [ $# -gt 0 ]; do
    case $1 in
      -p|--prompt) prompt=${2?}; shift ;;
      -f|--prompt-file)
        if [ "${2?}" = - ]; then prompt=$(cat); else [ -f "$2" ] || die "$(t err.no_file "$2")"; prompt=$(cat "$2"); fi
        shift ;;
      -r|--repo) projects+=("repo:${2?}"); shift ;;
      -d|--dir) projects+=("dir:${2?}"); shift ;;
      --context-repo) ctx+=("${2?}"); shift ;;
      -l|--label) label=${2?}; shift ;;
      --jira) jira=${2?}; shift ;;
      --plan-first) o_plan=1 ;; --no-plan-first) o_plan=0 ;;
      --questions) o_q=1 ;; --no-questions) o_q=0 ;;
      --push) o_push=1 ;; --no-push) o_push=0 ;;
      --mr) o_mr=1 ;; --no-mr) o_mr=0 ;;
      --draft-mr) o_draft=1; o_mr=1 ;;
      --converge) o_conv=1 ;; --no-converge) o_conv=0 ;;
      --target) o_target=${2?}; shift ;;
      --max-passes) o_max=${2?}; shift ;;
      --post-review) o_post=1 ;;
      --ready-on-converge) o_ready=1 ;;
      --shared-agent) o_shared=1 ;; --no-shared-agent) o_shared=0 ;;
      --verify) chain+=("${2?}"); shift ;;
      --tests) o_tests=1 ;;
      --scenario) if [ -f "${2?}" ]; then scenario=$(cat "$2"); else scenario=$2; fi; shift ;;
      --commit-message) commit_msg=${2?}; shift ;;
      --mr-title) mr_title=${2?}; shift ;;
      --restore-branch) o_restore=1 ;;
      --dirty-ok) o_dirty=1 ;;
      --notify-jira) o_njira=1 ;;
      --agent) agent=${2?}; shift ;;
      --model) model=${2?}; shift ;;
      --mode) mode=${2?}; shift ;;
      --profile) profile=${2?}; shift ;;
      --skill) skills+=("${2?}"); shift ;;
      --attach) [ -f "${2?}" ] || die "$(t err.no_file "$2")"; attach+=("$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"); shift ;;
      --resume-agent-session) resume=${2?}; shift ;;
      --at) at=${2?}; shift ;;
      --every) every=${2?}; shift ;;
      --keep) keep=${2?}; shift ;;
      --only-if-commits) only_commits=1 ;;
      --save) save=1 ;;
      --wait) wait=1 ;;
      --json) json=1 ;;
      -y|--yes) ;;
      -h|--help) cmd_help new; return 0 ;;
      *) die "$(t err.bad_option "$1")" ;;
    esac
    shift
  done
  [ -z "$agent" ] || agent_known "$agent" || die "$(t err.unknown_agent "$agent")"
  [ -z "$mode" ] || [[ $mode == safe || $mode == yolo ]] || die "$(t err.bad_value --mode "$mode")"
  [ -z "$o_target" ] || [[ $o_target =~ ^[0-9]+([.][0-9])?$ ]] || die "$(t err.bad_value --target "$o_target")"
  [ -z "$o_max" ] || [[ $o_max =~ ^[1-9]$ ]] || die "$(t err.bad_value --max-passes "$o_max")"
  [ -z "$keep" ] || [[ $keep =~ ^[0-9]+$ ]] || die "$(t err.bad_value --keep "$keep")"
  if [ -n "$profile" ]; then _apply_profile "$profile"; fi
  local v; for v in ${chain[@]+"${chain[@]}"}; do verifier_exists "$v" || die "$(t err.unknown_verifier "$v")"; done
  if [ "${#chain[@]}" -gt 0 ] && [ "$flavor" != code ]; then die "$(t err.chain_code_only)"; fi

  # Ticket Jira : contexte, jetons, demande (&&>), scénario (&&?), branche proposée.
  local issue='' jctx='' jtok=() jbranch=''
  if [ -n "$jira" ]; then
    if issue=$(jira_issue "$jira" 2>"$DATA/.jira-err"); then
      jctx=$(jira_context "$issue")
      mapfile -t jtok < <(jira_tokens "$issue")
      jbranch=$(jira_branch "$issue")
      if [ -z "$prompt" ]; then prompt=$(jira_lines "$issue" '>'); fi
      [ -n "$prompt" ] || prompt=$(jq -r '.summary' <<<"$issue")
      [ -n "$scenario" ] || scenario=$(jira_lines "$issue" '?')
      [ -n "$label" ] || label=$(jq -r '.key + " " + .summary' <<<"$issue" | cut -c1-60)
      if [ "${#projects[@]}" = 0 ]; then for v in ${jtok[@]+"${jtok[@]}"}; do projects+=("repo:$v"); done; fi
    else
      warn "$(t warn.jira_unreachable "$jira" "$(head -n1 "$DATA/.jira-err")")"
      issue=''
    fi
    rm -f "$DATA/.jira-err"
  fi
  [ -n "$prompt" ] || die "$(t err.need_prompt)"

  # Jetons &&dépôt[:branche][<départ] dans la demande.
  if [ "$flavor" = explore ] || [ "$flavor" = code ]; then
    local re='(^|[[:space:]])&&([A-Za-z0-9._*-]+)(:([^[:space:]<]+))?(<([^[:space:]]+))?([[:space:]]|$)'
    while [[ $prompt =~ $re ]]; do
      m=${BASH_REMATCH[0]}
      projects+=("repo:${BASH_REMATCH[2]}${BASH_REMATCH[4]:+:${BASH_REMATCH[4]}}${BASH_REMATCH[6]:+<${BASH_REMATCH[6]}}")
      prompt=${prompt/"$m"/"${BASH_REMATCH[1]}"}
    done
  fi

  local pj='[]' star_b='' star_base='' name branch base path
  for spec in ${projects[@]+"${projects[@]}"}; do
    case $spec in
      repo:\**)
        spec=${spec#repo:\*}; spec=${spec#:}
        star_base=''; [[ $spec != *'<'* ]] || { star_base=${spec#*<}; spec=${spec%%<*}; }
        star_b=$spec ;;
      repo:*)
        spec=${spec#repo:}; base=''
        [[ $spec != *'<'* ]] || { base=${spec#*<}; spec=${spec%%<*}; }
        name=${spec%%:*}; branch=''
        [ "$spec" = "$name" ] || branch=${spec#*:}
        name=$(resolve_repo "$name")
        if jq -e --arg n "$name" 'any(.[]; .name == $n)' <<<"$pj" >/dev/null; then continue; fi
        pj=$(jq -c --arg n "$name" --arg b "$branch" --arg base "$base" '. + [{name: $n, kind: "repo", branch: $b, base: $base}]' <<<"$pj") ;;
      dir:*)
        spec=${spec#dir:}; base=''; branch=''
        [[ $spec != *'<'* ]] || { base=${spec#*<}; spec=${spec%%<*}; }
        path=$spec
        if [[ ! -d $path && $spec == *:* ]]; then path=${spec%:*}; branch=${spec##*:}; fi
        path=${path/#\~\//$HOME/}
        [[ $path == /* ]] || path=$PWD/$path
        [ -d "$path" ] || die "$(t err.no_dir "$path")"
        path=$(cd "$path" && pwd)
        [ "$flavor" != local ] || [ -z "$branch$base" ] || git -C "$path" rev-parse --git-dir >/dev/null 2>&1 || die "$(t err.not_git "$path")"
        name=$(basename "$path")
        while jq -e --arg n "$name" 'any(.[]; .name == $n)' <<<"$pj" >/dev/null; do name="$name-"; done
        pj=$(jq -c --arg n "$name" --arg p "$path" --arg b "$branch" --arg base "$base" '. + [{name: $n, kind: "dir", path: $p, branch: $b, base: $base}]' <<<"$pj") ;;
    esac
  done
  # &&*:branche<départ, puis branche du ticket, pour les projets qui n'en ont pas.
  pj=$(jq -c --arg b "$star_b" --arg base "$star_base" --arg jb "$jbranch" --arg f "$flavor" \
    'map(if .kind == "repo" or $f == "local" then
           (if (.branch // "") == "" then .branch = (if $b != "" then $b elif $f == "code" then $jb else "" end) else . end)
           | (if (.base // "") == "" and $base != "" then .base = $base else . end)
         else . end)' <<<"$pj")

  case $flavor in
    explore) [ "$(jq length <<<"$pj")" != 0 ] || die "$(t err.need_project)" ;;
    ask) [ "$(jq length <<<"$pj")" = 0 ] || die "$(t err.ask_no_project)" ;;
    code)
      [ "$(jq length <<<"$pj")" != 0 ] || die "$(t err.need_repo)"
      jq -e 'all(.[]; .kind == "repo")' <<<"$pj" >/dev/null || die "$(t err.code_repos_only)" ;;
    local)
      [ "$(jq length <<<"$pj")" != 0 ] || die "$(t err.need_dir)"
      jq -e 'all(.[]; .kind == "dir")' <<<"$pj" >/dev/null || die "$(t err.local_dirs_only)" ;;
  esac
  local c cj='[]'
  for c in ${ctx[@]+"${ctx[@]}"}; do cj=$(jq -c --arg c "$(resolve_repo "$c")" '. + [$c]' <<<"$cj"); done
  [ "${#chain[@]}" = 0 ] || o_push=1

  local opts def sid sched='null'
  opts=$(jq -n --argjson plan "$(_flag01 "$o_plan")" --argjson q "$(_flag01 "$o_q")" --argjson push "$(_flag01 "$o_push")" \
    --argjson mr "$(_flag01 "$o_mr")" --argjson draft "$(_flag01 "$o_draft")" --argjson conv "$(_flag01 "$o_conv")" \
    --arg target "$o_target" --arg max "$o_max" --argjson post "$(_flag01 "$o_post")" --argjson tests "$(_flag01 "$o_tests")" \
    --argjson restore "$(_flag01 "$o_restore")" --argjson dirty "$(_flag01 "$o_dirty")" --argjson nj "$(_flag01 "$o_njira")" \
    --argjson ready "$(_flag01 "$o_ready")" --argjson shared "$(_flag01 "$o_shared")" --arg cm "$commit_msg" --arg mt "$mr_title" \
    --argjson chain "$(printf '%s\n' ${chain[@]+"${chain[@]}"} | jq -R 'select(. != "")' | jq -sc .)" \
    '{plan_first: $plan, questions: $q, push: $push, mr: $mr, draft_mr: $draft, converge: $conv,
      target: (if $target == "" then null else ($target | tonumber) end), max_passes: (if $max == "" then null else ($max | tonumber) end),
      post_review: $post, ready_on_converge: $ready, chain: $chain, tests: $tests, restore_branch: $restore, dirty_ok: $dirty,
      notify_jira: $nj, commit_message: $cm, mr_title: $mt}
     + (if $shared then {shared_agent: true} else {} end)
     | with_entries(select(.value != null and .value != ""))')
  if [ -n "$at" ] && [ -z "$every" ]; then
    local e; e=$(when_parse "$at") || die "$(t err.bad_when "$at")"
    [ "$e" -gt "$(now_epoch)" ] || die "$(t err.when_past "$at")"
    sched=$(jq -nc --argjson e "$e" '{at: $e}')
  fi
  def=$(jq -n --arg f "$flavor" --arg p "$prompt" --arg l "$label" --arg a "$agent" --arg m "$model" --argjson pj "$pj" \
    --argjson env "$(env_overrides_json)" --argjson opts "$opts" --argjson ctx "$cj" --arg mode "$mode" --arg resume "$resume" \
    --arg scen "$scenario" --arg jctx "$jctx" --argjson issue "${issue:-null}" --argjson sched "$sched" \
    --argjson skills "$(printf '%s\n' ${skills[@]+"${skills[@]}"} | jq -R 'select(. != "")' | jq -sc .)" \
    --argjson attach "$(printf '%s\n' ${attach[@]+"${attach[@]}"} | jq -R 'select(. != "")' | jq -sc .)" \
    '{flavor: $f, prompt: $p, label: $l, agent: $a, model: $m, projects: $pj, env: $env, options: $opts,
      context_repos: $ctx, scenario: $scen, skills: $skills, attachments: $attach}
     + (if $mode != "" then {env: ($env + {AGENT_MODE: $mode})} else {} end)
     + (if $resume != "" then {resume_agent_session: $resume} else {} end)
     + (if $issue then {jira: ($issue | {key, summary, url, status}), jira_context: $jctx} else {} end)
     + (if $sched then {schedule: $sched} else {} end)')

  # Récurrence : un modèle, les sessions viennent du démon à chaque échéance.
  if [ -n "$every" ]; then
    local rid
    rid=$(recur_create "$def" "$every" "${at:-}" "$keep" "$only_commits") || return 1
    if [ "$json" = 1 ]; then jq -n --arg id "$rid" --argjson n "$(recur_get "$rid" .next)" '{recurrence: $id, next: $n}'
    else ok "$(t msg.recur_created "$rid" "$(fmt_epoch "$(recur_get "$rid" .next)")")"; recur_preview "$rid"; fi
    return 0
  fi

  sid=$(session_create "$def")
  printf '%s\n' "$sid" > "$DATA/last"
  [ -z "$jira" ] || [ -n "$issue" ] || events_add "$sid" error "$(t warn.jira_unreachable "$jira" '')"
  if [ "$sched" != null ]; then
    state_set "$sid" '.status = "scheduled" | .scheduled = $e' --argjson e "$(jq .at <<<"$sched")"
    daemon_ensure
    if [ "$json" = 1 ]; then jq -n --arg id "$sid" '{id: $id, scheduled: true}'; else ok "$(t msg.scheduled "$sid" "$(fmt_epoch "$(jq .at <<<"$sched")")")"; fi
    return 0
  fi
  [ "$save" = 1 ] || session_launch "$sid"

  if [ "$json" = 1 ] && [ "$wait" = 0 ]; then
    jq -n --arg id "$sid" '{id: $id}'
  elif [ "$wait" = 0 ]; then
    if [ "$save" = 1 ]; then ok "$(t msg.saved "$sid")"; else ok "$(t msg.launched "$sid")"; fi
    say "  $(t msg.follow_hint "$sid" "$sid")"
  fi
  if [ "$wait" = 1 ] && [ "$save" = 0 ]; then
    cmd_logs "$sid" -f
    session_exit_code "$sid"
    return $?
  fi
}

# Profil d'agent : devq.d/profiles/NOM.conf (AGENT, AGENT_MODEL, AGENT_MODE, AGENT_EXTRA_ARGS) — exporté
# pour que la session le fige.
_apply_profile() {
  local f k v
  f=$WS/devq.d/profiles/$1.conf
  [ -f "$f" ] || die "$(t err.no_profile "$1")"
  while IFS='=' read -r k v; do
    k=${k//[[:space:]]/}; v=${v#"${v%%[![:space:]]*}"}; v=${v%\"}; v=${v#\"}
    case $k in AGENT|AGENT_MODEL|AGENT_MODE|AGENT_EXTRA_ARGS|AGENT_BIN) export "$k=$v" ;; esac
  done < <(grep -vE '^[[:space:]]*(#|$)' "$f")
}
