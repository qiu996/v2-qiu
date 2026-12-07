#!/bin/sh
# 一键切换系统 DNS（Shopee 各站点常用运营商 DNS + 公共 DNS 备用）
# 用法:
#   ./set_dns.sh              交互式菜单选择
#   ./set_dns.sh taipei       直接按关键字设置
#   ./set_dns.sh list         列出全部 DNS
#   ./set_dns.sh test         测试当前 DNS 连通性
#   ./set_dns.sh restore      恢复 DHCP/默认（清空手动设置）

# 格式: 关键字|标签|主DNS|备DNS
DNS_LIST="taipei|台湾-中华电信|168.95.1.1|168.95.192.1
singapore|新加坡-SingNet|165.21.83.88|165.21.100.88
malaysia|马来西亚-TM|1.9.1.9|202.188.0.133
vietnam|越南-VNPT|203.162.4.190|203.162.4.191
indonesia|印尼-Telkom|202.134.0.155|202.134.1.10
thailand|泰国-TOT|203.113.144.1|203.113.144.2
philippines|菲律宾-Globe|203.119.6.66|203.119.6.67
japan|日本-公共DNS|1.1.1.1|8.8.8.8
korea|韩国-KT|168.126.63.1|168.126.63.2
dubai|阿联酋-Etisalat|94.200.200.200|8.8.8.8
brazil|巴西-公共DNS|1.1.1.1|8.8.8.8
us_east|美国东-Comcast|75.75.75.75|75.75.76.76
us_west|美国西-Level3|4.2.2.1|4.2.2.2
cloudflare|Cloudflare 全球|1.1.1.1|1.0.0.1
google|Google 全球|8.8.8.8|8.8.4.4
quad9|Quad9 安全|9.9.9.9|149.112.112.112"

COUNT=$(echo "$DNS_LIST" | wc -l | tr -d ' ')

# 需要 root / sudo
SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    SUDO="sudo"
fi

# 终端颜色（仅在 stdout 是 tty 时开启，重定向到文件时不输出转义码）
if [ -t 1 ]; then
    C_OK="\033[32m"     # 绿
    C_FAIL="\033[31m"   # 红
    C_SKIP="\033[33m"   # 黄
    C_RESET="\033[0m"
else
    C_OK=""; C_FAIL=""; C_SKIP=""; C_RESET=""
fi

# 检测系统 DNS 管理方式
detect_method() {
    if [ -L /etc/resolv.conf ] && readlink /etc/resolv.conf | grep -q 'systemd/resolved'; then
        echo "resolved"
    elif command -v resolvectl >/dev/null 2>&1 && systemctl is-active --quiet systemd-resolved 2>/dev/null; then
        echo "resolved"
    elif command -v nmcli >/dev/null 2>&1 && nmcli -t -f NAME connection show --active 2>/dev/null | grep -q .; then
        echo "nm"
    else
        echo "plain"
    fi
}

METHOD=$(detect_method)

print_menu() {
    echo "当前 DNS 管理方式: $METHOD"
    echo "可选 DNS:"
    echo "$DNS_LIST" | awk -F'|' '{printf "  %2d) %-22s %-16s %s\n", NR, $2, $3, $4}'
}

find_line() {
    echo "$DNS_LIST" | while IFS='|' read -r key label primary secondary; do
        if [ "$key" = "$1" ]; then
            echo "$key|$label|$primary|$secondary"
            break
        fi
    done
}

get_line() {
    echo "$DNS_LIST" | sed -n "${1}p"
}

# 真正写入 DNS
apply_dns() {
    primary="$1"
    secondary="$2"

    case "$METHOD" in
        resolved)
            # 自动探测默认路由对应的活动链路（覆盖 DHCP 下发的 per-link DNS）
            LINK=$(ip route 2>/dev/null | awk '/^default/ {print $5; exit}')
            if [ -z "$LINK" ]; then
                LINK=$(resolvectl status 2>/dev/null | awk -F'[()]' '/^Link / {print $2; exit}')
            fi
            if [ -n "$LINK" ]; then
                # 核心：直接替换 per-link DNS（会覆盖掉 DHCP 下发的 10.33.255.x 等）
                $SUDO resolvectl dns "$LINK" "$primary" "$secondary"
                # 让 per-link 的搜索域不干扰全局解析
                $SUDO resolvectl domain "$LINK" "~." 2>/dev/null
            fi
            # 全局 DNS 兜底（同时注释掉 FallbackDNS= 避免残留如 8.8.8.8）
            $SUDO sed -i "s/^#\?DNS=.*/DNS=$primary $secondary/" /etc/systemd/resolved.conf
            $SUDO sed -i "s/^FallbackDNS=.*/#FallbackDNS=/" /etc/systemd/resolved.conf
            $SUDO grep -q '^DNS=' /etc/systemd/resolved.conf || \
                echo "DNS=$primary $secondary" | $SUDO tee -a /etc/systemd/resolved.conf >/dev/null
            $SUDO systemctl restart systemd-resolved
            ;;
        nm)
            CONN=$(nmcli -t -f NAME connection show --active | head -n1)
            $SUDO nmcli con mod "$CONN" ipv4.dns "$primary $secondary" ipv4.ignore-auto-dns yes
            $SUDO nmcli con up "$CONN"
            ;;
        plain)
            # 先解锁
            $SUDO chattr -i /etc/resolv.conf 2>/dev/null
            printf 'nameserver %s\nnameserver %s\n' "$primary" "$secondary" | \
                $SUDO tee /etc/resolv.conf >/dev/null
            # 加锁防止被 DHCP 覆盖（可选，不想锁就注释下一行）
            # $SUDO chattr +i /etc/resolv.conf
            ;;
    esac
}

# 连通性校验：合并 stdout+stderr 后把 dig 诊断行（;开头）全部剔掉，
# 剩下非空才说明 DNS 真正返回了有效应答
test_dns() {
    primary="$1"
    ok=1
    for dns in "$primary"; do
        if command -v dig >/dev/null 2>&1; then
            # 关键：2>&1 合并两路输出；grep -v '^;' 过滤掉所有 dig 注释/诊断行
            out=$(dig @"$dns" example.com +short +time=2 +tries=1 2>&1 | grep -v '^;' | grep -v '^$')
            if [ -n "$out" ]; then
                ok=0; printf "  ${C_OK}[OK]${C_RESET}  %s -> %s\n" "$dns" "$out"
            else
                printf "  ${C_FAIL}[FAIL]${C_RESET} %s 无有效应答（服务器不通/超时/NXDOMAIN）\n" "$dns"
            fi
        elif command -v nslookup >/dev/null 2>&1; then
            # nslookup 同理，只取真正的 Address 行
            out=$(nslookup example.com "$dns" 2>&1 | grep -A1 'Name:' | grep 'Address:' | tail -1 | awk '{print $2}')
            if [ -n "$out" ]; then
                ok=0; printf "  ${C_OK}[OK]${C_RESET}  %s -> %s\n" "$dns" "$out"
            else
                printf "  ${C_FAIL}[FAIL]${C_RESET} %s 无有效应答\n" "$dns"
            fi
        else
            printf "  ${C_SKIP}[SKIP]${C_RESET} 未安装 dig/nslookup，跳过校验\n"
            ok=0
        fi
    done
    return $ok
}

do_set() {
    line="$1"
    label=$(echo "$line" | cut -d'|' -f2)
    primary=$(echo "$line" | cut -d'|' -f3)
    secondary=$(echo "$line" | cut -d'|' -f4)

    FALLBACK_PRIMARY="1.1.1.1"
    FALLBACK_SECONDARY="8.8.8.8"

    echo ">>> 设置 DNS: $label ($primary $secondary)"
    apply_dns "$primary" "$secondary"
    sleep 1
    echo ">>> 连通性校验"
    if test_dns "$primary"; then
        :   # 主 DNS 通，结束
    else
        echo ""
        echo "!!! 主 DNS $primary 不通，自动回退到公共 DNS $FALLBACK_PRIMARY $FALLBACK_SECONDARY"
        apply_dns "$FALLBACK_PRIMARY" "$FALLBACK_SECONDARY"
        sleep 1
        echo ">>> 回退后连通性校验"
        if ! test_dns "$FALLBACK_PRIMARY"; then
            echo "!!! 回退 DNS 也不通，请检查服务器网络或防火墙"
        fi
    fi

    echo ">>> 生效中的 DNS:"
    case "$METHOD" in
        resolved)
            LINK=$(ip route 2>/dev/null | awk '/^default/ {print $5; exit}')
            if [ -n "$LINK" ]; then
                echo "链路 $LINK:"
                $SUDO resolvectl dns "$LINK" 2>/dev/null | sed 's/^/  /'
            fi
            echo "全局:"
            $SUDO resolvectl status 2>/dev/null | awk '/^Global/,/^Link /' | grep 'DNS Servers'
            ;;
        nm)       nmcli dev show | grep 'IP4.DNS' ;;
        plain)    cat /etc/resolv.conf ;;
    esac
}

do_restore() {
    echo ">>> 恢复默认 DNS（取消手动覆盖）"
    case "$METHOD" in
        resolved)
            LINK=$(ip route 2>/dev/null | awk '/^default/ {print $5; exit}')
            if [ -n "$LINK" ]; then
                $SUDO resolvectl dns "$LINK" 2>/dev/null       # 清空 per-link
                $SUDO resolvectl domain "$LINK" 2>/dev/null    # 清空 domain
            fi
            $SUDO sed -i 's/^#\?DNS=.*/#DNS=/' /etc/systemd/resolved.conf
            $SUDO sed -i 's/^#FallbackDNS=.*/FallbackDNS=/' /etc/systemd/resolved.conf
            $SUDO systemctl restart systemd-resolved
            ;;
        nm)
            CONN=$(nmcli -t -f NAME connection show --active | head -n1)
            $SUDO nmcli con mod "$CONN" ipv4.dns "" ipv4.ignore-auto-dns no
            $SUDO nmcli con up "$CONN"
            ;;
        plain)
            $SUDO chattr -i /etc/resolv.conf 2>/dev/null
            echo "# restored by set_dns.sh" | $SUDO tee /etc/resolv.conf >/dev/null
            echo "# 若用 DHCP，请重启网卡或 dhclient"
            ;;
    esac
    echo "已恢复"
}

do_test_current() {
    echo ">>> 当前系统 DNS:"
    case "$METHOD" in
        resolved)
            LINK=$(ip route 2>/dev/null | awk '/^default/ {print $5; exit}')
            if [ -n "$LINK" ]; then
                echo "链路 $LINK:"
                resolvectl dns "$LINK" 2>/dev/null | sed 's/^/  /'
            fi
            echo "全局:"
            resolvectl status 2>/dev/null | awk '/^Global/,/^Link /' | grep 'DNS Servers'
            ;;
        nm)       nmcli dev show | grep 'IP4.DNS' ;;
        plain)    cat /etc/resolv.conf ;;
    esac
    echo ">>> 解析 example.com:"
    getent hosts example.com 2>/dev/null || host example.com 2>/dev/null || \
        nslookup example.com 2>/dev/null || echo "  解析失败"
}

case "$1" in
    list)    print_menu ;;
    test)    do_test_current ;;
    restore) do_restore ;;
    "")
        print_menu
        printf "请输入序号 [1-%s]: " "$COUNT"
        read idx
        case "$idx" in ''|*[!0-9]*) echo "输入无效"; exit 1 ;; esac
        if [ "$idx" -lt 1 ] || [ "$idx" -gt "$COUNT" ]; then
            echo "序号超出范围"; exit 1
        fi
        do_set "$(get_line "$idx")"
        ;;
    *)
        line=$(find_line "$1")
        if [ -z "$line" ]; then
            echo "未找到关键字: $1"
            echo "可用关键字:"
            echo "$DNS_LIST" | cut -d'|' -f1 | sed 's/^/  /'
            exit 1
        fi
        do_set "$line"
        ;;
esac
