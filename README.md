# B4-1 self-check | 리눅스 서버 운영 수행 내역서

[관제 스크립트](bin/monitor.sh) · Bash · Ubuntu 22.04 LTS 실습 기준

제공된 x86 실행 파일로 부팅, 포트 소유 PID, 자원 수집, 로그 누적을 확인했다. 아래 1절은 Debian 13 격리 환경에서 확보한 증거다. 2~5절은 관리자 권한이 있는 실습 VM에서 재현할 절차다. 현재 환경에 sudo, UFW, ACL 명령과 cron이 없어 VM 확인이 필요한 항목은 미완료로 남겼다.

## 1. 필수 증거 체크리스트와 실행 기록

| 항목 | 판정 | 근거 또는 남은 확인 |
|---|---|---|
| SSH 20022, 원격 root 차단 | 부분 확인 | 별도 sshd 설정과 로컬 LISTEN 확인. VM 서비스와 외부 재접속 필요 |
| UFW 활성화, TCP 20022·15034만 허용 | 미확인 | VM의 기본 정책 및 전체 규칙 확인 필요 |
| 계정 3개, 그룹 2개 | 미확인 | 세 계정의 id와 그룹 명단 필요 |
| 디렉터리, ACL, 스크립트 750 | 부분 확인 | 임시 앱 디렉터리와 실제 로그 경로 사용. 역할별 접근 및 소유권 검증 필요 |
| Boot Sequence, READY, LISTEN | 확인 | 일반 사용자 agent, x86_64, 5/5 통과 |
| 프로세스, 포트, 자원, 경고 | 확인 | 실제 정상 실행 및 오류 분기 시험. UFW 비활성 응답은 모의 시험 |
| monitor.log 누적 | 확인 | 수동 2회, 아래 최근 두 줄 |
| agent-admin 매분 자동 실행 | 미확인 | crontab과 75초 전후의 로그 비교 필요 |

### SSH 독립 시험

임시 호스트 키와 설정 파일에 Port 20022, PermitRootLogin no, ListenAddress 127.0.0.1, DenyUsers *를 적용했다. 임시 sshd는 확인 후 종료했다. 아래 결과는 서비스 전체 설정 변경이나 원격 인증 시험을 증명하지 않는다.

```text
$ /usr/sbin/sshd -T -f "$PWD/sshlab/config" | grep -E '^(port|permitrootlogin) '
port 20022
permitrootlogin no
$ ss -ltnp 'sport = :20022'
LISTEN 0 128 127.0.0.1:20022 0.0.0.0:* users:(("sshd",pid=95,fd=6))
```

### 앱과 관제 실행

실행 시각은 2026-12-17 KST다. 작업 디렉터리에서 AGENT_HOME을 실습용 lab으로 지정했다. 로그 경로는 /var/log/agent-app을 사용했다. 아래는 부팅 출력, ss 결과, 두 번째 관제 출력, tail -2 결과를 발췌한 것이다.

```text
>>> Starting Agent Boot Sequence...
[1/5] Checking User Account               [OK]
   ... Running as service user 'agent' (uid=1000)
[2/5] Verifying Environment Variables     [OK]
   ... All required Envs correct
[3/5] Checking Required Files             [OK]
   ... Verified 'secret.key' with correct key string.
[4/5] Checking Port Availability          [OK]
   ... Port 15034 is available.
[5/5] Verifying Log Permission            [OK]
   ... Log directory is writable: /var/log/agent-app
------------------------------------------------------------
All Boot Checks Passed!
Agent READY
LISTEN 0      0            0.0.0.0:15034      0.0.0.0:*    users:(("agent-app-linux",pid=15,fd=4))
====== SYSTEM MONITOR RESULT ======
[HEALTH CHECK]
[OK] Process agent-app-linux-x86 (PID candidates: 13 15)
[OK] 0.0.0.0:15034 LISTEN (PID: 15)
[WARNING] UFW unavailable or permission denied
[RESOURCE MONITORING]
CPU: 2.4%  MEM: 7.0%  DISK_USED: 1%
[INFO] Log appended: /var/log/agent-app/monitor.log
[2026-12-17 04:01:01] PID:15 CPU:2.8% MEM:7.0% DISK_USED:1%
[2026-12-17 04:01:02] PID:15 CPU:2.4% MEM:7.0% DISK_USED:1%
```

이 환경에서 ss는 netlink 권한 경고 후 목록을 출력했다. /proc/net/tcp에서도 00000000:3ABA, 상태 0A를 확인했다. 3ABA는 15034의 16진수 표기다. 실행기와 작업 프로세스의 실행 파일이 같아 /proc/PID/fd의 소켓 inode까지 대조했다. 다른 프로그램이 같은 포트를 사용하면 정상으로 처리하지 않는다.

### 예외 및 경계 시험

| 시험 | 관찰 결과 |
|---|---|
| bash -n bin/monitor.sh | 구문 검사 통과 |
| 앱이 없는 상태 | process missing, 종료 코드 1 |
| 임시 폴더에서 앱 이름으로 복사한 sleep 실행, 리스너 없음 | 0.0.0.0:15034 not LISTEN, 종료 코드 1 |
| sudo 응답을 Status: inactive로 모의 | [WARNING] UFW inactive 출력 후 계속 진행 |
| CPU 20, MEM 10, DISK_USED 80 입력 | 경고 없음 |
| CPU 20.1, MEM 10.1, DISK_USED 81 입력 | 각 항목에 [WARNING] 출력 |
| 임시 로그를 9,999,999바이트로 만든 뒤 기록하는 시험 12회 | 현재 파일 60바이트, .1~.9 각 9,999,999바이트, 총 10개 |

CPU는 /proc/stat에서 1초 간격으로 읽은 전체 시간 증가분 중 idle과 iowait를 제외한 비율이다. 메모리는 100 × (MemTotal − MemAvailable) / MemTotal, 디스크는 df -P /의 사용률이다. 모두 서버 전체 기준이다. CPU와 메모리는 소수 첫째 자리로 표시한 값으로 비교한다.

로그는 한 줄을 더하면 10,000,000바이트를 넘을 때 교체한다. 디렉터리에 flock을 걸어 중복 실행이 겹쳐도 교체와 쓰기를 순서대로 처리한다. 현재 파일과 이전 9개만 남기고 가장 오래된 파일을 삭제한다. 압축은 생략했다. 앱 자체의 agent_app.log는 이 정책의 대상에서 제외된다. 상태 점검 실패 시 정상 샘플을 남기지 않으며 오류는 표준 오류로 출력한다.

## 2. Ubuntu VM 보안 설정

새 Ubuntu 22.04 VM, sudo 가능한 기존 관리 계정, 콘솔 복구 수단을 전제로 한다. 기존 원격 세션은 새 포트 접속에 성공할 때까지 유지한다. 클라우드 방화벽을 사용한다면 먼저 관리 IP에서 20022로 접근할 수 있게 한다. 포트 변경은 기본 포트로 들어오는 자동 접속 시도를 줄인다. root 직접 접속을 막으면 관리자가 개인 계정으로 접속한 뒤 필요한 작업에만 sudo를 사용할 수 있다.

```bash
sudo apt-get update
sudo apt-get install -y openssh-server ufw acl cron iproute2 util-linux
sudo ufw status numbered
sudo ufw allow 20022/tcp
sudo ufw allow 15034/tcp
sudo grep -nE '^[[:space:]]*(Include|Port|PermitRootLogin|Match)[[:space:]]' \
  /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null || true
sudo cp -an /etc/ssh/sshd_config /etc/ssh/sshd_config.b4-backup
printf '%s\n' 'Port 20022' 'PermitRootLogin no' | sudo tee /etc/ssh/sshd_config.d/00-agent.conf
sudo sshd -t && sudo sshd -T | grep -E '^(port|permitrootlogin) '
```

출력이 port 20022 한 개와 permitrootlogin no인지 확인한다. 기존 Port 22 등 다른 명시적 포트가 남으면 해당 설정을 정리하고 다시 검사한다. 기본 Include가 활성화된 ssh.service 기준이다.

```bash
sudo sshd -t && sudo systemctl restart ssh.service
sudo ss -ltnp | grep sshd
```

다른 터미널에서 실제 계정과 주소로 ssh -p 20022 사용자명@서버주소 접속을 확인한 뒤 아래를 진행한다. UFW는 기존 허용 규칙을 자동으로 없애지 않는다. 전용 VM에서 불필요한 규칙은 sudo ufw delete 번호로 하나씩 삭제하고 매번 번호를 재확인한다. 운영 서버에서 일괄 초기화하지 않는다.

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw enable
sudo ufw status verbose
sudo ufw status numbered
```

활성 상태와 기본 수신 거부, IPv4 및 활성화된 IPv6의 허용 포트가 TCP 20022와 15034뿐인지 확인한다. 새 SSH 연결을 다시 시험한다.

## 3. 역할과 디렉터리 권한

이후 명령은 저장소 최상위에서 같은 Bash 세션으로 실행한다. 첫 설치용 명령이며 기존 동명 계정이나 디렉터리가 있으면 먼저 소유권과 데이터를 확인한다. AGENT_HOME은 홈 디렉터리 전체를 열 필요가 없도록 /opt/agent-app으로 정했다.

```bash
sudo groupadd agent-common
sudo groupadd agent-core
for u in agent-admin agent-dev agent-test; do
  sudo useradd -m -s /bin/bash -G agent-common "$u"
done
for u in agent-admin agent-dev; do
  sudo usermod -aG agent-core "$u"
done
H=/opt/agent-app
L=/var/log/agent-app
sudo install -d -o root -g agent-common -m 0750 "$H"
sudo install -d -o root -g agent-core -m 0750 "$H/bin"
sudo install -d -o root -g agent-common -m 2770 "$H/upload_files"
sudo install -d -o root -g agent-core -m 2770 "$H/api_keys" "$L"
sudo setfacl -m d:u::rwx,d:g::rwx,d:o::--- "$H/upload_files" "$H/api_keys" "$L"
sudo install -o agent-dev -g agent-core -m 0750 bin/monitor.sh "$H/bin/monitor.sh"
for u in agent-admin agent-dev agent-test; do id "$u"; done
getent group agent-common agent-core
sudo ls -ld "$H" "$H"/* "$L" "$H/bin/monitor.sh"
sudo getfacl -p "$H/upload_files" "$H/api_keys" "$L"
```

setgid는 새 파일의 그룹을 부모 디렉터리에서 물려받게 한다. 기본 ACL은 생성 프로그램이 허용하는 범위에서 그룹 쓰기 권한을 유지한다. QA는 업로드 파일을 공유하되 키와 로그에는 접근할 수 없다. 아래 시험은 고유한 임시 파일만 만들고 지운다.

```bash
for u in agent-admin agent-dev agent-test; do
  for d in "$H/upload_files" "$H/api_keys" "$L"; do
    if sudo -u "$u" bash -c 'f=$(mktemp "$1/check.XXXXXX") && echo ok > "$f" && cat "$f" >/dev/null && rm "$f"' _ "$d"; then
      echo "$u $d ALLOW"
    else
      echo "$u $d DENY"
    fi
  done
done
```

기대 결과는 admin과 dev가 각각 세 경로 모두 ALLOW, test가 upload_files만 ALLOW다.

## 4. 제공 바이너리 실행과 키 경로 차이

과제 명세는 AGENT_KEY_PATH=$AGENT_HOME/api_keys/t_secret.key를 지정한다. 제공된 x86 파일로 이 값을 직접 시험하면 2단계에서 Key Path Mismatch가 발생했다. 디렉터리로 변경하자 3단계에서 Missing File: secret.key가 발생했다. 따라서 명세의 파일을 원본으로 유지하고 앱 실행 시에만 환경 변수를 디렉터리로 바꾼다. ARM64 파일은 아키텍처만 확인했고 부팅 동작은 미검증이다.

배포받은 바이너리를 저장소 밖에 두고 아래 APP_SRC를 실제 경로로 지정한다. 공개 저장소에는 바이너리나 키 파일을 포함하지 않는다.

```bash
case "$(uname -m)" in
  x86_64) APP=agent-app-linux-x86 ;;
  aarch64|arm64) APP=agent-app-linux-arm64 ;;
  *) echo '지원하지 않는 CPU'; exit 1 ;;
esac
APP_SRC="$HOME/Downloads/$APP"
sudo install -o root -g agent-core -m 0750 "$APP_SRC" "$H/$APP"
sudo tee "$H/env.sh" >/dev/null <<'ENV'
export AGENT_HOME=/opt/agent-app
export AGENT_PORT=15034
export AGENT_UPLOAD_DIR="$AGENT_HOME/upload_files"
export AGENT_KEY_PATH="$AGENT_HOME/api_keys/t_secret.key"
export AGENT_LOG_DIR=/var/log/agent-app
ENV
sudo chown root:agent-core "$H/env.sh"
sudo chmod 640 "$H/env.sh"
sudo -u agent-admin bash -c '
  set -e
  source /opt/agent-app/env.sh
  printf "%s\n" agent_api_key_test > "$AGENT_KEY_PATH"
  chmod 660 "$AGENT_KEY_PATH"
  ln -s t_secret.key "$AGENT_HOME/api_keys/secret.key"
'
sudo ls -l "$H/api_keys"
```

환경 파일에 경로와 포트를 모아 실행 디렉터리와 로그인 셸에 따른 차이를 줄였다. 터미널 A에서 다음을 실행하고 자동 관제 확인이 끝날 때까지 유지한다. 종료는 Ctrl+C다.

```bash
sudo -u agent-admin bash -c '
  set -e
  source /opt/agent-app/env.sh
  test -r "$AGENT_KEY_PATH"
  export AGENT_KEY_PATH=$(dirname "$AGENT_KEY_PATH")
  env | grep "^AGENT_"
  cd "$AGENT_HOME"
  exec "./$1"
' _ "$APP"
```

5개 [OK], Agent READY 및 로그 파일 생성 오류가 없는지 확인한다. 앱은 AGENT_LOG_DIR을 변경해도 자체 로그를 /var/log/agent-app/agent_app.log에 쓰려고 하므로 이 경로를 미리 준비한다.

## 5. 관제와 매분 자동 실행

터미널 B에서 실행한다. UFW 조회 명령 한 개만 비밀번호 없이 허용한다. agent-dev가 수정할 수 있는 monitor.sh 자체에는 sudo 권한을 부여하지 않는다.

```bash
H=/opt/agent-app
L=/var/log/agent-app
sudo ss -ltnp 'sport = :15034'
sudo visudo -f /etc/sudoers.d/agent-monitor
```

아래 한 줄을 입력하고 저장한다.

```text
agent-admin ALL=(root) NOPASSWD: /usr/sbin/ufw status
```

```bash
sudo visudo -c
sudo -u agent-admin sudo -n /usr/sbin/ufw status
sudo -u agent-admin "$H/bin/monitor.sh"
sudo tail -n 5 "$L/monitor.log"
sudo systemctl enable --now cron
sudo crontab -u agent-admin -e
```

기존 항목을 보존하고 아래 한 줄을 한 번만 추가한다. 수집값은 스크립트가 직접 기록하며 콘솔 메시지는 logger로 보낸다. 실행 시 로그인 셸의 환경 파일에 의존하지 않는다.

```cron
* * * * * /opt/agent-app/bin/monitor.sh 2>&1 | /usr/bin/logger -t agent-monitor
```

아래 75초 동안 수동 실행을 멈춘다. 교체가 발생하면 이전 파일과 새 파일의 마지막 시각을 비교한다.

```bash
sudo crontab -u agent-admin -l
sudo systemctl is-active cron
date '+%F %T'
sudo wc -l "$L/monitor.log"
sudo tail -n 2 "$L/monitor.log"
sleep 75
date '+%F %T'
sudo wc -l "$L/monitor.log"
sudo tail -n 3 "$L/monitor.log"
sudo journalctl -t agent-monitor --since '3 minutes ago' --no-pager
```

### VM 증거 추가 위치

실습 후 아래 영역에 실제 출력을 붙이고 1절 판정을 갱신한다. 공개 전 서버 주소, 호스트명과 인증 정보는 가린다.

```text
[SSH] sshd -T, ss, 새 세션 접속 결과
[UFW] status verbose 및 numbered
[계정과 권한] id, getent, ls, getfacl, 접근 시험
[앱] agent-admin 부팅 5단계, READY 및 0.0.0.0:15034
[관제] monitor.sh 출력, UFW 상태, monitor.log 최근 행
[cron] crontab -l, 75초 전후 시각·행 수·최근 행, journalctl
```

참고 문서 · [Ubuntu OpenSSH](https://ubuntu.com/server/docs/how-to/security/openssh-server/) · [Ubuntu UFW](https://ubuntu.com/server/docs/how-to/security/firewalls/)
