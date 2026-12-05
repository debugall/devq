# shellcheck shell=bash
# Messages à l'utilisateur (stderr), erreurs fatales.

say()  { printf '%s\n' "$*" >&2; }
info() { printf '%s%s%s %s\n' "$C_DIM" "$S_INFO" "$C_OFF" "$*" >&2; }
ok()   { printf '%s%s%s %s\n' "$C_OK" "$S_OK" "$C_OFF" "$*" >&2; }
warn() { printf '%s%s %s%s\n' "$C_WARN" "$S_WARN" "$*" "$C_OFF" >&2; }
err()  { printf '%s%s %s%s\n' "$C_ERR" "$S_ERR" "$*" "$C_OFF" >&2; }

# die MESSAGE [CODE] — code 1 = usage / configuration (§ 22).
die() { err "$1"; exit "${2:-1}"; }
