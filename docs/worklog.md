# 수행 내역서 — 컴퓨터가 알아서 자기 상태를 점검하게 만들기

미션 m4-3. 관제 스크립트를 만들어 프로세스·포트·방화벽·시스템 자원을 점검하고,
결과를 정해진 형식으로 기록하게 한 다음 cron에 걸어 사람 없이도 쌓이게 한 작업 기록이다.

- 작성일: 2026-12-18
- 서버: Ubuntu 22.04.5 LTS 컨테이너 (`devbox`), `uname -m` = `aarch64`
- 선행 미션 m4-1(파일 권한)·m4-2(서버 문단속)에서 쓰던 서버를 그대로 이어서 썼다.
- 이 문서의 명령과 출력은 전부 서버에서 직접 실행해 얻은 것이다. 스크린샷은 쓰지 않고
  `script` 로 기록한 터미널 세션 원문을 그대로 붙였다. 미션이 그렇게 하라고 정했다.
- 암호·API 키는 이 문서에도 저장소에도 적지 않았다.

## 목차

1. [실습 환경](#1-실습-환경)
2. [스크립트 배치와 권한 (요구사항 1)](#2-스크립트-배치와-권한-요구사항-1)
3. [프로세스와 포트 점검 (요구사항 2)](#3-프로세스와-포트-점검-요구사항-2)
4. [방화벽 경고 처리 (요구사항 3)](#4-방화벽-경고-처리-요구사항-3)
5. [자원 수집과 임계 경고 (요구사항 4)](#5-자원-수집과-임계-경고-요구사항-4)
6. [로그 포맷 누적 (요구사항 5)](#6-로그-포맷-누적-요구사항-5)
7. [cron 자동 실행 (요구사항 6)](#7-cron-자동-실행-요구사항-6)
8. [로그 용량 관리 (요구사항 7)](#8-로그-용량-관리-요구사항-7)
9. [원상 복구 확인](#9-원상-복구-확인)
10. [점검 체크리스트](#10-점검-체크리스트)
11. [솔직히 적어 두는 것](#11-솔직히-적어-두는-것)

보너스 과제 2건은 [docs/bonus.md](bonus.md) 에 따로 적었다.

---

## 1. 실습 환경

제공된 `setup.sh` 를 `sudo bash setup.sh` 로 실행해 환경을 맞췄다.
선행 미션에서 만들어 둔 계정·그룹·디렉토리는 그대로 있었고, **`cron` 패키지가 빠져 있어서**
setup.sh 가 그것을 채우고 서비스를 올렸다. (미션 6절이 "cron 과 procps 가 빠져 있으면
sudo bash setup.sh 로 부족한 패키지와 서비스를 채운다"고 안내한 그대로다.)

| 항목 | 값 |
|---|---|
| `AGENT_HOME` | `/home/agent-admin/agent-app` |
| 관제 대상 실행 파일 | `agent-app-linux-arm64` (`uname -m` 이 `aarch64` 이므로) |
| 관제 대상 포트 | `15034/tcp` |
| 계정 | `agent-admin`(1003) · `agent-dev`(1004) · `agent-test`(1005) |
| 그룹 | `agent-common`(1004) · `agent-core`(1005) |
| 점검 로그 | `/var/log/agent-app/monitor.log` |
| 경고 로그 | `/var/log/agent-app/monitor-warn.log` |
| 임계값 | CPU 20% · MEM 10% · DISK 80% |
| 코어 수 | `nproc` = 10 |

`agent-admin` 에는 선행 미션에서 `sudo ufw status` 만 암호 없이 쓸 수 있게 허용해 두었다.
이 규칙이 아래 방화벽 점검의 전제가 된다.

```
ych@devbox:~$ sudo cat /etc/sudoers.d/agent-admin
agent-admin ALL=(root) NOPASSWD: /usr/sbin/ufw status
```

---

## 2. 스크립트 배치와 권한 (요구사항 1)

관제 스크립트를 `$AGENT_HOME/bin/monitor.sh` 에 두고 소유자 `agent-dev`, 그룹 `agent-core`,
권한 `750` 으로 맞췄다. `bin` 디렉토리는 관리자 권한으로 만들었다.

실행 계정은 `agent-admin` 이다. 수동 실행과 cron 자동 실행 모두 같은 계정으로 한다.
`agent-admin` 은 `agent-core` 그룹에 들어 있어서 그룹 권한 `r-x` 로 읽고 실행할 수 있고,
`agent-test` 는 그 그룹이 아니라서 실행할 수 없다. 아래가 두 계정으로 각각 실행해 본 결과다.

```
ych@devbox:~$ whoami
ych
ych@devbox:~$ sudo -v
[sudo] password for ych:
ych@devbox:~$ cd /home/agent-admin/agent-app/bin
ych@devbox:/home/agent-admin/agent-app/bin$ ls -l monitor.sh
-rwxr-x--- 1 agent-dev agent-core 11820 Dec 18 14:06 monitor.sh
ych@devbox:/home/agent-admin/agent-app/bin$ sudo -u agent-admin ./monitor.sh > /dev/null
ych@devbox:/home/agent-admin/agent-app/bin$ echo $?
0
ych@devbox:/home/agent-admin/agent-app/bin$ sudo -u agent-test ./monitor.sh
sudo: unable to execute ./monitor.sh: Permission denied

ych@devbox:/home/agent-admin/agent-app/bin$ echo $?
1
```

`ls -l` 이 보여 주듯 소유자는 `agent-dev`, 그룹은 `agent-core`, 권한은 `-rwxr-x---`(750) 이다.
`agent-admin` 으로 실행하면 종료 코드 `0` 으로 끝나고, `agent-test` 로 실행하면 sudo 가
파일을 실행하지 못하고 `Permission denied` 를 내며 종료 코드 `1` 이 된다.

> `bin` 디렉토리는 `751` 로 두었다. 미션은 파일 권한만 750 으로 정했고 디렉토리는 정하지 않았다.
> 처음에 `750` 으로 만들었더니 `agent-test` 가 디렉토리 자체를 통과하지 못해
> `Permission denied` 가 아니라 `command not found` 가 떴다. 그러면 "실행 권한이 없다"는 것이
> 드러나지 않아서, 들어가기는 되고(`x`) 목록은 못 보게(`r` 없음) `751` 로 바꿨다.
> `agent-test` 가 `ls` 로 디렉토리 안을 볼 수 없는 것은 그대로다.

```
ych@devbox:~$ sudo -u agent-test ls /home/agent-admin/agent-app/bin
ls: cannot open directory '/home/agent-admin/agent-app/bin': Permission denied
ych@devbox:~$ echo "agent-test 종료코드=$?"
agent-test 종료코드=2
```

---

## 3. 프로세스와 포트 점검 (요구사항 2)

### 3-1. 정상 상태

애플리케이션과 방화벽이 모두 정상인 상태에서 실행한 결과다. 프로세스는 PID 와 함께 `[OK]`,
포트도 `[OK]` 로 나오고 종료 코드는 `0` 이다. 메모리 경고가 한 줄 찍히는데 이것은
임계값 10% 가 이 서버의 유휴 사용률보다 낮아서 그렇다(아래 5절에 적었다).

```
agent-admin@devbox:~/agent-app/bin$ stty cols 170 2>/dev/null
agent-admin@devbox:~/agent-app/bin$ clear
TERM environment variable not set.
agent-admin@devbox:~/agent-app/bin$ ls -l monitor.sh
-rwxr-x--- 1 agent-dev agent-core 11176 Dec 18 13:55 monitor.sh
agent-admin@devbox:~/agent-app/bin$ ls -ld .
drwxr-x--- 2 agent-admin agent-core 4096 Dec 18 13:55 .
agent-admin@devbox:~/agent-app/bin$ id
uid=1003(agent-admin) gid=1006(agent-admin) groups=1006(agent-admin),1004(agent-common),1005(agent-core)
agent-admin@devbox:~/agent-app/bin$ ./monitor.sh
====== SYSTEM MONITOR RESULT ======
[HEALTH CHECK]
Checking process 'agent-app-linux-arm64' ... [OK] (PID: 765)
Checking port 15034                      ... [OK]
[STATUS CHECK]
Checking firewall ... [OK]
[RESOURCE MONITORING]
CPU Usage : 1.5%
MEM Usage : 11.3%
DISK Used : 3%
[WARNING] MEM threshold exceeded (11.3% > 10%)
[INFO] Log appended: /var/log/agent-app/monitor.log
agent-admin@devbox:~/agent-app/bin$ echo $?
0
```

### 3-2. 애플리케이션을 종료한 상태

프로세스와 포트의 비정상 상태를 감지하는지 보려고 앱을 종료했다.
미션이 알려준 대로 `kill -STOP` 은 프로세스가 목록에 남아 있어 비정상 상태가 되지 않으므로
`pkill` 로 종료했다.

```
ych@devbox:~$ sudo -v
[sudo] password for ych:
ych@devbox:~$ AH=/home/agent-admin/agent-app
ych@devbox:~$ pgrep -u agent-admin -f $AH/agent-app-linux-arm64
765
766
ych@devbox:~$ ss -tln | grep 15034
LISTEN 0      1            0.0.0.0:15034      0.0.0.0:*
ych@devbox:~$ sudo wc -l /var/log/agent-app/monitor.log
35 /var/log/agent-app/monitor.log
ych@devbox:~$ sudo pkill -u agent-admin -f $AH/agent-app-linux-arm64
ych@devbox:~$ sleep 2
ych@devbox:~$ pgrep -u agent-admin -f $AH/agent-app-linux-arm64
ych@devbox:~$ echo "pgrep 종료코드=$?"
pgrep 종료코드=1
ych@devbox:~$ ss -tln | grep -c 15034
0
ych@devbox:~$ sudo -u agent-admin $AH/bin/monitor.sh
====== SYSTEM MONITOR RESULT ======
[HEALTH CHECK]
Checking process 'agent-app-linux-arm64' ... [FAIL]
[ERROR] health check failed
ych@devbox:~$ echo $?
1
ych@devbox:~$ sudo tail -1 /var/log/agent-app/monitor-warn.log
[2026-12-18 14:38:18] [WARNING] process 'agent-app-linux-arm64' not running
ych@devbox:~$ sudo wc -l /var/log/agent-app/monitor.log
35 /var/log/agent-app/monitor.log
```

확인한 것은 네 가지다.

- `pgrep` 이 아무것도 못 찾아 종료 코드 `1` 을 냈다 (프로세스 없음).
- `ss` 로 센 리슨 소켓이 `0` 이다 (포트 닫힘).
- 스크립트가 `[FAIL]` 과 `[ERROR] health check failed` 를 찍고 **종료 코드 1** 로 끝났다.
- `monitor.log` 줄 수가 `35` 그대로다. 실패로 끝난 실행은 점검 로그를 남기지 않는다는
  요구사항 5 를 이것으로 확인했다. 대신 경고는 경고 전용 파일에 한 줄 남았다.

점검이 끝난 뒤 미션 본문이 알려준 명령으로 앱을 다시 띄웠다.
`/tmp/agent-app.log` 가 `root` 소유로 남아 있어서 `sudo rm` 으로 먼저 지웠다.
미션 4절 괄호에 적힌 그 상황이 실제로 일어난 것이다.

```
ych@devbox:~$ sudo -v
[sudo] password for ych:
ych@devbox:~$ AH=/home/agent-admin/agent-app
ych@devbox:~$ ls -l /tmp/agent-app.log
-rw-r--r-- 1 root root 140752 Dec 18 14:38 /tmp/agent-app.log
ych@devbox:~$ sudo rm -f /tmp/agent-app.log
ych@devbox:~$ E="AGENT_HOME=$AH AGENT_PORT=15034 AGENT_UPLOAD_DIR=$AH/upload_files AGENT_KEY_PATH=$AH/api_keys"
ych@devbox:~$ sudo -u agent-admin env $E nohup $AH/agent-app-linux-arm64 > /tmp/agent-app.log 2>&1 &
[1] 4061
ych@devbox:~$ sleep 4
ych@devbox:~$ pgrep -u agent-admin -f $AH/agent-app-linux-arm64
4063
4064
ych@devbox:~$ ss -tln | grep 15034
LISTEN 0      1            0.0.0.0:15034      0.0.0.0:*
ych@devbox:~$ head -2 /tmp/agent-app.log
nohup: ignoring input
>>> Starting Agent Boot Sequence...
ych@devbox:~$ sudo -u agent-admin $AH/bin/monitor.sh | head -7
====== SYSTEM MONITOR RESULT ======
[HEALTH CHECK]
Checking process 'agent-app-linux-arm64' ... [OK] (PID: 4063)
Checking port 15034                      ... [OK]
[STATUS CHECK]
Checking firewall ... [OK]
[RESOURCE MONITORING]
```

### 3-3. 포트만 닫힌 경우

앱을 종료하면 프로세스와 포트가 함께 사라져서 프로세스 점검에서 먼저 걸린다.
포트 점검만 실패하는 경로가 실제로 도는지 보려고, 스크립트 사본에서 포트 번호만
열려 있지 않은 값으로 바꿔 돌려 봤다.

```
agent-admin@devbox:/var/log/agent-app$ cp ~/agent-app/bin/monitor.sh /tmp/port-test.sh
agent-admin@devbox:/var/log/agent-app$ sed -i 's/^PORT="15034"/PORT="19999"/' /tmp/port-test.sh
agent-admin@devbox:/var/log/agent-app$ grep -n '^PORT=' /tmp/port-test.sh
26:PORT="19999"                                # 요구사항 2 가 정한 관제 대상 포트
agent-admin@devbox:/var/log/agent-app$ ss -tln | grep -c 19999
0
agent-admin@devbox:/var/log/agent-app$ bash /tmp/port-test.sh
====== SYSTEM MONITOR RESULT ======
[HEALTH CHECK]
Checking process 'agent-app-linux-arm64' ... [OK] (PID: 4063)
Checking port 19999                      ... [FAIL]
[ERROR] health check failed
agent-admin@devbox:/var/log/agent-app$ echo $?
1
agent-admin@devbox:/var/log/agent-app$ tail -1 monitor-warn.log
[2026-12-18 14:45:12] [WARNING] port 19999 is not listening
agent-admin@devbox:/var/log/agent-app$ rm -f /tmp/port-test.sh
```

프로세스는 `[OK]` 인데 포트에서 `[FAIL]` 이 나고 종료 코드가 `1` 이며
경고 파일에도 포트 쪽 문구가 남는다. 사본은 확인한 뒤 지웠다.

### 3-4. 점검에 쓴 명령어와 고른 이유

**프로세스 — `pgrep -u agent-admin -f "$AGENT_HOME/$APP_BIN"`**

처음에는 이름만으로 찾으려고 `pgrep agent-app-linux-arm64` 를 썼는데 아무것도 안 나왔다.
앱이 멀쩡히 돌고 있는데도 그랬다. 이유를 찾아보니 커널이 프로세스 이름(`comm`)을 **15자까지만**
보관해서 `agent-app-linux-arm64`(21자) 가 `agent-app-linux` 로 잘려 있었다.
그래서 전체 명령줄을 비교하는 `-f` 를 붙였더니 이번에는 관계없는 프로세스까지 잡혔다.

```
agent-admin@devbox:/var/log/agent-app$ pgrep -u agent-admin -f agent-app-linux-arm64
4063
4064
agent-admin@devbox:/var/log/agent-app$ ps -p 4063 -o comm=
agent-app-linux
agent-admin@devbox:/var/log/agent-app$ pgrep agent-app-linux-arm64
agent-admin@devbox:/var/log/agent-app$ echo "종료코드=$?"
종료코드=1
agent-admin@devbox:/var/log/agent-app$ pgrep -f agent-app-linux-arm64
4061
4062
4063
4064
agent-admin@devbox:/var/log/agent-app$ ps -o user=,args= -p 4061
root     sudo -u agent-admin env AGENT_HOME=/home/agent-admin/agent-app AGENT_PORT=15034 AGENT_UPLOAD_DIR=/home/agent-admin/agent-app/upload_files AGENT_KEY_PATH=/home/agent-admin/agent-app/api_keys nohup /home/agent-admin/agent-app/agent-a
```

`4061` 번은 앱이 아니라 앱을 띄울 때 쓴 `sudo ... nohup` 래퍼이고 소유자가 `root` 다
(`4062` 번도 그 래퍼가 만든 중간 프로세스다. 앱 본체는 `4063` 과 `4064` 뿐이다).
이것까지 세면 앱이 죽어도 래퍼가 남아 있는 동안에는 정상으로 판정될 수 있다.
그래서 **실행 계정을 `-u agent-admin` 으로 좁혔다.** 패턴에는 실행 파일 이름만이 아니라
`$AGENT_HOME` 을 포함한 전체 경로를 넣어 같은 이름의 다른 파일과 겹치지 않게 했다.

`ps aux | grep` 을 쓰지 않은 이유도 같다. 그 방식은 **거르는 `grep` 자신이 목록에 함께 잡혀서**
대상이 멈춰 있어도 한 줄이 남는다. 미션 8절이 짚은 함정이 그것이다.
`pgrep` 은 자기 자신을 결과에서 빼 주므로 그 문제가 없다.

**포트 — `ss -tln | grep -q ":15034 "`**

리슨 중인 소켓을 직접 조회했다. `-t` 는 TCP 만, `-l` 은 리슨 상태만, `-n` 은 포트를
서비스 이름으로 바꾸지 않고 숫자 그대로 보여 준다. 포트 번호 뒤에 **공백 한 칸**을 붙여서
찾는 이유는 `15034` 로 시작하는 다른 포트(예: `150340`)가 섞여 들어오지 않게 하기 위해서다.

`netstat` 대신 `ss` 를 쓴 것은 `net-tools` 가 이 서버에 없고 `iproute2` 는 setup.sh 가
설치하기 때문이다. `nc` 로 접속해 보는 방법도 있지만 그것은 실제로 연결을 한 번 맺는 것이라
점검 때문에 앱에 요청이 하나 더 가게 된다. 상태만 보면 되는 자리에는 맞지 않다고 봤다.

포트 점검도 `ps | grep` 으로 하면 프로세스 점검과 똑같은 함정에 걸린다.
프로세스는 떠 있는데 리슨을 못 하는 경우를 그 방식으로는 아예 구분하지 못한다.

---

## 4. 방화벽 경고 처리 (요구사항 3)

### 4-1. 방화벽을 꺼서 경고를 재현한 결과

```
ych@devbox:~$ sudo -v
[sudo] password for ych:
ych@devbox:~$ AH=/home/agent-admin/agent-app
ych@devbox:~$ sudo ufw status | head -1
Status: active
ych@devbox:~$ sudo ufw disable
Firewall stopped and disabled on system startup
ych@devbox:~$ sudo ufw status | head -1
Status: inactive
ych@devbox:~$ sudo -u agent-admin $AH/bin/monitor.sh
====== SYSTEM MONITOR RESULT ======
[HEALTH CHECK]
Checking process 'agent-app-linux-arm64' ... [OK] (PID: 4063)
Checking port 15034                      ... [OK]
[STATUS CHECK]
Checking firewall ... [FAIL]
[WARNING] firewall inactive
[RESOURCE MONITORING]
CPU Usage : 2.6%
MEM Usage : 13.1%
DISK Used : 3%
[WARNING] MEM threshold exceeded (13.1% > 10%)
[INFO] Log appended: /var/log/agent-app/monitor.log
ych@devbox:~$ echo $?
0
ych@devbox:~$ sudo tail -1 /var/log/agent-app/monitor-warn.log
[2026-12-18 14:39:35] [WARNING] MEM threshold exceeded (13.1% > 10%)
ych@devbox:~$ sudo ufw --force enable
Firewall is active and enabled on system startup
ych@devbox:~$ sudo ufw status | head -1
Status: active
ych@devbox:~$ sudo -u agent-admin $AH/bin/monitor.sh | sed -n '5,6p'
[STATUS CHECK]
Checking firewall ... [OK]
```

방화벽이 꺼진 동안에도 스크립트는 **중단하지 않고 끝까지 갔고 종료 코드는 `0`** 이다.
`Checking firewall ... [FAIL]` 과 `[WARNING] firewall inactive` 가 콘솔에 찍히고,
같은 줄이 경고 전용 파일에도 들어갔다. 점검이 끝난 뒤 `sudo ufw --force enable` 로 다시 켰고
마지막 실행에서 `[OK]` 로 돌아온 것을 확인했다.

### 4-2. 상태 확인 방법과 고른 이유

`sudo -n ufw status` 의 출력에서 `^Status: active` 를 찾는 방식으로 했다.

`ufw status` 는 원래 관리자 권한이 필요하지만 선행 미션에서 `agent-admin` 에만
`NOPASSWD` 로 허용해 두었기 때문에 실행 계정에서 암호 없이 읽을 수 있다.
`-n` 을 붙인 것은 **암호를 물어야 하는 상황이면 묻지 말고 바로 실패하라**는 뜻이다.
cron 에는 암호를 입력할 화면이 없어서, `-n` 이 없으면 그 자리에서 스크립트가 멈춰 버린다.

권한이 없는 계정으로 돌리면 이 함수는 늘 실패한다. 실제로 그렇게 된다.

```
ych@devbox:~$ sudo -u agent-dev sudo -n /usr/sbin/ufw status
sudo: a password is required

ych@devbox:~$ echo "agent-dev 종료코드=$?"
agent-dev 종료코드=1
```

방화벽이 켜져 있는데도 경고가 매번 쌓인다면 그것은 방화벽 문제가 아니라
**상태를 읽을 권한이 없다**는 신호다. 미션 8절이 보여 준 예시가 이 경우다.

다른 방법으로 `/etc/ufw/ufw.conf` 의 `ENABLED` 값을 읽는 길도 있다. 그 파일은 644 라
일반 계정도 읽을 수 있고 `sudo` 가 아예 필요 없다. 그런데도 쓰지 않은 이유가 있다.
그 값은 **부팅할 때 방화벽을 시작할지를 적어 둔 설정**이지 지금 켜져 있는지가 아니다.

이 서버를 처음 다시 띄웠을 때 실제로 두 값이 어긋나 있었다. `ufw.conf` 에는 `ENABLED=yes` 가
남아 있는데 `ufw status` 는 `inactive` 였다. 컨테이너를 다시 띄우면 방화벽이 꺼진 채로 뜨는데
설정 파일은 그대로이기 때문이다. 그 상태를 다시 만들어 두 방법이 어떻게 갈리는지 확인했다.
(`ufw disable` 로 끄면 설정 파일 값도 `no` 로 같이 바뀌므로, 끈 뒤에 파일만 `yes` 로 되돌려
같은 상태를 만들었다.)

```
ych@devbox:~$ sudo ufw status | head -1
Status: active
ych@devbox:~$ grep ^ENABLED /etc/ufw/ufw.conf
ENABLED=yes
ych@devbox:~$ sudo ufw disable
Firewall stopped and disabled on system startup
ych@devbox:~$ grep ^ENABLED /etc/ufw/ufw.conf
ENABLED=no
ych@devbox:~$ sudo sed -i 's/^ENABLED=no/ENABLED=yes/' /etc/ufw/ufw.conf
ych@devbox:~$ grep ^ENABLED /etc/ufw/ufw.conf
ENABLED=yes
ych@devbox:~$ sudo ufw status | head -1
Status: inactive
ych@devbox:~$ sudo -u agent-admin /home/agent-admin/agent-app/bin/monitor.sh | sed -n '5,7p'
[STATUS CHECK]
Checking firewall ... [FAIL]
[WARNING] firewall inactive
ych@devbox:~$ sudo ufw --force enable
Firewall is active and enabled on system startup
ych@devbox:~$ sudo ufw status | head -1
Status: active
ych@devbox:~$ grep ^ENABLED /etc/ufw/ufw.conf
ENABLED=yes
```

파일에는 `ENABLED=yes` 인데 방화벽은 `inactive` 인 상태에서, 내 스크립트는 `[FAIL]` 과
경고를 냈다. `ufw.conf` 를 읽는 방식이었다면 이 상황을 "켜져 있다"고 잘못 판정했을 것이다.
그래서 설정 파일이 아니라 지금 상태를 묻는 쪽을 골랐다. 확인한 뒤 방화벽은 다시 켰고
설정 파일 값도 제자리로 돌아온 것을 같은 화면에서 확인했다.

---

## 5. 자원 수집과 임계 경고 (요구사항 4)

### 5-1. CPU 부하를 만들어 임계값을 넘긴 결과

이 서버는 코어가 10개여서 부하 명령 하나로는 20% 를 넘기지 못한다.
한 개가 한 코어를 다 쓴다고 해도 전체로는 10% 다. 그래서 `yes` 를 4개 띄웠다.

```
agent-admin@devbox:~/agent-app/bin$ stty cols 170 2>/dev/null
agent-admin@devbox:~/agent-app/bin$ true
agent-admin@devbox:~/agent-app/bin$ nproc
10
agent-admin@devbox:~/agent-app/bin$ yes > /dev/null &
[1] 2117
agent-admin@devbox:~/agent-app/bin$ yes > /dev/null &
[2] 2118
agent-admin@devbox:~/agent-app/bin$ yes > /dev/null &
[3] 2119
agent-admin@devbox:~/agent-app/bin$ yes > /dev/null &
[4] 2120
agent-admin@devbox:~/agent-app/bin$ sleep 3
agent-admin@devbox:~/agent-app/bin$ ./monitor.sh
====== SYSTEM MONITOR RESULT ======
[HEALTH CHECK]
Checking process 'agent-app-linux-arm64' ... [OK] (PID: 765)
Checking port 15034                      ... [OK]
[STATUS CHECK]
Checking firewall ... [OK]
[RESOURCE MONITORING]
CPU Usage : 42.2%
MEM Usage : 12.5%
DISK Used : 3%
[WARNING] CPU threshold exceeded (42.2% > 20%)
[WARNING] MEM threshold exceeded (12.5% > 10%)
[INFO] Log appended: /var/log/agent-app/monitor.log
agent-admin@devbox:~/agent-app/bin$ echo $?
0
agent-admin@devbox:~/agent-app/bin$ kill %1 %2 %3 %4
agent-admin@devbox:~/agent-app/bin$ sleep 2
[1]   Terminated              yes > /dev/null
[2]   Terminated              yes > /dev/null
[3]-  Terminated              yes > /dev/null
[4]+  Terminated              yes > /dev/null
agent-admin@devbox:~/agent-app/bin$ jobs
```

CPU 사용률이 `42.2%` 로 올라가 `[WARNING] CPU threshold exceeded (42.2% > 20%)` 가 찍혔다.
경고가 났지만 **종료 코드는 `0`** 이다. 임계값 초과는 서비스가 멈춘 것이 아니라
위험 징후이기 때문에 경고만 남기고 끝까지 간다. 측정이 끝난 뒤 부하는 `kill` 로 정리했고
`jobs` 가 비어 있는 것으로 남은 프로세스가 없음을 확인했다.

### 5-2. 임계값 세 개가 각각 무엇을 뜻하는가

셋 다 "시스템 전체"의 사용률이고 관제 대상 프로세스 하나의 사용률이 아니다.
숫자가 서로 크게 다른 이유도 각각 뜻하는 바가 달라서다.

**CPU 20% — 일이 밀리기 시작하는 지점**

스크립트가 실행된 순간 CPU 가 일하고 있던 시간의 비율이다. 이 값이 높다는 것은
요청이 몰렸거나 어떤 프로세스가 CPU 를 붙잡고 있다는 뜻이고, 그대로 두면
응답이 느려진다. 다만 CPU 는 순간적으로 치솟았다가 바로 내려오는 일이 잦아서
한 번 넘었다고 바로 장애인 것은 아니다. **계속 넘는지**를 보려고 기록을 쌓는 것이다.
20% 는 코어 10개 기준으로 두 개를 꽉 채워 쓰는 정도다.

**메모리 10% — 여유 공간이 줄어드는 정도**

전체 메모리 중 지금 쓰고 있는 비율이다. 메모리는 CPU 와 성격이 다르다.
CPU 는 바빠도 잠시 뒤 한가해지지만, 메모리는 모자라면 커널이 프로세스를 강제로 종료시킨다
(OOM). 그래서 꽉 차기 한참 전에 알려 주는 쪽이 맞다.
다만 이 서버는 아무 일을 하지 않아도 사용률이 11% 안팎이라 **임계값 10% 는 유휴 상태보다 낮다.**
그래서 부하를 주지 않아도 메모리 경고는 매번 찍힌다. 미션이 정한 값이라 그대로 두었고,
이 경고가 상시로 뜨는 것은 그 때문이지 메모리가 실제로 위험해서가 아니다.
실제 운영이라면 평소 사용률을 먼저 재서 그보다 높게 잡아야 한다.

**디스크 80% — 로그가 쌓여 멈추기 전에 비우라는 선**

루트 파티션에서 쓰고 있는 비율이다. 셋 중 가장 천천히 변하지만 한번 차면
서비스가 아예 쓰기를 못 해 멈춘다. 이번 미션에서 로그를 쌓는 작업을 하고 있으니
디스크는 특히 관계가 깊다. 80% 로 잡는 것은 꽉 찬 뒤에는 손쓸 시간이 없기 때문이다.
20% 가 남아 있을 때 알리면 로그를 지우거나 옮길 여유가 있다.
이 서버는 현재 3% 라서 경고가 나지 않는다.

### 5-3. 수집 방법과 고른 이유

**CPU — `/proc/stat` 을 1초 간격으로 두 번 읽어 차이로 계산**

`/proc/stat` 첫 줄의 숫자는 **부팅 이후 누적된 시간**이다. 한 번만 읽으면
부팅 이후의 평균이 나와서 "지금" 을 알 수 없다. 1초를 두고 두 번 읽어
그 사이에 늘어난 전체 시간과 `idle` 시간을 빼서 일한 비율을 구했다.

칸은 `user nice system idle iowait irq softirq steal ...` 순서인데 앞 몇 개만 더하지 않고
줄에 있는 값을 전부 더했다. 커널 판에 따라 칸이 늘어나기도 하고, 앞 네 개만 더하면
`iowait` 같은 시간이 분모에서 빠져 사용률이 실제보다 높게 나오기 때문이다.

`top -bn1` 로도 얻을 수 있지만 그것도 첫 화면은 부팅 이후 누적이라 같은 문제가 있고,
`-bn2` 로 두 번 돌리면 출력에서 두 번째 것만 골라내야 해서 더 번거롭다.

**메모리 — `/proc/meminfo` 의 `MemTotal` 과 `MemAvailable`**

`(MemTotal - MemAvailable) / MemTotal` 로 계산했다. `MemAvailable` 은 커널이
"지금 더 내줄 수 있는 양"을 계산해 둔 값으로, 캐시 중 회수할 수 있는 몫까지 센다.
`free` 의 `used` 열을 쓰면 캐시를 쓰고 있는 것으로 쳐서 실제보다 높게 나온다.
캐시는 필요하면 비워지므로 부족한 상태가 아니다.

**디스크 — `df -P /` 의 사용률 칸**

루트 파티션을 기준으로 했다. `-P` 를 붙인 이유는 장치 이름이 길면 `df` 가 줄을
두 줄로 쪼개서 내보내 칸 번호가 밀리기 때문이다. 이 옵션이 한 줄로 고정해 준다.

**비교를 셸이 아니라 awk 로 한 이유**

CPU 와 메모리는 소수점이 붙는다. 셸의 `[ ... -gt ... ]` 는 정수만 비교할 수 있어서
`[ "21.1" -gt 20 ]` 은 "정수가 아니다"라는 오류로 끝난다. 그래서 수치 비교만
`awk` 에 넘겼다. `bc` 를 쓰는 방법도 있지만 이 서버에 `bc` 가 설치돼 있지 않았고,
`awk` 는 이미 사용률을 계산하는 데 쓰고 있어서 쓰는 도구를 늘리지 않는 쪽을 골랐다.

---

## 6. 로그 포맷 누적 (요구사항 5)

점검 결과는 `/var/log/agent-app/monitor.log` 에 미션이 정한 형식으로 한 줄씩 덧붙인다.
경고는 그 파일에 섞지 않고 `/var/log/agent-app/monitor-warn.log` 로만 보낸다.

```
agent-admin@devbox:/var/log/agent-app$ stty cols 170 2>/dev/null
agent-admin@devbox:/var/log/agent-app$ true
agent-admin@devbox:/var/log/agent-app$ pwd
/var/log/agent-app
agent-admin@devbox:/var/log/agent-app$ tail -4 monitor.log
[2026-12-18 14:00:33] PID:765 CPU:42.2% MEM:12.5% DISK_USED:3%
[2026-12-18 14:01:02] PID:765 CPU:2.7% MEM:11.4% DISK_USED:3%
[2026-12-18 14:02:02] PID:765 CPU:2.6% MEM:11.5% DISK_USED:3%
[2026-12-18 14:03:02] PID:765 CPU:2.1% MEM:10.9% DISK_USED:3%
agent-admin@devbox:/var/log/agent-app$ grep -c WARNING monitor.log
0
agent-admin@devbox:/var/log/agent-app$ tail -4 monitor-warn.log
[2026-12-18 14:00:33] [WARNING] MEM threshold exceeded (12.5% > 10%)
[2026-12-18 14:01:02] [WARNING] MEM threshold exceeded (11.4% > 10%)
[2026-12-18 14:02:02] [WARNING] MEM threshold exceeded (11.5% > 10%)
[2026-12-18 14:03:02] [WARNING] MEM threshold exceeded (10.9% > 10%)
agent-admin@devbox:/var/log/agent-app$ wc -l monitor.log monitor-warn.log
  11 monitor.log
  12 monitor-warn.log
  23 total
```

`grep -c WARNING monitor.log` 가 `0` 인 것이 두 파일이 섞이지 않았다는 증거다.
반대로 경고 파일에는 종류가 다른 경고가 한곳에 모인다. 아래 여섯 줄 안에
프로세스 경고·방화벽 경고·메모리 경고가 함께 들어 있다.

```
agent-admin@devbox:/var/log/agent-app$ wc -l monitor.log monitor-warn.log
  38 monitor.log
  54 monitor-warn.log
  92 total
agent-admin@devbox:/var/log/agent-app$ grep -c firewall monitor-warn.log
1
agent-admin@devbox:/var/log/agent-app$ tail -6 monitor-warn.log
[2026-12-18 14:38:18] [WARNING] process 'agent-app-linux-arm64' not running
[2026-12-18 14:39:02] [WARNING] MEM threshold exceeded (10.4% > 10%)
[2026-12-18 14:39:34] [WARNING] firewall inactive
[2026-12-18 14:39:35] [WARNING] MEM threshold exceeded (13.1% > 10%)
[2026-12-18 14:39:47] [WARNING] MEM threshold exceeded (13.6% > 10%)
[2026-12-18 14:40:02] [WARNING] MEM threshold exceeded (12.9% > 10%)
agent-admin@devbox:/var/log/agent-app$ grep -c WARNING monitor.log
0
```

로그를 덧붙이는 자리는 `>>` 다. `>` 로 쓰면 매번 덮어써서 누적되지 않는다.
`PID` 칸에는 관제 대상 프로세스 번호 중 하나를 넣는다. 이 앱은 프로세스가 두 개(본체와 자식)
뜨는데 `pgrep` 결과의 첫 줄을 쓴다.

정리하면 기록 규칙은 이렇다.

| 상황 | 종료 코드 | `monitor.log` | `monitor-warn.log` |
|---|---|---|---|
| 모두 정상 | 0 | 한 줄 추가 | (경고 없으면 없음) |
| 메모리·CPU·디스크 임계값 초과 | 0 | 한 줄 추가 | 경고 추가 |
| 방화벽 비활성 | 0 | 한 줄 추가 | 경고 추가 |
| 프로세스 없음 / 포트 닫힘 | 1 | **남기지 않음** | 경고 추가 |

---

## 7. cron 자동 실행 (요구사항 6)

`agent-admin` 계정의 crontab 에 매분 실행으로 등록했다.

```
agent-admin@devbox:~/agent-app/bin$ stty cols 170 2>/dev/null
agent-admin@devbox:~/agent-app/bin$ true
agent-admin@devbox:~/agent-app/bin$ crontab -l
* * * * * /home/agent-admin/agent-app/bin/monitor.sh > /dev/null 2>&1
30 3 * * * /home/agent-admin/agent-app/bin/archive-logs.sh >> /var/log/agent-app/archive-run.log 2>&1
agent-admin@devbox:~/agent-app/bin$ date
Fri Dec 18 14:01:02 UTC 2026
agent-admin@devbox:~/agent-app/bin$ wc -l /var/log/agent-app/monitor.log
9 /var/log/agent-app/monitor.log
agent-admin@devbox:~/agent-app/bin$ sleep 90
agent-admin@devbox:~/agent-app/bin$ date
Fri Dec 18 14:02:38 UTC 2026
agent-admin@devbox:~/agent-app/bin$ wc -l /var/log/agent-app/monitor.log
10 /var/log/agent-app/monitor.log
agent-admin@devbox:~/agent-app/bin$ tail -4 /var/log/agent-app/monitor.log
[2026-12-18 14:00:02] PID:765 CPU:2.7% MEM:11.1% DISK_USED:3%
[2026-12-18 14:00:33] PID:765 CPU:42.2% MEM:12.5% DISK_USED:3%
[2026-12-18 14:01:02] PID:765 CPU:2.7% MEM:11.4% DISK_USED:3%
[2026-12-18 14:02:02] PID:765 CPU:2.6% MEM:11.5% DISK_USED:3%
agent-admin@devbox:~/agent-app/bin$
<bin$ grep -c WARNING /var/log/agent-app/monitor.log
0
agent-admin@devbox:~/agent-app/bin$
<pp/bin$ tail -4 /var/log/agent-app/monitor-warn.log
[2026-12-18 14:00:33] [WARNING] CPU threshold exceeded (42.2% > 20%)
[2026-12-18 14:00:33] [WARNING] MEM threshold exceeded (12.5% > 10%)
[2026-12-18 14:01:02] [WARNING] MEM threshold exceeded (11.4% > 10%)
[2026-12-18 14:02:02] [WARNING] MEM threshold exceeded (11.5% > 10%)
```

등록을 확인하고 `sleep 90` 으로 기다린 뒤 다시 세어 보니 줄이 `9` 에서 `10` 으로 늘었다.
사람이 실행하지 않았는데 늘었으므로 cron 이 실행한 것이다.
타임스탬프를 보면 `14:01:02`, `14:02:02` 처럼 **매분 2초에** 찍혀 있다.
`:02` 인 것은 스크립트가 CPU 를 재느라 1초를 쓰고 나서 로그를 남기기 때문이다.
수동으로 실행한 줄은 `14:00:33` 처럼 분 중간에 찍혀 있어 구분된다.

### cron 환경에서 돌게 하려고 스크립트 안에서 정한 것

cron 은 로그인 셸의 환경 변수도 `PATH` 도 물려주지 않는다. 그래서 두 가지를 스크립트 안에 박았다.

- `AGENT_HOME` 을 비롯한 경로를 변수로 직접 적었다. `/etc/profile.d/agent-env.sh` 에
  환경 변수가 있지만 cron 은 그 파일을 읽지 않는다.
- `PATH` 를 스크립트 맨 위에서 정했다. cron 의 기본 `PATH` 에는 **`/usr/sbin` 이 없다.**
  `ss` 는 `/usr/bin` 이라 괜찮지만 `ufw` 는 `/usr/sbin/ufw` 여서 그대로 두면
  방화벽 점검이 매번 실패하고 경고가 쌓인다.
- crontab 에 적은 경로도 절대 경로로 썼다.

실제로 cron 이 실행한 기록에 방화벽 경고가 없는 것으로 이것이 맞게 동작하는지 확인했다.
방화벽 경고는 내가 일부러 껐던 `14:39:34` 한 줄뿐이다.

```
agent-admin@devbox:/var/log/agent-app$ grep -c firewall monitor-warn.log
1
```

### 실행 기록 확인

이 서버에서는 스케줄러의 실행 기록 자체를 볼 수 없었다. 컨테이너라 `journald` 가 돌지 않고
`rsyslog` 도 없어서 `/var/log/syslog` 가 아예 없다.

```
agent-admin@devbox:/var/log/agent-app$ ls -l /var/log/syslog
ls: cannot access '/var/log/syslog': No such file or directory
agent-admin@devbox:/var/log/agent-app$ journalctl -u cron -n 3
No journal files were found.
-- No entries --
agent-admin@devbox:/var/log/agent-app$ pgrep -a cron
558 /usr/sbin/cron -P
```

스케줄러 자체가 돌고 있는 것은 같은 화면 마지막 줄에서 확인했다 (`558 /usr/sbin/cron -P`).
미션 6절이 "실행 기록을 확인할 수 없는 환경에서는 로그 증가 여부로 검증한다"고 허용했기에
위의 줄 수 증가와 타임스탬프 간격으로 확인했다.

### 하루 뒤에 다시 확인

처음 확인한 것은 90초 동안의 증가였다. 그 뒤 서버를 그대로 두고 하루가 지난 뒤에 다시 봤다.

```
agent-admin@devbox:/var/log/agent-app$ date
Sat Dec 19 15:13:41 UTC 2026
agent-admin@devbox:/var/log/agent-app$ wc -l monitor.log
122 monitor.log
agent-admin@devbox:/var/log/agent-app$ head -1 monitor.log
[2026-12-18 14:06:46] PID:765 CPU:3.2% MEM:10.5% DISK_USED:3%
agent-admin@devbox:/var/log/agent-app$ tail -1 monitor.log
[2026-12-19 11:21:02] PID:4063 CPU:2.4% MEM:10.6% DISK_USED:3%
agent-admin@devbox:/var/log/agent-app$ grep -c WARNING monitor.log
0

```

첫 줄이 `2026-12-18 14:06:46`, 마지막 줄이 `2026-12-19 11:21:02` 이고 122줄이 쌓였다.
그동안 사람이 실행한 것은 검증용으로 몇 번 돌린 것뿐이고 나머지는 전부 cron 이 남긴 것이다.
하루가 지나도 **점검 로그에 `WARNING` 이 0건**인 것도 그대로다.

(마지막 줄이 `11:21` 에서 멈춘 것은 그 뒤에 컨테이너를 정지했기 때문이다.
컨테이너를 다시 띄우면 애플리케이션·방화벽·cron 이 모두 내려가 있어서
`setup.sh` 를 한 번 더 돌려 되살렸다. 그때 `ufw.conf` 는 `ENABLED=yes` 인데
`ufw status` 는 `inactive` 인 상태가 다시 나타났다. 4-2절에서 적은 그 상황이다.)

---

## 8. 로그 용량 관리 (요구사항 7)

### 8-1. 고른 방식과 이유

**스크립트 안에서 직접 번호를 밀어 올리는 방식**으로 했다. 로그를 한 줄 쓰기 직전에
파일 크기를 보고 10MB 를 넘었으면 `monitor.log.9` 를 버리고 `.8` 을 `.9` 로,
`.7` 을 `.8` 로 차례로 옮긴 다음 지금 파일을 `.1` 로 내린다.
그러면 `monitor.log` 와 `.1` 부터 `.9` 까지 해서 파일이 **최대 10개**가 된다.

`logrotate` 를 쓰지 않은 이유는 세 가지다.

1. 이 서버에 설치돼 있지 않다. 미션은 도구를 자유롭게 고르라고 했고,
   요구사항을 채우는 데 패키지를 더 넣을 필요가 없다고 봤다.
2. `logrotate` 는 보통 하루 한 번 `cron.daily` 로 돈다. 그런데 이 로그는 매분 쌓인다.
   하루 안에 10MB 를 넘기면 그날은 한도를 넘긴 채로 지나간다.
   점검할 때마다 크기를 보는 쪽이 한도를 더 정확히 지킨다.
3. 로그 디렉토리가 `2770` 이라 `logrotate` 가 상위 디렉토리 권한을 이유로 건너뛸 수 있다.
   미션 8절도 그 경우 설정에 실행 계정을 지정하라고 안내한다.
   스크립트 안에서 처리하면 실행 계정이 곧 `agent-admin` 이라 그 문제가 생기지 않는다.

단점도 있다. 크기를 넘긴 그 순간이 아니라 **다음 점검 때** 회전한다.
매분 실행이므로 최대 1분, 한 줄 60바이트 남짓이 한도를 넘겨 쌓일 수 있다.
10MB 기준에서 그 정도 차이는 받아들일 만하다고 판단했다.

### 8-2. 실제로 한도를 넘겨 동작을 확인한 결과

실습 기간에는 10MB 에 닿지 않으므로 로그 파일을 일부러 한도 위로 키워서 확인했다.

```
agent-admin@devbox:/var/log/agent-app$ LINE='[2026-12-18 00:00:00] PID:0 CPU:0.0% MEM:0.0% DISK_USED:0%'
agent-admin@devbox:/var/log/agent-app$ ls -l monitor.log
-rw-rw-r-- 1 agent-admin agent-core 62 Dec 18 14:06 monitor.log
agent-admin@devbox:/var/log/agent-app$ yes "$LINE" | head -c 11000000 >> monitor.log
agent-admin@devbox:/var/log/agent-app$ ls -l monitor.log
-rw-rw-r-- 1 agent-admin agent-core 11000062 Dec 18 14:06 monitor.log
agent-admin@devbox:/var/log/agent-app$ ~/agent-app/bin/monitor.sh | tail -1
[INFO] Log appended: /var/log/agent-app/monitor.log
agent-admin@devbox:/var/log/agent-app$ ls -l monitor.log monitor.log.1
-rw-rw-r-- 1 agent-admin agent-core       62 Dec 18 14:06 monitor.log
-rw-rw-r-- 1 agent-admin agent-core 11000062 Dec 18 14:06 monitor.log.1
agent-admin@devbox:/var/log/agent-app$ head -1 monitor.log
[2026-12-18 14:06:46] PID:765 CPU:3.2% MEM:10.5% DISK_USED:3%
agent-admin@devbox:/var/log/agent-app$ rm -f monitor.log.1
agent-admin@devbox:/var/log/agent-app$ ls monitor.log*
monitor.log
```

11,000,062 바이트짜리 `monitor.log` 가 `monitor.log.1` 로 내려가고,
새 `monitor.log` 에는 그 실행의 점검 줄 하나(62바이트)만 남았다.
확인한 뒤 `.1` 은 지워서 디스크를 비웠다.

회전한 뒤 새로 만들어지는 파일의 권한도 손봤다. 그냥 두면 `>>` 가 파일을 만들 때
실행 계정의 `umask`(022) 를 따라 `644` 가 되어 **원래 664 이던 파일에서 그룹 쓰기 권한이 사라진다.**
처음 구현했을 때 실제로 그렇게 됐다. 그래서 서브셸 안에서만 `umask` 를 `002` 로 바꿔
만드는 순간부터 `664` 가 되게 했다.

```bash
( umask 002; set -C; : > "$f" )
```

`set -C` 를 같이 건 것은 그 자리에 같은 이름의 심볼릭 링크가 끼어들어 있으면
덮어쓰지 않고 실패하게 하려는 것이다. 로그 디렉토리는 `2770` 이라 `agent-core` 그룹의
다른 계정도 파일을 만들 수 있는데, 만든 뒤에 `chmod` 로 고치는 방식이었다면
그 사이에 링크를 끼워 넣어 엉뚱한 파일의 권한을 바꾸게 할 수 있다.
`set -C` 는 그런 경우 그냥 실패한다.

```
agent-admin@devbox:/tmp/lt$ echo target > real.txt
agent-admin@devbox:/tmp/lt$ ( umask 002; set -C; : > ./new.log ); echo "새 파일 생성=$?"
새 파일 생성=0
agent-admin@devbox:/tmp/lt$ ls -l new.log
-rw-rw-r-- 1 agent-admin agent-admin 0 Dec 18 14:47 new.log
agent-admin@devbox:/tmp/lt$ ln -s real.txt link
agent-admin@devbox:/tmp/lt$ ( umask 002; set -C; : > ./link ); echo "링크 자리=$?"
bash: ./link: cannot overwrite existing file
링크 자리=1
agent-admin@devbox:/tmp/lt$ cat real.txt
target
```

경고 파일에도 같은 정책을 걸었다. 요구사항은 `monitor.log` 만 정했지만
경고 파일도 그냥 두면 끝없이 커지기 때문이다.

---

## 9. 원상 복구 확인

점검을 위해 바꾼 것은 모두 되돌렸다.

| 바꾼 것 | 되돌린 방법 | 확인 |
|---|---|---|
| 애플리케이션 종료 | 미션 본문의 재실행 명령 | `pgrep` 이 PID 2개(4063·4064), 포트 리슨 중 |
| 방화벽 비활성화 | `sudo ufw --force enable` | `Status: active`, 점검에서 `[OK]` |
| CPU 부하 `yes` 4개 | `kill %1 %2 %3 %4` | `jobs` 가 비어 있음 |
| 10MB 로 키운 로그 | `rm -f monitor.log.1` | `ls monitor.log*` 가 한 개 |
| 보너스 검증용 더미 로그·압축 파일 | 압축 뒤 삭제 / `rm` | `archive/` 가 비어 있음 |

확인한 최종 상태는 아래와 같다.

```
ych@devbox:~$ pgrep -u agent-admin -f $AH/agent-app-linux-arm64
4063
4064
ych@devbox:~$ ss -tln | grep 15034
LISTEN 0      1            0.0.0.0:15034      0.0.0.0:*          
ych@devbox:~$ sudo ufw status | head -1
Status: active
```

---

## 10. 점검 체크리스트

| 항목 | 확인 명령어 | 결과 |
|---|---|---|
| 스크립트 위치 | `ls -l $AGENT_HOME/bin/monitor.sh` | `/home/agent-admin/agent-app/bin/monitor.sh` 존재 |
| 소유자·그룹 | `ls -l monitor.sh` | `agent-dev agent-core` |
| 권한 750 | `stat -c %a monitor.sh` | `750` (`-rwxr-x---`) |
| 실행 계정으로 실행 | `sudo -u agent-admin ./monitor.sh; echo $?` | `0` |
| 핵심 그룹 밖 계정은 거부 | `sudo -u agent-test ./monitor.sh; echo $?` | `Permission denied` / `1` |
| 프로세스 점검 (정상) | `./monitor.sh` | `Checking process ... [OK] (PID: 4063)` |
| 프로세스 점검 (종료) | 앱 종료 후 `./monitor.sh; echo $?` | `[FAIL]` / `1` |
| 포트 점검 (정상) | `./monitor.sh` | `Checking port 15034 ... [OK]` |
| 포트 닫힘 감지 | `ss -tln \| grep -c 15034` | 앱 종료 시 `0` |
| 이름 15자 절단 확인 | `pgrep agent-app-linux-arm64; echo $?` | `1` (그래서 `-f` 사용) |
| 방화벽 점검 (켜짐) | `./monitor.sh` | `Checking firewall ... [OK]` |
| 방화벽 꺼짐 경고 | `sudo ufw disable` 후 `./monitor.sh; echo $?` | `[WARNING] firewall inactive` / `0` |
| 방화벽 복구 | `sudo ufw --force enable` | `Status: active` |
| CPU 임계 경고 | `yes` 4개 후 `./monitor.sh` | `CPU threshold exceeded (42.2% > 20%)` |
| MEM 임계 경고 | `./monitor.sh` | `MEM threshold exceeded (13.1% > 10%)` |
| DISK 임계 미도달 | `df -P /` | `3%` (80% 미만, 경고 없음) |
| 로그 포맷 | `tail -1 monitor.log` | `[2026-12-18 14:40:02] PID:4063 CPU:..% MEM:..% DISK_USED:3%` |
| 로그 누적 | `wc -l monitor.log` 반복 | 줄 수가 계속 증가 |
| 경고 분리 | `grep -c WARNING monitor.log` | `0` |
| 경고 한곳 모임 | `tail -6 monitor-warn.log` | 프로세스·방화벽·메모리 경고가 함께 |
| 실패 시 점검 로그 없음 | 앱 종료 후 `wc -l monitor.log` | `35` → `35` (변화 없음) |
| cron 등록 | `crontab -l` | `* * * * * .../monitor.sh` |
| cron 실행 | `wc -l` → `sleep 90` → `wc -l` | `9` → `10` |
| cron PATH 대응 | `grep -c firewall monitor-warn.log` | `1` (수동으로 끈 때만) |
| cron 서비스 | `service cron status` | `cron is running` |
| 용량 한도 | 11MB 로 키운 뒤 실행 | `.1` 로 회전, 새 파일 62바이트 |
| 보관 개수 | 회전 함수 | `monitor.log` + `.1`~`.9` = 10개 |
| 회전 후 권한 유지 | `ls -l monitor.log` | `-rw-rw-r--` (664) |

---

## 11. 솔직히 적어 두는 것

1. **가상 머신이 아니라 도커 컨테이너에서 했다.** 그래서 `systemd` 가 없고
   `journalctl -u cron` 으로 스케줄러 실행 기록을 볼 수 없었다. 미션이 허용한 대로
   로그 증가로 검증했다. `service cron start` 로 스케줄러를 올렸다.
2. **CPU 사용률은 호스트 전체 값이다.** 컨테이너 안에서 `/proc/stat` 을 읽으면
   컨테이너가 아니라 호스트의 CPU 를 본다. 미션이 요구한 것이 "시스템 전체"라서
   그대로 두었지만, 컨테이너 자기 몫만 재려면 cgroup 쪽(`/sys/fs/cgroup/cpu.stat`)을
   읽어야 한다. 이번에는 거기까지 하지 않았다.
3. **메모리 경고는 사실상 상시로 뜬다.** 임계값 10% 가 이 서버 유휴 사용률(11% 안팎)보다
   낮아서다. 미션이 정한 값이라 그대로 썼다.
4. **용량 한도를 넘긴 상황은 일부러 만들어서 확인했다.** 실습 기간에는 10MB 에 닿지 않는다.
   파일을 키우는 데 쓴 줄은 실제 점검 결과가 아니라 같은 형식의 더미다.
5. **포트만 닫힌 상황은 앱을 멈춰서는 만들 수 없었다.** 앱을 종료하면 프로세스와 포트가
   같이 사라져 프로세스 점검에서 먼저 걸리기 때문이다. 그래서 스크립트 사본에서 포트 번호만
   열려 있지 않은 값으로 바꿔 그 경로를 확인했다(3-3절). 앱은 띄워 둔 채로 포트만 닫는 상황
   자체는 재현하지 못했다.
6. **`/tmp/agent-app.log` 소유자 문제를 겪었다.** `setup.sh` 를 `sudo` 로 돌릴 때
   `SUDO_USER` 가 없는 상태여서 로그 파일이 `root` 소유로 남았다.
   앱을 다시 띄우기 전에 `sudo rm` 으로 지워야 했다.
7. **`bin` 디렉토리 권한은 미션이 정하지 않아 직접 골랐다.** 751 로 둔 이유는 2절에 적었다.
