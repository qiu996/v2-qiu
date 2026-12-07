#!/bin/sh
# 一键切换系统时区（Shopee 各站点常用时区）
# 用法:
#   ./set_timezone.sh            交互式菜单选择
#   ./set_timezone.sh tokyo      直接按关键字设置
#   ./set_timezone.sh list       列出全部时区

ZONES="taipei|Asia/Taipei|台湾 UTC+8
tokyo|Asia/Tokyo|日本 UTC+9
seoul|Asia/Seoul|韩国 UTC+9
singapore|Asia/Singapore|新加坡 UTC+8
kuala_lumpur|Asia/Kuala_Lumpur|马来西亚 UTC+8
manila|Asia/Manila|菲律宾 UTC+8
ho_chi_minh|Asia/Ho_Chi_Minh|越南 UTC+7
bangkok|Asia/Bangkok|泰国 UTC+7
jakarta|Asia/Jakarta|印尼(西部) UTC+7
makassar|Asia/Makassar|印尼(中部) UTC+8
jayapura|Asia/Jayapura|印尼(东部) UTC+9
dubai|Asia/Dubai|阿联酋 UTC+4
sao_paulo|America/Sao_Paulo|巴西 UTC-3
new_york|America/New_York|美国东部 UTC-5/-4
chicago|America/Chicago|美国中部 UTC-6/-5
denver|America/Denver|美国山地 UTC-7/-6
los_angeles|America/Los_Angeles|美国西部 UTC-8/-7
utc|UTC|协调世界时 UTC+0"

COUNT=$(echo "$ZONES" | wc -l | tr -d ' ')

# 按序号取一行（1 开始）
get_line() {
    echo "$ZONES" | sed -n "${1}p"
}

# 按关键字取一行
find_line() {
    echo "$ZONES" | while IFS='|' read -r key zone label; do
        if [ "$key" = "$1" ]; then
            echo "$key|$zone|$label"
            break
        fi
    done
}

print_menu() {
    echo "可选时区:"
    i=1
    echo "$ZONES" | while IFS='|' read -r key zone label; do
        printf "  %2d) %-16s %s\n" "$i" "$label" "$zone"
        i=$((i + 1))
    done
}

do_set() {
    line="$1"
    zone=${line#*|}
    zone=${zone%%|*}
    label=${line#*|*}
    label=${label#*|}

    if [ "$(id -u)" -eq 0 ]; then
        timedatectl set-timezone "$zone"
    else
        sudo timedatectl set-timezone "$zone"
    fi

    if [ $? -eq 0 ]; then
        echo "已切换时区: $label -> $zone"
        echo "当前本地时间: $(date '+%Y-%m-%d %H:%M:%S %Z')"
    else
        echo "设置失败，请检查是否安装了 systemd/timedatectl 或是否有权限"
        exit 1
    fi
}

case "$1" in
    list)
        print_menu
        ;;
    "")
        print_menu
        printf "请输入序号 [1-%s]: " "$COUNT"
        read idx
        case "$idx" in
            ''|*[!0-9]*)
                echo "输入无效"
                exit 1
                ;;
        esac
        if [ "$idx" -lt 1 ] || [ "$idx" -gt "$COUNT" ]; then
            echo "序号超出范围"
            exit 1
        fi
        do_set "$(get_line "$idx")"
        ;;
    *)
        line=$(find_line "$1")
        if [ -z "$line" ]; then
            echo "未找到关键字: $1"
            echo "可用关键字:"
            echo "$ZONES" | cut -d'|' -f1 | sed 's/^/  /'
            exit 1
        fi
        do_set "$line"
        ;;
esac
