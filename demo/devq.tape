# Vidéo de présentation de devq — enregistrée avec vhs (https://github.com/charmbracelet/vhs).
# Ne pas lancer directement : demo/record.sh prépare l'espace simulé puis appelle vhs.

Output demo/devq-presentation.mp4

Require bash
Set Shell bash
Set FontSize 16
Set Width 1440
Set Height 860
Set Padding 24
Set Theme "Catppuccin Mocha"
Set TypingSpeed 35ms
Set WaitTimeout 90s
Set WaitPattern /equipe-finance \$ ?$/
Set CursorBlink false

Hide
Type "source /tmp/devq-demo/env.sh && clear"
Enter
Sleep 1s
Show

# ── 0. Titre ────────────────────────────────────────────────────────────────
Hide
Type "chap 'devq' 'L’usine à code IA, en ligne de commande' '100 % bash · état dans des fichiers · réglages dans un .env' 'Claude Code · Copilot · Codex · Gemini — en français et en anglais'"
Enter
Show
Sleep 4s
Type "devq help | head -32"
Sleep 300ms
Enter
Sleep 6s

# ── 1. Dépôts et santé ──────────────────────────────────────────────────────
Hide
Type "chap '1 / 10' 'Déclarer ses dépôts' 'Clonés et gérés par devq — vos dossiers ne sont jamais touchés.'"
Enter
Show
Sleep 2s
Type "devq repo add git@gitlab.test:fin/api-billing.git --default main"
Enter
Wait
Sleep 1s
Type "devq repo ls"
Enter
Wait
Sleep 1s
Type "devq doctor"
Enter
Wait
Sleep 4s

# ── 2. Question libre ───────────────────────────────────────────────────────
Hide
Type "chap '2 / 10' 'Question libre' 'Une question, une réponse imprimée — sans dépôt.'"
Enter
Show
Sleep 2s
Type 'devq q "Différence entre rebase et merge ?"'
Enter
Wait
Sleep 4s

# ── 3. Exploration ──────────────────────────────────────────────────────────
Hide
Type "chap '3 / 10' 'Exploration en lecture seule' 'L’agent lit le code, ne peut rien modifier ; suivi en direct.' '« &&nom » dans la demande désigne un dépôt.'"
Enter
Show
Sleep 2s
Type 'devq new explore -p "Où est calculée la TVA dans &&api-billing ?" --wait'
Enter
Wait
Sleep 1s
Type "devq show . --answer"
Enter
Wait
Sleep 4s
Type 'devq follow . -m "total() est-elle appelée ailleurs ?"'
Enter
Wait
Sleep 3s
Type "devq show . --answer | tail -4"
Enter
Wait
Sleep 3s

# ── 4. Codage, assistant pas à pas ──────────────────────────────────────────
Hide
Type "agent 'code edit src/tax/rates.js export const REDUIT = 0.055;' && chap '4 / 10' 'Codage sur dépôt : l’assistant' 'Tâche → dépôts → branche → options → lancement.' 'Branche, commit, push et merge request : sans quitter le terminal.'"
Enter
Show
Sleep 3s
Type "devq code"
Enter
Sleep 1500ms
Enter
Sleep 800ms
Type "Ajoute le taux de TVA réduit (5,5 %) dans src/tax/rates.js"
Enter
Sleep 400ms
Enter
Sleep 1500ms
Type "api"
Sleep 600ms
Space
Sleep 600ms
Enter
Sleep 1200ms
Type "TVA réduite"
Enter
Sleep 1000ms
Type "feature/tva-reduite"
Enter
Sleep 1000ms
Enter
Sleep 2000ms
Enter
Sleep 2000ms
Enter
Wait
Sleep 2s
Type "devq show ."
Enter
Wait
Sleep 5s
Type "devq diff . | head -20"
Enter
Wait
Sleep 4s

# ── 5. Plan d'abord ─────────────────────────────────────────────────────────
Hide
Type "agent 'approve edit src/invoice.js export const round2 = (x) => Math.round(x * 100) / 100;' && chap '5 / 10' 'Plan d’abord' 'L’agent propose un plan ; vous l’approuvez, le corrigez ou le régénérez.'"
Enter
Show
Sleep 2s
Type 'devq new code -r api-billing -p "Arrondis les totaux au centime" --plan-first --wait'
Enter
Wait
Sleep 2s
Type "devq plan ."
Enter
Sleep 4s
Enter
Sleep 1200ms
Type "Garde l’API publique inchangée"
Enter
Sleep 1s
Type "devq logs . -f --quiet"
Enter
Wait
Sleep 3s

# ── 6. Questions de l'IA ────────────────────────────────────────────────────
Hide
Type "agent 'code ask' 'answer edit src/fraud/timeout.js export const TIMEOUT = 10_000;' && chap '6 / 10' 'Quand l’agent a besoin de vous' 'Il pose ses questions (à choix ou libres) ; la session attend : « à toi ».' '--wait rend un code utilisable en CI : 0 ok · 2 erreur · 3 à toi · 4 arrêtée'"
Enter
Show
Sleep 3s
Type 'devq new code -r api-billing -p "Ajoute un timeout aux appels sortants" --wait; echo "code de sortie : $?"'
Enter
Wait
Sleep 2s
Type "devq todo"
Enter
Wait
Sleep 3s
Type "devq answer ."
Enter
Sleep 2500ms
Down
Sleep 800ms
Enter
Sleep 1200ms
Type "10 secondes"
Enter
Sleep 1s
Type "devq logs . -f --quiet"
Enter
Wait
Sleep 3s

# ── 7. Convergence, chaîne de validation, tests ─────────────────────────────
Hide
Type "agent 'code edit src/tax/rates.js export const REDUIT = 0.055;' 'review score 6' 'fix edit src/invoice.js // taux réduit pour les produits alimentaires' 'review score 9' && chap '7 / 10' 'Depuis un ticket Jira : convergence et validation' 'Review notée en boucle jusqu’à l’objectif · vérificateurs sur la base puis la branche' 'diagnostic en cas de rouge · tests écrits · MR brouillon passée prête à la fin'"
Enter
Show
Sleep 4s
Type 'devq verifier add unit --command ./run-tests.sh --covers api-billing'
Enter
Wait
Sleep 1s
Type "devq new code --jira FIN-42 --converge --verify unit --tests --draft-mr --wait"
Enter
Wait
Sleep 2s
Type "devq show ."
Enter
Wait
Sleep 7s

# ── 8. Lancer ma journée, programmer, récurrences ───────────────────────────
Hide
Type "agent && chap '8 / 10' 'Lancer ma journée · programmer · récurrences' 'Une session par ticket Jira, avec les réglages de la dernière fois.' 'Cette nuit à 2 h, ou tous les jours ouvrés à 7 h 30 sur une branche datée.'"
Enter
Show
Sleep 3s
Type "devq day FIN-43 --save"
Enter
Wait
Sleep 2s
Type 'devq new code -r api-billing -p "Audit des dépendances" --at "demain 2h"'
Enter
Wait
Sleep 2s
Type 'devq new code -r api-billing:ai/deps -p "Mets à jour les dépendances" --every weekdays --at 07:30 --keep 5 --only-if-commits'
Enter
Wait
Sleep 3s
Type "devq recur ls"
Enter
Wait
Sleep 4s

# ── 9. Équipe ───────────────────────────────────────────────────────────────
Hide
Type "agent 'review score 8' && chap '9 / 10' 'En équipe' 'review-mr : la review IA de n’importe quelle MR, publiée en commentaire.' 'hook : « /devq … » en commentaire de MR devient un suivi de la session.'"
Enter
Show
Sleep 3s
Type "devq review-mr api-billing 1 --post --wait | tail -6"
Enter
Wait
Sleep 3s
Type `echo '{"object_attributes":{"note":"/devq renomme REDUIT en TAUX_REDUIT"},"merge_request":{"source_branch":"feature/tva-reduite"}}' | devq hook`
Enter
Wait
Sleep 4s

# ── 10. Tableau de bord ─────────────────────────────────────────────────────
Hide
Type "chap '10 / 10' 'Le tableau de bord' 'Tout ce qui tourne, ce qui vous attend, ce qui est fini — en temps réel.'"
Enter
Show
Sleep 3s
Type "devq"
Enter
Sleep 4s
Down
Sleep 700ms
Down
Sleep 700ms
Enter
Sleep 5s
Escape
Sleep 2s
Type "q"
Sleep 1s

Hide
Type "devq daemon stop >/dev/null; chap 'devq' 'Merci !' 'devq help · devq help new · spec.md' 'Licence MIT'"
Enter
Show
Sleep 5s
