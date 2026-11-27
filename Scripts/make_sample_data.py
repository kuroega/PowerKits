#!/usr/bin/env python3
"""Write a synthetic PowerKits dataset for screenshots and demos.

Usage:  python3 Scripts/make_sample_data.py out.json [days]
Then:   PowerKits.app/Contents/MacOS/PowerKits -sampleData out.json   (Debug builds)

Everything here is made up; it never reads a real power log.
"""
import json, random, sys, time

apps = [  # bundle ID, on-screen mW while used, usual local hours, background mW
    ("com.google.ios.youtube", 950, [20, 21, 22], 6),
    ("com.burbn.instagram", 800, [12, 19, 20, 21, 22], 10),
    ("com.apple.mobilesafari", 520, [9, 10, 14, 15, 16], 4),
    ("com.apple.Maps", 1100, [8, 18], 2),
    ("com.spotify.client", 180, [8, 17, 18], 16),
    ("com.apple.MobileSMS", 260, [9, 12, 13, 19, 21], 8),
    ("com.tinyspeck.chatlyio", 300, [9, 10, 11, 14, 15, 16], 12),
    ("com.apple.mobilemail", 220, [7, 8, 13], 10),
    ("com.apple.camera", 1300, [11, 17], 0),
    ("com.atebits.Tweetie2", 420, [7, 12, 22], 8),
    ("com.netflix.Netflix", 950, [21, 22], 0),
    ("com.apple.springboard", 140, [7, 8, 9, 12, 13, 18, 19, 20, 21, 22], 12),
    ("com.apple.lock-screen.aod", 0, [], 0),
    ("com.apple.apsd", 0, [], 7),
    ("powerkits.unattributed-hardware", 0, [], 20),
    ("powerkits.other-processes", 0, [], 22),
]

def main(out, days=28, tz=time.localtime().tm_gmtoff // 3600, seed=11):
    random.seed(seed)
    hours = days * 24
    now = int(time.time() // 3600)
    end = ((now + tz) // 24) * 24 - tz          # local midnight today
    first = end - hours
    n = len(apps)
    fg, bg, sa = [0.0] * (hours * n), [0.0] * (hours * n), [0.0] * (hours * n)
    scr = [0.0] * hours
    spikes = {(days - 3) * 24 + 2: 4, (days - 9) * 24 + 15: 1}   # background incidents: hour -> app
    for h in range(hours):
        lh = (first + h + tz) % 24
        day = (first + h + tz) // 24
        weekend = (day + 4) % 7 in (5, 6)
        awake = 7 <= lh <= 23
        growth = 1 + 0.15 * h / hours                                # usage creeps up over the period
        total = 0
        for a, (bid, rate, peaks, base) in enumerate(apps):
            use = 0.0
            if lh in peaks and random.random() < 0.85:
                use = random.uniform(8, 24) * growth
            elif awake and peaks and random.random() < 0.08:
                use = random.uniform(2, 6)
            if bid == "com.apple.springboard":
                use = min(use, 5)
            if weekend and bid in ("com.google.ios.youtube", "com.netflix.Netflix", "com.burbn.instagram"):
                use *= 1.5
            if weekend and bid in ("com.tinyspeck.chatlyio", "com.apple.Maps", "com.apple.mobilemail"):
                use *= 0.15
            use = min(use, 40)
            f = rate * use / 60
            b = base * random.uniform(0.6, 1.4) * (1 if awake else 0.5)
            if bid == "com.apple.lock-screen.aod":
                f = (20 if awake else 10) * random.uniform(0.8, 1.2)
            if bid == "com.spotify.client" and lh in peaks and not weekend:
                b += 60
            if spikes.get(h) == a:
                b += 350
            fg[h * n + a], bg[h * n + a], sa[h * n + a] = round(f, 2), round(b, 2), round(use, 1)
            total += use
        scr[h] = min(60, round(total * 0.8, 1))
    ref = 978307200   # Foundation's reference date (2001-01-01)
    json.dump(dict(version=1, collectedAt=end * 3600 - ref, importedAt=time.time() - ref, sourceName="sample",
                   firstHourUTC=first, hourCount=hours, bundleIDs=[x[0] for x in apps], foreground=fg,
                   background=bg, appScreenMinutes=sa, screenMinutes=scr, coveredMinutes=[60.0] * hours,
                   notes=["Synthetic sample data."]), open(out, "w"))

if __name__ == "__main__":
    main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 28)
