# Flux stream-json de Claude Code → événements normalisés, une ligne par événement :
#   type <TAB> message (chaîne JSON, ≤ 600 car.) <TAB> texte complet (chaîne JSON) ou vide
# Types : session, think, msg, read, edit, bash, tool, result, cost, tokens, error.
# tokens : {"in": entrée, "out": sortie, "cache": relus en cache} (objet JSON sur une ligne).

def lines: if . == null or . == "" then 0 else (split("\n") | length) end;
def short: if length > 600 then .[0:600] + "…" else . end;
def emit($k; $m): [$k, ($m | short | tojson), (if ($m | length) > 600 then ($m | tojson) else "" end)] | join("\t");

(fromjson? // empty) as $e
| if $e.type == "system" and $e.subtype == "init" then
    "session\t\($e.session_id | tojson)\t"
  elif $e.type == "assistant" then
    $e.message.content[]?
    | if .type == "text" and ((.text // "") | length) > 0 then emit("msg"; .text)
      elif .type == "thinking" and ((.thinking // "") | length) > 0 then emit("think"; .thinking)
      elif .type == "tool_use" then
        .input as $i
        | if .name == "Edit" then emit("edit"; "Edit \($i.file_path // "?") (+\($i.new_string | lines) −\($i.old_string | lines))")
          elif .name == "MultiEdit" then emit("edit"; "Edit \($i.file_path // "?") (\($i.edits | length) modifications)")
          elif .name == "Write" then emit("edit"; "Write \($i.file_path // "?") (+\($i.content | lines))")
          elif .name == "Read" then emit("read"; "Read \($i.file_path // "?")")
          elif .name == "Glob" or .name == "Grep" then emit("read"; "\(.name) \($i.pattern // "")\(if $i.path then " " + $i.path else "" end)")
          elif .name == "Bash" then emit("bash"; $i.command // "")
          else emit("tool"; "\(.name) \($i | tostring | .[0:160])")
          end
      else empty end
  elif $e.type == "result" then
    "session\t\($e.session_id | tojson)\t",
    "cost\t\(($e.total_cost_usd // 0) | tojson)\t",
    (($e.usage // {}) as $u
     | "tokens\t\({in: (($u.input_tokens // 0) + ($u.cache_creation_input_tokens // 0)),
                   out: ($u.output_tokens // 0), cache: ($u.cache_read_input_tokens // 0)} | tojson)\t"),
    (if $e.is_error == true or ($e.subtype // "success") != "success"
       then emit("error"; ($e.result // $e.subtype // "error") | tostring)
       else emit("result"; $e.result // "") end)
  else empty end
