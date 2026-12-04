#!/usr/bin/env python3
"""Observe le jeu de données et propose des seuils d'alerte (Cas A — énergie).

Démarche (expliquée dans le README, section « Détection d'anomalies ») :
  1. Intervalle entre mesures : on mesure l'écart habituel entre deux mesures d'un
     même compteur (médiane) et les plus longs trous observés. Le seuil d'absence
     vaut N fois l'intervalle habituel.
  2. Valeurs impossibles : une puissance négative est physiquement impossible ; une
     puissance au-delà de la borne physique (abonnement du bâtiment) aussi. On affiche
     les valeurs extrêmes pour vérifier la borne choisie.
  3. Dépassement : pour chaque compteur, on trie les valeurs plausibles et on cherche
     le plus grand « saut » entre deux valeurs consécutives dans le haut de la
     distribution. Les mesures au-dessus du saut sont séparées du fonctionnement
     normal ; le seuil est placé au milieu du saut.

Usage :
  python3 scripts/analyse_seuils.py donnees/donnees.csv            # affiche l'analyse
  python3 scripts/analyse_seuils.py donnees/donnees.csv --ecrire nodered/seuils.json
Bibliothèque standard uniquement.
"""
import argparse
import csv
import json
import statistics
from collections import defaultdict
from datetime import datetime

BORNE_PHYSIQUE_W = 50000.0   # au-delà : valeur impossible pour un compteur de bâtiment
FACTEUR_SILENCE = 6           # absence = 6 intervalles habituels sans mesure


def lire(fichier):
    series = defaultdict(list)
    batiments = {}
    with open(fichier, newline="", encoding="utf-8") as f:
        for ligne in csv.DictReader(f):
            t = datetime.strptime(ligne["horodatage"], "%Y-%m-%dT%H:%M:%SZ")
            series[ligne["capteur"]].append((t, float(ligne["puissance_w"])))
            batiments[ligne["capteur"]] = ligne["batiment"]
    for s in series.values():
        s.sort()
    return series, batiments


def seuil_par_saut(valeurs, part_haute=0.10):
    """Plus grand écart entre valeurs triées, cherché dans les `part_haute` plus hautes."""
    v = sorted(valeurs)
    debut = max(1, int(len(v) * (1 - part_haute)))
    meilleur, i_meilleur = 0.0, None
    for i in range(debut, len(v)):
        ecart = v[i] - v[i - 1]
        if ecart > meilleur:
            meilleur, i_meilleur = ecart, i
    max_normal = max(v)
    # un saut n'est retenu que s'il est net : > 5 fois l'écart médian du haut de distribution
    ecarts = [v[i] - v[i - 1] for i in range(debut, len(v))]
    typique = statistics.median(ecarts) if ecarts else 0.0
    if i_meilleur is not None and meilleur > max(500.0, 5 * typique):
        max_normal = v[i_meilleur - 1]
        return round((v[i_meilleur - 1] + v[i_meilleur]) / 2), max_normal, v[i_meilleur:], meilleur
    # pas de saut net : marge de 30 % au-dessus du maximum observé
    return round(max_normal * 1.3), max_normal, [], meilleur


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("fichier")
    p.add_argument("--ecrire", help="chemin du fichier seuils.json à produire")
    args = p.parse_args()

    series, batiments = lire(args.fichier)
    print(f"Fichier : {args.fichier}")
    print(f"Compteurs : {', '.join(sorted(series))}\n")

    intervalles = []
    print("1) Intervalles entre mesures")
    for c, s in sorted(series.items()):
        d = [(s[i][0] - s[i - 1][0]).total_seconds() / 60 for i in range(1, len(s))]
        intervalles += d
        trous = sorted(d, reverse=True)[:3]
        print(f"   {c}: {len(s)} mesures, médiane {statistics.median(d):.0f} min, plus longs trous {trous} min")
    pas = statistics.median(intervalles)
    silence_min = FACTEUR_SILENCE * pas
    print(f"   → intervalle habituel {pas:.0f} min ; seuil d'absence = {FACTEUR_SILENCE} × {pas:.0f} = {silence_min:.0f} min\n")

    print(f"2) Valeurs impossibles (< 0 W ou > {BORNE_PHYSIQUE_W:.0f} W)")
    for c, s in sorted(series.items()):
        mauvaises = [(t.strftime("%H:%M"), v) for t, v in s if v < 0 or v > BORNE_PHYSIQUE_W]
        print(f"   {c}: {mauvaises if mauvaises else 'aucune'}")
    print()

    print("3) Seuils de dépassement (plus grand saut dans le haut de la distribution)")
    seuils = {}
    for c, s in sorted(series.items()):
        valides = [v for _, v in s if 0 <= v <= BORNE_PHYSIQUE_W]
        seuil, max_normal, au_dessus, saut = seuil_par_saut(valides)
        seuils[c] = seuil
        print(f"   {c}: médiane {statistics.median(valides):.0f} W, max normal {max_normal:.0f} W, "
              f"saut {saut:.0f} W → seuil {seuil} W ; mesures au-dessus : {au_dessus}")

    config = {
        "_source": f"généré par scripts/analyse_seuils.py à partir de {args.fichier}",
        "intervalle_min": pas,
        "silence_min": silence_min,
        "borne_min_w": 0.0,
        "borne_max_w": BORNE_PHYSIQUE_W,
        "seuils_depassement_w": seuils,
        "capteurs": {c: batiments[c] for c in sorted(series)},
    }
    if args.ecrire:
        with open(args.ecrire, "w", encoding="utf-8") as f:
            json.dump(config, f, indent=2, ensure_ascii=False)
            f.write("\n")
        print(f"\nSeuils écrits dans {args.ecrire}")
    else:
        print("\n" + json.dumps(config, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
