# shellcheck shell=bash
# Identifiants courts et lisibles : S-0042 (session), J-0182 (job).

_id_next_locked() {
  local prefix=$1 file n
  file=$DATA/seq.$prefix
  n=$(cat "$file" 2>/dev/null || echo 0)
  n=$((10#$n + 1))
  printf '%s\n' "$n" > "$file"
  printf '%s-%04d\n' "$prefix" "$n"
}

id_next() { with_lock "seq-$1" _id_next_locked "$1"; }

# sid_resolve ARG — S-0042, 42, s42 ou « . » (dernière session touchée) → S-0042 existant.
sid_resolve() {
  local a=${1:-} id
  [ -n "$a" ] || die "$(t err.need_session)"
  if [ "$a" = . ]; then
    id=$(cat "$DATA/last" 2>/dev/null || true)
    [ -n "$id" ] || id=$(ls "$DATA/sessions" 2>/dev/null | tail -n1 || true)
  else
    a=${a#[Ss]}; a=${a#-}
    [[ $a =~ ^[0-9]+$ ]] || die "$(t err.bad_session "$1")"
    printf -v id 'S-%04d' "$((10#$a))"
  fi
  [ -n "$id" ] && [ -d "$DATA/sessions/$id" ] || die "$(t err.no_session "$1")"
  printf '%s\n' "$id"
}
