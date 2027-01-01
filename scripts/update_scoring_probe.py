"""Compare cheap ways of scoring client updates with the exact Shapley value.

A toy simulation, not a test of the network. It backs section 5 of
Developer/design/scoring-auditing-references.md. Needs numpy, scipy and
scikit-learn (not DevNet dependencies):

    python scripts/update_scoring_probe.py

Each round has eight updates to one small digit classifier: five from honest
clients (0-4), an exact copy of client 0's update (5), the untouched current
model (6) and one trained on random labels (7). Every subset is averaged and
tested, so the exact Shapley value is known.
"""

import argparse
import math

import numpy as np
from scipy.stats import spearmanr
from sklearn.datasets import load_digits

N = 8
FULL = (1 << N) - 1
TRAINERS = [0, 1, 2, 3, 4, 7]
COPY, UNTRAINED, SCRAMBLED = 5, 6, 7
METHODS = ["added alone", "left out", "both ends", "random x1", "random x2", "random x5"]


def forward(params, x):
    hidden = np.maximum(x @ params[0] + params[1], 0)
    logits = hidden @ params[2] + params[3]
    exp = np.exp(logits - logits.max(1, keepdims=True))
    return hidden, exp / exp.sum(1, keepdims=True)


def train(params, x, y, rng, epochs, lr=0.2, batch=16):
    params = [p.copy() for p in params]
    for _ in range(epochs):
        order = rng.permutation(len(x))
        for start in range(0, len(x), batch):
            idx = order[start:start + batch]
            hidden, grad = forward(params, x[idx])
            grad[np.arange(len(idx)), y[idx]] -= 1
            grad /= len(idx)
            back = (grad @ params[2].T) * (hidden > 0)
            params[2] -= lr * hidden.T @ grad
            params[3] -= lr * grad.sum(0)
            params[0] -= lr * x[idx].T @ back
            params[1] -= lr * back.sum(0)
    return params


def utility(params, x, y):
    """Return (accuracy, minus the log loss). Higher is better for both."""
    prob = forward(params, x)[1]
    loss = -np.log(np.clip(prob[np.arange(len(y)), y], 1e-12, 1)).mean()
    return (prob.argmax(1) == y).mean(), -loss


def coalition_values(x, y, seed, alpha):
    rng = np.random.default_rng(seed)
    order = rng.permutation(len(x))
    test, warm, pool = order[:400], order[400:480], order[480:]
    start = [rng.normal(0, 0.15, (64, 32)), np.zeros(32), rng.normal(0, 0.15, (32, 10)), np.zeros(10)]
    current = train(start, x[warm], y[warm], rng, 12)

    shards = {k: [] for k in TRAINERS}
    for label in range(10):
        idx = pool[y[pool] == label]
        cuts = (np.cumsum(rng.dirichlet([alpha] * len(TRAINERS)))[:-1] * len(idx)).astype(int)
        for k, part in zip(TRAINERS, np.split(idx, cuts)):
            shards[k].extend(part)

    updates = [None] * N
    for k in TRAINERS:
        idx = np.array(shards[k], dtype=int)
        if len(idx) < 10:
            idx = np.concatenate([idx, rng.choice(pool, 10)])
        labels = rng.integers(0, 10, len(idx)) if k == SCRAMBLED else y[idx]
        updates[k] = train(current, x[idx], labels, rng, 5)
    updates[COPY] = updates[0]
    updates[UNTRAINED] = current

    values = np.zeros((1 << N, 2))
    for mask in range(1 << N):
        chosen = [updates[i] for i in range(N) if mask >> i & 1]
        model = [np.mean([u[j] for u in chosen], axis=0) for j in range(4)] if chosen else current
        values[mask] = utility(model, x[test], y[test])
    return values


def scores(v, seed):
    exact = np.zeros(N)
    for mask in range(1 << N):
        size = bin(mask).count("1")
        for i in range(N):
            if not mask >> i & 1:
                weight = math.factorial(size) * math.factorial(N - size - 1) / math.factorial(N)
                exact[i] += weight * (v[mask | 1 << i] - v[mask])
    alone = np.array([v[1 << i] - v[0] for i in range(N)])
    left_out = np.array([v[FULL] - v[FULL ^ 1 << i] for i in range(N)])
    out = {"added alone": alone, "left out": left_out, "both ends": (alone + left_out) / 2}
    for k in (1, 2, 5):
        rng = np.random.default_rng([seed, k])
        total = np.zeros(N)
        for _ in range(k):
            mask = 0
            for i in rng.permutation(N):
                total[i] += v[mask | 1 << i] - v[mask]
                mask |= 1 << i
        out[f"random x{k}"] = total / k
    return exact, out


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--rounds", type=int, default=200)
    rounds = parser.parse_args().rounds
    x, y = load_digits(return_X_y=True)
    x = x / 16.0
    boot = np.random.default_rng(0)
    evaluations = dict(zip(METHODS, [N + 1, N + 2, 2 * N + 2, N + 1, 2 * N + 1, 5 * N + 1]))
    print("Model tests per batch of 8:", evaluations, "exact:", 1 << N)
    for alpha, name in ((100, "even"), (0.5, "uneven"), (0.1, "very uneven")):
        runs = [coalition_values(x, y, seed, alpha) for seed in range(rounds)]
        for col, metric in enumerate(("accuracy", "minus loss")):
            results = [scores(v[:, col], seed) for seed, v in enumerate(runs)]
            exact = np.array([r[0] for r in results])
            useful = exact[:, 1:5] > 0
            before, after = (np.mean([v[m, col] for v in runs]) for m in (0, FULL))
            print(f"\n{name} data, {metric}: before {before:.3f}, after averaging all {after:.3f}; "
                  f"useful honest updates {useful.sum()} of {useful.size}")
            print(f"{'method':<12} {'rank match (95% CI)':<22} {'useful scored <0':>17} {'scrambled scored >0':>20}")
            for method in METHODS:
                got = np.array([r[1][method] for r in results])
                rho = np.array([spearmanr(a, b).statistic for a, b in zip(got, exact)])
                means = [boot.choice(rho, rounds).mean() for _ in range(2000)]
                low, high = np.percentile(means, [2.5, 97.5])
                missed = (got[:, 1:5][useful] < 0).mean()
                fooled = (got[:, SCRAMBLED] > 0).mean()
                print(f"{method:<12} {f'{rho.mean():.2f} ({low:.2f} to {high:.2f})':<22} {missed:>17.0%} {fooled:>20.0%}")


if __name__ == "__main__":
    main()
