#!/bin/bash
# 관제 스크립트 뼈대. 미션 「컴퓨터가 알아서 자기 상태를 점검하게 만들기」 의 제공 자료다.
#
# 이 파일에는 함수 틀과 조건 분기 형태와 로그 추가 기록 한 줄과 종료 코드 자리만 있다.
# 무엇을 점검하고 무엇을 비정상으로 볼지, 사용률을 어떻게 구할지는 비어 있다.
# 「채운다」 라고 적힌 자리를 자기 서버에 맞게 채운 뒤 $AGENT_HOME/bin/monitor.sh 로 둔다.
# 함수마다 쓸 만한 명령의 이름만 후보로 적어 두었다. 어느 것을 쓸지와 무엇을 비정상으로 볼지는 직접 정한다.
# 그대로 실행하면 모든 점검이 정상으로 끝나고 값이 빈 로그 줄 하나가 남는다. 채워 가면서 무엇이 바뀌는지 본다.

# ---------------------------------------------------------------
# 1. 경로와 값
#    스케줄 실행은 로그인 셸의 환경 변수를 물려받지 않으므로 여기서 직접 정한다 (요구사항 6).
# ---------------------------------------------------------------
# cron 은 로그인 셸의 환경 변수도 PATH 도 물려주지 않는다.
# ss 는 /usr/bin 이라 cron 기본 PATH 로도 닿지만 ufw 는 /usr/sbin 이라 닿지 않는다. 그래서 여기서 직접 정한다.
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

AGENT_HOME="/home/agent-admin/agent-app"    # 선행 미션 m4-2 에서 정한 절대 경로. 제공 애플리케이션이 놓인 자리다.
APP_BIN="agent-app-linux-arm64"             # 이 서버는 uname -m 이 aarch64 다. x86_64 서버라면 agent-app-linux-x86 으로 바꾼다.
LOG_FILE="/var/log/agent-app/monitor.log"   # 요구사항 5 가 정한 로그 파일
WARN_FILE="/var/log/agent-app/monitor-warn.log"  # 요구사항 4 가 정한 경고 전용 파일
PORT="15034"                                # 요구사항 2 가 정한 관제 대상 포트
CPU_LIMIT="20"                              # 요구사항 4 가 정한 임계값 셋 (%)
MEM_LIMIT="10"
DISK_LIMIT="80"
MAX_SIZE=$((10 * 1024 * 1024))              # 요구사항 7 이 정한 파일 하나의 최대 크기 (10MB)
MAX_KEEP=10                                 # 요구사항 7 이 정한 보관 개수. monitor.log 를 포함해 센다.

# 점검과 수집 결과를 담는 변수. 함수 안에서 값을 넣고 아래 분기와 로그 줄이 읽는다.
PID=""
CPU=""
MEM=""
DISK=""

# ---------------------------------------------------------------
# 1-1. 경고 기록
#    요구사항 4 는 종류에 관계없이 모든 경고를 경고 전용 파일에 남기라고 한다.
#    cron 실행은 콘솔 출력이 어디에도 남지 않으므로 실제 기록은 파일 쪽이다.
# ---------------------------------------------------------------
record_warn() {                                 # 경고 전용 파일에만 한 줄 남긴다
    printf '[%s] [WARNING] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$WARN_FILE"
}

warn() {                                        # 콘솔과 경고 전용 파일 양쪽에 남긴다
    echo "[WARNING] $1"
    record_warn "$1"
}

# ---------------------------------------------------------------
# 2. 함수 틀
#    함수는 정상이면 return 0, 비정상이면 return 1 로 끝낸다. 호출한 쪽이 그 값으로 분기한다.
# ---------------------------------------------------------------
check_process() {
    # 이름(comm)은 커널이 15자까지만 보관해 agent-app-linux-arm64 가 agent-app-linux 로 잘린다.
    # 그래서 이름 조회로는 못 찾고(pgrep agent-app-linux-arm64 -> 종료 코드 1),
    # 전체 명령줄을 보는 -f 로 조회한다. 패턴에 실행 경로를 통째로 넣어 다른 프로세스와 겹치지 않게 한다.
    # -u agent-admin 으로 좁히는 이유는 앱을 띄운 root 소유 sudo ... nohup 래퍼도 같은 패턴에 걸리기 때문이다.
    PID="$(pgrep -u agent-admin -f "$AGENT_HOME/$APP_BIN" | head -n 1)"
    [ -n "$PID" ]
}

check_port() {
    # 리슨 중인 소켓을 직접 조회한다. ps 목록을 걸러 보는 방식은 거르는 명령 자신이 목록에 잡혀
    # 대상이 멈춰도 한 줄이 남는다. -t TCP / -l 리슨만 / -n 포트를 숫자 그대로.
    # 뒤에 공백을 붙여 15034 로 시작하는 다른 포트(예: 150340)가 섞이지 않게 한다.
    ss -tln | grep -q ":$PORT "
}

check_firewall() {
    # ufw status 는 관리자 권한을 요구하지만 선행 미션에서 agent-admin 에만
    # NOPASSWD 로 허용해 두었다. -n 은 암호를 물어야 하면 묻지 않고 바로 실패하게 한다.
    # 그래야 cron 처럼 입력 장치가 없는 자리에서 멈추지 않는다.
    # 권한이 없는 계정으로 돌리면 이 함수는 늘 실패해 방화벽이 켜져 있어도 경고가 매번 남는다.
    # /etc/ufw/ufw.conf 의 ENABLED 를 읽는 방법도 있으나 그 값은 부팅 시 시작 여부다.
    # 이 서버를 다시 띄운 직후 ufw.conf 는 ENABLED=yes 인데 ufw status 는 inactive 였다 (실측).
    sudo -n ufw status 2>/dev/null | grep -q '^Status: active'
}

collect_usage() {
    # CPU: /proc/stat 의 첫 줄을 1초 간격으로 두 번 읽어 그 사이의 변화량으로 구한다.
    #      이 줄의 숫자는 부팅 이후 누적값이라 한 번만 읽으면 부팅 이후 평균이 나온다.
    #      전체 변화량에서 idle 변화량을 뺀 만큼이 그 1초 동안 일한 비율이다.
    local u1 n1 s1 i1 u2 n2 s2 i2
    read -r _ u1 n1 s1 i1 _ < /proc/stat
    sleep 1
    read -r _ u2 n2 s2 i2 _ < /proc/stat
    CPU="$(awk -v t="$(( (u2+n2+s2+i2) - (u1+n1+s1+i1) ))" -v d="$(( i2-i1 ))" \
        'BEGIN { if (t <= 0) printf "0.0"; else printf "%.1f", (t-d)*100/t }')"

    # MEM: MemAvailable 은 캐시 중 회수 가능한 몫까지 센 "지금 더 쓸 수 있는 양"이다.
    #      MemTotal 에서 그만큼을 뺀 비율이 실제 사용률이다. free 의 used 열과 달리 캐시를 사용 중으로 치지 않는다.
    MEM="$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2}
        END { if (t <= 0) printf "0.0"; else printf "%.1f", (t-a)*100/t }' /proc/meminfo)"

    # DISK: 루트 파티션의 사용률. -P 는 장치 이름이 길어도 한 줄로 내보내 열 번호가 밀리지 않게 한다.
    DISK="$(df -P / | awk 'NR==2 { sub(/%/, "", $5); print $5 }')"
}

# ---------------------------------------------------------------
# 3. 조건 분기 형태
#    실패로 끝낼 것과 경고만 남길 것을 여기서 나눈다.
# ---------------------------------------------------------------
echo "====== SYSTEM MONITOR RESULT ======"
echo "[HEALTH CHECK]"

if check_process; then
    printf "Checking process '%s' ... [OK] (PID: %s)\n" "$APP_BIN" "$PID"
else
    printf "Checking process '%s' ... [FAIL]\n" "$APP_BIN"
    record_warn "process '$APP_BIN' not running"
    echo "[ERROR] health check failed"
    exit 1                                  # 종료 코드 자리. 비정상이면 1 로 끝내고 $LOG_FILE 줄은 남기지 않는다.
                                            # 무엇이 비정상이었는지는 $WARN_FILE 에 한 줄 남긴다 (요구사항 2).
fi

if check_port; then
    printf 'Checking port %-26s ... [OK]\n' "$PORT"
else
    printf 'Checking port %-26s ... [FAIL]\n' "$PORT"
    record_warn "port $PORT is not listening"
    echo "[ERROR] health check failed"
    exit 1                                  # 프로세스 쪽과 같다. $WARN_FILE 에 한 줄 남기고 1 로 끝낸다 (요구사항 2).
fi

echo "[STATUS CHECK]"
if check_firewall; then
    echo "Checking firewall ... [OK]"
else
    echo "Checking firewall ... [FAIL]"
    warn "firewall inactive"                # 경고만 남기고 계속 간다. 종료하지 않는다.
fi

collect_usage

echo "[RESOURCE MONITORING]"
printf 'CPU Usage : %s%%\n' "$CPU"
printf 'MEM Usage : %s%%\n' "$MEM"
printf 'DISK Used : %s%%\n' "$DISK"

# 임계값 비교는 세 번 같은 꼴이다. CPU 와 MEM 은 소수점이 있어 셸의 [ -gt ] 로는 비교할 수 없다.
# ( [ "21.1" -gt 20 ] 은 정수가 아니라는 오류로 끝난다. ) 그래서 awk 로 수치 비교를 맡긴다.
# 경고는 warn 이 콘솔과 $WARN_FILE 양쪽에 남긴다 (요구사항 4).
# 스케줄이 실행할 때는 콘솔 출력이 어디에도 남지 않으므로 그 파일이 없으면 경고가 사라진다.
# 메모리는 임계값 10% 가 유휴 상태의 사용률보다 낮아 부하 없이도 경고가 찍힌다.
over() { awk -v v="$1" -v l="$2" 'BEGIN { exit !(v > l) }'; }

if over "$CPU" "$CPU_LIMIT"; then
    warn "CPU threshold exceeded ($CPU% > $CPU_LIMIT%)"
fi

if over "$MEM" "$MEM_LIMIT"; then
    warn "MEM threshold exceeded ($MEM% > $MEM_LIMIT%)"
fi

if over "$DISK" "$DISK_LIMIT"; then
    warn "DISK threshold exceeded ($DISK% > $DISK_LIMIT%)"
fi

# ---------------------------------------------------------------
# 3-1. 로그 용량 관리 (요구사항 7)
#    한 줄 쓰기 직전에 크기를 보고 한도를 넘었으면 번호를 하나씩 밀어 올린다.
#    monitor.log 와 .1 부터 .9 까지 해서 파일은 최대 10 개가 된다.
#    외부 도구(logrotate)를 쓰지 않은 이유는 README 와 수행 내역서에 적었다.
# ---------------------------------------------------------------
rotate_log() {
    local f="$1" i
    [ -f "$f" ] || return 0
    [ "$(stat -c %s "$f")" -lt "$MAX_SIZE" ] && return 0

    rm -f "$f.$((MAX_KEEP - 1))"                        # 가장 오래된 것부터 버린다
    for (( i = MAX_KEEP - 2; i >= 1; i-- )); do         # .8 -> .9, .7 -> .8 ... .1 -> .2
        [ -f "$f.$i" ] && mv "$f.$i" "$f.$((i + 1))"
    done
    mv "$f" "$f.1"                                     # 지금 파일을 .1 로 내리고 새 파일로 이어 쓴다
    return 0
}

# ---------------------------------------------------------------
# 4. 로그 추가 기록 한 줄
#    >> 는 파일 끝에 덧붙인다. > 로 쓰면 매번 덮어써서 누적되지 않는다. 포맷은 요구사항 5 의 것이다.
# ---------------------------------------------------------------
rotate_log "$LOG_FILE"
rotate_log "$WARN_FILE"                     # 요구사항은 monitor.log 만 정했으나 경고 파일도 같은 정책으로 둔다

printf '[%s] PID:%s CPU:%s%% MEM:%s%% DISK_USED:%s%%\n' \
    "$(date '+%Y-%m-%d %H:%M:%S')" "$PID" "$CPU" "$MEM" "$DISK" >> "$LOG_FILE"

echo "[INFO] Log appended: $LOG_FILE"

# ---------------------------------------------------------------
# 5. 종료 코드 자리
#    여기까지 왔으면 정상이다.
# ---------------------------------------------------------------
exit 0
