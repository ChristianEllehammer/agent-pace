# Source from a developer helper. Each lock uses a distinct file descriptor.
lock_build_dir() {
  local dir="$1" fd="$2"
  if [[ -L "$(dirname "$dir")" || -L "$dir" || -L "$dir/.lock" ]]; then
    printf 'Refusing a symlinked build directory or lock: %s\n' "$dir" >&2
    return 1
  fi
  mkdir -p "$dir"
  # Append keeps the same inode. Never unlink the lock file: another process
  # could acquire a replacement while the original is still locked.
  case "$fd" in
    8) exec 8>>"$dir/.lock" ;;
    9) exec 9>>"$dir/.lock" ;;
    *) return 2 ;;
  esac
  python3 - "$fd" "$dir" <<'PY'
import fcntl
import sys

try:
    fcntl.flock(int(sys.argv[1]), fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit(f"Build folder is busy: {sys.argv[2]}. Retry when the other job exits.")
PY
  # The shell and its commands inherit the locked descriptor. The kernel
  # releases the lock after the last holder exits, even if the shell is killed.
}
