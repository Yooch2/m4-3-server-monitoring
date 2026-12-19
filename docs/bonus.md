# 보너스 과제 2가지

미션 5절의 보너스 두 건을 모두 구현했다. 미션 문구는 「보너스 과제는 아래 항목을
**모두 완료한 경우에만** 크레딧이 지급됩니다」 이므로 둘 다 했다.

| 미션이 요구한 것 | 구현 위치 | 확인 명령 |
|---|---|---|
| 관제 로그의 CPU·MEM·DISK 평균·최대·최소·표본 수를 한 화면에 출력 | `bin/report.sh` | `~/agent-app/bin/report.sh` |
| 시작·종료 시각으로 구간 분석 (선택 항목) | `bin/report.sh` 의 `--from` / `--to` | `report.sh --from '2026-12-18 14:30:00' --to '2026-12-18 14:40:00'` |
| 7일 지난 로그를 압축해 `archive/` 로 이동 | `bin/archive-logs.sh` | `~/agent-app/bin/archive-logs.sh` |
| 30일 지난 압축 파일 삭제 | `bin/archive-logs.sh` | 같음 |
| 디렉토리 없음·권한 부족·대상 0개 예외 처리 | `bin/archive-logs.sh` 앞부분 | 아래 2-3절 |

두 스크립트 모두 `monitor.sh` 와 같은 자리(`$AGENT_HOME/bin/`)에 같은 권한
(소유자 `agent-dev`, 그룹 `agent-core`, 750)으로 두었고 `agent-admin` 으로 실행한다.

---

## 1. 보너스 1 — 관제 로그 요약 리포트

> 배움 포인트 (미션 문구): **"쌓아 둔 기록을 한 장으로 줄여 보면 로그가 운영 판단 자료로
> 사용되는 과정을 확인할 수 있다."**

### 어떻게 만들었나

요구사항 5 가 쌓은 `/var/log/agent-app/monitor.log` 를 그대로 읽는다. 줄 형식은 이것뿐이다.

```
[2026-12-18 14:50:02] PID:4063 CPU:2.4% MEM:12.5% DISK_USED:3%
```

이 줄에서 시각과 사용률 세 개를 꺼내 평균·최대·최소·표본 수를 센다. 계산은 `awk` 한 번으로 끝낸다.
파일을 메모리에 다 올리지 않고 한 줄씩 지나가며 합계와 최댓값·최솟값만 들고 가기 때문에
로그가 아무리 길어져도 쓰는 메모리는 같다.

시각 비교는 문자열끼리 그대로 한다. `YYYY-MM-DD HH:MM:SS` 는 자리수가 고정이라
**사전순이 곧 시간순**이어서, 날짜를 숫자로 바꾸는 변환 없이 구간을 자를 수 있다.

```awk
if (match($0, /^\[[0-9-]+ [0-9:]+\]/) == 0) { skipped++; next }
ts = substr($0, 2, RLENGTH - 2)
if (from != "" && ts < from) next
if (to   != "" && ts > to)   next
```

형식이 맞지 않는 줄은 세지 않고 몇 줄을 건너뛰었는지 따로 알려 준다.
구현 도중 `collect_usage` 가 비어 있던 때 `CPU:%` 처럼 값이 빈 줄이 남은 적이 있는데,
그런 줄이 평균에 0 으로 섞여 들어가면 수치가 조용히 틀어지기 때문이다.

### 실제 실행 결과

```
agent-admin@devbox:/var/log/agent-app$ wc -l monitor.log
50 monitor.log
agent-admin@devbox:/var/log/agent-app$ ~/agent-app/bin/report.sh
====== MONITOR LOG SUMMARY ======
Log file  : /var/log/agent-app/monitor.log
Period    : 2026-12-18 14:06:46 ~ 2026-12-18 14:50:02
Samples   : 50
---------------------------------
                AVG      MAX      MIN
CPU  (%)        2.1      3.2      0.5
MEM  (%)       11.3     13.6      9.3
DISK (%)        3.0      3.0      3.0
=================================
agent-admin@devbox:/var/log/agent-app$ ~/agent-app/bin/report.sh --from '2026-12-18 14:30:00' --to '2026-12-18 14:40:00'
====== MONITOR LOG SUMMARY ======
Log file  : /var/log/agent-app/monitor.log
Period    : 2026-12-18 14:30:02 ~ 2026-12-18 14:39:47
Samples   : 14
---------------------------------
                AVG      MAX      MIN
CPU  (%)        2.4      2.8      1.7
MEM  (%)       11.4     13.6      9.9
DISK (%)        3.0      3.0      3.0
=================================
agent-admin@devbox:/var/log/agent-app$ ~/agent-app/bin/report.sh --from '2026-01-01 00:00:00' --to '2026-01-02 00:00:00'
====== MONITOR LOG SUMMARY ======
Log file  : /var/log/agent-app/monitor.log
Samples   : 0
구간에 해당하는 줄이 없다. (--from 2026-01-01 00:00:00 --to 2026-01-02 00:00:00)
agent-admin@devbox:/var/log/agent-app$ echo $?
1
agent-admin@devbox:/var/log/agent-app$ ~/agent-app/bin/report.sh --file /var/log/agent-app/nope.log
로그를 읽을 수 없다: /var/log/agent-app/nope.log
읽을 권한이 있는 계정으로 실행한다 (예: sudo -u agent-admin /home/agent-admin/agent-app/bin/report.sh)
agent-admin@devbox:/var/log/agent-app$ echo $?
1
```

네 가지를 확인할 수 있다.

- **전체 구간**: 50개 표본, CPU 평균 2.1%(최대 3.2 / 최소 0.5), MEM 평균 11.3%, DISK 3.0%
- **구간 지정**: `14:30` ~ `14:40` 으로 자르니 표본이 14개로 줄고 `Period` 도 그 안으로 좁혀졌다
- **해당 줄이 없는 구간**: 표본 0 을 알리고 종료 코드 `1`
- **읽을 수 없는 파일**: 어느 계정으로 실행하면 되는지까지 알려 주고 종료 코드 `1`

### 이 수치로 무엇을 판단할 수 있나

이 표가 보여 주는 것은 **"평소 값"** 이다. 로그를 한 줄씩 보면 그때그때 숫자만 보이지만,
50개를 모아 보면 이 서버의 CPU 는 평소 2% 언저리이고 최대로 튀어도 3.2% 라는 것이 드러난다.
그러면 CPU 임계값 20% 는 평소보다 한참 높아서 **실제 이상이 있을 때만 울리는 값**이라고 말할 수 있다.

반대로 메모리는 평균 11.3%, 최소 9.3% 라서 **임계값 10% 가 평소 값 한가운데에 있다.**
경고가 매번 뜨는 이유가 메모리가 위험해서가 아니라 기준선이 낮아서임을 이 표가 보여 준다.
운영이라면 이 숫자를 근거로 임계값을 15% 쯤으로 올리자고 말할 수 있다.
임계값을 정하려면 먼저 평소 값을 알아야 하고, 그 평소 값이 바로 쌓아 둔 로그에서 나온다.

디스크는 최대와 최소가 모두 3.0% 로 같다. 관측한 43분 동안 전혀 늘지 않았다는 뜻이다.
로그가 쌓이는 속도가 디스크 크기에 비해 아주 느리다는 것이고, 그래서 요구사항 7 의
용량 관리가 당장은 발동하지 않는다는 것도 같이 알 수 있다.

### 하루치가 쌓인 뒤 다시 본 것

위 표는 44분 동안 모은 50개 표본이다. 서버를 그대로 두고 하루가 지난 뒤 다시 돌려 봤다.

```
agent-admin@devbox:/var/log/agent-app$ ~/agent-app/bin/report.sh
====== MONITOR LOG SUMMARY ======
Log file  : /var/log/agent-app/monitor.log
Period    : 2026-12-18 14:06:46 ~ 2026-12-19 11:21:02
Samples   : 122
---------------------------------
                AVG      MAX      MIN
CPU  (%)        2.3      4.5      0.4
MEM  (%)       11.4     13.6      9.3
DISK (%)        3.0      3.0      3.0
=================================

```

표본이 122개로 늘고 구간이 약 21시간이 되자 **CPU 최댓값이 3.2% 에서 4.5% 로 올라갔다.**
44분만 봤을 때는 보이지 않던 봉우리가 더 긴 구간에는 들어 있었다는 뜻이다.
평균은 2.1% 에서 2.3% 로 거의 그대로다.

이것이 기록을 오래 쌓아 두는 이유다. 짧게 보면 "이 서버는 늘 2% 대"로 보이지만,
하루치를 보면 가끔 두 배 가까이 튀는 순간이 있다는 것을 알 수 있다.
임계값을 정할 때 보아야 하는 것은 평균이 아니라 **최댓값이 어디까지 올라가는가**다.
그래도 4.5% 는 임계값 20% 와 한참 떨어져 있으니 CPU 쪽은 여유가 있다고 말할 수 있다.

### 선택 항목까지 한 이유

구간 지정(`--from` / `--to`)은 미션이 "선택"이라고 한 항목인데 넣었다.
장애가 났을 때 보고 싶은 것은 전체 평균이 아니라 **그 시간대의 값**이기 때문이다.
전체 평균만 보면 짧게 튄 구간이 긴 정상 구간에 묻혀서 보이지 않는다.
실제로 위 두 출력을 비교하면 같은 로그인데 표본 수와 최솟값이 달라진다.

---

## 2. 보너스 2 — 시간을 기준으로 삼는 보존 정책

> 배움 포인트 (미션 문구): **"용량을 기준으로 삼는 요구사항 7과 짝을 이루어 시간을 기준으로
> 삼는 보존 정책을 나란히 다루게 된다."**

### 요구사항 7과 어떻게 짝이 되는가

두 정책이 맡는 구간이 다르다.

| | 기준 | 하는 일 | 대상 |
|---|---|---|---|
| 요구사항 7 (`monitor.sh` 안) | **크기** 10MB | 번호를 밀어 올려 `.1` ~ `.9` 로 보관, 10개 초과분은 버림 | 지금 쓰는 `monitor.log` |
| 보너스 2 (`archive-logs.sh`) | **시간** 7일 / 30일 | 오래된 회전본을 압축해 `archive/` 로 옮기고, 더 오래된 압축본은 삭제 | 회전이 끝난 `.1` ~ `.9` |

지금 쓰고 있는 `monitor.log` 는 건드리지 않는다. 쓰는 중인 파일을 옮기면
그 순간 기록이 끊기기 때문이다. 회전이 끝나 더 이상 쓰이지 않는 파일만 다룬다.

찾는 조건은 `*.log.*` 다. `monitor.log.1` 과 `monitor-warn.log.1` 은 걸리고
`monitor.log` 자신은 뒤에 번호가 없어서 걸리지 않는다. `-maxdepth 1` 로 `archive/` 안은
다시 훑지 않게 했다. 그러지 않으면 방금 옮긴 압축 파일을 또 압축하려 든다.

### 실제 실행 결과 — 압축과 삭제

```
agent-admin@devbox:/var/log/agent-app$ ls archive/
agent-admin@devbox:/var/log/agent-app$ ~/agent-app/bin/archive-logs.sh
[2026-12-18 14:07:39] 압축 대상 없음 (7일이 지난 회전 로그가 없다)
[2026-12-18 14:07:39] 삭제 대상 없음 (30일이 지난 압축 파일이 없다)
[2026-12-18 14:07:39] 정리 끝. 압축 0건 / 삭제 0건 / 실패 0건
agent-admin@devbox:/var/log/agent-app$ echo 'rotated-old-log' > monitor.log.1
agent-admin@devbox:/var/log/agent-app$ touch -d '8 days ago' monitor.log.1
agent-admin@devbox:/var/log/agent-app$ ls -l --time-style=+%Y-%m-%d monitor.log.1
-rw-r--r-- 1 agent-admin agent-core 16 2026-12-10 monitor.log.1
agent-admin@devbox:/var/log/agent-app$ ~/agent-app/bin/archive-logs.sh
[2026-12-18 14:07:48] 압축해 옮겼다: monitor.log.1 -> monitor.log.1.20261210.gz
[2026-12-18 14:07:48] 삭제 대상 없음 (30일이 지난 압축 파일이 없다)
[2026-12-18 14:07:48] 정리 끝. 압축 1건 / 삭제 0건 / 실패 0건
agent-admin@devbox:/var/log/agent-app$ ls -l archive/
total 4
-rw-r--r-- 1 agent-admin agent-core 50 Dec 18 14:07 monitor.log.1.20261210.gz
agent-admin@devbox:/var/log/agent-app$ zcat archive/monitor.log.1.*.gz
rotated-old-log
agent-admin@devbox:/var/log/agent-app$ touch -d '31 days ago' archive/monitor.log.1.*.gz
agent-admin@devbox:/var/log/agent-app$ ~/agent-app/bin/archive-logs.sh
[2026-12-18 14:07:57] 압축 대상 없음 (7일이 지난 회전 로그가 없다)
[2026-12-18 14:07:57] 오래된 압축 파일을 지웠다: monitor.log.1.20261210.gz
[2026-12-18 14:07:57] 정리 끝. 압축 0건 / 삭제 1건 / 실패 0건
agent-admin@devbox:/var/log/agent-app$ ls archive/
```

세 번 실행한 결과가 차례로 나온다.

1. **대상이 0개일 때**: 보관 디렉토리를 만들고 "압축 대상 없음"·"삭제 대상 없음" 을 알린 뒤
   **종료 코드 0** 으로 끝난다. 할 일이 없는 것은 오류가 아니다.
2. **7일이 지난 회전 로그가 있을 때**: `monitor.log.1` 을
   `monitor.log.1.20261210.gz` 로 압축해 옮겼다. 파일명에 붙은 날짜는 **그 파일이 마지막으로
   기록된 날**(`date -r`)이지 압축한 날이 아니다. 옮긴 뒤에 원본은 지운다.
   `zcat` 으로 내용이 그대로인 것을 확인했다.
3. **30일이 지난 압축 파일이 있을 때**: 그 파일을 지우고 `archive/` 가 다시 비었다.

날짜를 만들 때는 `touch -d '8 days ago'` 로 파일 시각을 과거로 돌렸다.
실습 기간이 짧아 7일·30일이 실제로 지나가기를 기다릴 수 없기 때문이다.

### 2-3. 예외 세 가지를 실제로 만들어 확인

미션이 "디렉토리가 없거나 권한이 모자라거나 대상 파일이 0개인 경우의 예외 처리를 함께 둔다"
고 한 세 가지를 각각 만들어 봤다. 대상 0개는 위 1번에서 이미 확인했고, 나머지 둘이다.

```
agent-admin@devbox:/var/log/agent-app$ ls -ld archive
drwxrws--- 2 agent-admin agent-core 4096 Dec 18 14:07 archive
agent-admin@devbox:/var/log/agent-app$ chmod 500 archive
agent-admin@devbox:/var/log/agent-app$ ls -ld archive
dr-x--S--- 2 agent-admin agent-core 4096 Dec 18 14:07 archive
agent-admin@devbox:/var/log/agent-app$ ~/agent-app/bin/archive-logs.sh
[2026-12-18 14:08:59] 보관 디렉토리에 쓸 수 없다(권한 부족): /var/log/agent-app/archive
agent-admin@devbox:/var/log/agent-app$ echo $?
1
agent-admin@devbox:/var/log/agent-app$ chmod 2770 archive
agent-admin@devbox:/var/log/agent-app$ rmdir archive
agent-admin@devbox:/var/log/agent-app$ ~/agent-app/bin/archive-logs.sh
[2026-12-18 14:09:08] 보관 디렉토리를 만들었다: /var/log/agent-app/archive
[2026-12-18 14:09:08] 압축 대상 없음 (7일이 지난 회전 로그가 없다)
[2026-12-18 14:09:08] 삭제 대상 없음 (30일이 지난 압축 파일이 없다)
[2026-12-18 14:09:08] 정리 끝. 압축 0건 / 삭제 0건 / 실패 0건
agent-admin@devbox:/var/log/agent-app$ ls -ld archive
drwxr-sr-x 2 agent-admin agent-core 4096 Dec 18 14:09 archive
```

- **권한이 모자랄 때**: 보관 디렉토리를 `500` 으로 바꿔 쓸 수 없게 하자
  "보관 디렉토리에 쓸 수 없다(권한 부족)" 을 알리고 **종료 코드 1** 로 끝났다.
  이때 **원본 로그를 지우지 않는다.** 압축에 실패했는데 원본까지 지우면 기록이 사라지기 때문에,
  `gzip` 과 `rm` 을 `&&` 로 묶어 압축이 성공한 경우에만 원본을 지우게 했다.
- **디렉토리가 없을 때**: `rmdir` 로 지운 뒤 실행하면 스스로 만들고 하던 일을 계속한다.

디렉토리를 만들 때 `umask` 를 `007` 로 둔 이유가 있다. 그냥 만들면 실행 계정의 `umask`(022) 를
따라 `755` 가 되어 **상위 로그 디렉토리(2770)보다 느슨해진다.** 처음에 실제로 그렇게 만들어졌다.
로그에는 서버 상태가 담기므로 상위와 같은 수준으로 맞추는 쪽이 맞다고 봤다.

```bash
if ( umask 007; mkdir -p "$ARCHIVE_DIR" ) 2>/dev/null; then
```

### 자동 실행

보존 정책도 cron 에 걸었다. 정책은 사람이 기억해서 돌리는 것이 아니라 알아서 돌아야 한다.
점검은 매분이지만 이쪽은 날짜 단위라 하루 한 번이면 된다.

```
30 3 * * * /home/agent-admin/agent-app/bin/archive-logs.sh >> /var/log/agent-app/archive-run.log 2>&1
```

실행 기록을 `archive-run.log` 로 남긴다. 이 이름에는 `.log.` 가 들어가지 않으므로
스스로 압축 대상이 되지 않는다. 처음에 `archive.log` 로 하려다 그 점을 확인하고 정했다.

> 미션이 요구한 것은 "보존 정책을 만든다" 까지이고 cron 등록은 요구에 없다.
> 요구를 넘어선 부분이라 여기 적어 둔다.

### 한계

- 7일·30일이 실제로 지나간 것을 본 적은 없다. `touch -d` 로 파일 시각을 과거로 돌려
  확인했을 뿐이다. 실습 기간 안에 그 시간이 흐르지 않는다.
- 압축은 `gzip` 기본 압축률을 쓴다. 로그는 같은 형식이 반복돼 잘 줄어드는 편인데,
  확인용으로 만든 파일이 16바이트짜리라 압축 후가 오히려 커졌다(50바이트).
  gzip 헤더 때문이고 실제 10MB 짜리라면 반대가 된다. 실측하지 않은 값은 적지 않는다.
- 같은 날짜의 같은 이름이 이미 있으면 덮어쓰지 않고 `-2`, `-3` 을 붙인다.
  회전이 하루에 여러 번 일어나면 그렇게 된다.
