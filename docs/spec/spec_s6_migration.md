---
spec_version: 0.3.2
date: 2026-12-05
status: runtime-validated-with-open-items
baseline:
  entrypoint_sh: 955 dòng, section 0 đến 11 (933 dòng gốc + start_job_worker và nhánh "autopilot không sống" đã sửa ngày 2026-12-05)
  dockerfile: base oven/bun:1.4.4, có util-linux, GBRAIN_HOME, Include ssh_config.d/50-gbrain.conf (dòng 52-53), không có procps/xz-utils
  compose: PUID/PGID mặc định 1000, init:true, mount ./.config tại /home/gbrain/.gbrain và /root/.gbrain, GBRAIN_MODE=managed
changes:
  - version: 0.3.2
    items:
      - thêm bất biến 16 (một full persistence consumer trên host, upstream #6317): job-worker/run sleep GBRAIN_JOB_WORKER_START_DELAY (mặc định 5 s) trước khi exec để serve đăng ký heartbeat trước; tài liệu hóa hai_consumers_on_host, persistence.single_consumer và cách restart riêng job-worker; thêm tiêu chí nghiệm thu 21
  - version: 0.3.1
    items:
      - bất biến 10 và nghiệm thu lock chuyển thành gate có phê duyệt bảo mật rõ ràng trước khi bật `chmod o+x /root`
      - ví dụ Dockerfile tải tường minh cả bốn file s6-overlay, kiểm tra định dạng/tên checksum rồi mới chạy `sha256sum -c` và giải nén
      - dọn autopilot lock và `git status` được xử lý best-effort, không làm chết watchdog/autocommit dưới `set -e`
  - version: 0.3.0
    items:
      - baseline cập nhật theo entrypoint.sh, Dockerfile và docker-compose.yml thật (0.2.x viết trên baseline 834 dòng đã cũ)
      - "set -eu" bỏ khỏi code port từ entrypoint; chỉ dùng "set -e" (bất biến 12)
      - thêm 15-env (chuẩn hóa ANTHROPIC_BASE_URL/OPENAI_BASE_URL và export_env) (bất biến 13)
      - thêm autopilot-watchdog; job-worker luôn chạy độc lập và autopilot luôn dispatch-only với `--no-worker`
      - gbrain upgrade --restart-only: đặt self_upgrade.{worker,serve,autopilot}_launcher=external sau mỗi lần init (bất biến 17)
      - serve/finish chỉ halt khi serve crash, không halt khi dừng sạch (để upgrade restart serve không làm sập container)
      - cấu hình ssh hệ thống do 35-ssh ghi (root) sau khi biết key nào đã copy được, thay vì 00-identity
      - 00-identity thêm entry /etc/passwd cho PUID chưa có; mọi script cd /app
      - Dockerfile: bỏ Include, thêm procps/xz-utils, strip CRLF cho rootfs, ghim s6-overlay, S6_SERVICES_GRACETIME
      - compose: bỏ init:true, sửa comment, tag image riêng; nghiệm thu 2 sửa lại, thêm nghiệm thu 10 đến 20
  - version: 0.2.1
    items:
      - bất biến 3 sửa lại: file ssh được Include phải thuộc root (ssh từ chối owner khác root/người gọi); 00-identity ghi /etc/ssh/ssh_config.d/50-gbrain.conf bằng root
  - version: 0.2.0
    items:
      - Historical (superseded by 0.3.1): bất biến 10 (lock ghi nhận ở /root/.gbrain: chmod o+x /root, giữ mount /root/.gbrain)
      - bất biến 11 (docker exec không đi qua s6)
      - Historical (superseded by 0.3.1): 00-identity thêm bước chmod o+x /root
      - nghiệm thu mục 9 (lock đã ghi nhận); compose giữ hai mount cùng ./.config
  - version: 0.1.0
    items:
      - bản phác đầu: ánh xạ section sang cont-init.d/services.d, prompt cho agent
---

# Chuyển entrypoint.sh của gbrain sang s6-overlay (services.d)

> Trạng thái: **đã kiểm thử runtime trên Docker/s6-overlay x86_64; một số acceptance case tùy chọn vẫn chưa chạy.**
> Mọi chỗ ghi "VERIFY" là giả định về hành vi của s6-overlay v3 hoặc gbrain mà agent thực thi phải tự kiểm chứng bằng test thật.
> Đã build và chạy trong container s6 thật trên Docker Engine 29.9.3, x86_64, s6-overlay v3.2.1.0. Runtime evidence cùng các acceptance case còn mở được ghi tại [acceptance-evidence-s6.md](acceptance-evidence-s6.md). SIGTERM tới PID serve được restart và giữ container sống; SIGKILL tới PID serve làm s6 dừng services, container thoát mã 0. Các đoạn logic/acceptance khác chưa liệt kê trong evidence vẫn chưa được xác minh.

## 1. Mục tiêu và phạm vi

- Thay `entrypoint.sh` (955 dòng, nhiều vòng lặp nền bằng `&`) bằng s6-overlay: init một lần (`cont-init.d`) + dịch vụ được giám sát (`services.d`).
- **Giữ nguyên hành vi** (mục 6), trừ các khác biệt có chủ ý ở 1.1. Đây là refactor về quản lý tiến trình, không thêm tính năng.
- Giữ nguyên hai cách chạy: root (`PUID=0`) và non-root qua `PUID`/`PGID`. Cách thứ ba của entrypoint (container khởi động thẳng bằng `user:`) **không còn được hỗ trợ** (mục 5, điểm 2).
- Ngoài phạm vi: đổi logic gbrain, đổi cấu hình DB (ví dụ `git_durability`), đổi secret trong compose, và thay đổi cơ chế queue. Worker duy nhất do s6 quản lý; autopilot luôn chạy dispatch-only với `--no-worker`.

### 1.1 Khác biệt có chủ ý so với entrypoint.sh

| # | Entrypoint hiện tại | Bản s6 | Lý do |
|---|---|---|---|
| D1 | Worker độc lập chạy nền từ entrypoint | `job-worker` là longrun chạy thẳng `exec gbrain jobs work` | s6 là process supervisor duy nhất; không daemonize lồng nhau |
| D2 | Worker ownership phụ thuộc kết quả start script | Worker luôn chạy độc lập; autopilot luôn được khởi động với `--no-worker` | Loại bỏ ownership mơ hồ và tránh autopilot sống nhưng không có worker |
| D2a | `gbrain autopilot --install` rồi chạy start script sinh sẵn | Dùng `--install` để chuẩn bị config/env, sau đó chạy `gbrain autopilot --no-worker --brain host` trực tiếp | Wrapper sinh bởi `--install` không có `--no-worker` và sẽ tạo worker con |
| D3 | Container có `serve` làm PID 1; serve chết thì container thoát | `serve/finish` chỉ halt khi serve crash | `gbrain upgrade --restart-only` dừng serve; halt sẽ giết luôn tiến trình upgrade đang chạy trong container |
| D4 | Watchdog mặc định kiểm tra mỗi 120 s | Mặc định 60 s | Cửa sổ 5 phút của `autopilot_launcher=external` (mục 5, điểm 5) |
| D5 | Khởi chạy autopilot từ entrypoint, chờ 30 s tại chỗ trước khi chạy serve | Khởi chạy từ service `autopilot-watchdog`, không chặn khởi động serve | Watchdog chịu trách nhiệm relaunch; serve lên sớm hơn |
| D6 | Init mới không chọn content root; classic tự cập nhật source path bằng SQL | Init database mới dùng `--content-root "$BRAIN_DIR"`; cả hai mode từ chối path hiện hữu khác, không tự di chuyển | Tương thích GBrain v0.60.889.0 và bảo vệ source hiện hữu |

D6 áp dụng cho database mới và database đã có: init mới yêu cầu `BRAIN_DIR` rỗng, dừng khi init thất bại và giữ marker `$GBRAIN_DIR/.wrapper-init-pending` để chặn các bước sau và lần start tiếp theo, kể cả khi schema đã được tạo một phần. Operator phải kiểm tra và xử lý database, config và content trước khi xóa marker. Không xóa hoặc tự adopt dữ liệu có sẵn. Các thay đổi này không thay đổi supervisor, quyền uid đích hay `git_durability`. Kiểm thử riêng database mới managed/classic, restart, thư mục có dữ liệu và source hiện hữu khác path; xác nhận sync, bảo toàn dữ liệu và không tự cập nhật path.

## 2. Ánh xạ section của entrypoint.sh sang s6

| Section hiện tại | Chuyển thành | Loại |
|---|---|---|
| Đầu file: validate `GBRAIN_MODE`, `BRAIN_DIR`, `GBRAIN_SOURCE_ID`, `GBRAIN_REFRESH_UPSTREAM` | `/etc/gbrain/lib.sh` + chạy ở `00-identity` | init |
| 0. Identity / PUID / PGID / chown / `HOME=GBRAIN_HOME` | `cont-init.d/00-identity` (thêm entry `/etc/passwd`, tạo `/run/gbrain`) | init, root |
| 1. Chờ Postgres | `cont-init.d/10-wait-postgres` | init |
| 2, 2b. Báo API key, chuẩn hóa endpoint | `cont-init.d/15-env` (**phải `export_env` giá trị đã chuẩn hóa**) | init |
| 3, 4, 4b. Phát hiện/khởi tạo brain, cấu hình lại mỗi lần start | `cont-init.d/20-brain-init` (thêm: launcher `external`, tính `EMBED_CAP_ARGS`) | init, user đích |
| 5. Git repo + git config + `safe.directory` + cảnh báo `is_mountpoint` | `cont-init.d/30-git-repo` | init, user đích |
| 5b. SSH (copy key, `known_hosts`) + cấu hình ssh hệ thống | `cont-init.d/35-ssh` (script root, dùng `as_user` cho phần copy key) | init |
| 6. Source path trong Postgres | `cont-init.d/40-source` | init, user đích |
| 7. Auto-commit watcher (chỉ `classic`) | `services.d/autocommit` | longrun, rảnh khi không phải classic |
| 8. Vòng lặp sync + embed (+ refresh upstream) | `services.d/sync-loop` | longrun |
| 9. Dọn lock/pid cũ, xoay `autopilot.log`, `--install` để chuẩn bị metadata, mirror env | `cont-init.d/50-autopilot-install` (chỉ **chuẩn bị**; đặt trạng thái `ready` hoặc `off`) | init, user đích |
| 9. Chạy autopilot dispatch-only, sanity check `--status`, watchdog | `services.d/autopilot-watchdog` | longrun |
| 10. Worker độc lập duy nhất (`gbrain jobs work`) | `services.d/job-worker` | longrun |
| 10b. Báo `git_durability` (chỉ đọc) | `cont-init.d/60-writer-report` | init |
| 11. `exec gbrain serve` (PID 1 cũ) | `services.d/serve` | longrun, **chủ chốt** |

## 3. Cấu trúc thư mục

```
rootfs/
  etc/
    gbrain/
      lib.sh                      # hàm dùng chung (mục 4.3)
    cont-init.d/
      00-identity
      10-wait-postgres
      15-env
      20-brain-init
      30-git-repo
      35-ssh
      40-source
      50-autopilot-install
      60-writer-report
    services.d/
      serve/             run  finish
      sync-loop/         run
      autocommit/        run
      autopilot-watchdog/ run
      job-worker/        run  finish
```

`/etc/ssh/ssh_config.d/50-gbrain.conf` **không** nằm trong rootfs và **không** được tạo ở Dockerfile: `35-ssh` ghi nó lúc chạy (mục 4.6).

Quy ước chung: mọi script bắt đầu bằng `#!/command/with-contenv sh` (VERIFY: đường dẫn `/command/` đúng với phiên bản đã chọn), dùng **`set -e`** (xem bất biến 12), `. /etc/gbrain/lib.sh` và `cd /app` (entrypoint chạy với `WORKDIR /app`; VERIFY xem có script nào phụ thuộc cwd). Với mọi lệnh được thiết kế là best-effort/warn-and-continue, phải đặt trong `if`, `||` hoặc xử lý mã thoát tường minh; không gọi trực tiếp dưới `set -e`. Rà soát từng lệnh init/service có hành vi này trước khi chốt script, đặc biệt autopilot install, refresh, embed, dọn lock/pid cũ, `clear_dead_autopilot_lock`, `git status`, `git add`, status/health checks và thao tác SSH/Git tùy chọn.

## 4. Phác các script chính

### 4.1 Truyền biến giữa các bước

Shell của từng script cont-init không dùng chung biến. Cách truyền:

- Giá trị tính ra ở init được ghi thành từng file trong `/run/s6/container_environment/<TÊN>` bằng `export_env`; script dùng `with-contenv` đọc được. (VERIFY)
- Danh sách tối thiểu phải `export_env`: `HOME`, `PUID`, `PGID`, `GBRAIN_DIR`, `BRAIN_DIR`, `GBRAIN_MODE`, `GBRAIN_SOURCE_ID`, `GBRAIN_REFRESH_UPSTREAM`, `REFRESH_ENABLED`, `SYNC_INTERVAL`, `EMBED_CAP_ARGS`, `GIT_SSH_COMMAND`, **`ANTHROPIC_BASE_URL`**, **`OPENAI_BASE_URL`** (hai biến cuối: giá trị đã thêm `/v1`).
- Cờ nội bộ không cần là biến môi trường ghi vào `/run/gbrain/<tên>` (tạo ở `00-identity`): `autopilot-state`, `serve-graceful`.
- VERIFY (rất quan trọng): `with-contenv` (s6-envdir) có thể **xóa** biến có giá trị rỗng. Compose truyền `VOYAGE_API_KEY`, `OPENAI_API_KEY`, `OPENAI_BASE_URL`, `BRAIN_REMOTE` và `EMBED_MAX_USD_PER_RUN` dưới dạng chuỗi rỗng khi không đặt. Script phải chạy đúng cả khi biến "không đặt" lẫn "đặt rỗng", và `EMBED_MAX_USD_PER_RUN` dùng `env_is_set` (bất biến 14).

### 4.2 Chạy lệnh dưới uid đích

`setpriv` và đoạn re-exec `/bin/sh "$0"` trong entrypoint **không còn cần**. Dùng `as_user` (chạy rồi quay lại) hoặc `exec_as_user` (thay thế tiến trình; dùng ở dòng cuối của `run`), cả hai định nghĩa trong `lib.sh`. Chúng không tra cứu `/etc/passwd` nên chạy được với uid tùy ý.

Các bước 20 đến 60 gọi `as_user gbrain ...`, `as_user git ...`. Không được để `gbrain`/`git` chạy bằng root khi `PUID` khác 0, nếu không file sinh ra thuộc root và gây lại lỗi `EACCES` ở worktree lock.

### 4.3 `lib.sh`

Các hàm `is_uint`, `require_writable`, `fix_owner`, `refresh_upstream` **copy nguyên văn** từ entrypoint.sh. Các hàm sau **viết mới** (không có trong entrypoint):

```sh
GBRAIN_RUN=/run/gbrain
S6_ENV=/run/s6/container_environment

export_env() {            # export_env NAME VALUE: các script/service chạy sau đọc được qua with-contenv
  printf '%s' "$2" > "$S6_ENV/$1"
}

env_is_set() {            # phân biệt "không đặt" và "đặt rỗng" (VERIFY: file rỗng còn tồn tại trong container_environment)
  [ -e "$S6_ENV/$1" ]
}

as_user() {               # chạy lệnh với uid:gid đích rồi quay lại
  if [ "${PUID:-0}" = "0" ]; then
    "$@"
  else
    s6-applyuidgid -u "$PUID" -g "${PGID:-$PUID}" -G "" "$@"
  fi
}

exec_as_user() {          # thay thế tiến trình hiện tại; dùng ở dòng cuối của run
  if [ "${PUID:-0}" = "0" ]; then
    exec "$@"
  else
    exec s6-applyuidgid -u "$PUID" -g "${PGID:-$PUID}" -G "" "$@"
  fi
}

idle_forever() {          # service "không có việc": vẫn chạy để s6 không restart và không báo lỗi
  while :; do sleep 3600; done
}

write_state() {           # trạng thái autopilot: off | ready | running | lost
  mkdir -p "$GBRAIN_RUN"
  printf '%s\n' "$1" > "$GBRAIN_RUN/autopilot-state.tmp" && mv "$GBRAIN_RUN/autopilot-state.tmp" "$GBRAIN_RUN/autopilot-state"
}

read_state() {
  cat "$GBRAIN_RUN/autopilot-state" 2>/dev/null || echo off
}

autopilot_alive() {       # chạy bằng root nên kill -0 được tiến trình của mọi uid
  _apid=$(cat "$GBRAIN_DIR/autopilot.pid" 2>/dev/null || true)
  is_uint "$_apid" && kill -0 "$_apid" 2>/dev/null
}

clear_dead_autopilot_lock() {   # nguyên văn logic của entrypoint
  _lpid=$(cat "$GBRAIN_DIR/autopilot.lock" 2>/dev/null || true)
  if is_uint "$_lpid" && kill -0 "$_lpid" 2>/dev/null; then
    return 0
  fi
  if ! rm -rf "$GBRAIN_DIR/autopilot.lock" "$GBRAIN_DIR/autopilot.pid"; then
    echo "[watchdog] could not clear stale autopilot lock/pid; continuing with launch" >&2
    return 1
  fi
}

launch_autopilot() {
  if [ "${PUID:-0}" = "0" ]; then
    nohup gbrain autopilot --no-worker --brain host >> "$GBRAIN_DIR/autopilot.log" 2>&1 &
  else
    nohup s6-applyuidgid -u "$PUID" -g "${PGID:-$PUID}" -G "" gbrain autopilot --no-worker --brain host >> "$GBRAIN_DIR/autopilot.log" 2>&1 &
  fi
  printf '%s\n' "$!" > "$GBRAIN_DIR/autopilot.pid"
}
```

### 4.4 `cont-init.d/00-identity` (rút gọn)

```text
1) validate GBRAIN_MODE / BRAIN_DIR / GBRAIN_SOURCE_ID / GBRAIN_REFRESH_UPSTREAM (copy từ phần đầu entrypoint.sh)
2) PUID mặc định 0, PGID mặc định PUID; kiểm tra is_uint
   nếu `id -u` khác 0 (container khởi động thẳng bằng user thường): in thông báo rõ "không hỗ trợ, dùng PUID/PGID" và exit 2
3) HOME="$GBRAIN_HOME" nếu đặt; export_env HOME / PUID / PGID / GBRAIN_DIR ($GBRAIN_HOME/.gbrain) / BRAIN_DIR / GBRAIN_MODE / GBRAIN_SOURCE_ID / GBRAIN_REFRESH_UPSTREAM
4) mkdir -p TARGET_HOME, $GBRAIN_HOME/.gbrain, BRAIN_DIR, /run/gbrain (root, 0755)
5) Chỉ khi deployment đã chọn phương án lock legacy và có phê duyệt bảo mật được ghi nhận (xem bất biến 10): `chmod o+x /root` khi PUID != 0. Nếu chưa có phê duyệt, không chạy lệnh này và migration chưa đạt gate triển khai; không được giả vờ đạt nghiệm thu lock bằng cách bỏ qua quyết định exposure.
6) rm -rf "${SSH_RUNTIME_DIR:-/home/gbrain/.ssh-runtime}"     # tránh thư mục cũ thuộc uid khác
7) khi PUID != 0: fix_owner (find-based, recursive) cho .gbrain và BRAIN_DIR; shallow cho HOME và cha của BRAIN_DIR
   Lưu ý: khi legacy mount còn được giữ, /home/gbrain/.gbrain và /root/.gbrain là CÙNG thư mục host, nên chown một lần là đủ cho cả hai
8) khi PUID != 0 và chưa có entry passwd cho uid đó: thêm (xem khối dưới)
9) require_writable cho .gbrain (exit 77 nếu không ghi được)
```

Entry passwd (bước 8; entrypoint cũ chỉ làm được khi `/etc/passwd` ghi được, ở đây `00-identity` là root nên luôn làm được; thiếu entry thì ssh và git báo `No user exists for uid`):

```sh
if [ "$PUID" != "0" ] && ! getent passwd "$PUID" >/dev/null 2>&1; then
  echo "gbrain-uid${PUID}:x:${PUID}:${PGID}:gbrain:${HOME}:/bin/sh" >> /etc/passwd
fi
```

### 4.5 `15-env` và phần bổ sung của `20-brain-init`

`15-env`: in trạng thái API key (như section 2) và chuẩn hóa endpoint. Entrypoint dùng `export`, nhưng `export` trong một script cont-init **không sang** service, nên phải ghi bằng `export_env`:

```sh
normalize_base_url() {
  case "$1" in
    */v[0-9]|*/v[0-9]/) printf '%s' "$1" ;;
    */) printf '%sv1' "$1" ;;
    *)  printf '%s/v1' "$1" ;;
  esac
}

for var in ANTHROPIC_BASE_URL OPENAI_BASE_URL; do
  val=$(printenv "$var" 2>/dev/null || true)
  [ -n "$val" ] || continue
  norm=$(normalize_base_url "$val")
  if [ "$norm" != "$val" ]; then
    echo "  ⚠ $var missing /v1 — normalizing: $val -> $norm"
    export_env "$var" "$norm"
  fi
  echo "  ✓ $var=$norm (custom endpoint)"
done
```

`20-brain-init`, sau `gbrain init` và bước patch embedding (vì init ghi đè `config.json`):

```sh
# 4b: EMBED_MAX_USD_PER_RUN. Không đặt -> 1; đặt rỗng -> tắt (compose dùng ${EMBED_MAX_USD_PER_RUN-1})
if env_is_set EMBED_MAX_USD_PER_RUN; then
  EMBED_MAX_USD_PER_RUN=$(cat "$S6_ENV/EMBED_MAX_USD_PER_RUN")
else
  EMBED_MAX_USD_PER_RUN=1
fi
if [ -n "$EMBED_MAX_USD_PER_RUN" ]; then
  as_user gbrain config set consent.preapprove.paid.max_usd_per_run "$EMBED_MAX_USD_PER_RUN" \
    && echo "Embed preapproval: up to \$${EMBED_MAX_USD_PER_RUN} per paid run" \
    || echo "  [warn] could not set consent.preapprove.paid.max_usd_per_run"
  export_env EMBED_CAP_ARGS "--max-usd $EMBED_MAX_USD_PER_RUN"
else
  export_env EMBED_CAP_ARGS ""
fi

# Để `gbrain upgrade --restart-only` chạy được (bất biến 17). Phải đặt lại mỗi lần start vì init ghi đè config.json.
for key in worker_launcher serve_launcher autopilot_launcher; do
  as_user gbrain config set "self_upgrade.$key" external \
    && echo "  self_upgrade.$key=external" \
    || echo "  [warn] could not set self_upgrade.$key (gbrain cũ không biết key này?)"
done
```

Không đặt `self_upgrade.mode`: giữ mặc định `notify`.

### 4.6 `cont-init.d/35-ssh`

Script chạy bằng root (cần ghi `/etc/ssh`), dùng `as_user` cho mọi thao tác trên thư mục runtime của uid đích. Trình tự:

1. Tìm nguồn key như section 5b (`$SSH_MOUNT_DIR`, `$HOME/.ssh`, `/root/.ssh`).
2. `as_user mkdir -p` và `chmod 700` thư mục `${SSH_RUNTIME_DIR:-/home/gbrain/.ssh-runtime}`; `as_user cp` từng key (không `*.pub`), `chmod 600`; ghi nhận **tên các key đã copy được**.
3. `as_user ssh-keyscan ... > known_hosts` (github.com, ssh.github.com), như entrypoint.
4. Ghi cấu hình ssh hệ thống bằng hàm dưới (root sở hữu, 0644; xem bất biến 3), rồi `export_env GIT_SSH_COMMAND ...` như entrypoint.
5. Đặt `origin` và `fetch` theo `BRAIN_REMOTE` bằng `as_user git ...`.

```sh
write_system_ssh_config() {   # $1 = thư mục runtime, các đối số còn lại = tên key đã copy được
  rt="$1"; shift
  conf=/etc/ssh/ssh_config.d/50-gbrain.conf
  mkdir -p /etc/ssh/ssh_config.d
  if [ "$#" -eq 0 ]; then
    rm -f "$conf"
    return 0
  fi
  {
    echo "Host *"
    echo "  IdentitiesOnly yes"
    echo "  StrictHostKeyChecking accept-new"
    echo "  UserKnownHostsFile $rt/known_hosts"
    for k in "$@"; do
      echo "  IdentityFile $rt/$k"
    done
  } > "$conf.tmp"
  chown 0:0 "$conf.tmp"
  chmod 644 "$conf.tmp"
  mv "$conf.tmp" "$conf"
}
```

### 4.7 `cont-init.d/50-autopilot-install` (chỉ chuẩn bị)

Giữ logic section 9 cho đến hết bước mirror env, **không** chạy start script sinh bởi `--install`:

- `AUTOPILOT_ENABLED` khác `true`: in "Autopilot disabled ...", `write_state off`.
- Không có `VOYAGE_API_KEY`/`OPENAI_API_KEY`: in "Autopilot skipped — ...", `write_state off`.
- Ngược lại: dọn `autopilot.lock`/`autopilot.pid` cũ, xoay `autopilot.log` (giữ 5 bản), chạy `as_user gbrain autopilot --install --yes --no-inject --brain host` để tạo/cập nhật env và metadata. Bắt mã thoát bằng `if ...; then ...; else rc=$?; ...; fi` để `set -e` không thoát trước khi ghi trạng thái.
- Chỉ khi install thành công mới mirror env vào `~/.gbrain/env` (dùng giá trị đã chuẩn hóa, xem bất biến 13) và `write_state ready`. Install lỗi thì log mã thoát và `write_state lost`; không cho watchdog chạy daemon với metadata/env chưa hoàn chỉnh. Không đủ điều kiện thì `write_state off`; worker vẫn chạy. Không cần parse hoặc chạy `Start script:` vì wrapper đó không truyền `--no-worker`.

### 4.8 Máy trạng thái autopilot/worker

Trạng thái trong `/run/gbrain/autopilot-state`:

| Trạng thái | Nghĩa | `job-worker` |
|---|---|---|
| `off` | autopilot tắt hoặc thiếu key | chạy ngay |
| `ready` | đã chuẩn bị, `autopilot-watchdog` chưa xác nhận daemon | chạy ngay; worker không chờ autopilot |
| `running` | daemon dispatch-only sống (đã xác nhận `autopilot.pid`) | chạy |
| `lost` | daemon không sống, watchdog bỏ cuộc, hoặc cấu hình autopilot lỗi | chạy |

`autopilot-watchdog/run` (chuyển logic section 9 sang đây; trạng thái `ready` hoặc `running` đều được xử lý, để service restart giữa chừng vẫn tiếp tục giám sát). Watchdog khởi chạy `gbrain autopilot --no-worker --brain host`, không chạy `Start script:` và không tạo worker:

```sh
#!/command/with-contenv sh
set -e
. /etc/gbrain/lib.sh
cd /app

state=$(read_state)
case "$state" in
  ready|running) ;;
  *) echo "[watchdog] autopilot state=$state: nothing to watch"; idle_forever ;;
esac

WD_INTERVAL="${AUTOPILOT_WATCHDOG_INTERVAL:-60}"
WD_MAX_RESTARTS="${AUTOPILOT_WATCHDOG_MAX_RESTARTS:-5}"

if [ "$state" = "ready" ]; then
  if autopilot_alive; then
    echo "[watchdog] autopilot already alive; skipping launch"
  else
    echo "Starting autopilot ..."
    rc=0
    launch_autopilot || rc=$?
    if [ "$rc" -ne 0 ]; then
      echo "  [warn] autopilot start failed (exit $rc); the independent job worker continues running."
      write_state lost
      idle_forever
    fi
  fi
  i=0
  while [ "$i" -lt 6 ] && ! autopilot_alive; do
    sleep 5
    i=$((i + 1))
  done
  if ! autopilot_alive; then
    echo "  [warn] autopilot.pid does not point to a live process 30 s after start; the independent job worker continues running."
    write_state lost
    idle_forever
  fi
  write_state running
  state=running
  echo "Autopilot started (pid $(cat "$GBRAIN_DIR/autopilot.pid" 2>/dev/null || echo '?'))."
  echo "Autopilot status:"
  as_user timeout 30 gbrain autopilot --status --json --brain host 2>&1 | sed 's/^/  /' || true
fi

if [ "${AUTOPILOT_WATCHDOG:-true}" != "true" ]; then
  echo "[watchdog] disabled (AUTOPILOT_WATCHDOG=${AUTOPILOT_WATCHDOG:-})"
  [ "$state" = "ready" ] && write_state lost
  idle_forever
fi
if ! is_uint "$WD_INTERVAL" || [ "$WD_INTERVAL" -lt 30 ] || ! is_uint "$WD_MAX_RESTARTS"; then
  echo "  [warn] invalid AUTOPILOT_WATCHDOG_INTERVAL (integer >= 30) or AUTOPILOT_WATCHDOG_MAX_RESTARTS"
  [ "$state" = "ready" ] && write_state lost
  idle_forever
fi

echo "Autopilot watchdog armed (check every ${WD_INTERVAL}s, up to ${WD_MAX_RESTARTS} consecutive restarts)."
fails=0
restarts=0
while true; do
  sleep "$WD_INTERVAL"
  if autopilot_alive; then
    fails=0
    restarts=0
    continue
  fi
  fails=$((fails + 1))
  # two consecutive misses before acting: no restart on a blip
  [ "$fails" -ge 2 ] || continue
  if [ "$restarts" -ge "$WD_MAX_RESTARTS" ]; then
    echo "[watchdog] autopilot still down after $restarts restart(s); giving up."
    echo "[watchdog] autopilot remains down; the independent job worker continues processing queued jobs. Fix the cause (see autopilot.log) and restart the container."
    write_state lost
    idle_forever
  fi
  restarts=$((restarts + 1))
  fails=0
  echo "[watchdog] autopilot is not running; restart $restarts/$WD_MAX_RESTARTS"
  # Best-effort cleanup: a stale lock must not stop the watchdog from attempting launch.
  clear_dead_autopilot_lock || true
  rc=0
  launch_autopilot || rc=$?
  if [ "$rc" -eq 0 ]; then
    i=0
    while [ "$i" -lt 6 ] && ! autopilot_alive; do
      sleep 5
      i=$((i + 1))
    done
    if autopilot_alive; then
      echo "[watchdog] autopilot restarted"
      fails=0
      continue
    fi
    echo "[watchdog] dispatch-only autopilot did not become live within 30 s"
  else
    echo "[watchdog] dispatch-only autopilot launch failed (exit $rc)"
  fi
done
```

`job-worker/run` (luôn chạy; không chờ autopilot vì đây là worker duy nhất):

```sh
#!/command/with-contenv sh
set -e
. /etc/gbrain/lib.sh
cd /app

echo "[job-worker] starting jobs worker (autopilot state: $(read_state))"
exec_as_user gbrain jobs work
```

`job-worker/finish` (tránh vòng lặp nóng nếu `gbrain jobs work` thoát ngay liên tục):

```sh
#!/command/with-contenv sh
sleep 3
exit 0
```

Không có worker con của autopilot trong topology này: s6 luôn giám sát và khởi động lại `job-worker` nếu `gbrain jobs work` thoát. Autopilot chỉ dispatch job vào queue; nếu daemon chết, watchdog khởi động lại daemon, còn worker vẫn tiếp tục chạy.

`job-worker/run` có `sleep "${GBRAIN_JOB_WORKER_START_DELAY:-5}"` trước `exec` (bất biến 16): `gbrain serve` luôn giữ consumer `full` của host, còn `gbrain jobs work` phải probe `persistence_consumers` để defer waiter-only. Hai service start cùng lúc trong s6 bring-up nên nếu `jobs` probe trước khi `serve` kịp ghi heartbeat row, nó giữ consumer `full` riêng và doctor báo `two_consumers_on_host` cho tới khi process đó exit. Delay ngắn này chỉ làm chậm worker lần đầu; s6 restart sau đó cũng qua cùng script nên vẫn an toàn.

### 4.9 `serve`

`services.d/serve/run`:

```sh
#!/command/with-contenv sh
set -e
. /etc/gbrain/lib.sh
cd /app
SERVE_ARGS="--http --port 7333 --bind 0.0.0.0"
if [ -n "${GBRAIN_PUBLIC_URL:-}" ]; then
  SERVE_ARGS="$SERVE_ARGS --public-url $GBRAIN_PUBLIC_URL"
fi
# shellcheck disable=SC2086
exec_as_user gbrain serve $SERVE_ARGS
```

`services.d/serve/finish` (đoạn dưới chỉ là phác thảo; không giả định ý nghĩa/thứ tự `$1` và `$2` trước khi xác minh với s6-overlay đã ghim):

```sh
#!/command/with-contenv sh
# Dừng sạch (mã 0, hoặc SIGTERM từ `docker stop` / `gbrain upgrade --restart-only`): để s6 restart serve, KHÔNG halt.
# Crash: halt container để restart policy của compose xử lý. Mã 256 đổi thành 128+signal.
code="$1"
sig="${2:-0}"
RUN=/run/gbrain
mkdir -p "$RUN"

if [ "$code" = "0" ] || { [ "$code" = "256" ] && [ "$sig" = "15" ]; }; then
  now=$(date +%s)
  echo "$now" >> "$RUN/serve-graceful"
  recent=0
  while read -r t; do
    [ $((now - t)) -le 60 ] && recent=$((recent + 1))
  done < "$RUN/serve-graceful"
  if [ "$recent" -lt 5 ]; then
    exit 0
  fi
  echo "[serve] exited cleanly $recent times within 60 s; halting container"
  code=1
fi

if [ "$code" = "256" ]; then
  code=$((128 + sig))
fi
echo "[serve] stopped abnormally (exit $code); halting container"
echo "$code" > /run/s6-linux-init-container-results/exitcode   # VERIFY đường dẫn
exec /run/s6/basedir/bin/halt
```

**Đã xác minh trong container với s6-overlay v3.2.1.0:** `serve` chạy dưới uid đích; SIGTERM làm `serve` được restart trong khi container vẫn chạy; SIGKILL làm s6 dừng các service và container thoát. `finish` nhận mã thoát và signal theo thứ tự `$1=$code`, `$2=$signal`; script halt khi process kết thúc bất thường. Guard kiểm tra `s6-rc list` đã được bỏ vì nó khiến crash path thoát sớm và không halt container.

### 4.10 `sync-loop/run`

Mỗi lần chạy = **một chu kỳ**, rồi `sleep` và thoát; s6 tự khởi động lại thành vòng lặp (VERIFY: s6 chờ ít nhất 1 giây giữa hai lần restart). Quy tắc bắt buộc: một chu kỳ lỗi không được làm service dừng hẳn (giống `|| echo ...` hiện tại). Không có `finish`.

```sh
#!/command/with-contenv sh
set -e
. /etc/gbrain/lib.sh
cd /app

SYNC_INTERVAL="${SYNC_INTERVAL:-900}"

if [ "${REFRESH_ENABLED:-false}" = "true" ]; then
  # Best-effort: a refresh failure must not skip this cycle's sync under set -e.
  refresh_upstream || echo "[refresh] helper failed unexpectedly; continuing with sync"
fi

SYNC_OK=false
if [ "$GBRAIN_MODE" = "managed" ]; then
  if as_user gbrain sync --source "$GBRAIN_SOURCE_ID" --no-pull; then SYNC_OK=true; fi
elif as_user gbrain sync --repo "$BRAIN_DIR"; then
  SYNC_OK=true
fi

if [ "$SYNC_OK" = "true" ]; then
  if [ -n "${VOYAGE_API_KEY:-}" ] || [ -n "${OPENAI_API_KEY:-}" ]; then
    # shellcheck disable=SC2086
    as_user gbrain embed --stale ${EMBED_CAP_ARGS:-} || echo "[embed] embed failed, will retry next cycle"
  else
    echo "[embed] skipped — no embedding API key set"
  fi
else
  echo "[sync] sync failed, will retry in ${SYNC_INTERVAL}s"
fi

echo "[sync] cycle ended, next in ${SYNC_INTERVAL}s..."
exec sleep "$SYNC_INTERVAL"
```

`exec sleep` để SIGTERM của s6 đến thẳng tiến trình đang chờ thay vì để lại tiến trình mồ côi.

### 4.11 `autocommit/run`

Chỉ làm việc khi `GBRAIN_MODE=classic` (compose hiện tại dùng `managed`, nên service này chỉ rảnh). Không dùng `set -e`: một lệnh `git add` lỗi (tranh chấp `index.lock`) không được kết thúc service (xem comment ở section 7 của entrypoint).

```sh
#!/command/with-contenv sh
. /etc/gbrain/lib.sh
cd /app

[ "${GBRAIN_MODE:-classic}" = "classic" ] || idle_forever

if cd "$BRAIN_DIR" 2>/dev/null; then
  git_status=''
  if ! git_status=$(as_user git status --porcelain); then
    echo "[auto-commit] git status failed; will retry next cycle"
  elif [ -n "$git_status" ]; then
    if as_user git add .; then
      if as_user git commit -m "auto: $(date '+%Y-%m-%d %H:%M:%S')"; then
        echo "[auto-commit] changes committed"
      else
        echo "[auto-commit] git commit failed; will retry next cycle"
      fi
    else
      echo "[auto-commit] git add failed; will retry next cycle"
    fi
  fi
fi
exec sleep 30
```

## 5. Điểm mở cần agent quyết định bằng bằng chứng

1. **Autopilot daemon.** `--install` có thể sinh `start-autopilot-<hash>.sh`, nhưng topology này không chạy wrapper đó vì nó không truyền `--no-worker`. `autopilot-watchdog` khởi chạy trực tiếp `gbrain autopilot --no-worker --brain host` và giám sát qua `autopilot.pid` (mục 4.8). VERIFY: daemon do `watchdog/run` khởi chạy sống sót khi chính `watchdog` bị s6 restart; thử cố ý làm `--install` thất bại để xác nhận state là `lost`, không có daemon launch, và worker vẫn chạy.
2. **Non-root khởi động trực tiếp** (`user: "1000:1000"`): không hỗ trợ trong lần này. `00-identity` phải thoát với thông báo rõ nếu `id -u` khác 0. Đường non-root được hỗ trợ là `PUID`/`PGID`. s6-overlay v3 có cải thiện cho container không đặc quyền, nếu thử thì ghi kết quả.
3. **Thời gian tắt.** `stop_grace_period: 60s` phải lớn hơn tổng thời gian s6 chờ. Đề xuất: `S6_SERVICES_GRACETIME=30000`, `S6_KILL_GRACETIME=20000`, `S6_KILL_FINISH_MAXTIME` mặc định (5000), tổng 55 s. VERIFY ý nghĩa và giá trị mặc định của ba biến này, và đo thời gian `docker compose stop` thật.
4. **Mã thoát khi cont-init lỗi.** `S6_BEHAVIOUR_IF_STAGE2_FAILS=2` làm container dừng, nhưng chưa chắc mã thoát container là 2/77/78 như entrypoint. VERIFY và ghi lại.
5. **Cửa sổ khởi động lại của `gbrain upgrade --restart-only`.** Tài liệu v0.60.807.0 yêu cầu process do launcher ngoài quản lý phải khởi động lại trong 5 phút sau khi bị dừng. Watchdog autopilot với `interval=60` và hai lần trượt liên tiếp trong tệ nhất là khoảng 3 phút; mặc định cũ 120 s có thể vượt 5 phút. VERIFY bằng `gbrain upgrade --restart-only --dry-run --json` (chỉ đọc, liệt kê từng process và cách restart nó); nếu autopilot vẫn bị báo `refused` dù đã đặt `autopilot_launcher=external`, ghi rõ vào báo cáo.
6. **Biến rỗng và `with-contenv`.** Xem mục 4.1 (VERIFY). Nếu s6-envdir không xóa biến rỗng thì `env_is_set` vẫn đúng, chỉ không cần thiết.
7. **Một worker duy nhất.** Autopilot được khởi động với `--no-worker`; không có worker con. `job-worker` của s6 chạy `exec gbrain jobs work` và s6 khởi động lại nó khi thoát.

## 6. Bất biến (invariants) phải giữ, rút ra từ các lỗi đã gặp

1. `HOME` luôn bằng `GBRAIN_HOME` khi `GBRAIN_HOME` được đặt, ở mọi chế độ.
2. `fix_owner recursive` dùng `find ! -uid ... -o ! -gid ... -exec chown -h`, **không** chỉ kiểm tra thư mục gốc (file lock thuộc root nằm sâu trong `.gbrain/persistence/locks` gây `EACCES`).
3. SSH: key được copy vào `/home/gbrain/.ssh-runtime` (0700, key 0600). Cấu hình ssh dùng chung nằm ở `/etc/ssh/ssh_config.d/50-gbrain.conf`, **do root sở hữu, mode 0644, chứa trực tiếp `IdentityFile`/`UserKnownHostsFile`, không dùng `Include`**, do `35-ssh` ghi ở pha root. Đã kiểm tra bằng OpenSSH 9.6: file được Include thuộc uid thường, người gọi là root thì ssh báo `Bad owner or permissions`, còn file thuộc root thì chạy. Không dựa vào biến `GIT_SSH_COMMAND` đơn lẻ.
4. Autopilot: `--install` chỉ chuẩn bị config/env; không parse hoặc chạy `Start script:` vì wrapper đó không có `--no-worker`. Khởi động trực tiếp `gbrain autopilot --no-worker --brain host`. Lỗi autopilot **không** làm sập container; `job-worker` vẫn chạy độc lập.
5. `require_writable` thoát mã 77 kèm hướng dẫn sửa quyền.
6. `git config --global safe.directory "$BRAIN_DIR"` được thêm một lần (không nhân đôi).
7. Vòng sync không bao giờ chết vì một chu kỳ lỗi; `embed` chỉ chạy khi có `VOYAGE_API_KEY` hoặc `OPENAI_API_KEY`; `EMBED_MAX_USD_PER_RUN` thành `--max-usd`.
8. Script không được tự thay đổi cấu hình quản trị trong DB (ví dụ `git_durability`); chỉ cảnh báo. (Đặt `self_upgrade.*_launcher` là cấu hình file cục bộ của máy, không phải cấu hình quản trị trong DB.)
9. Mọi lệnh `gbrain`/`git` ở bước init và service chạy bằng uid đích, không bằng root, khi `PUID` khác 0.
10. **Đường dẫn lock đã ghi nhận phải tiếp tục dùng được, nhưng không được mặc nhiên chấp nhận exposure.** Lock của source `default` được ghi nhận ở `/root/.gbrain/persistence/locks/435c5cf2-7613-43e0-972e-3516ab9e7e91.lock` và gbrain không có lệnh nào di chuyển nó ("Do not delete ownership or lock files"). Trước nghiệm thu phải chọn đúng một phương án và ghi bằng chứng: (a) xác minh một lock path/mount hẹp hơn hoặc group/ACL tương đương, rồi cập nhật implementation và test theo path đó; bằng chứng tối thiểu là uid 1000 chạy `namei -l` traverse hết lock path đã chọn, ghi được file lock, và mode `/root` không đổi; hoặc (b) chủ vận hành phê duyệt rõ việc giữ mount `./.config:/root/.gbrain` và `chmod o+x /root` khi `PUID` khác 0. **Rủi ro bảo mật:** `o+x` cho phép mọi user trong container traverse `/root` và truy cập các file mount có quyền tương ứng nếu biết đường dẫn; `.config` có thể chứa secrets. Khi chưa có phương án (a) được xác minh hoặc phê duyệt (b), không được bật `chmod o+x /root` và không được đánh dấu migration đạt. Nếu agent thấy đường dẫn lock khác trên môi trường thật (`gbrain sources writer status --json`, trường `coordination_lock.path`), phải dùng đường dẫn đó thay cho giá trị trên.
11. Shell `docker exec` không có biến của s6 và chạy bằng root. Không đưa cấu hình cần cho `exec` vào `with-contenv` hay `container_environment`.
12. **Không dùng `set -u`** cho code port từ entrypoint. Entrypoint chỉ dùng `set -e` và đọc nhiều biến không có giá trị mặc định (`$ANTHROPIC_BASE_URL`, `$VOYAGE_API_KEY`, `$BRAIN_REMOTE`, `$DATABASE_URL`, ...); đã kiểm tra: dưới `set -u` `[ -n "$VOYAGE_API_KEY" ]` làm shell dừng với `parameter not set`. Code viết mới dùng `${VAR:-}`.
13. **Biến đã chuẩn hóa phải sang được mọi tiến trình.** `ANTHROPIC_BASE_URL` và `OPENAI_BASE_URL` đã thêm `/v1` (gbrain #1250: host trần bị HTTP 404) phải được `export_env` ở `15-env`; file mirror `~/.gbrain/env` ở `50-autopilot-install` phải dùng giá trị đã chuẩn hóa.
14. `EMBED_MAX_USD_PER_RUN`: không đặt nghĩa là 1, đặt rỗng nghĩa là tắt preapproval và `--max-usd`. Phân biệt bằng `env_is_set`, không dùng `${VAR-1}` trong script chạy dưới `with-contenv`.
15. **Container không bao giờ được ở trạng thái không có worker.** `job-worker` khởi động độc lập ngay từ đầu, không phụ thuộc trạng thái hoặc PID của autopilot. Autopilot chỉ chạy dispatch-only với `--no-worker`; không được xuất hiện worker con thứ hai.
16. **Một full persistence consumer trên mỗi host (upstream #6317).** `gbrain serve` luôn giữ consumer `full`; `jobs`/`autopilot`/`sync`/`mcp` phải defer (waiter-only) khi heartbeat row của serve đã đăng ký. Khi s6 bring-up, `serve` và `job-worker` start trong cùng một heartbeat window nên có thể **cả hai cùng full** → doctor báo `two_consumers_on_host` dai dẳng (consumer start full không tự demote). Vì vậy `job-worker/run` phải `sleep` ngắn trước khi `exec gbrain jobs work` để serve kịp đăng ký `persistence_consumers` row; giá trị mặc định 5 s, override qua `GBRAIN_JOB_WORKER_START_DELAY`. Nếu vẫn thấy overlap sau khi đã delay, kiểm tra `persistence.single_consumer` (mặc định on; `gbrain config set persistence.single_consumer false` hoặc `GBRAIN_SINGLE_CONSUMER=0` tắt cơ chế defer) và restart riêng `job-worker` (`s6-svc -r /run/service/job-worker`) — restart cả container sẽ lặp lại race vì serve và jobs lại cùng start.
17. **`gbrain upgrade --restart-only` phải chạy được.** s6 giám sát worker và serve nhưng gbrain không biết điều đó, nên nó từ chối (`restart_refused`) nếu không khai báo launcher ngoài. `20-brain-init` đặt `self_upgrade.worker_launcher`, `serve_launcher` và `autopilot_launcher` bằng `external` ở mỗi lần start, sau `gbrain init`. Không dùng `gbrain jobs supervisor`; worker là longrun foreground của s6.
18. Mọi script cd `/app` (cwd mặc định của s6 là thư mục service hoặc `/`, khác `WORKDIR /app` của entrypoint).
19. **Maintenance/quiesce writers dùng s6-svc đường dẫn tuyệt đối.** `s6-svc` không nằm trong PATH của `docker exec` (bất biến 11, by design); operator phải gọi `/package/admin/s6/command/s6-svc -d|-u|-r /run/service/<name>` cho từng service (`autocommit`, `autopilot-watchdog`, `sync-loop`, `serve`, `job-worker`). Khi quiesce để activate writer protocol (ví dụ shared-skills), phải down **tất cả** services — bỏ sót `autopilot-watchdog`/`sync-loop`/`autocommit`/`job-worker` để lại writer ngầm và `writer_not_quiesced` không qua được; `--confirm-quiesced` là attestation của operator, gbrain không kiểm tra. Sau maintenance phải `-u` lại từng service; không có maintenance-mode tự động trong image này.

## 7. Thay đổi ở Dockerfile và compose

**Dockerfile**

- Dòng 52-53 (`Include /home/gbrain/.ssh-runtime/ssh_config`): **bỏ**; chỉ giữ `mkdir -p /etc/ssh/ssh_config.d`. `35-ssh` ghi cấu hình lúc chạy.
- Cài thêm `xz-utils` (để giải nén s6) và **`procps`**. `procps` là bắt buộc, không chỉ tiện lợi: `gbrain upgrade` liệt kê và kiểm tra process bằng `ps`, và container hiện tại không có `ps`.
- Cài s6-overlay bằng hai tarball (`noarch` và theo kiến trúc), chọn kiến trúc bằng `TARGETARCH`, kiểm checksum sha256. Phiên bản: bản mới nhất người viết thấy là **v3.2.1.0** (VERIFY trên trang releases, có thể đã có bản mới hơn); **tránh v3.1.6.1** (lỗi treo khi shutdown, đã sửa ở bản sau). Ghim phiên bản cụ thể, không dùng `latest`.

```dockerfile
ARG S6_OVERLAY_VERSION=3.2.1.0
ARG TARGETARCH
RUN set -eu; \
    case "${TARGETARCH}" in amd64) S6_ARCH=x86_64 ;; arm64) S6_ARCH=aarch64 ;; *) echo "unsupported arch ${TARGETARCH}" >&2; exit 1 ;; esac; \
    base="https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}"; \
    wget -qO /tmp/s6-overlay-noarch.tar.xz "$base/s6-overlay-noarch.tar.xz"; \
    wget -qO /tmp/s6-overlay-noarch.tar.xz.sha256 "$base/s6-overlay-noarch.tar.xz.sha256"; \
    wget -qO "/tmp/s6-overlay-${S6_ARCH}.tar.xz" "$base/s6-overlay-${S6_ARCH}.tar.xz"; \
    wget -qO "/tmp/s6-overlay-${S6_ARCH}.tar.xz.sha256" "$base/s6-overlay-${S6_ARCH}.tar.xz.sha256"; \
    for pair in \
      "/tmp/s6-overlay-noarch.tar.xz:/tmp/s6-overlay-noarch.tar.xz.sha256" \
      "/tmp/s6-overlay-${S6_ARCH}.tar.xz:/tmp/s6-overlay-${S6_ARCH}.tar.xz.sha256"; do \
        archive=${pair%%:*}; checksum=${pair#*:}; expected=${archive##*/}; \
        nonempty_lines=$(grep -Ec '[^[:space:]]' "$checksum") || { echo "invalid checksum file $checksum" >&2; exit 1; }; \
        [ "$nonempty_lines" -eq 1 ] && grep -Eq "^[0-9a-fA-F]{64}[[:space:]]+[*]?${expected}$" "$checksum" || { echo "invalid checksum file $checksum" >&2; exit 1; }; \
        ( cd /tmp && sha256sum -c "${checksum##*/}" ); \
    done; \
    tar -C / -Jxpf /tmp/s6-overlay-noarch.tar.xz; \
    tar -C / -Jxpf "/tmp/s6-overlay-${S6_ARCH}.tar.xz"; \
    rm -f /tmp/s6-*
```

  Đây là build gate: ví dụ trên tải tường minh cả hai archive và cả hai checksum; `grep` bắt buộc checksum chỉ có đúng một dòng không rỗng, dòng đó chứa đúng một SHA-256 64 ký tự và đúng tên archive (dấu `*` tùy định dạng release), sau đó `sha256sum -c` phải thành công trước khi giải nén. Nếu release dùng định dạng/tên khác, phải sửa bước chuẩn hóa và validation cùng lúc, ghi lại bằng chứng, rồi mới cho phép build. Không dùng remote `ADD`; xác minh `wget` có trong base image hoặc cài đặt nó.
- `COPY rootfs/ /`, rồi strip CRLF **và** đặt quyền cho mọi script mới (shebang có `\r` làm container không khởi động được; Dockerfile hiện chỉ strip `entrypoint.sh`):

```dockerfile
COPY rootfs/ /
RUN find /etc/cont-init.d /etc/services.d /etc/gbrain -type f -exec sed -i 's/\r$//' {} + \
    && find /etc/cont-init.d /etc/services.d -type f -exec chmod +x {} +
```

- `ENTRYPOINT ["/init"]`. Giữ `entrypoint.sh` thành `/entrypoint.legacy.sh` (vẫn strip CRLF và `chmod +x`) để rollback.
- `ENV` gợi ý: `S6_BEHAVIOUR_IF_STAGE2_FAILS=2`, `S6_CMD_WAIT_FOR_SERVICES_MAXTIME=0`, `S6_SERVICES_GRACETIME=30000`, `S6_KILL_GRACETIME=20000`.
- Sửa các comment cũ: dòng 37 (`setpriv` dùng drop quyền) và dòng 41-43 (`user:` trong compose cũng chạy được) không còn đúng.
- Giữ nguyên: `util-linux`, `GBRAIN_HOME`, `chown 1000:1000` các thư mục, user `bun` (uid 1000 đã có entry passwd; uid khác 1000 do `00-identity` thêm).

**docker-compose.yml**

- **Bỏ `init: true`** (s6 phải là PID 1; nếu giữ, tini chiếm PID 1 và s6 từ chối chạy).
- Dùng tag image riêng (ví dụ `skywirex/gbrain:s6`) thay vì ghi đè `latest`, để rollback bằng cách đổi tag.
- Giữ nguyên `stop_grace_period: 60s`, mọi `environment` (gồm `PUID`/`PGID` mặc định 1000, `GBRAIN_HOME`, `GIT_CONFIG_*`, `GBRAIN_MODE: managed`), mọi mount.
- **Lock mount và quyền `/root` là lựa chọn có điều kiện:** chỉ giữ `./.config:/root/.gbrain` và bật `chmod o+x /root` nếu phương án (b) ở bất biến 10 đã được phê duyệt; nếu chọn phương án (a), dùng mount/path và group/ACL đã xác minh thay thế, rồi cập nhật Compose theo path đó. Giữ `./.config:/home/gbrain/.gbrain`, `./state:/data`, `./brain:/data/brain`, `${HOME}/.ssh:/home/gbrain/.ssh:ro`. Xác nhận `HOME=/home/gbrain` được export cho cả `PUID=0` và non-root trước khi dựa vào `$HOME/.ssh`; nếu không, sửa thứ tự tìm key hoặc mount. Cập nhật README/comment Compose về SSH mount, quyền `/root`, `HOME` và entrypoint.
- Sửa các comment không còn đúng: đoạn nói về `user: "1000:1000"`, và đoạn nói entrypoint ghi `ssh_config` mà image `Include`.
- Rollback nhanh: trỏ `image:` về tag cũ, hoặc dùng image mới với `entrypoint: ["/entrypoint.legacy.sh"]` và `init: true` trở lại; các mount không đổi.
- Operator cần stop/start/restart một service lẻ (ví dụ khi quiesce writers cho `gbrain sources writer activate`) phải gọi `/package/admin/s6/command/s6-svc` bằng đường dẫn tuyệt đối — binary không nằm trong PATH của `docker exec` shell (xem bất biến 11 và 19).

## 8. Tiêu chí nghiệm thu

Người thực hiện chạy được Docker thì thực hiện tất cả; nếu không, ghi rõ mục nào **chưa test**.

1. `docker build` thành công; checksum archive được xác minh trong build bằng `sha256sum -c` sau khi xác nhận định dạng/tên file của release, không dùng remote `ADD`; `shellcheck -s sh` sạch (hoặc ghi lại cảnh báo còn lại) cho mọi script.
2. **Root (`PUID=0` đặt rõ ràng; compose mặc định là 1000):** `docker compose up -d`; `docker top gbrain` cho thấy `serve`, `sync`, worker chạy uid 0 (**không** dùng `docker exec gbrain id`, lệnh này luôn trả về root); `GET /health` trên cổng 7333 trả OK; sync-loop in được ít nhất một chu kỳ trong log.
3. **Non-root (`PUID=1000 PGID=1000`, mặc định của compose):** `docker top gbrain` cho thấy `serve`, `sync`, worker chạy uid 1000; lock files trong mount/path đã được chọn ở bất biến 10 thuộc 1000; không có `EACCES`. Test lại với file lock thuộc root được tạo sẵn: sau khi start phải được sửa owner. Test thêm `PUID=1234` (uid chưa có entry passwd): `getent passwd 1234` có kết quả sau khi start.
4. **SSH:** xác nhận `HOME=/home/gbrain` và key mount `/home/gbrain/.ssh` được tìm thấy với cả `PUID=0` và non-root. `docker exec gbrain ssh -G github.com` (root) hiện `identityfile` và `userknownhostsfile` trỏ vào `/home/gbrain/.ssh-runtime/` và **không** có `Bad owner or permissions`; `ls -l /etc/ssh/ssh_config.d/50-gbrain.conf` thuộc root, 0644; `docker exec -u <PUID>:<PGID> gbrain gbrain sources refresh default` không hỏi fingerprint. Test thêm: không mount key thì file cấu hình bị xóa và `ssh -G` không lỗi.
5. **Autopilot:** `gbrain autopilot --install` chỉ chuẩn bị config/env; watchdog chạy daemon trực tiếp với `--no-worker --brain host`. Ép install thất bại và xác nhận state `lost`, watchdog không launch daemon, container không thoát, và `job-worker` vẫn chạy.
6. **Giám sát:** lấy đúng PID của lệnh sync thuộc service từ process tree/container rồi gửi signal chỉ tới PID đó; không dùng `pkill -f`. Xác nhận log cho thấy chu kỳ tiếp theo hoàn tất. Gửi SIGKILL đúng PID `serve`, xác nhận container thoát và `restart: unless-stopped` khởi động lại.
7. **Tắt nhẹ:** `docker compose stop` hoàn tất trong `stop_grace_period`, không bị SIGKILL; ghi lại thời gian thật.
8. **Rollback** theo mục 7 chạy được.
9. **Lock đã ghi nhận (có điều kiện):** chỉ chạy test này sau khi bất biến 10 đã chọn và ghi nhận phương án (a) hoặc phê duyệt (b). Với phương án được chọn, `docker exec -u 1000:1000 <ctr> gbrain sources writer status --json` phải cho `coordination_lock.path` đúng lock path đã phê duyệt, không có trường `error`; `namei -l <path>` phải đi hết đường dẫn; log không có `writer_lock_unavailable`/`EACCES` sau 5 phút. Test thêm: đặt sẵn file lock thuộc root trong mount tương ứng, sau khi start phải thuộc 1000 và serve mở được. Nếu phương án (b) được phê duyệt, xác nhận thêm `chmod 700 /root` rồi restart khiến `00-identity` khôi phục quyền traverse; nếu phương án (a) được chọn, xác nhận `/root` vẫn không bị mở quyền ngoài yêu cầu của phương án đó.
10. **Worker độc lập:** ngay sau startup phải có process `gbrain jobs work`, không cần chờ autopilot. Tạo job bằng `gbrain jobs list`/test fixture và xác nhận worker nhận job. Giả lập watchdog bị treo hoặc autopilot chết: worker vẫn tiếp tục chạy.
11. **Biến không đặt:** chạy với `VOYAGE_API_KEY`, `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `ANTHROPIC_BASE_URL`, `BRAIN_REMOTE` đều không đặt: khởi động không dừng vì `parameter not set`; `EMBED_MAX_USD_PER_RUN=""` (rỗng) thì không có `--max-usd` và không đặt preapproval; không đặt biến thì mặc định 1.
12. **Chuẩn hóa endpoint:** đặt `OPENAI_BASE_URL=https://example.com` (không có `/v1`): `cat /proc/<pid>/environ` của `serve`, của worker và của tiến trình sync đều thấy `.../v1`; file `~/.gbrain/env` cũng vậy.
13. **Upgrade:** `docker exec gbrain gbrain upgrade --restart-only --dry-run --json` không có bước `refused` cho serve, worker và autopilot (nếu có, ghi lại bước nào và đã làm gì); `docker exec gbrain ps` chạy được (có `procps`).
14. **serve/finish:** đã xác minh trên s6-overlay v3.2.1.0: SIGTERM đúng PID serve làm service restart, container tiếp tục chạy; SIGKILL đúng PID serve làm container thoát mã 0. Lặp crash theo ngưỡng thiết kế chưa được kiểm thử.
15. **Worker và watchdog:** `kill` tiến trình `gbrain jobs work`: s6 khởi động lại trong vài giây. `kill -9` daemon autopilot: worker vẫn chạy ngay lập tức và watchdog relaunch daemon với `--no-worker` sau tối đa khoảng 3 phút (interval 60 s), log có `[watchdog] autopilot is not running; restart 1/5`. Xác nhận process tree chỉ có một `gbrain jobs work`.
16. **CRLF:** build với một script rootfs có `\r\n` (giả lập): container vẫn khởi động.
17. **Mã thoát cont-init:** cho `./.config` không ghi được: log có hướng dẫn của `require_writable` và container thoát; ghi lại mã thoát thật (mục 5, điểm 4).
18. **Daemon sống qua khởi động:** sau 60 s, `autopilot_alive` đúng (tức `autopilot.pid` trỏ tới process sống) và `gbrain autopilot --status --json` không báo stale.
19. **Thứ tự khởi động:** `serve` nhận kết nối trước khi `autopilot-watchdog` xác nhận daemon (nhanh hơn entrypoint cũ, xem D5); ghi lại thời gian từ `docker compose up` đến `/health` OK.
20. **Hành vi quản trị:** `gbrain sources writer status` cho `git_durability` không đổi trước/sau khi chạy (bất biến 8); không có lệnh `gbrain jobs supervisor` nào trong log hoặc tiến trình; process autopilot có cờ `--no-worker`.
21. **Một full consumer:** sau khi `docker compose up`, chờ ~30 s rồi `gbrain sources writer status --brain host --json` → `host.consumers` chỉ có `serve` ở `mode: "full"`, `jobs` ở `waiter_only` (hoặc đã promote hợp lệ); `gbrain doctor --only two_consumers_on_host` không còn cảnh báo. Restart riêng `job-worker` (`s6-svc -r /run/service/job-worker`) rồi kiểm tra lại cùng điều kiện.