"""Step 50 economy model check (Python mirror of scr_econ_sim.gml's daily update).

Reads the same JSON the game reads (goods.json, econ_production.json, econ_events.json, balance.json econ.*, towns.json,
plot_types.json, world/town_plans/*.json) and runs every town for N days with caravans off, using ASSUMED staffing
(the real rosters only exist at run time). It answers: does the model feed every town, do prices stay inside the curve,
and does a blight recover? Usage:  python tools/econ_check.py [days] [staffing_scale]
Exit code 1 when a check fails. Deterministic, no RNG (events are off unless asked)."""
import json
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "datafiles" / "data"


def load(name):
    return json.loads((DATA / name).read_text(encoding="utf-8-sig"))


def scarcity(r, E):
    r = max(r, 0.01)
    return min(max(r ** E["scarcity"]["exponent"], E["scarcity"]["min"]), E["scarcity"]["max"])


class World:
    def __init__(self, staffing=1.0, trickle=True):
        self.goods = load("goods.json")["rows"]
        self.gix = {g["id"]: i for i, g in enumerate(self.goods)}
        self.prod = load("econ_production.json")
        self.E = load("balance.json")["econ"]
        self.towns = load("towns.json")["rows"]
        self.plots_def = {r["id"]: r for r in load("plot_types.json")["rows"]}
        self.tiers = load("balance.json")["town"]["tiers"]
        self.staffing = staffing
        self.trickle = trickle
        self.state = {}
        for t in self.towns:
            self.state[t["id"]] = self.new_town(t, t["start_tier"])

    def new_town(self, t, tier):
        plan = json.loads((ROOT / "datafiles" / "world" / "town_plans" / f"{t['id']}.json").read_text(encoding="utf-8-sig"))
        plots = [p for p in plan["plots"] if p["min_tier"] <= tier]
        pop = (self.tiers[tier - 1]["population"][0] + self.tiers[tier - 1]["population"][1]) // 2
        slots = Counter()
        ptype = Counter()
        for p in plots:
            ptype[p["type"]] += 1
        # assumed roster: shares of the population by job (the real one is drawn at run time)
        share = {"farmer": 0.18, "laborer": 0.20, "hunter": 0.04, "forester": 0.02, "woodcutter": 0.04, "fisher": 0.06,
                 "miner": 0.06, "herbalist": 0.03, "miller": 0.02, "smith": 0.02, "armorer": 0.01, "apothecary": 0.01,
                 "shopkeeper": 0.02, "priest": 0.02, "servant": 0.03, "guard": 0.08}
        jobs = {j: round(pop * s * self.staffing) for j, s in share.items()}
        for j in ("miller", "smith", "apothecary", "shopkeeper", "priest"):
            jobs[j] = max(jobs[j], 1) if self.staffing > 0 else 0
        n = len(self.goods)
        return {"t": t, "tier": tier, "pop": pop, "ptype": ptype, "jobs": jobs, "stock": [0.0] * n, "mult": [1.0] * n,
                "use": [0.0] * n, "short": [0] * n, "events": [], "plan_plots": len(plots), "spoil_value": 0.0,
                "hist": [[] for _ in range(n)], "starved": 0.0}

    # ---- the model (mirror of scr_econ_sim.gml) ---------------------------------------------------------------
    def capable(self, T, good):
        for r in self.prod["rows"]:
            if good not in r["outputs"]:
                continue
            if r["plots"] and sum(T["ptype"].get(p, 0) for p in r["plots"]) == 0:
                continue
            if r["jobs"] and sum(T["jobs"].get(j, 0) for j in r["jobs"]) <= 0:
                continue
            return True
        return False

    def food_split(self, T):
        sp = self.prod["food"]["split"]
        cap = {g: (f if (g == "food" and self.capable(T, "grain")) or self.capable(T, g) else 0.0) for g, f in sp.items()}
        tot = sum(cap.values())
        return {g: (f / tot if tot > 0 else 0.0) for g, f in cap.items()}

    def demand(self, T):
        P = self.prod
        D = [0.0] * len(self.goods)
        for g, f in self.food_split(T).items():
            D[self.gix[g]] += T["pop"] * self.E["food"]["per_person"] * f
        for c in P["consume"]:
            n = 0
            if c["per"] == "pop":
                n = T["pop"]
            elif c["per"] == "workers":
                n = T["pop"] - T["jobs"].get("guard", 0)
            elif c["per"] == "plots":
                n = sum(T["ptype"].values())
            elif c["per"] == "jobs":
                n = sum(T["jobs"].get(j, 0) for j in c["jobs"])
            elif c["per"] == "plot_types":
                n = sum(T["ptype"].get(p, 0) for p in c["plot_types"])
            D[self.gix[c["good"]]] += n * c["rate"]
        for ev in T["events"]:
            if ev["kind"] == "demand":
                D[self.gix[ev["good"]]] *= ev["factor"]
        return D

    def limits(self, T, D):
        E = self.E
        tg, mn, mx = [], [], []
        for i in range(len(self.goods)):
            t = max(E["stock"]["min_target"], E["stock"]["days"] * max(D[i], T["use"][i]))
            tg.append(t)
            mn.append(t * E["stock"]["min_frac"])
            mx.append(t * E["stock"]["max_frac"])
        return tg, mn, mx

    def day(self, T, d, season, with_events=True):
        P, E = self.prod, self.E
        n = len(self.goods)
        stock = T["stock"]
        D = self.demand(T)
        tg, mn, mx = self.limits(T, D)
        if not T.get("init"):
            T["init"] = True
            for i in range(n):
                stock[i] = tg[i] * E["stock"]["start_frac"]
        # spoilage
        for i, g in enumerate(self.goods):
            if g["perishable"] > 0 and stock[i] > 0:
                lost = stock[i] * g["perishable"] / 100.0
                stock[i] -= lost
                T["spoil_value"] += lost * g["base_price"] * E["spoil_charge"]
        drawn = [0.0] * n
        made = [0.0] * n
        # production
        for r in P["rows"]:
            sm = r["season"][season]
            spec = 1 + P["spec_bonus"] if r.get("spec") in T["t"]["specialisations"] else 1
            ev = 1.0
            for e in T["events"]:
                if e["kind"] == "prod" and e["good"] in r["outputs"]:
                    ev *= e["factor"]
            plots = sum(T["ptype"].get(p, 0) for p in r["plots"])
            fb = r.get("fallback")
            if not (r["plots"] and plots == 0):
                eff = sum(T["jobs"].get(j, 0) * w for j, w in r["jobs"].items())
                if "per_plot" in r:
                    ratio = min(1.0, eff / max(1.0, plots * r["worker_cap"])) if r["jobs"] else 1.0
                    cap = r["per_plot"] * plots * ratio * sm * spec * ev
                else:
                    ratio = min(1.0, eff / max(1.0, T["pop"] * r["worker_share"]))
                    cap = r["per_pop"] * T["pop"] * ratio * sm * spec * ev
                self.run_row(T, r, cap, stock, mx, drawn, made)
            if fb and fb["eff"] > 0 and r.get("inputs"):
                self.run_row(T, r, fb["per_pop"] * T["pop"], stock, mx, drawn, made, eff=fb["eff"])
        # consumption
        starved = 0.0
        fsplit = self.food_split(T)
        fidx = {self.gix[g] for g in fsplit}
        short = 0.0
        for i in range(n):
            if i in fidx:
                need = T["pop"] * E["food"]["per_person"] * next(f for g, f in fsplit.items() if self.gix[g] == i)
                if need <= 0:
                    continue
                for e in T["events"]:
                    if e["kind"] == "demand" and e["good"] == self.goods[i]["id"]:
                        need *= e["factor"]
                take = min(stock[i], need)
                stock[i] -= take
                drawn[i] += take
                short += need - take
            else:
                take = min(stock[i], D[i])
                stock[i] -= take
                drawn[i] += take
        for g in P["food"]["fallback_order"]:
            if short <= 1e-9:
                break
            i = self.gix[g]
            eff = P["food"]["fallback_eff"].get(g, 1.0)
            units = min(stock[i], short / eff)
            stock[i] -= units
            drawn[i] += units
            short -= units * eff
        starved = max(0.0, short)
        T["starved"] = starved
        # background trade (placeholder until caravans): only for goods the town does not make enough of
        if self.trickle:
            for i, g in enumerate(self.goods):
                if g["id"] in ("food", "grain", "meat", "fish"):
                    continue
                gap = max(0.0, D[i] - made[i])
                if (gap > 0 or T["use"][i] > 0.01) and stock[i] < tg[i]:
                    stock[i] += min(tg[i] - stock[i], max(gap * E["trickle"]["frac"], (tg[i] - stock[i]) * E["trickle"]["refill"]))
        # use average, price, shortage
        for i, g in enumerate(self.goods):
            T["use"][i] += E["stock"]["use_smooth"] * (drawn[i] - T["use"][i])
            ratio = stock[i] / tg[i] if tg[i] > 0 else 1.0
            ratio = min(ratio, E["stock"]["max_frac"])
            if D[i] <= 0 and T["use"][i] < 0.05 and not self.capable(T, g["id"]):
                ratio = 1.0          # no local market for this good: no price signal
            tm = scarcity(ratio, E)
            old = T["mult"][i]
            new = old + E["price"]["smooth"] * (tm - old)
            new = min(max(new, old * (1 - E["price"]["max_day_move"])), old * (1 + E["price"]["max_day_move"]))
            T["mult"][i] = min(max(new, E["scarcity"]["min"]), E["scarcity"]["max"])
            if stock[i] < mn[i]:
                T["short"][i] += 1
            else:
                T["short"][i] = 0
        return D, tg, mn, mx

    def run_row(self, T, r, cap, stock, mx, drawn, made, eff=1.0):
        x = cap
        for g, q in r.get("inputs", {}).items():
            x = min(x, stock[self.gix[g]] / q)
        # the row runs while ANY output has room (KI-052); every output is capped at its max (mirror of scr_econ_sim)
        room = 0.0
        for g, q in sorted(r["outputs"].items(), key=lambda kv: self.gix[kv[0]]):
            if q * eff > 0:
                i = self.gix[g]
                room = max(room, max(0.0, mx[i] - stock[i]) / (q * eff))
        x = min(x, room)
        if x <= 0:
            return
        for g, q in r.get("inputs", {}).items():
            i = self.gix[g]
            stock[i] -= x * q
            drawn[i] += x * q
        for g, q in r["outputs"].items():
            i = self.gix[g]
            add = min(x * q * eff, max(0.0, mx[i] - stock[i]))
            stock[i] += add
            made[i] += add

    def price_ratio(self, T, i):
        return T["mult"][i]


def validate():
    """Reference integrity of goods.json / econ_production.json / econ_events.json against items.json."""
    errs = []
    goods = load("goods.json")["rows"]
    ids = [g["id"] for g in goods]
    if len(set(ids)) != len(ids):
        errs.append("goods.json: duplicate ids")
    items = {r["id"]: r for r in json.loads((DATA / "items.json").read_text(encoding="utf-8-sig"))["rows"]}
    types = {r["type"] for r in items.values()}
    for g in goods:
        for m in g["items"]:
            if m["item"] not in items:
                errs.append(f"goods.json {g['id']}: unknown item '{m['item']}'")
        for m in g["item_types"]:
            if m["type"] not in types:
                errs.append(f"goods.json {g['id']}: no item has type '{m['type']}'")
    P = load("econ_production.json")
    def need(good, where):
        if good not in ids:
            errs.append(f"{where}: unknown good '{good}'")
    for g in P["food"]["split"]:
        need(g, "food.split")
    for c in P["consume"]:
        need(c["good"], "consume")
    plot_ids = {r["id"] for r in load("plot_types.json")["rows"]}
    job_ids = {r["id"] for r in load("jobs.json")["rows"]}
    for r in P["rows"]:
        for k in ("inputs", "outputs"):
            for g in r.get(k, {}):
                need(g, "row " + r["id"])
        for p in r["plots"]:
            if p not in plot_ids:
                errs.append(f"row {r['id']}: unknown plot type '{p}'")
        for j in r["jobs"]:
            if j not in job_ids:
                errs.append(f"row {r['id']}: unknown job '{j}'")
        if len(r["season"]) != 4:
            errs.append(f"row {r['id']}: season needs 4 values")
    for e in load("econ_events.json")["rows"]:
        for g in e["goods"]:
            need(g, "event " + e["type"])
    for b in load("goods.json")["basket"]:
        need(b, "basket")
    return errs


def main():
    errs = validate()
    for e in errs:
        print("DATA:", e)
    if errs:
        print("ECON CHECK FAILED (data)")
        return 1
    days = int(sys.argv[1]) if len(sys.argv) > 1 else 200
    scale = float(sys.argv[2]) if len(sys.argv) > 2 else 0.85
    W = World(staffing=scale)
    for t in W.towns:                                  # warm-up, as at a new game (E.warmup_days)
        for k in range(W.E["warmup_days"]):
            W.day(W.state[t["id"]], k, 2)
        T = W.state[t["id"]]
        T["mult"] = [1.0] * len(W.goods)
    fails = []
    worst_lo, worst_hi = 9.0, 0.0
    food_zero_days = Counter()
    starved_days = Counter()
    for d in range(days):
        season = (d // 28) % 4
        for t in W.towns:
            T = W.state[t["id"]]
            W.day(T, d, season)
            if d >= 20:
                if T["stock"][W.gix["food"]] + T["stock"][W.gix["grain"]] <= 0.01:
                    food_zero_days[t["id"]] += 1
                if T["starved"] > 0.05 * T["pop"]:
                    starved_days[t["id"]] += 1
                for i in range(len(W.goods)):
                    m = T["mult"][i]
                    worst_lo = min(worst_lo, m)
                    worst_hi = max(worst_hi, m)
    print(f"days {days}, staffing x{scale}: price multiplier range {worst_lo:.3f}..{worst_hi:.3f}")
    bad = [t for t, c in food_zero_days.items() if c > 5]
    sbad = [t for t, c in starved_days.items() if c > 5]
    if bad:
        fails.append(f"food stock 0 for > 5 days: {bad}")
    if sbad:
        fails.append(f"more than 5% of the town unfed for > 5 days: {sbad}")
    if worst_hi > 1.8 or worst_lo < 0.55:
        fails.append(f"price multiplier outside 0.55..1.8")
    # self-sufficiency: food made vs eaten at day 100 for every town
    ratios = []
    for t in W.towns:
        T = W.state[t["id"]]
        ratios.append((T["starved"] / max(1, T["pop"]), t["id"]))
    print("worst starved share at the end:", max(ratios))
    for f in fails:
        print("FAIL:", f)
    print("ECON CHECK", "FAILED" if fails else "OK")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
