#!/usr/bin/env python3
"""Vidéo de présentation v2, commentée en français : demo/devq-presentation-v2.mp4.

Chaque chapitre est enregistré par vhs dans son propre terminal. La voix off est générée par
`say` (voix française de macOS), une phrase par étape. Le shell enregistré note l'heure de chaque
commande (PS0), ce qui permet de poser chaque phrase au moment où sa commande est tapée. Les
pauses de la bande vhs sont calculées d'après la durée de la voix, et la dernière image est
prolongée si la voix déborde.

Prérequis : macOS (say, voix « Thomas »), vhs, ttyd, ffmpeg.  Usage : make demo-v2
"""
import json
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEMO = "/tmp/devq-demo"            # hors du dossier personnel : le chemin s'affiche à l'écran
WORK = "/tmp/devq-demo-v2"
OUT = os.path.join(ROOT, "demo", "devq-presentation-v2.mp4")
VOICE = os.environ.get("DEVQ_DEMO_VOICE", "Thomas")
RATE = os.environ.get("DEVQ_DEMO_RATE", "178")
TYPING = 0.035                      # Set TypingSpeed 35ms
GAP = 0.35                          # silence minimal entre deux phrases

HEADER = """Require bash
Set Shell bash
Set FontSize 16
Set Width 1440
Set Height 860
Set Padding 24
Set Theme "Catppuccin Mocha"
Set TypingSpeed 35ms
Set WaitTimeout 90s
Set WaitPattern /equipe-finance \\$ ?$/
Set CursorBlink false
Set Framerate 25
"""


def T(s):
    """Ligne vhs « Type » avec les guillemets qui conviennent."""
    if '"' not in s:
        return f'Type "{s}"'
    if "'" not in s:
        return f"Type '{s}'"
    assert "`" not in s, s
    return f"Type `{s}`"


def cmd(text, say, hold=1.5):
    """Étape simple : une commande, attendre l'invite, laisser lire."""
    return {"segs": [(say, [T(text), "Enter", "Wait"])], "hold": hold}


def inter(text, segs, hold=1.5):
    """Étape interactive : une commande puis des touches ; segs = [(phrase, lignes vhs)…]."""
    first_say, first_lines = segs[0]
    return {"segs": [(first_say, [T(text), "Enter"] + first_lines)] + segs[1:], "hold": hold}


# ── Le scénario : (avant, carton, phrase du carton, étapes) ────────────────────────────────
CH = [
    dict(name="00-titre", pre="",
         card=["devq", "L’usine à code IA, en ligne de commande",
               "100 % bash · état dans des fichiers · réglages dans un .env",
               "Claude Code · Copilot · Codex · Gemini — en français et en anglais"],
         say="Voici Dév-kiou : l'usine à code I.A., directement dans votre terminal. "
             "Tout est écrit en bash ; l'état tient dans de simples fichiers, et les réglages dans un fichier point env. "
             "Il pilote Claude Code, Copilot, Codex ou Gemini, en français comme en anglais.",
         beats=[cmd("devq help | head -32",
                    "L'aide résume tout : les sessions, les assistants, la programmation, et le travail en équipe. "
                    "Voyons maintenant chaque fonction, une par une.", hold=2.5)]),
    dict(name="01-depots", pre="",
         card=["1 / 10", "Déclarer ses dépôts", "Clonés et gérés par devq — vos dossiers ne sont jamais touchés."],
         say="Premier chapitre : déclarer ses dépôts. Dév-kiou les clone et les gère lui-même ; "
             "vos propres dossiers de travail ne sont jamais touchés.",
         beats=[cmd("devq repo add git@gitlab.test:fin/api-billing.git --default main --group finance",
                    "On ajoute le dépôt A.P.I. billing, avec main comme branche par défaut, dans le groupe finance."),
                cmd("devq repo ls | head -12",
                    "L'équipe en déclare ici une trentaine, rangés par groupe. Nous verrons qu'on les retrouve en quelques lettres."),
                cmd("devq doctor",
                    "Et doctor vérifie l'installation : les outils, l'agent, l'accès à la forge et à Djira. "
                    "Pour cette démonstration, l'agent et les serveurs sont simulés.", hold=3)]),
    dict(name="02-question", pre="",
         card=["2 / 10", "Question libre", "Une question, une réponse imprimée — sans dépôt."],
         say="Chapitre deux : la question libre. Une question, une réponse, sans dépôt ni session à gérer.",
         beats=[cmd('devq q "Différence entre rebase et merge ?"',
                    "On demande simplement la différence entre rebase et merge ; "
                    "la réponse s'imprime directement dans le terminal.", hold=3)]),
    dict(name="03-exploration", pre="",
         card=["3 / 10", "Exploration en lecture seule", "L’agent lit le code, ne peut rien modifier ; suivi en direct.",
               "« &&nom » dans la demande désigne un dépôt."],
         say="Chapitre trois : l'exploration. L'agent lit le code, en lecture seule : il ne peut rien modifier.",
         beats=[cmd('devq new explore -p "Où est calculée la TVA dans &&api-billing ?" --wait',
                    "On pose une question sur le code. Le double et commercial devant A.P.I. billing désigne le dépôt à explorer. "
                    "Avec l'option ouète, on suit l'agent en direct : les fichiers qu'il lit, les commandes qu'il lance."),
                cmd("devq show . --answer",
                    "show réaffiche la réponse complète. Le point désigne toujours la dernière session.", hold=3),
                cmd('devq follow . -m "total() est-elle appelée ailleurs ?"',
                    "follow pose une question de suivi dans la même session : l'agent garde tout le contexte."),
                cmd("devq show . --answer | tail -4", "Et voici la réponse au suivi.", hold=2.5)]),
    dict(name="04-codage", pre="agent 'code edit src/tax/rates.js export const REDUIT = 0.055;'",
         card=["4 / 10", "Codage sur dépôt : l’assistant", "Tâche → dépôts → branche → options → lancement.",
               "Branche, commit, push et merge request : sans quitter le terminal."],
         say="Chapitre quatre : coder sur un dépôt, avec l'assistant pas à pas.",
         beats=[inter("devq code", [
             ("L'assistant propose d'abord de partir d'un ticket Djira. Ici, on s'en passe.", ["Sleep 1500ms"]),
             ("On décrit la tâche en une phrase.",
              ["Enter", "Sleep 800ms", T("Ajoute le taux de TVA réduit (5,5 %) dans src/tax/rates.js"), "Enter",
               "Sleep 400ms", "Enter", "Sleep 1500ms"]),
             ("Trente dépôts : on cherche. Quelques lettres suffisent, même approximatives : "
              "a, p, i, b, i, l retrouve A.P.I. billing. Le compteur indique ce qui est coché et affiché ; la barre d'espace coche.",
              ["Sleep 1500ms", T("apibil"), "Sleep 1500ms", "Space", "Sleep 1200ms", "Enter", "Sleep 1200ms"]),
             ("Un titre court, puis le nom de la branche à créer.",
              [T("TVA réduite"), "Enter", "Sleep 1000ms", T("feature/tva-reduite"), "Enter", "Sleep 1000ms"]),
             ("La branche de départ : main, proposée par défaut.", ["Enter", "Sleep 2000ms"]),
             ("Les options : pousser la branche, créer la merge request, et d'autres encore.", ["Enter", "Sleep 2000ms"]),
             ("Le récapitulatif affiche même la commande équivalente. On lance, et on suit l'agent en direct. "
              "À la fin, Dév-kiou commite, pousse la branche et ouvre la merge request.", ["Enter", "Wait"]),
         ]),
             cmd("devq show .",
                 "show résume la session : les étapes, le commit, la branche poussée, et le lien de la merge request.", hold=3),
             cmd("devq diff . | head -20", "Et diff montre exactement ce que l'agent a changé.", hold=3)]),
    dict(name="05-plan", pre="agent 'approve edit src/invoice.js export const round2 = (x) => Math.round(x * 100) / 100;'",
         card=["5 / 10", "Plan d’abord", "L’agent propose un plan ; vous l’approuvez, le corrigez ou le régénérez."],
         say="Chapitre cinq : le plan d'abord. Avant d'écrire la moindre ligne, l'agent propose un plan.",
         beats=[cmd('devq new code -r api-billing -p "Arrondis les totaux au centime" --plan-first --wait',
                    "On demande d'arrondir les totaux au centime, avec l'option plan first. "
                    "La session s'arrête dès que le plan est prêt."),
                inter("devq plan .", [
                    ("La commande plan l'affiche. On peut l'approuver, le corriger dans son éditeur, ou le régénérer avec ses retours.",
                     ["Sleep 4s"]),
                    ("On l'approuve, avec une remarque facultative :", ["Enter", "Sleep 1200ms"]),
                    ("garder l'A.P.I. publique inchangée.", [T("Garde l’API publique inchangée"), "Enter", "Sleep 1s"]),
                ]),
                cmd("devq logs . -f --quiet", "Le codage démarre aussitôt, en suivant le plan validé.", hold=2.5)]),
    dict(name="06-questions", pre="agent 'code ask' 'answer edit src/fraud/timeout.js export const TIMEOUT = 10_000;'",
         card=["6 / 10", "Quand l’agent a besoin de vous",
               "Il pose ses questions (à choix ou libres) ; la session attend : « à toi ».",
               "--wait rend un code utilisable en CI : 0 ok · 2 erreur · 3 à toi · 4 arrêtée"],
         say="Chapitre six : quand l'agent a besoin de vous. S'il lui manque une information, "
             "il pose ses questions, et la session attend votre réponse.",
         beats=[cmd('devq new code -r api-billing -p "Ajoute un timeout aux appels sortants" --wait; echo "code de sortie : $?"',
                    "Cette fois, l'agent a des questions. La commande rend le code de sortie trois, qui signifie : à toi. "
                    "Zéro veut dire terminé, deux, erreur, et quatre, arrêtée : pratique dans un script ou en intégration continue."),
                cmd("devq todo", "todo liste tout ce qui vous attend."),
                inter("devq answer .", [
                    ("answer affiche les questions de l'agent.", ["Sleep 2500ms"]),
                    ("Pour une question à choix, on sélectionne une option.", ["Down", "Sleep 800ms", "Enter", "Sleep 1200ms"]),
                    ("Pour une question libre, on tape sa réponse.", [T("10 secondes"), "Enter", "Sleep 1s"]),
                ]),
                cmd("devq logs . -f --quiet", "L'agent repart avec vos réponses, et termine le travail.", hold=2.5)]),
    dict(name="07-jira", pre="agent 'code edit src/tax/rates.js export const REDUIT = 0.055;' 'review score 6' "
                             "'fix edit src/invoice.js // taux réduit pour les produits alimentaires' 'review score 9'",
         card=["7 / 10", "Depuis un ticket Jira : convergence et validation",
               "Review notée en boucle jusqu’à l’objectif · vérificateurs sur la base puis la branche",
               "diagnostic en cas de rouge · tests écrits · MR brouillon passée prête à la fin"],
         say="Chapitre sept : partir d'un ticket Djira, avec la convergence et la chaîne de validation.",
         beats=[cmd("devq verifier add unit --command ./run-tests.sh --covers api-billing",
                    "On déclare d'abord un vérificateur : ici, le script de tests du dépôt A.P.I. billing."),
                cmd("devq new code --jira FIN-42 --converge --verify unit --tests --draft-mr --wait",
                    "Puis on lance une session depuis le ticket FIN 42. L'agent code ; puis une revue, notée sur dix, "
                    "tourne en boucle : tant que la note n'atteint pas l'objectif, l'agent corrige. "
                    "Les vérificateurs passent ensuite sur la base, puis sur la branche ; en cas d'échec, un diagnostic est lancé. "
                    "L'agent écrit aussi les tests, et la merge request, ouverte en brouillon, passe prête à la fin."),
                cmd("devq show .",
                    "Le résumé montre la progression de la note, de six à neuf, et le résultat de chaque vérification.", hold=4)]),
    dict(name="08-journee", pre="agent",
         card=["8 / 10", "Lancer ma journée · programmer · récurrences",
               "Une session par ticket Jira, avec les réglages de la dernière fois.",
               "Cette nuit à 2 h, ou tous les jours ouvrés à 7 h 30 sur une branche datée."],
         say="Chapitre huit : lancer sa journée, programmer, et répéter.",
         beats=[cmd("devq day FIN-43 --save",
                    "day crée une session par ticket Djira, avec les réglages de la dernière fois ; l'option save les mémorise."),
                cmd('devq new code -r api-billing -p "Audit des dépendances" --at "demain 2h"',
                    "L'option at programme une session : ici, cette nuit à deux heures."),
                cmd('devq new code -r api-billing:ai/deps -p "Mets à jour les dépendances" --every weekdays --at 07:30 --keep 5 --only-if-commits',
                    "Et every la répète : tous les jours ouvrés à sept heures trente, sur une branche datée, "
                    "en gardant les cinq dernières, et seulement s'il y a eu de nouveaux commits."),
                cmd("devq recur ls", "recur, l s, liste les récurrences et leur prochaine exécution.", hold=3)]),
    dict(name="09-equipe", pre="agent 'review score 8'",
         card=["9 / 10", "En équipe", "review-mr : la review IA de n’importe quelle MR, publiée en commentaire.",
               "hook : « /devq … » en commentaire de MR devient un suivi de la session."],
         say="Chapitre neuf : le travail en équipe.",
         beats=[cmd("devq review-mr api-billing 1 --post --wait | tail -6",
                    "review M R fait relire par l'I.A. n'importe quelle merge request ouverte, et publie la revue en commentaire."),
                cmd('echo \'{"object_attributes":{"note":"/devq renomme REDUIT en TAUX_REDUIT"},"merge_request":{"source_branch":"feature/tva-reduite"}}\' | devq hook',
                    "Et hook reçoit les webhooks de la forge : un commentaire qui commence par slash Dév-kiou, "
                    "posé sur la merge request, devient une consigne de suivi pour la session qui travaille sur cette branche.",
                    hold=3)]),
    dict(name="10-tableau",
         pre="agent 'code ask' && devq new code -r api-billing -p 'Mets en cache les taux de TVA' -l 'Cache des taux' >/dev/null && sleep 5 "
             "&& agent 'code edit src/tax/rates.js export const REDUIT = 0.055;' 'review score 5' 'fix edit src/invoice.js // arrondi' "
             "'review score 7' 'fix edit src/invoice.js // cas limites' 'review score 9' 'answer edit src/tax/cache.js export const cache = new Map();' "
             "&& devq new code -r api-billing -p 'Ajoute les remises par volume' -l 'Remises par volume' --converge >/dev/null && sleep 1",
         card=["10 / 10", "Le tableau de bord", "Tout ce qui tourne, ce qui vous attend, ce qui est fini — en temps réel."],
         say="Chapitre dix : le tableau de bord, le cœur de Dév-kiou.",
         beats=[inter("devq", [
             ("Lancé sans argument, Dév-kiou ouvre le tableau de bord. La première ligne dit, en clair, si tout va bien. "
              "Ici, une session attend ma réponse, et une autre travaille : le sablier tourne, le chrono avance, "
              "et on voit en direct ce que fait l'agent.", ["Sleep 3s"]),
             ("En bas, seulement les gestes utiles pour la session choisie. Ici : a, pour répondre.", ["Sleep 500ms"]),
             ("On répond sans quitter le tableau de bord.",
              [T("a"), "Sleep 2500ms", "Down", "Sleep 800ms", "Enter", "Sleep 1200ms", T("10 secondes"), "Enter",
               "Sleep 1500ms", "Space", "Sleep 1s"]),
             ("Et tout repart : deux sessions travaillent pour moi, rien à faire de mon côté. "
              "Quand une session se termine, elle descend dans les sessions terminées, avec un petit éclat : à l'instant.",
              ["Sleep 6s"]),
             ("Les flèches choisissent une session ; Entrée ouvre sa carte détaillée.",
              ["Down", "Sleep 700ms", "Enter", "Sleep 4s"]),
             ("Une touche ramène au tableau, et q quitte.", ["Escape", "Sleep 2s", T("q"), "Wait"]),
         ], hold=1)]),
    dict(name="11-fin", pre="devq daemon stop >/dev/null",
         card=["devq", "Merci !", "devq help · devq help new · spec.md", "Licence MIT"],
         say="Merci ! Pour aller plus loin : Dév-kiou help, et la spécification complète dans le dépôt.",
         beats=[]),
]


def run(*a, **kw):
    return subprocess.run(a, check=True, **kw)


def duration(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path],
                         check=True, capture_output=True, text=True).stdout
    return float(out.strip())


def tts(text, path):
    run("say", "-v", VOICE, "-r", RATE, "-o", path, text)
    return duration(path)


def known_time(lines):
    """Durée connue d'une suite de lignes vhs (frappe et pauses ; Wait compte pour zéro)."""
    s = 0.0
    for ln in lines:
        if ln.startswith("Sleep "):
            v = ln[6:]
            s += float(v[:-2]) / 1000 if v.endswith("ms") else float(v[:-1])
        elif ln.startswith("Type "):
            s += len(ln[6:-1]) * TYPING
    return s


def sh_quote(s):
    return "'" + s.replace("'", "'\\''") + "'"


def build_chapter(i, ch):
    d = os.path.join(WORK, ch["name"])
    os.makedirs(d, exist_ok=True)
    marks = os.path.join(d, "marks")
    if os.path.exists(marks):
        os.remove(marks)
    plan = []                                    # (fichier audio, ancre, décalage dans l'étape)
    lines = []
    # Carton : la phrase d'ouverture se dit pendant qu'il s'affiche.
    a = os.path.join(d, "card.aiff")
    dur = tts(ch["say"], a)
    plan.append((a, None, 0.4, dur))
    lines.append(f"Sleep {dur + 0.9:.2f}s")
    for b, beat in enumerate(ch["beats"]):
        off = 0.0
        segs = beat["segs"]
        for s, (say, seg_lines) in enumerate(segs):
            assert s == len(segs) - 1 or "Wait" not in seg_lines, "Wait seulement en fin d'étape"
            a = os.path.join(d, f"b{b:02d}s{s}.aiff")
            dur = tts(say, a)
            plan.append((a, b, off, dur))
            k = known_time(seg_lines)
            last = s == len(segs) - 1
            pad = max(beat["hold"] if last else 0.0, dur + GAP - k)
            lines += seg_lines + [f"Sleep {pad:.2f}s"]
            off += k + pad
    card = " ".join(sh_quote(x) for x in ch["card"])
    # La préparation (agent scripté, sessions de fond) se fait hors champ, avant les repères de temps.
    pre = (ch["pre"] + " ; ") if ch["pre"] else ""
    setup = (f'source {DEMO}/env.sh ; {pre}export DEVQ_MARKS={marks} && '
             f'PS0=\'$(echo "$EPOCHREALTIME" >> "$DEVQ_MARKS")\' && clear')
    tape = HEADER + f"Output \"{d}/clip.mp4\"\n\nHide\n{T(setup)}\nEnter\nWait\nSleep 300ms\n{T('chap ' + card)}\nEnter\nShow\n"
    # Repère de fin, hors champ : donne la durée réelle du chapitre.
    lines += ["Hide", T("true"), "Enter", "Sleep 300ms"]
    tape += "\n".join(lines) + "\n"
    with open(os.path.join(d, "chapter.tape"), "w") as f:
        f.write(tape)
    print(f"▶ {ch['name']}", flush=True)
    run("vhs", os.path.join(d, "chapter.tape"), stdout=subprocess.DEVNULL, cwd=ROOT)
    with open(marks) as f:
        m = [float(x) for x in f.read().split()]
    assert len(m) == 2 + len(ch["beats"]), f"{ch['name']} : {len(m)} repères pour {len(ch['beats'])} étapes"
    # Placement : chaque étape commence quand sa commande se tape (repère PS0 moins la frappe).
    placed, end = [], 0.0
    for a, b, off, dur in plan:
        if b is None:
            t = off
        else:
            first = ch["beats"][b]["segs"][0][1][0]
            t = m[1 + b] - m[0] - known_time([first]) - 0.1 + off
        t = max(t, end + GAP if placed else t)
        placed.append((a, t))
        end = t + dur
    clip = os.path.join(d, "clip.mp4")
    # vhs perd des images quand la capture ne suit pas : la vidéo est uniformément plus courte que
    # le temps réel. On l'étire pour la ramener au temps réel, celui des repères et de la voix.
    real = m[-1] - m[0] - known_time([T("true")])
    stretch = real / duration(clip)
    vdur = real
    total = max(vdur, end + 1.0)
    inputs, filt = ["-i", clip], []
    for j, (a, t) in enumerate(placed):
        inputs += ["-i", a]
        ms = int(t * 1000)
        filt.append(f"[{j + 1}:a]aresample=48000,aformat=channel_layouts=stereo,adelay={ms}|{ms}[a{j}]")
    filt.append("".join(f"[a{j}]" for j in range(len(placed))) +
                f"amix=inputs={len(placed)}:normalize=0,apad,atrim=0:{total:.3f}[aout]")
    filt.append(f"[0:v]setpts=PTS*{stretch:.5f},tpad=stop_mode=clone:stop_duration={max(0.0, total - vdur) + 0.1:.3f},"
                f"trim=0:{total:.3f},fps=30,format=yuv420p[vout]")
    outp = os.path.join(WORK, f"{i:02d}.mp4")
    run("ffmpeg", "-y", "-v", "error", *inputs, "-filter_complex", ";".join(filt), "-map", "[vout]", "-map", "[aout]",
        "-c:v", "libx264", "-crf", "20", "-preset", "medium", "-c:a", "aac", "-b:a", "160k", "-ar", "48000", outp)
    print(f"  étirement ×{stretch:.3f}, voix jusqu'à {end:.1f} s / image {vdur:.1f} s", flush=True)
    return outp, placed


def main():
    for tool in ("say", "vhs", "ttyd", "ffmpeg", "ffprobe"):
        if not shutil.which(tool):
            sys.exit(f"{tool} requis (macOS pour say ; brew install vhs ttyd ffmpeg)")
    voices = subprocess.run(["say", "-v", "?"], capture_output=True, text=True).stdout
    if not any(ln.startswith(VOICE + " ") for ln in voices.splitlines()):
        sys.exit(f"voix « {VOICE} » absente (Réglages › Accessibilité › Contenu énoncé) ; DEVQ_DEMO_VOICE=… pour en choisir une autre")
    only = sys.argv[1:]                          # pour refaire un seul chapitre : build.py 04-codage
    if not only:
        shutil.rmtree(WORK, ignore_errors=True)
        # Un démon resté d'un enregistrement précédent traiterait les tâches du nouvel espace en double.
        if os.path.exists(os.path.join(DEMO, "env.sh")):
            subprocess.run(["bash", "-c", f"source {DEMO}/env.sh && devq daemon stop"], capture_output=True)
        run(os.path.join(ROOT, "demo", "setup.sh"), DEMO, stdout=subprocess.DEVNULL)
    os.makedirs(WORK, exist_ok=True)
    try:
        for i, ch in enumerate(CH):
            if not only or ch["name"] in only:
                build_chapter(i, ch)
    finally:
        subprocess.run(["bash", "-c", f"source {DEMO}/env.sh && devq daemon stop"], capture_output=True)
    parts = [os.path.join(WORK, f"{i:02d}.mp4") for i in range(len(CH))]
    with open(os.path.join(WORK, "list.txt"), "w") as f:
        f.writelines(f"file '{p}'\n" for p in parts)
    run("ffmpeg", "-y", "-v", "error", "-f", "concat", "-safe", "0", "-i", os.path.join(WORK, "list.txt"),
        "-c:v", "copy", "-af", "loudnorm=I=-16:TP=-1.5:LRA=11", "-c:a", "aac", "-b:a", "160k",
        "-movflags", "+faststart", OUT)
    print(json.dumps({"sortie": os.path.relpath(OUT, ROOT), "durée_s": round(duration(OUT), 1)}, ensure_ascii=False))


if __name__ == "__main__":
    main()
