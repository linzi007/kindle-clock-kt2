#!/usr/bin/env python3
"""Generate clock/lunar.txt (lunar date, festivals, solar terms).

Needs: pip install lunar_python
Usage: PYTHONPATH=... python3 scripts/gen-lunar.py clock/lunar.txt
Covers 2025-01-01 .. 2040-12-31. One line per date:
  YYYYMMDD|农历<干支>年<月>月<日> · <节/气> ...
"""
import sys
from datetime import date, timedelta

from lunar_python import Solar

SOLAR = {
    (1, 1): "元旦", (2, 14): "情人节", (3, 8): "妇女节", (3, 12): "植树节",
    (3, 15): "消费者权益日", (4, 1): "愚人节", (5, 1): "劳动节", (5, 4): "青年节",
    (6, 1): "儿童节", (7, 1): "建党节", (8, 1): "建军节", (9, 10): "教师节",
    (10, 1): "国庆节", (10, 31): "万圣节前夜", (11, 1): "万圣节",
    (12, 24): "平安夜", (12, 25): "圣诞节",
}
RENAME = {"元旦节": "元旦", "龙头节": "龙抬头"}


def main(out_path):
    lines = []
    d = date(2025, 1, 1)
    end = date(2040, 12, 31)
    while d <= end:
        s = Solar.fromYmd(d.year, d.month, d.day)
        l = s.getLunar()
        lunar_text = "农历%s年%s月%s" % (
            l.getYearInGanZhi(), l.getMonthInChinese(), l.getDayInChinese())
        tags = []
        for f in l.getFestivals():
            f = RENAME.get(f, f)
            if f not in tags:
                tags.append(f)
        if d.month == 12 and d.day == 23:
            tags.append("小年")
        sf = SOLAR.get((d.month, d.day))
        if sf and sf not in tags:
            tags.append(sf)
        jq = l.getJieQi()
        if jq and jq not in tags:
            tags.append(jq)
        if tags:
            lunar_text += " · " + " · ".join(tags)
        lines.append("%s|%s" % (d.strftime("%Y%m%d"), lunar_text))
        d += timedelta(days=1)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(len(lines), "lines ->", out_path)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "clock/lunar.txt")
