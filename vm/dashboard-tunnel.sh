#!/usr/bin/env bash
# Dashboard 的 SSH 通道。
#
# Hermes dashboard 只綁 VM 內的 127.0.0.1（見 vm/files/hermes-dashboard.service），
# 所以 http://<VM_IP>:9119/ 一定連不上 —— 那不是故障，是 Hermes 0.20+ 的硬性要求：
# 非 loopback 綁定必須先有 auth provider，`--insecure` 已是 NO-OP。
#
# Hermes 1.1 起光開網址也不夠：頁面不再帶 session token，要用 VM 內 `hermes dashboard`
# 印出的一次性連結（30 秒有效）登入。這支腳本開通道時順便印出來，過期就按 Enter 重拿。
#
#   ./vm/dashboard-tunnel.sh          # 本機 9119 → VM 的 9119
#   ./vm/dashboard-tunnel.sh 9200     # 本機 9119 被占用時，改用本機 9200
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

remote_port="$HERMES_DASHBOARD_PORT"
local_port="${1:-$remote_port}"

case "$local_port" in
    ''|*[!0-9]*) die "本機埠號要是數字：$local_port" ;;
esac
[ "$local_port" -ge 1 ] && [ "$local_port" -le 65535 ] || die "本機埠號超出範圍：$local_port"

vm_running || die "VM '$VM_NAME' 沒在執行（virsh start $VM_NAME）"

ip="$(vm_ip)" || die "取不到 VM 的 IP"
[ -n "$ip" ] || die "取不到 VM 的 IP，qemu-guest-agent 可能還沒起來"

# 先擋掉埠被占用的情況。不擋的話 ssh 只會印一行 warning 就繼續掛著，
# 使用者會以為通道通了，其實瀏覽器連到的是別的服務。
if command -v ss >/dev/null 2>&1 &&
   ss -tln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$local_port\$"; then
    die "本機的 $local_port 埠已被占用。換一個：./vm/dashboard-tunnel.sh $((local_port + 1))"
fi

log "通道：127.0.0.1:$local_port → $ip:$remote_port（VM 內的 loopback）"
log "用下面的一次性連結登入（30 秒有效）；按 Enter 重拿一條，Ctrl-C 結束通道"

# 連結只會印到 TTY（輸出接到 pipe 就不印），所以遠端一定要 -tt。
# 先確認服務在跑：沒在跑時 `hermes dashboard` 會自己在前景起一個，跟 systemd unit 搶埠。
remote_cmd='
systemctl --user is-active --quiet hermes-dashboard || {
    echo "hermes-dashboard 沒在跑：systemctl --user status hermes-dashboard"; exit 1; }
trap "exit 0" INT
while :; do
    "$HOME/.local/bin/hermes" dashboard --no-open || exit 1
    read -r _ || exec sleep infinity
done'

# 連結裡寫的是 VM 端的埠，換成本機通道的埠才點得開。
ssh "${ssh_opts[@]}" -tt -o ExitOnForwardFailure=yes \
    -L "127.0.0.1:$local_port:127.0.0.1:$remote_port" "$VM_USER@$ip" "$remote_cmd" \
    | sed -u "s#http://127\.0\.0\.1:$remote_port#http://127.0.0.1:$local_port#g"
