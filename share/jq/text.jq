# Sortie texte brute d'un agent (copilot, generic) → événements « msg », une ligne non vide à la fois.
def short: if length > 600 then .[0:600] + "…" else . end;
gsub("\u001b\\[[0-9;?]*[A-Za-z]"; "") | select(test("\\S"))
| ["msg", (short | tojson), (if length > 600 then tojson else "" end)] | join("\t")
