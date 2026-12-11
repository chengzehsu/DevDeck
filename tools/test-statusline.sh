#!/bin/bash
# 驗證額度回報腳本（預設是隨附的 devdeck-quota.sh，也可以給別的路徑）。全程用暫存檔，且輸入一律帶 rate_limits，不會讀 token 也不打 API。
set -euo pipefail
SCRIPT="${1:-$(cd "$(dirname "$0")" && pwd)/devdeck-quota.sh}"
dir=$(mktemp -d "${TMPDIR:-/tmp}/devdeck-statusline.XXXXXX")
trap 'rm -rf "$dir"' EXIT
export DEVDECK_QUOTA_FILE="$dir/quota.json" STATUSLINE_CACHE_DIR="$dir/cache" CLAUDE_CONFIG_DIR="$dir/config"

feed() { # $1=工作階段 $2=累計 API 毫秒（有新回應才會增加） $3=5h 用量 $4=5h 重設 $5=週用量 $6=週重設
    printf '{"session_id":"%s","cost":{"total_api_duration_ms":%s},"model":{"display_name":"Test"},"cwd":"%s","rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":%s},"seven_day":{"used_percentage":%s,"resets_at":%s}}}' \
        "$1" "$2" "$dir" "$3" "$4" "$5" "$6" | bash "$SCRIPT" >/dev/null
}
expect() { # $1=jq 運算式 $2=說明
    jq -e "$1" "$DEVDECK_QUOTA_FILE" >/dev/null || { echo "失敗：$2"; cat "$DEVDECK_QUOTA_FILE"; exit 1; }
    echo "通過：$2"
}

feed a 100 40 2000000000 20 2000500000
expect '.five_hour.utilization == 40 and .seven_day.utilization == 20 and .captured_at > 0' "第一次寫入"
sleep 1
feed a 200 55 2000000000 21 2000500000
expect '.five_hour.utilization == 55' "有新回應就更新"
feed old 900 10 2000000000 51 2000500000
expect '.seven_day.utilization == 21' "沒見過的閒置工作階段，偏高的舊數字蓋不掉"
feed old 900 10 2000000000 51 2000500000
expect '.seven_day.utilization == 21' "閒置工作階段重畫狀態列也蓋不掉"
sleep 1
feed a 300 56 2000000000 18 2000500000
expect '.seven_day.utilization == 18' "新回應的數字變低也照單全收"
# 回應很久的工作階段會晚一兩分鐘才回報，數字比別人剛寫的舊
feed late 100 54 2000000000 17 2000500000
sleep 1
feed late 200 54 2000000000 17 2000500000
expect '.five_hour.utilization == 56 and .seven_day.utilization == 18' "別的工作階段晚到的較低數字不蓋掉剛寫的"
# 週額度打平很常見：打平不能讓晚到的工作階段取得 5 小時數字的發言權
sleep 1
feed late 250 54 2000000000 18 2000500000
sleep 1
feed late 260 54 2000000000 18 2000500000
expect '.five_hour.utilization == 56' "週額度打平不會讓別人的 5 小時數字被壓低"
jq -c '(.captured_at, .five_hour.at, .seven_day.at) |= (if . then . - 700 else . end)' "$DEVDECK_QUOTA_FILE" > "$dir/aged.json" && cp "$dir/aged.json" "$DEVDECK_QUOTA_FILE"
feed late 300 54 2000000000 17 2000500000
expect '.five_hour.utilization == 54 and .seven_day.utilization == 17' "超過 10 分鐘後，別人的較低數字照收"
feed a 400 3 2000018000 18 2000500000
expect '.five_hour.utilization == 3 and .five_hour.resets_at == 2000018000' "新的 5 小時視窗取代舊的"
feed old 900 10 2000000000 51 2000500000
expect '.five_hour.resets_at == 2000018000' "過期視窗不會蓋回來"
echo '壞掉的檔案' > "$DEVDECK_QUOTA_FILE"
feed a 500 7 2000018000 22 2000500000
expect '.five_hour.utilization == 7' "檔案損毀時重新寫入"

# 畫面輸出：用完要標出來
shown() { # $1=5h 用量
    printf '{"session_id":"view","cost":{"total_api_duration_ms":1},"model":{"display_name":"Test"},"cwd":"%s","rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":2000018000},"seven_day":{"used_percentage":22,"resets_at":2000500000}}}' \
        "$dir" "$1" | bash "$SCRIPT" | grep -E 'current|5h'
}
want() { # $1=5h 用量 $2=yes|no $3=說明
    local line has=no
    line=$(shown "$1")
    [[ "$line" == *已用完* ]] && has=yes
    [ "$has" = "$2" ] || { echo "失敗：$3 → $line"; exit 1; }
    echo "通過：$3"
}
want 100 yes "用完時標示已用完"
want 99.6 yes "四捨五入顯示 100% 也算用完"
want 99 no "99% 還沒用完"

# 安裝與移除：只在暫存資料夾裡做，不碰真的設定
installer="$(cd "$(dirname "$0")" && pwd)/devdeck-quota.sh"
check() { eval "$1" >/dev/null 2>&1 || { echo "失敗：$2"; exit 1; }; echo "通過：$2"; }
mkdir -p "$dir/config"
echo '{"model":"opus","statusLine":{"type":"command","command":"echo 我的狀態列","padding":0}}' > "$dir/config/settings.json"
cp "$dir/config/settings.json" "$dir/original.json"
bash "$installer" install >/dev/null
bash "$installer" install >/dev/null
check 'jq -e ".model == \"opus\" and .statusLine.padding == 0 and (.statusLine.command | test(\"devdeck-quota\"))" "$dir/config/settings.json"' "安裝保留其他設定"
out=$(printf '{"session_id":"i","rate_limits":{"five_hour":{"used_percentage":5,"resets_at":2000018000}}}' | bash "$dir/config/devdeck-quota.sh")
check '[ "$out" = "我的狀態列" ]' "原本的狀態列照舊顯示（重複安裝也不會自己呼叫自己）"
bash "$installer" uninstall >/dev/null
check 'diff <(jq -S . "$dir/original.json") <(jq -S . "$dir/config/settings.json")' "移除後設定還原"
echo '{}' > "$dir/config/settings.json"
bash "$installer" install >/dev/null && bash "$installer" uninstall >/dev/null
check 'jq -e "has(\"statusLine\") | not" "$dir/config/settings.json"' "原本沒有狀態列，移除後也沒有"
echo '不是 JSON' > "$dir/config/settings.json"
check '! bash "$installer" install' "設定檔壞掉時不動它"
check '[ "$(cat "$dir/config/settings.json")" = "不是 JSON" ]' "壞掉的設定檔原封不動"

echo '{}' > "$dir/config/settings.json"
bash "$installer" install >/dev/null
echo '{"statusLine":{"type":"command","command":"echo 後來換的"}}' > "$dir/config/settings.json"
bash "$installer" uninstall >/dev/null
check 'jq -e ".statusLine.command == \"echo 後來換的\"" "$dir/config/settings.json"' "安裝後換過狀態列，移除不蓋掉它"
check '[ ! -e "$dir/config/devdeck-quota.sh" ]' "沒人用的腳本會清掉"

echo '{}' > "$dir/config/settings.json"
bash "$installer" install >/dev/null
jq '.statusLine.command = "echo 前綴; " + .statusLine.command' "$dir/config/settings.json" > "$dir/wrapped.json"
cp "$dir/wrapped.json" "$dir/config/settings.json"
bash "$installer" uninstall >/dev/null
check '[ -e "$dir/config/devdeck-quota.sh" ] && cmp "$dir/wrapped.json" "$dir/config/settings.json"' "被別人包起來呼叫時，不刪腳本也不改設定"

# 狀態列被包起來後再安裝一次：不能讓腳本自己呼叫自己
rm -f "$dir/config"/devdeck-quota* "$dir/config"/settings.json*
echo '{"statusLine":{"type":"command","command":"echo 最早的"}}' > "$dir/config/settings.json"
bash "$installer" install >/dev/null
jq '.statusLine.command = "echo 前綴; " + .statusLine.command' "$dir/config/settings.json" > "$dir/wrapped.json"
cp "$dir/wrapped.json" "$dir/config/settings.json"
bash "$installer" install >/dev/null
check '! grep -q devdeck-quota "$dir/config/devdeck-quota.previous.json"' "重裝不把自己記成原本的狀態列"
check 'cmp "$dir/wrapped.json" "$dir/config/settings.json"' "重裝不改掉包起來的設定"
check 'jq -e ".statusLine.command == \"echo 最早的\"" "$dir/config/settings.json.before-devdeck"' "重裝不蓋掉最早的備份"
# 就算紀錄檔被改成呼叫自己，也只跑一層
printf '{"statusLine":{"command":"echo 一層; bash \\"%s\\""}}' "$dir/config/devdeck-quota.sh" > "$dir/config/devdeck-quota.previous.json"
out=$(echo '{}' | perl -e 'alarm 10; exec @ARGV' bash "$dir/config/devdeck-quota.sh") || true
check '[ "$(printf "%s\n" "$out" | grep -c 一層)" = 1 ]' "自我呼叫只跑一層"

# 暫存的設定副本只有自己讀得到
rm -f "$dir/config"/devdeck-quota* "$dir/config"/settings.json*
echo '{}' > "$dir/config/settings.json"; chmod 600 "$dir/config/settings.json"
mkdir -p "$dir/bin"
printf '#!/bin/sh\nfor f in "$@"; do case "$f" in *settings.json.[0-9]*) stat -f %%Lp "$f" >> "%s";; esac; done\nexec /bin/rm "$@"\n' "$dir/modes" > "$dir/bin/rm"
chmod +x "$dir/bin/rm"
(umask 022; PATH="$dir/bin:$PATH" bash "$installer" install >/dev/null; PATH="$dir/bin:$PATH" bash "$installer" uninstall >/dev/null)
check '[ "$(sort -u "$dir/modes")" = 600 ]' "暫存設定檔權限是 600"
