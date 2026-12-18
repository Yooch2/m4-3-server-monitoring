#!/bin/bash
# 보너스 2. 시간을 기준으로 삼는 로그 보존 정책.
#   7일이 지난 회전 로그를 압축해 /var/log/agent-app/archive/ 로 옮기고,
#   30일이 지난 압축 파일은 지운다.
#
# 요구사항 7(용량 기준)이 monitor.log 를 monitor.log.1 ... .9 로 밀어 두면
# 이 스크립트가 그중 오래된 것을 압축해 옮긴다. 지금 쓰고 있는 monitor.log 자체는 건드리지 않는다.
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

LOG_DIR="/var/log/agent-app"
ARCHIVE_DIR="$LOG_DIR/archive"
COMPRESS_AFTER_DAYS=7
DELETE_AFTER_DAYS=30

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1"; }

# --- 예외 1: 로그 디렉토리가 없거나 읽을 수 없는 경우 ---
if [ ! -d "$LOG_DIR" ]; then
    log "로그 디렉토리가 없다: $LOG_DIR"
    exit 1
fi

# --- 예외 2: 보관 디렉토리가 없으면 만든다. 권한이 모자라면 여기서 끝낸다 ---
if [ ! -d "$ARCHIVE_DIR" ]; then
    # umask 를 007 로 두고 만든다. 그냥 만들면 실행 계정의 umask(022) 를 따라 755 가 되어
    # 상위 로그 디렉토리(2770)보다 느슨해진다 (실측). setgid 비트는 상위에서 물려받는다.
    if ( umask 007; mkdir -p "$ARCHIVE_DIR" ) 2>/dev/null; then
        log "보관 디렉토리를 만들었다: $ARCHIVE_DIR"
    else
        log "보관 디렉토리를 만들 수 없다(권한 부족): $ARCHIVE_DIR"
        exit 1
    fi
fi
if [ ! -w "$ARCHIVE_DIR" ]; then
    log "보관 디렉토리에 쓸 수 없다(권한 부족): $ARCHIVE_DIR"
    exit 1
fi

# --- 압축 대상: 회전된 로그 중 7일이 지난 것 ---
# -maxdepth 1 로 archive 안을 다시 훑지 않는다. 이름에 .log. 이 들어간 회전본만 고른다.
moved=0
failed=0
while IFS= read -r f; do
    [ -n "$f" ] || continue
    base="$(basename "$f")"
    dest="$ARCHIVE_DIR/$base.$(date -r "$f" '+%Y%m%d').gz"
    # 같은 날짜의 같은 이름이 이미 있으면 덮어쓰지 않고 번호를 붙인다
    n=2
    while [ -e "$dest" ]; do
        dest="$ARCHIVE_DIR/$base.$(date -r "$f" '+%Y%m%d')-$n.gz"
        n=$((n + 1))
    done
    if gzip -c "$f" > "$dest" 2>/dev/null && rm -f "$f" 2>/dev/null; then
        log "압축해 옮겼다: $base -> ${dest#"$ARCHIVE_DIR"/}"
        moved=$((moved + 1))
    else
        log "압축에 실패했다(권한 또는 공간 부족): $base"
        rm -f "$dest" 2>/dev/null
        failed=$((failed + 1))
    fi
done < <(find "$LOG_DIR" -maxdepth 1 -type f -name '*.log.*' -mtime "+$COMPRESS_AFTER_DAYS" 2>/dev/null)

# --- 예외 3: 대상 파일이 0개여도 오류가 아니다 ---
if [ "$moved" -eq 0 ] && [ "$failed" -eq 0 ]; then
    log "압축 대상 없음 (${COMPRESS_AFTER_DAYS}일이 지난 회전 로그가 없다)"
fi

# --- 삭제 대상: 30일이 지난 압축 파일 ---
deleted=0
while IFS= read -r f; do
    [ -n "$f" ] || continue
    if rm -f "$f" 2>/dev/null; then
        log "오래된 압축 파일을 지웠다: $(basename "$f")"
        deleted=$((deleted + 1))
    else
        log "압축 파일을 지울 수 없다(권한 부족): $(basename "$f")"
        failed=$((failed + 1))
    fi
done < <(find "$ARCHIVE_DIR" -maxdepth 1 -type f -name '*.gz' -mtime "+$DELETE_AFTER_DAYS" 2>/dev/null)

if [ "$deleted" -eq 0 ]; then
    log "삭제 대상 없음 (${DELETE_AFTER_DAYS}일이 지난 압축 파일이 없다)"
fi

log "정리 끝. 압축 ${moved}건 / 삭제 ${deleted}건 / 실패 ${failed}건"
[ "$failed" -eq 0 ]
