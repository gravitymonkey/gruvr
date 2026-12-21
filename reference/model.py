"""
model.py — Bayesian taste model for funk bass lines.

Logistic model on ~16 standardized features of a line:
    P(thumbs up)      = sigmoid(b + w . x)
    P(A beats B)      = sigmoid(w . (xA - xB))          (Bradley-Terry, from A/B pairs)
Prior: w ~ N(mu0, sigma0^2). mu0 comes from the hand-written rules (Jason's round-3
notes), so with little data the model behaves like the rules, and it only moves
away from them where the votes consistently disagree.
Posterior: Laplace approximation (MAP + inverse Hessian), which gives a mean and a
covariance. The covariance is what lets the generator pick wildcards and the page
pick informative A/B pairs: the lines and pairs the model is least sure about.

Usage:
    python model.py fit        # fit on history/*.json (+ history/pairs.json), write model.json
    python model.py eval       # leave-one-round-out check against the hand rules
"""
import glob, json, math, sys
import numpy as np
from scipy.optimize import minimize
from features import features, harmony_connect, shape, syncopation

STYLES = ["sparse", "finger", "slap", "chromatic"]

# name: (prior mean, prior sd) in logit units per 1 standard deviation of the feature
PRIOR = {
    # Jason's stated rules (round 3): fairly confident
    "stepwise":       (+0.5, 0.4),
    "root_share":     (-0.4, 0.4),
    "octave_jumps":   (-0.3, 0.4),
    "other_pcs":      (+0.3, 0.4),
    "lead_ins":       (+0.3, 0.4),
    "dangle_per_bar": (-0.2, 0.4),
    "chord_changes":  (+0.3, 0.4),
    # Jason's round-4 notes
    "power_share":      (-0.4, 0.4),   # too heavy on root / 5th / octave
    "main_density":     (-0.3, 0.4),   # sparse (pitched notes) before the turnaround...
    "turnaround_notes": (+0.2, 0.4),   # ...more is fine in it
    # beat-2 twin test: removing the note on 2 lost 3-1, moving it to the and-of-2 won 3-1
    "on_two":         (-0.2, 0.4),
    "and_of_two":     (+0.2, 0.4),
    # no stated opinion: centred on zero, skeptical
    "ghost_ratio":    (0.0, 0.3),
    "ghosts_per_bar": (+0.1, 0.3),   # thin test lost 7-0, but it also made notes ring: unclear
    "legato":         (-0.6, 0.4),   # staccato beat legato 4-0 in a clean twin test
    "notes_per_bar":  (0.0, 0.3),
    # "syncopation is the main thing": push/pull against the beat (round 6: 9 of 11 pairs)
    "lhl":            (+0.6, 0.4),
    # sync test: behind-the-beat beat ahead 3-0; already-syncopated lines lost when pushed further 3-0
    "lhl_excess":     (-0.4, 0.4),
    "laid_back":      (+0.4, 0.4),   # recurring notes moved a 16th late
    "pushed_ahead":   (-0.2, 0.4),   # ...or a 16th early
    "hemiola_bars":   (+0.15, 0.3),  # 3-against-4 bars: liked, in moderation
    "push":           (0.0, 0.3),    # note-level guesses at direction: ambiguous, so neutral
    "pull":           (0.0, 0.3),
    "pop_ratio":      (0.0, 0.3),
    "bpm":            (0.0, 0.3),
    "swing":          (0.0, 0.3),
    # styles: rounds 1-2 leaned sparse/finger, away from chromatic
    "style_sparse":   (+0.2, 0.5),
    "style_finger":   (+0.2, 0.5),
    "style_slap":     (0.0, 0.5),
    "style_chromatic": (-0.3, 0.5),
}
# harmony colours the votes but isn't what we're tuning: one zero-centred term per
# progression soaks that up so it isn't blamed on the bass line
import funkbass as _fb
for _label, _ in _fb.PROGRESSIONS:
    PRIOR["prog_" + _label] = (0.0, 0.4)
NAMES = list(PRIOR)


def raw(line):
    f, h = features(line), harmony_connect(line)
    r = {k: float(h[k]) for k in ("stepwise", "root_share", "octave_jumps", "other_pcs",
                                  "lead_ins", "dangle_per_bar", "chord_changes")}
    r.update({k: float(f[k]) for k in ("ghost_ratio", "notes_per_bar", "pop_ratio", "bpm", "swing")})
    r.update({k: float(v) for k, v in syncopation(line).items()})
    r.update({f"style_{s}": float(line["style"] == s) for s in STYLES})
    r.update({k: float(v) for k, v in shape(line).items()})
    real = [n for n in line["notes"] if n["kind"] != "ghost"]
    r["laid_back"] = float(line.get("late_shifts", 0))
    r["pushed_ahead"] = float(line.get("early_shifts", 0))
    r["hemiola_bars"] = float(line.get("hemiola_bars", 0))
    r["on_two"] = len({n["bar"] for n in real if n["slot"] == 4}) / 4
    r["and_of_two"] = len({n["bar"] for n in real if n["slot"] == 6}) / 4
    r.update({"prog_" + p: float(line["progression"] == p) for p, _ in _fb.PROGRESSIONS})
    return np.array([r[k] for k in NAMES])


def reference_stats(n=1500, seed=123):
    """Standardize against what the generator itself produces, so scales stay fixed across rounds."""
    import random, funkbass as fb
    rng = random.Random(seed)
    X = []
    for _ in range(n):
        line = fb.build_line(rng, rng.randrange(len(fb.PROGRESSIONS)), rng.choice(STYLES))
        line.update(bpm=rng.choice([92, 96, 98, 100, 104, 108, 112]), swing=rng.choice([0, .04, .08, .12]))
        X.append(raw(line))
    X = np.array(X)
    mu, sd = X.mean(0), X.std(0)
    for i, k in enumerate(NAMES):   # keep one-hots unscaled
        if k.startswith(("style_", "prog_")):
            mu[i], sd[i] = 0.0, 1.0
    return mu, np.where(sd > 1e-9, sd, 1.0)


def sig(z):
    return 1 / (1 + np.exp(-z))


class Model:
    def __init__(self, mu=None, sd=None):
        if mu is None:
            mu, sd = reference_stats()
        self.mu, self.sd = np.asarray(mu), np.asarray(sd)
        self.m0 = np.array([0.0] + [PRIOR[k][0] for k in NAMES])          # intercept first
        self.s0 = np.array([1.0] + [PRIOR[k][1] for k in NAMES])
        self.mean, self.cov = self.m0.copy(), np.diag(self.s0 ** 2)
        self.n_thumbs = self.n_pairs = 0

    def x(self, line):
        return np.r_[1.0, (raw(line) - self.mu) / self.sd]

    def fit(self, thumbs, pairs):
        """thumbs: [(line, +1/-1)], pairs: [(line_a, line_b, 'a'|'b')]"""
        rows, ys = [], []
        for line, v in thumbs:
            rows.append(self.x(line)); ys.append(1.0 if v > 0 else 0.0)
        for a, b, w in pairs:
            if w in ("a", "b"):
                d = self.x(a) - self.x(b); d[0] = 0.0   # no intercept in a comparison
                rows.append(d); ys.append(1.0 if w == "a" else 0.0)
        X = np.array(rows) if rows else np.zeros((0, len(self.m0)))
        y = np.array(ys)
        P = np.diag(1 / self.s0 ** 2)

        def nlp(w):
            z = X @ w
            ll = np.sum(y * z - np.logaddexp(0, z))
            d = w - self.m0
            return -ll + 0.5 * d @ P @ d, -(X.T @ (y - sig(z))) + P @ d

        res = minimize(nlp, self.m0, jac=True, method="L-BFGS-B")
        w = res.x
        p = sig(X @ w)
        H = X.T @ (X * (p * (1 - p))[:, None]) + P
        self.mean, self.cov = w, np.linalg.inv(H)
        self.n_thumbs, self.n_pairs = len(thumbs), sum(1 for *_, w_ in pairs if w_ in ("a", "b"))
        return self

    def logit(self, line):
        x = self.x(line)
        return float(x @ self.mean), float(x @ self.cov @ x)

    def prob(self, line):
        m, v = self.logit(line)
        return float(sig(m / math.sqrt(1 + math.pi * v / 8)))

    def pair_uncertainty(self, a, b):
        """How informative is asking 'A or B?': near 50/50 and with a wide posterior."""
        d = self.x(a) - self.x(b); d[0] = 0
        m, v = float(d @ self.mean), float(d @ self.cov @ d)
        p = sig(m / math.sqrt(1 + math.pi * v / 8))
        return p * (1 - p) * math.sqrt(v), p

    def choose_pairs(self, lines, k=12):
        """Pick k informative pairs, each line used at most 3 times."""
        cand = sorted(((self.pair_uncertainty(a, b)[0], i, j) for i, a in enumerate(lines)
                       for j, b in enumerate(lines) if i < j), reverse=True)
        uses, out = [0] * len(lines), []
        for u, i, j in cand:
            if uses[i] < 3 and uses[j] < 3:
                out.append((i, j)); uses[i] += 1; uses[j] += 1
            if len(out) == k:
                break
        return out

    def explain(self, top=8):
        sd = np.sqrt(np.diag(self.cov))
        rows = sorted(zip(["intercept"] + NAMES, self.m0, self.mean, sd), key=lambda r: -abs(r[2]))
        return [dict(name=n, prior=round(float(p), 2), now=round(float(m), 2), sd=round(float(s), 2))
                for n, p, m, s in rows if n != "intercept" and not n.startswith("prog_")][:top]

    def to_json(self):
        return dict(names=NAMES, mu=self.mu.tolist(), sd=self.sd.tolist(), mean=self.mean.tolist(),
                    cov=self.cov.tolist(), n_thumbs=self.n_thumbs, n_pairs=self.n_pairs)

    @classmethod
    def from_json(cls, d):
        m = cls(d["mu"], d["sd"])
        m.mean, m.cov = np.array(d["mean"]), np.array(d["cov"])
        m.n_thumbs, m.n_pairs = d["n_thumbs"], d["n_pairs"]
        return m


# ---------------------------------------------------------------- data
def load_history():
    """Thumbs from history/<batch>.json, pairs from history/pairs.json."""
    rounds, lines_by_key = {}, {}
    for f in sorted(glob.glob("history/*.json")):
        if f.endswith("pairs.json"):
            continue
        d = json.load(open(f))
        rounds[d["batch"]] = d["lines"]
        for l in d["lines"]:
            lines_by_key[(d["batch"], l["id"])] = l
    pairs = []
    try:
        for p in json.load(open("history/pairs.json")):
            a, b = lines_by_key.get((p["batch"], p["a"])), lines_by_key.get((p["batch"], p["b"]))
            if a and b:
                pairs.append((a, b, p["winner"], p["batch"]))
    except FileNotFoundError:
        pass
    return rounds, pairs


def auc(scores, y):
    pos, neg = [s for s, t in zip(scores, y) if t > 0], [s for s, t in zip(scores, y) if t < 0]
    if not pos or not neg:
        return float("nan")
    return sum((p > n) + 0.5 * (p == n) for p in pos for n in neg) / (len(pos) * len(neg))


def evaluate(base=None):
    """Leave one round out: fit on the other rounds, predict the held-out round's thumbs."""
    import funkbass as fb
    rounds, pairs = load_history()
    base = base or Model()
    print(f"{'held out':10}{'n':>4}{'prior AUC':>11}{'model AUC':>11}{'rules AUC':>11}{'model logloss':>15}{'coin':>7}")
    for r, lines in sorted(rounds.items(), key=lambda kv: (not kv[0].startswith("seed"), int(kv[0][4:]) if kv[0].startswith("seed") else 0)):
        test = [l for l in lines if l.get("vote")]
        if not test:
            continue
        train = [(l, l["vote"]) for rr, ls in rounds.items() if rr != r for l in ls if l.get("vote")]
        trp = [(a, b, w) for a, b, w, bt in pairs if bt != r]
        m = Model(base.mu, base.sd).fit(train, trp)
        y = [l["vote"] for l in test]
        pm = [m.prob(l) for l in test]
        p0 = [Model(base.mu, base.sd).prob(l) for l in test]
        rule = [fb.score(l) for l in test]
        ll = -np.mean([math.log(p if t > 0 else 1 - p) for p, t in zip(pm, y)])
        print(f"{r:10}{len(test):4}{auc(p0, y):11.2f}{auc(pm, y):11.2f}{auc(rule, y):11.2f}{ll:15.3f}{math.log(2):7.3f}")


def fit_all(path="model.json"):
    rounds, pairs = load_history()
    thumbs = [(l, l["vote"]) for ls in rounds.values() for l in ls if l.get("vote")]
    m = Model().fit(thumbs, [(a, b, w) for a, b, w, _ in pairs])
    json.dump(m.to_json(), open(path, "w"))
    return m


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "fit"
    if cmd == "eval":
        evaluate()
    else:
        m = fit_all()
        print(f"fit on {m.n_thumbs} thumbs, {m.n_pairs} pairs")
        for r in m.explain(17):
            print(f"  {r['name']:16} prior {r['prior']:+.2f}  now {r['now']:+.2f}  ±{r['sd']:.2f}")
