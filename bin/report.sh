#!/bin/bash
# 보너스 1. 관제 로그를 읽어 사용률 3종의 평균, 최대, 최소, 표본 수를 한 화면으로 요약한다.
#
# 사용법:
#   report.sh                                   전체 구간
#   report.sh --from '2026-12-18 13:00:00'      그 시각부터
#   report.sh --from '...' --to '2026-12-18 14:00:00'
#
# 읽는 것은 요구사항 5 가 쌓은 로그뿐이다. 줄 형식은 아래와 같다.
#   [2026-12-18 13:50:48] PID:765 CPU:1.9% MEM:12.3% DISK_USED:3%
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

LOG_FILE="/var/log/agent-app/monitor.log"
FROM=""
TO=""

while [ $# -gt 0 ]; do
    case "$1" in
        --from) FROM="$2"; shift 2 ;;
        --to)   TO="$2";   shift 2 ;;
        --file) LOG_FILE="$2"; shift 2 ;;
        -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
        *) echo "모르는 옵션: $1" >&2; exit 2 ;;
    esac
done

if [ ! -r "$LOG_FILE" ]; then
    echo "로그를 읽을 수 없다: $LOG_FILE" >&2
    echo "읽을 권한이 있는 계정으로 실행한다 (예: sudo -u agent-admin $0)" >&2
    exit 1
fi

# 시각 비교는 문자열 그대로 한다. YYYY-MM-DD HH:MM:SS 는 자리수가 고정이라
# 사전순이 곧 시간순이라 날짜를 숫자로 바꾸지 않아도 구간을 자를 수 있다.
awk -v from="$FROM" -v to="$TO" -v file="$LOG_FILE" '
function fmt(n) { return (n == int(n)) ? sprintf("%d", n) : sprintf("%.1f", n) }
{
    # [2026-12-18 13:50:48] 에서 대괄호 안의 시각을 꺼낸다
    if (match($0, /^\[[0-9-]+ [0-9:]+\]/) == 0) { skipped++; next }
    ts = substr($0, 2, RLENGTH - 2)
    if (from != "" && ts < from) next
    if (to   != "" && ts > to)   next

    # CPU:1.9% MEM:12.3% DISK_USED:3% 에서 숫자만 꺼낸다
    if (match($0, /CPU:[0-9.]+/)      == 0) { skipped++; next }
    c = substr($0, RSTART + 4, RLENGTH - 4) + 0
    if (match($0, /MEM:[0-9.]+/)      == 0) { skipped++; next }
    m = substr($0, RSTART + 4, RLENGTH - 4) + 0
    if (match($0, /DISK_USED:[0-9.]+/) == 0) { skipped++; next }
    d = substr($0, RSTART + 10, RLENGTH - 10) + 0

    n++
    cs += c; ms += m; ds += d
    if (n == 1) { cmax = cmin = c; mmax = mmin = m; dmax = dmin = d; first = ts }
    if (c > cmax) cmax = c; if (c < cmin) cmin = c
    if (m > mmax) mmax = m; if (m < mmin) mmin = m
    if (d > dmax) dmax = d; if (d < dmin) dmin = d
    last = ts
}
END {
    printf "====== MONITOR LOG SUMMARY ======\n"
    printf "Log file  : %s\n", file
    if (n == 0) {
        printf "Samples   : 0\n"
        printf "구간에 해당하는 줄이 없다."
        if (from != "" || to != "") printf " (--from %s --to %s)", from, to
        printf "\n"
        if (skipped > 0) printf "형식이 맞지 않아 건너뛴 줄: %d\n", skipped
        exit 1
    }
    printf "Period    : %s ~ %s\n", first, last
    printf "Samples   : %d\n", n
    printf "---------------------------------\n"
    printf "%-10s %8s %8s %8s\n", "", "AVG", "MAX", "MIN"
    printf "%-10s %8s %8s %8s\n", "CPU  (%)",  fmt(cs/n), fmt(cmax), fmt(cmin)
    printf "%-10s %8s %8s %8s\n", "MEM  (%)",  fmt(ms/n), fmt(mmax), fmt(mmin)
    printf "%-10s %8s %8s %8s\n", "DISK (%)",  fmt(ds/n), fmt(dmax), fmt(dmin)
    printf "=================================\n"
    if (skipped > 0) printf "형식이 맞지 않아 건너뛴 줄: %d\n", skipped
}
' "$LOG_FILE"
