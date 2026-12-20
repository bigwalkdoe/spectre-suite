#!/bin/bash
# Spectre Suite — system stability baseline collection (read-only snapshot).
# Collects host, cpu, memory, disk, temp/log usage, systemd state, compliance,
# thermal, backups, and baseline info into one JSON snapshot. Never mutates
# the system; each probe degrades to null when its tool is missing.
set -uo pipefail

# Avoid external dirname so this also runs with a minimal PATH (tests).
SOURCE="${BASH_SOURCE[0]}"
if [ "$SOURCE" = "${SOURCE%/*}" ]; then
  SCRIPT_DIR=""
else
  SCRIPT_DIR="${SOURCE%/*}"
fi
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: collect.sh [options]

Options:
  --dry-run    force report-only (collect performs no remediation)
  --apply      enable remediation (collect performs no remediation)
  --json       Print result as JSON
  --out FILE   Output file (default: $SNAPSHOT_FILE)
  -h, --help   Show this help
EOF
}

parse_common_flags "$@"

OUT_FILE="${OUT_FILE:-$SNAPSHOT_FILE}"
WORK_DIR="${OUT_FILE%/*}"
if [ "$WORK_DIR" = "$OUT_FILE" ]; then
  WORK_DIR="."
fi
mkdir -p "$WORK_DIR" 2>/dev/null || true
SEC_DIR="$WORK_DIR/.collect-sections.$$"
mkdir -p "$SEC_DIR" 2>/dev/null || true
trap 'rm -rf "$SEC_DIR"' EXIT

SECTIONS=(schema host cpu memory disk temp_logs systemd compliance thermal backups baseline)

for s in "${SECTIONS[@]}"; do
  : > "$SEC_DIR/$s.json"
done

# ---------- schema ----------
jq -n --arg t "$(now_iso)" '{schema_version: 1, collected_at: $t}' > "$SEC_DIR/schema.json" 2>/dev/null || echo '{}' > "$SEC_DIR/schema.json"

# ---------- host ----------
h="$(hostname 2>/dev/null || echo null)"
k="$(uname -r 2>/dev/null || echo null)"
a="$(uname -m 2>/dev/null || echo null)"
b="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo null)"
u="$(cut -d' ' -f1 /proc/uptime 2>/dev/null || echo null)"
jq -n --arg h "$h" --arg k "$k" --arg a "$a" --arg b "$b" --arg u "$u" \
  '{hostname:$h,kernel:$k,arch:$a,boot_id:$b,uptime:$u}' > "$SEC_DIR/host.json" 2>/dev/null || echo '{}' > "$SEC_DIR/host.json"

# ---------- cpu ----------
cpu_model="$(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | sed 's/^[[:space:]]*model name:[[:space:]]*//')"
cpu_cores="$(nproc 2>/dev/null || echo null)"
cpu_threads="$(grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo null)"
read -r l1 l5 l15 < /proc/loadavg 2>/dev/null || { l1=null; l5=null; l15=null; }
jq -n --arg m "$cpu_model" --arg c "$cpu_cores" --arg t "$cpu_threads" --arg a "$l1" --arg b "$l5" --arg d "$l15" \
  '{model:$m,cores:$c,threads:$t,load1:$a,load5:$b,load15:$d}' > "$SEC_DIR/cpu.json" 2>/dev/null || echo '{}' > "$SEC_DIR/cpu.json"

# ---------- memory ----------
mem_total_kb="$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)"
mem_avail_kb="$(awk '/^MemAvailable:/{print $2}' /proc/meminfo 2>/dev/null)"
sw_total_kb="$(awk '/^SwapTotal:/{print $2}' /proc/meminfo 2>/dev/null)"
sw_free_kb="$(awk '/^SwapFree:/{print $2}' /proc/meminfo 2>/dev/null)"
# /proc/meminfo has no SwapUsed; compute it from total minus free.
sw_used_kb=""
if [ -n "$sw_total_kb" ] && [ -n "$sw_free_kb" ]; then
  sw_used_kb=$((sw_total_kb - sw_free_kb))
fi
# Memory PSI has its own file; extract the numeric full-line value.
psi_full="$(cat /proc/pressure/memory 2>/dev/null | awk '$1=="full"{for(i=2;i<=NF;i++) if ($i ~ /^avg10=/) {sub(/^avg10=/,"",$i); print $i; exit}}')"
if [ -n "$mem_total_kb" ] || [ -n "$mem_avail_kb" ] || [ -n "$sw_total_kb" ] || [ -n "$sw_used_kb" ] || [ -n "$psi_full" ]; then
  jq -n --arg t "$mem_total_kb" --arg a "$mem_avail_kb" --arg s "$sw_total_kb" --arg u "$sw_used_kb" --arg p "$psi_full" \
    '{total_kb:($t|tonumber? // null),available_kb:($a|tonumber? // null),swap_total_kb:($s|tonumber? // null),swap_used_kb:($u|tonumber? // null),psi_full:($p|tonumber? // null)}' \
    > "$SEC_DIR/memory.json" 2>/dev/null || echo '{}' > "$SEC_DIR/memory.json"
else
  echo '{}' > "$SEC_DIR/memory.json"
fi

# ---------- disk ----------
declare -A DT_TOTAL DT_USED
while read -r m t u; do
  [ -n "${m:-}" ] || continue
  DT_TOTAL["$m"]="$t"
  DT_USED["$m"]="$u"
done < <(df -i -P 2>/dev/null | awk 'NR>1{print $6"\t"$2"\t"$3}')
disk_json='{}'
while IFS=$'\t' read -r m use; do
  [ -n "${m:-}" ] || continue
  use="${use%\%}"
  t="${DT_TOTAL[$m]:-null}"
  s="${DT_USED[$m]:-null}"
  disk_json="$(jq -n --arg m "$m" --argjson u "$use" --argjson t "$t" --argjson s "$s" --argjson o "$disk_json" '$o + {($m): {use_percent:$u, inodes_total:$t, inodes_used:$s}}')"
done < <(df -P -k 2>/dev/null | awk 'NR>1{print $6"\t"$5}')
printf '%s' "$disk_json" > "$SEC_DIR/disk.json" 2>/dev/null || echo '{}' > "$SEC_DIR/disk.json"

# ---------- temp_logs ----------
tmp_json='{}'
for d in /tmp /var/tmp /var/log; do
  b="$(du -s -B1 "$d" 2>/dev/null | awk '{print $1}')"
  [ -n "$b" ] || b="null"
  tmp_json="$(jq -n --arg d "$d" --argjson b "$b" --argjson o "$tmp_json" '$o + {($d): $b}')"
done
printf '%s' "$tmp_json" > "$SEC_DIR/temp_logs.json" 2>/dev/null || echo '{}' > "$SEC_DIR/temp_logs.json"

# ---------- systemd ----------
failed_list="$(systemctl list-units --state=failed --no-legend --plain 2>/dev/null | awk 'NF{print $1}')"
failed_json='[]'
for u in $failed_list; do
  failed_json="$(jq -n --arg u "$u" --argjson a "$failed_json" '$a+[$u]')"
done
timers_list="$(systemctl list-timers --no-legend 2>/dev/null | awk '{for(i=1;i<=NF;i++) if ($i ~ /\.timer$/) print $i}')"
timers_json='[]'
for u in $timers_list; do
  timers_json="$(jq -n --arg u "$u" --argjson a "$timers_json" '$a+[$u]')"
done
if grep -q 'OnCalendar=\*:0/15' /etc/systemd/system/security-monitor.timer 2>/dev/null; then
  heavy='{"timer":true,"schedule":"15min"}'
elif grep -q 'OnCalendar=' /etc/systemd/system/security-monitor.timer 2>/dev/null; then
  heavy='{"timer":true,"schedule":"daily"}'
else
  heavy='null'
fi
jq -n --argjson f "$failed_json" --argjson t "$timers_json" --argjson h "$heavy" \
  '{failed_units:$f,timers:$t,heavy_scanner:$h}' > "$SEC_DIR/systemd.json" 2>/dev/null || echo '{}' > "$SEC_DIR/systemd.json"

# ---------- compliance ----------
packages_count="$(rpm -qa 2>/dev/null | wc -l)"
selinux="$(getenforce 2>/dev/null || echo unknown)"
firewalld="$(systemctl is-active firewalld 2>/dev/null || echo inactive)"
auditd="$(systemctl is-active auditd 2>/dev/null || echo inactive)"
ssh_auth="$(grep -E '^[[:space:]]*PasswordAuthentication' /etc/ssh/sshd_config 2>/dev/null | head -1 | sed -E 's/^[[:space:]]*PasswordAuthentication[[:space:]]*//')"
[ -n "$ssh_auth" ] || ssh_auth="unset"
jq -n --arg k "$k" --arg p "$packages_count" --arg s "$selinux" --arg f "$firewalld" --arg a "$auditd" --arg ssh "$ssh_auth" \
  '{kernel:$k,packages:($p|tonumber? // null),selinux:$s,firewalld:$f,auditd:$a,ssh_password_auth:$ssh}' \
  > "$SEC_DIR/compliance.json" 2>/dev/null || echo '{}' > "$SEC_DIR/compliance.json"

# ---------- thermal ----------
if [ -n "$(ls /sys/class/thermal 2>/dev/null | head -1)" ]; then
  thermal='true'
else
  thermal='false'
fi
printf '{"available":%s}\n' "$thermal" > "$SEC_DIR/thermal.json"

# ---------- backups ----------
repo="${RESTIC_REPO:-}"
if [ -n "$repo" ]; then
  bjson="{\"path\":\"$repo\",\"snapshots\":null}"
else
  bjson='{"path":null,"snapshots":null}'
fi
printf '%s' "$bjson" > "$SEC_DIR/backups.json"

# ---------- baseline (existing approved baseline info, read-only) ----------
if [ -r "$BASELINE_FILE" ]; then
  hsh="$(sha256_file "$BASELINE_FILE" 2>/dev/null || echo null)"
  bage="$(python3 -c 'import os,sys,time; print(int((time.time()-os.path.getmtime(sys.argv[1]))/86400))' "$BASELINE_FILE" 2>/dev/null || echo null)"
  bjson="{\"path\":\"$BASELINE_FILE\",\"hash\":\"$hsh\",\"age_days\":$bage}"
else
  bjson='{"path":null,"hash":null,"age_days":null}'
fi
printf '%s' "$bjson" > "$SEC_DIR/baseline.json"

# ---------- combine (wrap each section under its name) ----------
merged='{}'
for f in "$SEC_DIR"/*.json; do
  [ -e "$f" ] || continue
  s="${f##*/}"
  s="${s%.json}"
  merged="$(jq -n --arg s "$s" --slurpfile p "$f" --argjson o "$merged" '$o + {($s): $p[0]}')"
done
printf '%s' "$merged" > "$OUT_FILE" || { echo "collect: cannot write $OUT_FILE" >&2; exit 1; }

# Harden snapshot permissions when running as root: readable only by root and
# the spectre group so the user-context check job can read it (not world-readable).
if [ "$(id -u)" -eq 0 ] && command -v chown >/dev/null 2>&1; then
  chown root:spectre "$OUT_FILE" 2>/dev/null || true
  chmod 640 "$OUT_FILE" 2>/dev/null || true
fi

stability_info "snapshot written: $OUT_FILE"
exit 0
