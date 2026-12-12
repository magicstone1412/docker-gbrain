GBRAIN_RUN=/run/gbrain
S6_ENV=/run/s6/container_environment

is_uint() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

require_writable() {
  [ -w "$1" ] && return 0
  echo "[error] $1 is not writable by uid $(id -u):$(id -g)." >&2
  echo "        Fix the host directory ownership, or start as root with PUID/PGID." >&2
  exit 77
}

fix_owner() {
  [ -e "$1" ] || return 0
  if [ "$2" = recursive ]; then
    find "$1" \( ! -uid "$PUID" -o ! -gid "$PGID" \) -exec chown -h "$PUID:$PGID" {} + 2>/dev/null \
      || echo "  [warn] could not chown everything under $1 to $PUID:$PGID"
  elif [ "$(stat -c %u:%g "$1" 2>/dev/null)" != "$PUID:$PGID" ]; then
    chown "$PUID:$PGID" "$1" 2>/dev/null || echo "  [warn] could not chown $1 to $PUID:$PGID"
  fi
}

is_mountpoint() {
  while read -r _ _ _ _ mp _; do [ "$mp" = "$1" ] && return 0; done < /proc/self/mountinfo
  return 1
}

export_env() {
  mkdir -p "$S6_ENV"
  printf '%s' "$2" > "$S6_ENV/$1"
}

env_is_set() { [ -e "$S6_ENV/$1" ]; }

as_user() {
  if [ "${PUID:-0}" = 0 ]; then "$@"; else s6-applyuidgid -u "$PUID" -g "$PGID" -G '' "$@"; fi
}

exec_as_user() {
  if [ "${PUID:-0}" = 0 ]; then exec "$@"; else exec s6-applyuidgid -u "$PUID" -g "$PGID" -G '' "$@"; fi
}

idle_forever() { while :; do sleep 3600; done; }

write_state() {
  mkdir -p "$GBRAIN_RUN"
  printf '%s\n' "$1" > "$GBRAIN_RUN/autopilot-state.tmp"
  mv "$GBRAIN_RUN/autopilot-state.tmp" "$GBRAIN_RUN/autopilot-state"
}

read_state() { cat "$GBRAIN_RUN/autopilot-state" 2>/dev/null || echo off; }

autopilot_alive() {
  _apid=$(cat "$GBRAIN_DIR/autopilot.pid" 2>/dev/null || true)
  is_uint "$_apid" && kill -0 "$_apid" 2>/dev/null
}

clear_dead_autopilot_lock() {
  _lpid=$(cat "$GBRAIN_DIR/autopilot.lock" 2>/dev/null || true)
  if is_uint "$_lpid" && kill -0 "$_lpid" 2>/dev/null; then return 0; fi
  rm -rf "$GBRAIN_DIR/autopilot.lock" "$GBRAIN_DIR/autopilot.pid" \
    || { echo "[watchdog] could not clear stale autopilot lock/pid; continuing with launch" >&2; return 1; }
}

launch_autopilot() {
  touch "$GBRAIN_DIR/autopilot.log" "$GBRAIN_DIR/autopilot.pid"
  if [ "${PUID:-0}" != 0 ]; then chown "$PUID:$PGID" "$GBRAIN_DIR/autopilot.log" "$GBRAIN_DIR/autopilot.pid"; fi
  chmod 600 "$GBRAIN_DIR/autopilot.pid"
  if [ "${PUID:-0}" = 0 ]; then
    nohup gbrain autopilot --no-worker --brain host >> "$GBRAIN_DIR/autopilot.log" 2>&1 &
  else
    nohup s6-applyuidgid -u "$PUID" -g "$PGID" -G '' gbrain autopilot --no-worker --brain host >> "$GBRAIN_DIR/autopilot.log" 2>&1 &
  fi
  printf '%s\n' "$!" > "$GBRAIN_DIR/autopilot.pid"
  [ "${PUID:-0}" = 0 ] || chown "$PUID:$PGID" "$GBRAIN_DIR/autopilot.pid"
}

refresh_upstream() {
  if [ "${REFRESH_ENABLED:-false}" != true ]; then return 0; fi
  echo "[refresh] gbrain sources refresh $GBRAIN_SOURCE_ID (drain writes, fast-forward to origin, sync)..."
  if as_user gbrain sources refresh "$GBRAIN_SOURCE_ID"; then
    echo "[refresh] done"
  else
    echo "[refresh] refused or failed; continuing with sync. Cause: gbrain sources refresh $GBRAIN_SOURCE_ID --dry-run"
  fi
}
