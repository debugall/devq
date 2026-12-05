# shellcheck shell=bash
# Charge les couches dans l'ordre : core → ui → store → agents · git · forge · jira → flow → daemon → cmd.

DEVQ_VERSION=0.1.0
DEVQ_FORMAT=1

# bash 5.2 : « & » dans un remplacement ${x//a/b} vaudrait le motif trouvé. Désactivé partout.
shopt -u patsub_replacement 2>/dev/null || true

for _f in "$DEVQ_ROOT"/lib/core/*.sh "$DEVQ_ROOT"/lib/ui/*.sh "$DEVQ_ROOT"/lib/store/*.sh \
          "$DEVQ_ROOT"/lib/agents/*.sh "$DEVQ_ROOT"/lib/git/*.sh "$DEVQ_ROOT"/lib/forge/*.sh "$DEVQ_ROOT"/lib/jira/*.sh "$DEVQ_ROOT"/lib/flow/*.sh "$DEVQ_ROOT"/lib/daemon.sh \
          "$DEVQ_ROOT"/lib/cmd/*.sh; do
  # shellcheck source=/dev/null
  . "$_f"
done
unset _f

devq_main() {
  i18n_load
  term_init
  local cmd=${1:-}
  # Trace de couverture (test/coverage) : commande et arguments, un appel par ligne.
  [ -z "${DEVQ_COVERAGE:-}" ] || printf '%s\n' "$*" >> "$DEVQ_COVERAGE"
  [ $# -eq 0 ] || shift
  case $cmd in
    -h|--help|help) cmd_help "$@" ;;
    -V|--version|version) printf 'devq %s\n' "$DEVQ_VERSION" ;;
    '') ws_require; cmd_dashboard ;;
    init) cmd_init "$@" ;;
    config) cmd_config "$@" ;;
    doctor) cmd_doctor "$@" ;;
    completion) cmd_completion "$@" ;;
    update) cmd_update "$@" ;;
    *)
      ws_require
      case $cmd in
        new) cmd_new "$@" ;;
        code) cmd_code_wizard "$@" ;;
        local) cmd_local_wizard "$@" ;;
        explore) cmd_explore_wizard "$@" ;;
        day) cmd_day "$@" ;;
        continue) cmd_continue "$@" ;;
        rerun) cmd_rerun "$@" ;;
        plan) cmd_plan "$@" ;;
        answer) cmd_answer "$@" ;;
        follow) cmd_follow "$@" ;;
        push) cmd_push "$@" ;;
        mr) cmd_mr "$@" ;;
        converge) cmd_converge "$@" ;;
        verify) cmd_verify "$@" ;;
        review) cmd_review "$@" ;;
        update-base) cmd_update_base "$@" ;;
        reconcile) cmd_reconcile "$@" ;;
        attach) cmd_attach "$@" ;;
        notify-jira) cmd_notify_jira "$@" ;;
        diff) cmd_diff "$@" ;;
        todo) cmd_todo "$@" ;;
        hide) cmd_hide "$@" ;;
        unhide) cmd_unhide "$@" ;;
        prompt-segment) cmd_prompt_segment "$@" ;;
        recur|schedule) cmd_recur "$@" ;;
        gc) cmd_gc "$@" ;;
        verifier) cmd_verifier "$@" ;;
        export) cmd_export "$@" ;;
        to-code) cmd_to_code "$@" ;;
        dup) cmd_dup "$@" ;;
        edit) cmd_edit "$@" ;;
        review-mr) cmd_review_mr "$@" ;;
        hook) cmd_hook "$@" ;;
        share) cmd_share "$@" ;;
        q) cmd_q "$@" ;;
        ls) cmd_ls "$@" ;;
        show) cmd_show "$@" ;;
        logs) cmd_logs "$@" ;;
        ps) cmd_ps "$@" ;;
        watch) cmd_watch "$@" ;;
        stop) cmd_stop "$@" ;;
        run) cmd_run "$@" ;;
        rm) cmd_rm "$@" ;;
        repo) cmd_repo "$@" ;;
        daemon) cmd_daemon "$@" ;;
        __run-job) runner_main "$@" ;;
        *) die "$(t err.unknown_cmd "$cmd")" ;;
      esac ;;
  esac
}
