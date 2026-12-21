"""Summarize run.sh CSV. Only positive scenes with a complete decode contribute latency."""
import csv
import math
import statistics
import sys

rows = list(csv.DictReader(sys.stdin))
if not rows:
    sys.exit("No trials to summarize")

def percentile(values, q):
    return f"{sorted(values)[math.ceil(q * len(values)) - 1]:.3f}" if values else "-"

print("scene variant trials locks completed median_s p95_s median_of_scan_medians_ms")
for scene in ["positive"] + sorted({row["scene"] for row in rows}):
    for variant in dict.fromkeys(row["variant"] for row in rows):
        group = [row for row in rows if row["variant"] == variant and
                 (row["scene"] != "negative" if scene == "positive" else row["scene"] == scene)]
        if not group:
            continue
        times = [int(row["complete_frame"]) / int(row["fps"]) for row in group
                 if int(row["complete_frame"]) >= 0]
        locks = sum(int(row["first_lock_frame"]) >= 0 for row in group)
        costs = [float(row["median_scan_ms"]) for row in group]
        print(scene, variant, len(group), locks, len(times),
              f"{statistics.median(times):.3f}" if times else "-",
              percentile(times, 0.95), f"{statistics.median(costs):.3f}")
