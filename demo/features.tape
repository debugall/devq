# GIF du README : le tableau de bord et ses touches — enregistré avec vhs.
# Ne pas lancer directement : demo/record-gif.sh prépare l'espace simulé puis appelle vhs.

Output demo/devq-features.gif

Require bash
Set Shell bash
Set FontSize 13
Set Width 1280
Set Height 680
Set Padding 16
Set Framerate 12
Set Theme "Catppuccin Mocha"
Set TypingSpeed 30ms
Set WaitTimeout 90s
Set WaitPattern /equipe-finance \$ ?$/
Set CursorBlink false

# Hors champ : une exploration et un codage déjà faits, pour que le tableau de bord ait de quoi montrer.
Hide
Type "source /tmp/devq-gif/env.sh && clear"
Enter
Sleep 1s
Type "devq repo add git@gitlab.test:fin/api-billing.git --default main >/dev/null"
Enter
Wait
Type 'devq new explore -p "Où est calculée la TVA dans &&api-billing ?" --wait >/dev/null'
Enter
Wait
Type "agent 'code edit src/invoice.js export const round2 = (x) => Math.round(x * 100) / 100;'"
Enter
Wait
Type 'devq new code -r api-billing -p "Arrondi des totaux au centime" --wait >/dev/null'
Enter
Wait
Type "agent 'code edit src/tax/rates.js export const REDUIT = 0.055;' 'review score 6' 'fix edit src/invoice.js // taux réduit pour l’alimentaire' 'review score 9' && clear"
Enter
Wait
Show

# 1. Une tâche part en arrière-plan, avec convergence par review notée.
Type 'devq new code -r api-billing -p "Taux de TVA réduit à 5,5 %" --converge'
Sleep 400ms
Enter
Wait
Sleep 1s

# 2. Le tableau de bord : frise des étapes en direct.
Type "devq"
Enter
Sleep 7s

# 3. ↓ la session de codage finie : v = son diff.
Down
Sleep 1.5s
Type "v"
Sleep 4s
Space
Sleep 1s

# 4. ↓ l'exploration : ⏎ = la réponse.
Down
Sleep 1.5s
Enter
Sleep 4s
Space
Sleep 1s

# 5. R = dépôts déclarés et dossiers locaux.
Type "R"
Sleep 4s
Space
Sleep 1s

# 6. D = santé.
Type "D"
Sleep 3.5s
Space

# 7. Retour : la convergence se termine.
Up
Up
Sleep 6s
Type "q"
Sleep 1s
