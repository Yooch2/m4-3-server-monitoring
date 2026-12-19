# m4-3 — 컴퓨터가 알아서 자기 상태를 점검하게 만들기

리눅스 서버에서 돌고 있는 LLM 채팅 애플리케이션을 관제하는 셸 스크립트다.
프로세스·포트·방화벽·시스템 자원을 한 번에 점검하고, 결과를 정해진 형식으로 로그에 쌓고,
cron 에 걸어 사람이 보고 있지 않아도 기록이 남게 했다.

서비스가 멈춘 것과 멈출 조짐이 보이는 것을 구분해서, 앞쪽은 실패로 끝내고 뒤쪽은 경고만 남긴다.

## 어디에 무엇이 있는지

| 물어볼 만한 것 | 설명 위치 | 화면에서 확인하는 법 |
|---|---|---|
| 스크립트 소유자·그룹·권한을 왜 그렇게 두었나 | [수행 내역서 2절](docs/worklog.md#2-스크립트-배치와-권한-요구사항-1) | `ls -l $AGENT_HOME/bin/monitor.sh` |
| 프로세스를 `pgrep -f` 로 찾은 이유 | [수행 내역서 3-4절](docs/worklog.md#3-프로세스와-포트-점검-요구사항-2) · [아래 요약](#점검-명령을-이렇게-고른-이유) | `pgrep agent-app-linux-arm64; echo $?` 가 1 |
| 포트를 `ss` 로 본 이유 | 같은 절 | `ss -tln \| grep 15034` |
| 방화벽을 `sudo -n ufw status` 로 본 이유 | [수행 내역서 4-2절](docs/worklog.md#4-방화벽-경고-처리-요구사항-3) | `sudo -u agent-dev sudo -n ufw status` 가 실패 |
| 실패와 경고를 가른 기준 | [아래 표](#실패로-끝낼-것과-경고만-남길-것) | 앱 종료 시 종료 코드 1, 방화벽 꺼짐 시 0 |
| 임계값 3종이 뜻하는 것 | [수행 내역서 5-2절](docs/worklog.md#5-자원-수집과-임계-경고-요구사항-4) | `./monitor.sh` 의 `[RESOURCE MONITORING]` |
| CPU 사용률을 어떻게 쟀나 | [수행 내역서 5-3절](docs/worklog.md#5-자원-수집과-임계-경고-요구사항-4) | `bin/monitor.sh` 의 `collect_usage` |
| cron 이 실제로 돌았다는 근거 | [수행 내역서 7절](docs/worklog.md#7-cron-자동-실행-요구사항-6) | `wc -l monitor.log` → `sleep 90` → 다시 |
| 로그 용량 관리 방식과 고른 이유 | [수행 내역서 8절](docs/worklog.md#8-로그-용량-관리-요구사항-7) | 11MB 로 키운 뒤 실행 → `.1` 로 회전 |
| 보너스 2건 | [보너스 문서](docs/bonus.md) | `bin/report.sh` · `bin/archive-logs.sh` |
| 못 한 것·한계 | [수행 내역서 11절](docs/worklog.md#11-솔직히-적어-두는-것) | — |

## 폴더 구조

```
.
|-- bin/
|   |-- monitor.sh        관제 스크립트 (서버의 $AGENT_HOME/bin/monitor.sh 사본)
|   |-- report.sh         보너스 1 — 관제 로그 요약 리포트
|   `-- archive-logs.sh   보너스 2 — 시간 기준 로그 보존 정책
|-- docs/
|   |-- worklog.md        수행 내역서 (요구사항별 실행 결과와 확인 명령)
|   `-- bonus.md          보너스 과제 2건
`-- README.md
```

## 실행 방법

### 전제

선행 미션에서 만든 서버에 제공된 `setup.sh` 를 한 번 돌려 환경을 맞춘다.
계정·그룹·디렉토리·방화벽·cron 서비스가 준비되고 애플리케이션이 뜬다.

```bash
sudo bash setup.sh
```

| 값 | 내용 |
|---|---|
| `AGENT_HOME` | `/home/agent-admin/agent-app` |
| 관제 대상 | `$AGENT_HOME/agent-app-linux-arm64` (x86_64 서버면 `-x86`) |
| 관제 포트 | `15034/tcp` |
| 실행 계정 | `agent-admin` (수동·cron 모두) |
| 점검 로그 | `/var/log/agent-app/monitor.log` |
| 경고 로그 | `/var/log/agent-app/monitor-warn.log` |

### 배치

```bash
sudo mkdir -p /home/agent-admin/agent-app/bin
sudo install -o agent-dev -g agent-core -m 750 bin/monitor.sh /home/agent-admin/agent-app/bin/monitor.sh
sudo chown agent-admin:agent-core /home/agent-admin/agent-app/bin
sudo chmod 751 /home/agent-admin/agent-app/bin
```

소유자는 `agent-dev`, 그룹은 `agent-core`, 권한은 `750` 이다.
실행 계정 `agent-admin` 이 `agent-core` 그룹에 들어 있어서 그룹 권한 `r-x` 로 실행한다.
`bin` 디렉토리를 `751` 로 둔 이유는 [수행 내역서 2절](docs/worklog.md#2-스크립트-배치와-권한-요구사항-1)에 적었다.

### 수동 실행

```bash
sudo -u agent-admin /home/agent-admin/agent-app/bin/monitor.sh
echo $?
```

```
====== SYSTEM MONITOR RESULT ======
[HEALTH CHECK]
Checking process 'agent-app-linux-arm64' ... [OK] (PID: 4063)
Checking port 15034                      ... [OK]
[STATUS CHECK]
Checking firewall ... [OK]
[RESOURCE MONITORING]
CPU Usage : 2.6%
MEM Usage : 13.1%
DISK Used : 3%
[WARNING] MEM threshold exceeded (13.1% > 10%)
[INFO] Log appended: /var/log/agent-app/monitor.log
```

### cron 등록

```bash
sudo crontab -u agent-admin -l
```

```
* * * * * /home/agent-admin/agent-app/bin/monitor.sh > /dev/null 2>&1
30 3 * * * /home/agent-admin/agent-app/bin/archive-logs.sh >> /var/log/agent-app/archive-run.log 2>&1
```

cron 은 로그인 셸의 환경 변수도 `PATH` 도 물려주지 않는다. 그래서 경로와 `PATH` 를
스크립트 안에서 직접 정했다. cron 기본 `PATH` 에 `/usr/sbin` 이 없어서 그대로 두면
`ufw` 를 찾지 못하고 방화벽 경고가 매분 쌓인다.

## 점검 명령을 이렇게 고른 이유

자세한 근거와 실행 화면은 [수행 내역서 3-4절](docs/worklog.md#3-프로세스와-포트-점검-요구사항-2)과
[4-2절](docs/worklog.md#4-방화벽-경고-처리-요구사항-3)에 있다. 요약하면 이렇다.

**프로세스 — `pgrep -u agent-admin -f "$AGENT_HOME/$APP_BIN"`**

커널이 프로세스 이름을 15자까지만 보관해서 `agent-app-linux-arm64` 가 `agent-app-linux` 로
잘린다. 그래서 이름 조회로는 못 찾고(종료 코드 1), 전체 명령줄을 보는 `-f` 가 필요하다.
그런데 `-f` 만 쓰면 앱을 띄울 때 쓴 `sudo ... nohup` 래퍼(root 소유)까지 잡혀서
앱이 죽어도 정상으로 판정될 수 있다. 그래서 `-u agent-admin` 으로 실행 계정을 좁혔다.

`ps aux | grep` 을 쓰지 않은 것은 **거르는 `grep` 자신이 목록에 함께 잡히기** 때문이다.
그러면 대상이 멈춰 있어도 한 줄이 남아 정상으로 읽힌다.

**포트 — `ss -tln | grep -q ":15034 "`**

리슨 중인 소켓을 직접 조회한다. 포트 번호 뒤에 공백을 붙여 `150340` 같은 다른 포트가
섞이지 않게 했다. `nc` 로 접속해 보는 방법은 실제로 연결을 한 번 맺기 때문에
상태만 보면 되는 자리에는 맞지 않다고 봤다.

**방화벽 — `sudo -n ufw status` 의 `Status: active`**

`ufw status` 는 관리자 권한이 필요하지만 선행 미션에서 `agent-admin` 에만 `NOPASSWD` 로
허용해 두었다. `-n` 은 암호를 물어야 하면 묻지 않고 바로 실패하게 한다.
cron 에는 암호를 넣을 화면이 없어서 `-n` 이 없으면 그 자리에서 멈춘다.

`/etc/ufw/ufw.conf` 의 `ENABLED` 를 읽는 방법도 있지만 그 값은 **부팅할 때 켤지를 적어 둔
설정**이지 지금 상태가 아니다. 이 서버를 다시 띄웠을 때 파일은 `ENABLED=yes` 인데
`ufw status` 는 `inactive` 인 상태를 실제로 만났다. 그 상태를 재현해 두 방법이 갈리는 것을
확인한 화면이 [수행 내역서 4-2절](docs/worklog.md#4-방화벽-경고-처리-요구사항-3)에 있다.

**자원 — `/proc/stat` · `/proc/meminfo` · `df -P /`**

CPU 는 `/proc/stat` 을 1초 간격으로 두 번 읽어 그 사이 변화량으로 구한다.
그 줄의 숫자는 부팅 이후 누적값이라 한 번만 읽으면 "지금" 을 알 수 없다.
메모리는 `MemAvailable` 을 기준으로 삼아 캐시를 사용 중으로 치지 않는다.
비교는 `awk` 로 한다. 셸의 `[ -gt ]` 는 정수만 비교해서 `[ "21.1" -gt 20 ]` 이 오류로 끝난다.

## 실패로 끝낼 것과 경고만 남길 것

| 항목 | 처리 | 왜 |
|---|---|---|
| 프로세스 없음 | **종료 코드 1**, 점검 로그 남기지 않음 | 서비스가 지금 멈춰 있다. 더 볼 것이 없다 |
| 포트 리슨 안 함 | **종료 코드 1**, 점검 로그 남기지 않음 | 프로세스가 떠 있어도 요청을 못 받는다 |
| 방화벽 비활성 | 경고만, 계속 진행 | 서비스는 돌고 있다. 열려 있으면 안 되는 포트가 열린 상태라 위험하지만 중단은 아니다 |
| CPU·MEM·DISK 임계 초과 | 경고만, 계속 진행 | 장애로 이어질 조짐이지 장애가 아니다. 한 번 넘었다고 멈출 일이 아니다 |

기준은 **"지금 서비스가 되고 있는가"** 다. 안 되고 있으면 실패로 끝내 사람이 바로 알게 하고,
되고 있으면 기록만 남겨 나중에 추세를 볼 수 있게 한다.
모든 경고는 종류에 관계없이 `monitor-warn.log` 한곳에 모이고, 점검 로그에는 섞이지 않는다.

## 로그

### 형식

```
[2026-12-18 14:50:02] PID:4063 CPU:2.4% MEM:12.5% DISK_USED:3%
```

`PID` 는 관제 대상 프로세스 번호 중 하나, `CPU` 와 `MEM` 은 시스템 전체 사용률,
`DISK_USED` 는 루트 파티션 사용률이다. `>>` 로 덧붙여 덮어쓰지 않는다.

### 용량 관리

파일 하나가 10MB 를 넘으면 번호를 밀어 올려 `monitor.log` 와 `.1` ~ `.9`,
모두 **10개**를 유지한다. 한 줄 쓰기 직전에 크기를 확인하므로 점검 주기가 곧 확인 주기다.

`logrotate` 를 쓰지 않은 이유는 세 가지다. 서버에 설치돼 있지 않고,
하루 한 번 도는 방식이라 매분 쌓이는 로그에는 한도를 넘긴 채 지나갈 수 있고,
로그 디렉토리가 `2770` 이라 상위 권한을 이유로 건너뛸 수 있다.
자세한 비교는 [수행 내역서 8절](docs/worklog.md#8-로그-용량-관리-요구사항-7)에 있다.

## 보너스 과제 2가지

둘 다 구현했다. 미션이 "아래 항목을 모두 완료한 경우에만" 이라고 했기 때문이다.
자세한 내용과 실행 화면은 [docs/bonus.md](docs/bonus.md) 에 있다.

| 보너스 | 구현 | 한 줄 요약 |
|---|---|---|
| 1. 요약 리포트 | `bin/report.sh` | 쌓인 로그를 읽어 CPU·MEM·DISK 의 평균·최대·최소·표본 수를 한 화면에 출력. 구간 지정(`--from`/`--to`)은 선택 항목인데 넣었다 |
| 2. 보존 정책 | `bin/archive-logs.sh` | 7일 지난 회전 로그를 압축해 `archive/` 로 옮기고 30일 지난 압축본을 삭제. 디렉토리 없음·권한 부족·대상 0개 예외를 각각 만들어 확인했다 |

```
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
```

이 표가 임계값 이야기를 뒷받침한다. CPU 는 평소 2% 언저리라 임계값 20% 가 넉넉한 반면,
메모리는 평균 11.3% 에 최소 9.3% 여서 **임계값 10% 가 평소 값 한가운데 있다.**
메모리 경고가 매번 뜨는 이유가 메모리 부족이 아니라 기준선이 낮아서임을 이 숫자로 말할 수 있다.

## 확인해 본 것

전부 서버에서 직접 실행해 얻은 결과다. 스크린샷 대신 터미널 세션 원문을 그대로 붙였고
([미션이 그렇게 정했다](docs/worklog.md)), 명령과 출력은 [수행 내역서](docs/worklog.md)에 있다.

- 정상 상태 / 애플리케이션 종료 / 방화벽 비활성 / CPU 부하 — 네 가지 상태에서 각각 실행해
  종료 코드와 콘솔 출력이 달라지는 것을 확인했다. 점검 뒤에는 모두 원래 상태로 되돌렸다.
- 종료 코드 1 로 끝난 실행이 점검 로그를 남기지 않는 것을 줄 수(`35` → `35`)로 확인했다.
- cron 등록 뒤 `sleep 90` 동안 줄이 `9` 에서 `10` 으로 늘었다.
- 그대로 두고 하루 뒤에 다시 보니 약 21시간 동안 122줄이 쌓여 있었고, 점검 로그의 `WARNING` 은 여전히 0건이었다.
- 로그 파일을 11MB 로 키워 회전이 실제로 일어나는 것을 확인했다.
- `monitor.log` 에 `WARNING` 이 0건이고, 경고 파일에는 프로세스·방화벽·임계값 경고가 함께 있다.

못 한 것과 한계는 [수행 내역서 11절](docs/worklog.md#11-솔직히-적어-두는-것)에 적었다.
