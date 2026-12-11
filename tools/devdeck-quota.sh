#!/bin/bash
# DevDeck 的額度回報：掛在 Claude Code 的狀態列上，把用量寫給選單列 App 讀。
#   bash devdeck-quota.sh install     安裝（保留你原本的狀態列）
#   bash devdeck-quota.sh uninstall   移除並還原
# 只讀 Claude Code 傳進來的 JSON：不讀任何金鑰或 token，不連網路。
set -u
CONFIG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS="$CONFIG/settings.json"
INSTALLED="$CONFIG/devdeck-quota.sh"
PREVIOUS="$CONFIG/devdeck-quota.previous.json"
FILE="${DEVDECK_QUOTA_FILE:-$HOME/Library/Application Support/DevDeck/quota.json}"

die() { echo "$1" >&2; exit 1; }

install() {
    umask 077
    command -v jq >/dev/null || die "需要 jq（macOS 15 以上內建）"
    mkdir -p "$CONFIG"
    [ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"
    jq -e . "$SETTINGS" >/dev/null 2>&1 || die "$SETTINGS 不是合法的 JSON，沒有更動任何東西"
    [ "$0" -ef "$INSTALLED" ] || cp "$0" "$INSTALLED"
    if [ "$(jq -r '.statusLine.command // ""' "$SETTINGS")" = "bash \"$INSTALLED\"" ]; then
        echo "已經安裝過，腳本已更新"; return
    fi
    case "$(jq -r '.statusLine.command // ""' "$SETTINGS")" in
        # 被包在別的指令裡：再裝一次會讓腳本自己呼叫自己
        *devdeck-quota.sh*) echo "你的狀態列已經在呼叫 devdeck-quota.sh，只更新了腳本"; return ;;
    esac
    [ -f "$SETTINGS.before-devdeck" ] || cp -p "$SETTINGS" "$SETTINGS.before-devdeck"
    jq '{statusLine: .statusLine}' "$SETTINGS" > "$PREVIOUS"
    jq --arg c "bash \"$INSTALLED\"" '.statusLine = ((.statusLine // {}) + {type: "command", command: $c})' \
        "$SETTINGS" > "$SETTINGS.$$" && cat "$SETTINGS.$$" > "$SETTINGS"
    rm -f "$SETTINGS.$$"
    echo "安裝完成。在任一個 Claude Code 對話送出一則訊息，DevDeck 就會顯示額度。"
    echo "原本的設定備份在 $SETTINGS.before-devdeck"
}

uninstall() {
    umask 077
    [ -f "$PREVIOUS" ] || die "找不到安裝紀錄，沒有更動任何東西"
    local current
    current=$(jq -r '.statusLine.command // ""' "$SETTINGS") || die "$SETTINGS 讀不出來，沒有更動任何東西"
    if [ "$current" != "bash \"$INSTALLED\"" ]; then
        # 安裝後使用者改過狀態列，以現在的設定為準
        case "$current" in
            *devdeck-quota.sh*) echo "你的狀態列還在呼叫 devdeck-quota.sh，沒有更動。拿掉那段呼叫後再執行一次。" ;;
            *) rm -f "$PREVIOUS" "$INSTALLED"; echo "已移除。你安裝後換過狀態列，設定保持現在的樣子。" ;;
        esac
        return
    fi
    jq --slurpfile p "$PREVIOUS" 'if $p[0].statusLine == null then del(.statusLine) else .statusLine = $p[0].statusLine end' \
        "$SETTINGS" > "$SETTINGS.$$" && cat "$SETTINGS.$$" > "$SETTINGS"
    rm -f "$SETTINGS.$$" "$PREVIOUS" "$INSTALLED"
    echo "已移除，狀態列還原成安裝前的樣子。"
}

# 同一個額度視窗裡只認「剛拿到 API 回應」的資料：閒置的工作階段拿的是舊值
write_quota() { # $1=額度 JSON $2=資料時間；0 代表不知道多舊 $3=工作階段
    local old
    old=$(cat "$FILE" 2>/dev/null)
    { [ -n "$old" ] && echo "$old" | jq -e . >/dev/null 2>&1; } || old=null
    mkdir -p "$(dirname "$FILE")" 2>/dev/null || return 0
    jq -cn --argjson old "$old" --argjson new "$1" --argjson at "$2" --arg by "$3" --argjson now "$(date +%s)" '
        def window: if . != null and .utilization != null and .resets_at != null
                    then {utilization, resets_at} else null end;
        def kept: if . != null and .utilization != null and .resets_at != null
                  then {utilization, resets_at,
                        by: (.by // $old.by // ""), at: (.at // $old.captured_at // 0)} else null end;
        def stamp($b): . + {by: (if $b == null or $at > $b.at then $by else $b.by end),
                            at: (if $b == null then (if $at > 0 then $at elif $old == null then $now
                                                     else $old.captured_at // 0 end)
                                 else [$at, $b.at] | max end)};
        # 每個視窗分開判斷：週額度打平不能讓人順便改掉 5 小時的數字
        def pick($a; $b):
            if $a == null then $b elif $b == null or $a.resets_at - $b.resets_at > 60 then $a | stamp(null)
            elif $b.resets_at - $a.resets_at > 60 or $at <= $b.at then $b
            # 回應很久的工作階段會晚到：10 分鐘內別人不能把數字壓低，自己的新回應可以
            elif $a.utilization >= $b.utilization or $by == $b.by or $at - $b.at > 600 then $a | stamp($b)
            else $b end;
        pick($new.five_hour | window; $old.five_hour | kept) as $five
        | pick($new.seven_day | window; $old.seven_day | kept) as $seven
        | {five_hour: $five, seven_day: $seven,
           captured_at: ([$five.at, $seven.at, $old.captured_at] | map(. // 0) | max)}
    ' > "$FILE.$$" 2>/dev/null && mv "$FILE.$$" "$FILE" || rm -f "$FILE.$$"
}

data_time() { # $1=狀態列輸入
    local id spent seen dir
    id=$(echo "$1" | jq -r '.session_id // empty' | tr -cd 'A-Za-z0-9-')
    spent=$(echo "$1" | jq -r '.cost.total_api_duration_ms // 0 | floor')
    [ -n "$id" ] || { echo 0; return; }
    dir="$(dirname "$FILE")/seen"
    mkdir -p "$dir" 2>/dev/null
    seen=$(cat "$dir/$id" 2>/dev/null)
    echo "$spent" > "$dir/$id" 2>/dev/null
    # 第一次看到的工作階段無從判斷，當作舊資料
    if [ -n "$seen" ] && [ "$spent" -gt "$seen" ] 2>/dev/null; then date +%s; else echo 0; fi
}

statusline() {
    local input usage previous
    input=$(cat)
    usage=$(echo "$input" | jq -c '
        def window: if . then {utilization: .used_percentage, resets_at} else null end;
        select(.rate_limits.five_hour or .rate_limits.seven_day)
        | {five_hour: (.rate_limits.five_hour | window), seven_day: (.rate_limits.seven_day | window)}
    ' 2>/dev/null)
    [ -n "$usage" ] && write_quota "$usage" "$(data_time "$input")" "$(echo "$input" | jq -r '.session_id // ""')"

    # 原本有狀態列就照舊顯示它
    previous=$(jq -r '.statusLine.command // empty' "$PREVIOUS" 2>/dev/null)
    if [ -n "$previous" ] && [ -z "${DEVDECK_QUOTA_ACTIVE:-}" ]; then
        printf '%s' "$input" | DEVDECK_QUOTA_ACTIVE=1 bash -c "$previous"
        return
    fi
    [ -n "$usage" ] && echo "$usage" | jq -r '
        def show($name): if . == null or .utilization == null then empty else
            (.utilization | round) as $p
            | "\($name) \($p)%" + (if $p >= 100 then " 已用完" else "" end) end;
        [(.five_hour | show("5h")), (.seven_day | show("週"))] | join(" · ")'
}

case "${1:-}" in
    install) install ;;
    uninstall) uninstall ;;
    *) statusline ;;
esac
