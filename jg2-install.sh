#! /bin/bash

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

Green_font_prefix="\033[32m"
Green_background_prefix="\033[42;37m"
Red_font_prefix="\033[31m"
Red_background_prefix="\033[41;37m"
Font_color_suffix="\033[0m"
Info="${Green_font_prefix}[信息]${Font_color_suffix}"
Error="${Red_font_prefix}[错误]${Font_color_suffix}"
Tip="${Green_font_prefix}[注意]${Font_color_suffix}"

[[ $EUID != 0 ]] && echo -e "${Error} 请使用 root 账号运行该脚本！" && exit 1

while [[ $# -ge 1 ]]; do
    case $1 in
        --dev)
            AURORA_VERSION="DEV"
            shift
            ;;
        *)
            echo -e "${Error} 请检查脚本输入的参数是否正确！"
            exit 1
    esac
done

INSTALL_VERSION="1.0.0"
[[ -z "$HOME" ]] && echo -e "${Error} 家目录检查失败！" && exit 1
AURORA_HOME="$HOME/aurora"
AURORA_HOME_BACKUP="$HOME/aurora_backup"
AURORA_DOCKER_YML=${AURORA_HOME}/docker-compose.yml
AURORA_DOCKER_YML_TEMP=${AURORA_HOME}/docker-compose.yml.tmp
AURORA_DOCKER_YML_BACKUP=${AURORA_HOME}/docker-compose.yml.backup
AURORA_OVERRIDE_YML=${AURORA_HOME}/docker-compose.override.yml
AURORA_AUDIT_DIR=${AURORA_HOME}/audit
AURORA_AUDIT_WEB=${AURORA_AUDIT_DIR}/web
AURORA_AUDIT_TOKEN_FILE=${AURORA_AUDIT_DIR}/token
DEFAULT_SECURITY_KEY="AuroraAdminPanel321"
GITHUB_RAW_URL="raw.githubusercontent.com"
GITHUB_URL="github.com"
AURORA_GITHUB="Aurora-Admin-Panel"
AURORA_YML_URL="https://${GITHUB_RAW_URL}/${AURORA_GITHUB}/deploy/main/docker-compose.yml"
AURORA_DEV_YML_URL="https://${GITHUB_RAW_URL}/${AURORA_GITHUB}/deploy/main/docker-compose-dev.yml"
DOCKER_INSTALL_URL="https://get.docker.com"
DOCKER_COMPOSE_CMD='docker compose'
DOCKER_COMPOSE_URL="https://${GITHUB_URL}/docker/compose/releases/download/v2.29.7/docker-compose-$(uname -s)-$(uname -m)"

AURORA_DEF_IP=""
AURORA_DEF_PORT=8000
AURORA_DEF_TRAFF_MIN=30
AURORA_DEF_DDNS_MIN=10
AURORA_DEF_TRAFF_SEC=1800
AURORA_DEF_DDNS_SEC=600
AURORA_IP6TABLES_MASQ_COMMENT='aurora-docker-ipv6-support'

function check_system() {
    source '/etc/os-release'
    ARCH=$(uname -m)
    [[ $ARCH == "x86_64" || $ARCH == "aarch64" ]] || \
    (echo -e "${Error} 极光面板仅支持安装在 X64 或 ARM64 架构的机器上！" && exit 1)
    if [[ $ID = "centos" ]]; then
        OS_FAMILY="centos"
        UPDATE="yum makecache -q -y"
        INSTALL="yum install -q -y"
    elif [[ $ID = "debian" || $ID = "ubuntu" ]]; then
        OS_FAMILY="debian"
        UPDATE="apt update -qq -y"
        INSTALL="apt install -qq -y"
    elif [[ $ID = "alpine" ]]; then
        OS_FAMILY="alpine"
        UPDATE="apk update"
        INSTALL="apk add"
    else
        echo -e "${Error} 系统 $ID $VERSION_ID 暂不支持一键脚本，请尝试手动安装！" && exit 1
    fi
}

function check_docker_compose() {
    if docker compose > /dev/null 2>&1; then
        DOCKER_COMPOSE_CMD='docker compose'
    elif docker-compose > /dev/null 2>&1; then
        DOCKER_COMPOSE_CMD='docker-compose'
    else
        # 新安装的 docker 默认自带 compose 插件
        DOCKER_COMPOSE_CMD='docker compose'
    fi
}

function install_software() {
    [[ -z $1 ]] || \
    (type $1 > /dev/null 2>&1 || (echo -e "开始安装依赖 $1 ..." && $INSTALL $1) || ($UPDATE && $INSTALL $1))
}

function install_docker() {
    if [[ $OS_FAMILY = "centos" || $OS_FAMILY = "debian" ]]; then
        if ! docker > /dev/null 2>&1; then
            curl -fsSL ${DOCKER_INSTALL_URL} | bash -s docker
        fi
        systemctl enable --now docker && \
            while ! systemctl is-active --quiet docker; do sleep 3; done
    elif [[ $OS_FAMILY = "alpine" ]]; then
        if ! docker > /dev/null 2>&1; then
            ($INSTALL docker || ($UPDATE && $INSTALL docker))
        fi
        rc-update add docker boot && \
            service docker start && \
            while [[ -z $(service docker status | grep started) ]]; do sleep 3; done
    fi
}

function install_docker_compose() {
    if ! docker compose > /dev/null 2>&1; then
        curl -fsSL ${DOCKER_COMPOSE_URL} -o /usr/local/bin/docker-compose && \
        chmod +x /usr/local/bin/docker-compose && \
        ln -sf /usr/local/bin/docker-compose /usr/bin/docker-compose
        # update docker compose cmd
        check_docker_compose
    fi
}

function install_all() {
    install_software wget
    install_software curl
    install_docker
    install_docker_compose
}

function get_config() {
    echo -e "${Info} 正在下载最新配置文件 ..."
    [[ $AURORA_VERSION == "DEV" ]] && YML_URL=${AURORA_DEV_YML_URL} || YML_URL=${AURORA_YML_URL}
    wget -q $YML_URL -O ${AURORA_DOCKER_YML_TEMP}
    [[ -z $(grep aurora ${AURORA_DOCKER_YML_TEMP}) ]] && echo -e "${Error} 配置文件下载失败，请检查网络连接是否正常！" && exit 1
    mv -f ${AURORA_DOCKER_YML_TEMP} ${AURORA_DOCKER_YML}
}

function check_install() {
    [ -f ${AURORA_DOCKER_YML} ] || (echo -e "${Tip} 未检测到已经安装极光面板，请先安装！" && exit 1)
}

function match_config() {
    [[ -z $1 ]] || TEMP=$(cat ${AURORA_DOCKER_YML} | awk -v name="$1" '{ if ( $0 ~ name ){ print $2; } }' | head -n 1)
    [[ -z $TEMP ]] && [[ -n $2 ]] && echo $2 || echo $TEMP
}

function read_config() {
    ENABLE_SENTRY=$(match_config ENABLE_SENTRY \'no\')
    TRAFFIC_INTERVAL_SECONDS=$(match_config TRAFFIC_INTERVAL_SECONDS 600)
    DDNS_INTERVAL_SECONDS=$(match_config DDNS_INTERVAL_SECONDS 120)
    check_ipv6_enabled && ENABLE_IPV6=true || ENABLE_IPV6=false
}

function set_config() {
    [[ -z $ENABLE_SENTRY ]] || sed -i "s/ENABLE_SENTRY:.*$/ENABLE_SENTRY: $ENABLE_SENTRY/" ${AURORA_DOCKER_YML}
    [[ -z $TRAFFIC_INTERVAL_SECONDS ]] || sed -i "s/TRAFFIC_INTERVAL_SECONDS:.*$/TRAFFIC_INTERVAL_SECONDS: $TRAFFIC_INTERVAL_SECONDS/" ${AURORA_DOCKER_YML}
    [[ -z $DDNS_INTERVAL_SECONDS ]] || sed -i "s/DDNS_INTERVAL_SECONDS:.*$/DDNS_INTERVAL_SECONDS: $DDNS_INTERVAL_SECONDS/" ${AURORA_DOCKER_YML}
}

function audit_token() {
    local TOKEN=""
    [[ -f ${AURORA_AUDIT_TOKEN_FILE} ]] && TOKEN=$(tr -d ' \r\n' < ${AURORA_AUDIT_TOKEN_FILE})
    if [[ -z $TOKEN ]]; then
        TOKEN=$(openssl rand -hex 12 2> /dev/null)
        [[ -z $TOKEN ]] && TOKEN="a$(date +%s)${RANDOM}"
        mkdir -p ${AURORA_AUDIT_DIR}
        echo "$TOKEN" > ${AURORA_AUDIT_TOKEN_FILE}
    fi
    echo "$TOKEN"
}

function apply_override() {
    local AUDIT_TOKEN=$(audit_token)
    cat > ${AURORA_OVERRIDE_YML} << EOF
services:
  postgres:
    command: postgres -c shared_buffers=32MB -c effective_cache_size=128MB -c work_mem=2MB -c maintenance_work_mem=16MB -c max_connections=40
    mem_limit: 160m
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"

  redis:
    command: redis-server --maxmemory 24mb --maxmemory-policy allkeys-lru
    mem_limit: 32m
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"

  backend:
    mem_limit: 200m
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"

  worker:
    mem_limit: 512m
    volumes:
      - ${AURORA_HOME}/audit:/audit:ro
      - ${AURORA_HOME}/audit/web/${AUDIT_TOKEN}/data:/audit-data
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"

  nginx:
    mem_limit: 32m
    volumes:
      - ${AURORA_HOME}/audit/web:/var/www/html/audit:ro
      - ${AURORA_HOME}/audit/web:/usr/share/nginx/html/audit:ro
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
EOF
    echo -e "${Info} 已生成容器内存限制与日志轮转配置：${AURORA_OVERRIDE_YML}"
}

function tune_config() {
    echo -e "${Info} 正在应用小内存优化配置 ..."
    sed -i "s/ENABLE_SENTRY:.*$/ENABLE_SENTRY: 'no'/" ${AURORA_DOCKER_YML}
    sed -i "s/TRAFFIC_INTERVAL_SECONDS:.*$/TRAFFIC_INTERVAL_SECONDS: ${AURORA_DEF_TRAFF_SEC}/" ${AURORA_DOCKER_YML}
    sed -i "s/DDNS_INTERVAL_SECONDS:.*$/DDNS_INTERVAL_SECONDS: ${AURORA_DEF_DDNS_SEC}/" ${AURORA_DOCKER_YML}
    apply_override
}

function read_port() {
    IP=$(grep -A 1 port ${AURORA_DOCKER_YML} | grep -Eo "((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)")
    [[ -z $IP ]] && PORT=$(grep -A 1 port ${AURORA_DOCKER_YML} | grep -Eo "[[:digit:]]+:" | grep -Eo "[[:digit:]]+") || \
    PORT=$(grep -A 1 port ${AURORA_DOCKER_YML} | grep -Eo ":[[:digit:]]+:" | grep -Eo "[[:digit:]]+")
    [[ -z $PORT ]] && echo -e "${Error} 未检测到旧端口号，请检查配置文件是否正确！" && exit 1
}

function set_port() {
    [[ -z $1 ]] && PORT=${AURORA_DEF_PORT} || PORT=$1
    NEW_PORT=$(echo $2 | grep -Eo "[[:digit:]]+")
    [[ -z $NEW_PORT ]] && echo -e "${Error} 未检测到新端口号！" && exit 1
    [[ -z $IP ]] && sed -i "s/- $PORT:80/- $NEW_PORT:80/" ${AURORA_DOCKER_YML} || \
    (sed -i "s/- $PORT:80/- $IP:$NEW_PORT:80/" ${AURORA_DOCKER_YML} && \
    sed -i "s/- $IP:$PORT:80/- $IP:$NEW_PORT:80/" ${AURORA_DOCKER_YML})
}

function check_run() {
    LEVEL=$1 && [[ -z $LEVEL || $LEVEL != ${Info} || $LEVEL != ${Tip} || $LEVEL != ${Error} ]] && LEVEL=${Tip}
    TIPS=$2 && [[ -z $TIPS ]] && TIPS="极光面板未在运行！"
    [[ -z $(docker ps | grep aurora) ]] && echo -e "${LEVEL} $TIPS"
}


function change_port() {
    check_install || exit 1
    check_run && exit 1
    read_port
    echo -e "${Info} 旧端口号: $PORT"
    read -r -e -p "请输入新端口: " NEW_PORT
    set_port $PORT $NEW_PORT
    read_port
    [[ $PORT = $NEW_PORT ]] && cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD up -d && \
    echo -e "${Info} 端口修改成功！" || echo -e "${Error} 端口修改失败！"
}

function sec_to_min() {
    [[ -z $1 ]] || sec=$(echo $1 | grep -v "\." | grep -Eo "[[:digit:]]+")
    [[ -z $sec ]] || ((min=$sec/60))
    echo $min
}

function min_to_sec() {
    [[ -z $1 ]] || min=$(echo $1 | grep -v "\." | grep -Eo "[[:digit:]]+")
    [[ -z $min ]] || ((sec=$min*60))
    echo $sec
}

function echo_config() {
    [[ -z $IP ]] || echo -e "${Info} 面板监听地址: $IP"
    [[ -z $PORT ]] || echo -e "${Info} 面板监听端口: $PORT"
    [[ -z $ENABLE_SENTRY ]] || echo -e "${Info} 开启错误跟踪: $ENABLE_SENTRY"
    [[ -z $TRAFFIC_INTERVAL_SECONDS ]] || echo -e "${Info} 流量同步周期: $(sec_to_min $TRAFFIC_INTERVAL_SECONDS) 分钟"
    [[ -z $DDNS_INTERVAL_SECONDS ]] || echo -e "${Info} DDNS同步周期: $(sec_to_min $DDNS_INTERVAL_SECONDS) 分钟"
    $ENABLE_IPV6 && echo -e "${Info} 已开启 IPV6 支持" || echo -e "${Info} 未开启 IPV6 支持"
}

function install() {
    install_all
    [[ -n $(docker ps | grep aurora) ]] && echo -e "${Tip} 极光面板已经安装，且正在运行！" && exit 0
    [[ -d ${AURORA_HOME} ]] || mkdir -p ${AURORA_HOME}
    cd ${AURORA_HOME}
    get_config || exit 1
    tune_config
    echo "-----------------------------------"
    read_config
    read_port
    echo_config
    echo "-----------------------------------"
    setup_audit_files && \
    echo -e "${Info} 低流量端口清理页面: http://${IP:+$IP:}${PORT}/audit/$(cat ${AURORA_AUDIT_TOKEN_FILE})/index.html"
    [[ ! -d "$HOME"/.ssh ]] && mkdir -p "$HOME"/.ssh
    # avoid docker creating a directory automatically
    [[ ! -f "$HOME"/.ssh/id_rsa ]] && touch "$HOME"/.ssh/id_rsa
    $DOCKER_COMPOSE_CMD up -d && $DOCKER_COMPOSE_CMD exec backend python app/initial_data.py && \
    (echo -e "${Info} 极光面板安装成功，已启动！" && exit 0) || (echo -e "${Error} 极光面板安装失败！" && exit 1)
}

function update() {
    check_install && install_all || exit 1
    cd ${AURORA_HOME}
    echo -e "${Info} 同步旧配置文件中 ..."
    echo "-----------------------------------"
    read_config
    read_port
    echo_config
    echo "-----------------------------------"
    get_config || exit 1
    set_config
    set_port ${AURORA_DEF_PORT} $PORT
    apply_override
    setup_audit_files || echo -e "${Error} 低流量端口清理页面生成失败！"
    echo -e "${Info} 同步新配置文件完成！"
    [[ -z $(docker ps | grep aurora | grep postgres) ]] && \
        echo -e "${Error} 请先运行极光面板，以保证更新前完成自动备份旧数据库！" && exit 1 || \
        (echo -e "${Tip} 正在备份旧数据库，如果更新后出现问题，请回退旧版本并恢复旧数据库！" && backup)
    $DOCKER_COMPOSE_CMD pull
    if $ENABLE_IPV6 ; then
        enable_ipv6
    else
        recreate
    fi
    OLD_IMG_IDS=$(docker images | grep aurora | grep -v latest | awk '{ print $3; }')
    [[ -z $OLD_IMG_IDS ]] || (docker image rm $OLD_IMG_IDS && echo -e "${Info} 旧版镜像清理完成！")
    $DOCKER_COMPOSE_CMD up -d && \
        (echo -e "${Info} 极光面板更新成功！" && exit 0) || (echo -e "${Error} 极光面板更新失败！" && exit 1)
}

function backup_data_before_uninstall(){
    if [ ! -d ${AURORA_HOME_BACKUP} ]; then
        mkdir ${AURORA_HOME_BACKUP}
    fi
    cp -f ${AURORA_HOME}/data-*.sql ${AURORA_HOME_BACKUP}/
    echo -e "${Tip} 已有的数据库备份文件已移动到备份目录：${AURORA_HOME_BACKUP}" && \
    echo -e "${Tip} 如果不需要备份，可自行删除文件 rm -rf ${AURORA_HOME_BACKUP}"
}

function uninstall() {
    [ -f ${AURORA_DOCKER_YML} ] || (echo -e "${Tip} 未检测到已经安装极光面板！" && exit 0)
    [[ -n $(docker ps | grep aurora | grep postgres) ]] && \
    echo -e "${Tip} 正在备份数据库，如果意外卸载请重新安装面板并恢复数据库！" && backup
    backup_data_before_uninstall
    cd ${AURORA_HOME}
    [[ -n $(docker ps | grep aurora) ]] && $DOCKER_COMPOSE_CMD down
    remove_audit_cron
    OLD_IMG_IDS=$(docker images | grep aurora | awk '{ print $3; }')
    [[ -z $OLD_IMG_IDS ]] || (docker image rm $OLD_IMG_IDS && echo -e "${Info} 镜像清理完成！")
    docker volume rm aurora_db-data && docker volume rm aurora_app-data && \
    (rm -rf ${AURORA_HOME} && echo -e "${Info} 卸载成功！" && exit 0) || (echo -e "${Error} 卸载失败！" && exit 1)
}

function start() {
    check_install || exit 1
    [[ -n $(docker ps | grep aurora) ]] && echo -e "${Info} 极光面板正在运行" && exit 0
    cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD up -d && echo -e "${Info} 启动成功！" || echo -e "${Error} 启动失败！"
}

function stop() {
    check_install || exit 1
    check_run ${Info} && exit 0
    cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD down --remove-orphans && echo -e "${Info} 停止成功！" || echo -e "${Error} 停止失败！"
}

function restart() {
    check_install || exit 1
    check_run ${Tip} "极光面板未在运行，请直接启动！" && exit 0
    cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD restart && echo -e "${Info} 重启成功！" || echo -e "${Error} 重启失败！"
}

function recreate() {
    stop
    start
}

function backend_logs() {
    check_install || exit 1
    check_run && exit 1
    cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD logs -f --tail="100" backend worker
}

function frontend_logs() {
    check_install || exit 1
    check_run && exit 1
    cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD logs -f --tail="100" frontend
}

function all_logs() {
    check_install || exit 1
    check_run && exit 1
    cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD logs -f --tail="100"
}

function export_logs() {
    check_install || exit 1
    check_run && exit 1
    cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD logs > logs && \
    echo -e "${Info} 日志导出成功：${AURORA_HOME}/logs" || echo -e "${Error} 日志导出失败！"
}

function read_db_info() {
    DB_USER=$(grep POSTGRES_USER ${AURORA_DOCKER_YML} | awk '{print $2}')
    [[ -z $DB_USER ]] && DB_USER="aurora"
    DB_NAME=$(grep POSTGRES_DB ${AURORA_DOCKER_YML} | awk '{print $2}')
    [[ -z $DB_NAME ]] && DB_NAME="aurora"
}

function backup() {
    check_install || exit 1
    [[ -z $(docker ps | grep aurora | grep postgres) ]] && echo -e "${Tip} 极光面板未在运行，请先启动！" && exit 1
    BACKUP_FILE="data-$(date +%Y%m%d%H%M%S).sql"
    read_db_info
    cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD exec -T postgres pg_dump -d $DB_NAME -U $DB_USER -c > $BACKUP_FILE && \
    echo -e "${Info} 数据库备份成功：${AURORA_HOME}/$BACKUP_FILE" || echo -e "${Error} 数据库备份失败！"
}

function restore() {
    check_install || exit 1
    [[ -z $(docker ps | grep aurora | grep postgres) ]] && \
    echo -e "${Error} 请先运行极光面板，以保证还原前完成自动备份旧数据库！" && exit 1 || \
    (echo -e "${Tip} 正在备份旧数据库，如果还原后出现问题，请恢复旧数据库！" && backup)
    read -r -e -p "请输入需恢复的数据库文件路径: " BACKUP_FILE
    [[ ! -f $BACKUP_FILE ]] && echo -e "${Error} 无法找到数据库文件！" && exit 1
    cd ${AURORA_HOME}
    read_db_info
    docker stop $($DOCKER_COMPOSE_CMD ps | grep aurora | grep -v postgres | awk '{ print $1; }') && \
    $DOCKER_COMPOSE_CMD exec -T postgres psql -d $DB_NAME -U $DB_USER < $BACKUP_FILE > /dev/null && \
    $DOCKER_COMPOSE_CMD up -d && \
    echo -e "${Info} 数据库还原成功！" || echo -e "${Error} 数据库还原失败！"
}

function add_superu() {
    check_install || exit 1
    [[ -z $(docker ps | grep aurora | grep backend) ]] && echo -e "${Tip} 极光面板未在运行，请先启动！" && exit 1
    cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD exec backend python app/initial_data.py
}

function set_traffic_interval() {
    check_install || exit 1
    check_run && exit 1
    read_config
    echo -e "${Info} 旧流量同步间隔: $(sec_to_min $TRAFFIC_INTERVAL_SECONDS) 分钟"
    read -r -e -p "请输入新同步间隔 [分钟]: " NEW_TRAFFIC_INTERVAL_MIN
    NEW_TRAFFIC_INTERVAL_SEC=$(min_to_sec $NEW_TRAFFIC_INTERVAL_MIN)
    [[ -z $NEW_TRAFFIC_INTERVAL_SEC ]] && echo -e "${Error} 请输入整数分钟！" && exit 1 || \
    sed -i "s/TRAFFIC_INTERVAL_SECONDS:.*$/TRAFFIC_INTERVAL_SECONDS: $NEW_TRAFFIC_INTERVAL_SEC/" ${AURORA_DOCKER_YML}
    read_config
    [[ $TRAFFIC_INTERVAL_SECONDS = $NEW_TRAFFIC_INTERVAL_SEC ]] && cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD up -d && \
    echo -e "${Info} 流量同步间隔修改成功！" || echo -e "${Error} 流量同步间隔修改失败！"
}

function set_ddns_interval() {
    check_install || exit 1
    check_run && exit 1
    read_config
    echo -e "${Info} 旧DDNS同步间隔: $(sec_to_min $DDNS_INTERVAL_SECONDS) 分钟"
    read -r -e -p "请输入新同步间隔 [分钟]: " NEW_DDNS_INTERVAL_MIN
    NEW_DDNS_INTERVAL_SEC=$(min_to_sec $NEW_DDNS_INTERVAL_MIN)
    [[ -z $NEW_DDNS_INTERVAL_SEC ]] && echo -e "${Error} 请输入整数分钟！" && exit 1 || \
    sed -i "s/DDNS_INTERVAL_SECONDS:.*$/DDNS_INTERVAL_SECONDS: $NEW_DDNS_INTERVAL_SEC/" ${AURORA_DOCKER_YML}
    read_config
    [[ $DDNS_INTERVAL_SECONDS = $NEW_DDNS_INTERVAL_SEC ]] && cd ${AURORA_HOME} && $DOCKER_COMPOSE_CMD up -d && \
    echo -e "${Info} DDNS同步间隔修改成功！" || echo -e "${Error} DDNS同步间隔修改失败！"
}

function check_ipv6_enabled() {
    cat ${AURORA_DOCKER_YML} | grep '    enable_ipv6' | grep true > /dev/null 2>&1
}

function check_ip6tables_masq() {
    [[ -n $(ip6tables -t nat -nxvL | grep "${AURORA_IP6TABLES_MASQ_COMMENT}") ]] && echo -e "${Info} IPV6 MASQ 规则已存在！"
}

function enable_ipv6() {
    check_install || exit 1
    ip6tables -V > /dev/null || (echo -e "${Error} 请先安装 ip6tables！" && exit 1)
    IPV6_SUBNET=$(sed -n 's/^.*subnet:\s*\(.*\)$/\1/p' ${AURORA_DOCKER_YML})
    check_ip6tables_masq || (ip6tables -t nat -A POSTROUTING -s ${IPV6_SUBNET} -j MASQUERADE -m comment --comment "${AURORA_IP6TABLES_MASQ_COMMENT}" && \
        echo -e "${Info} 已添加 IPV6 MASQ 规则！")
    sed -i "s/    enable_ipv6:.*$/    enable_ipv6: true/" ${AURORA_DOCKER_YML}
    recreate
    check_ipv6_enabled && echo -e "${Info} 已开启 IPV6 支持！"
    echo -e "${Tip} 重启系统会导致 ip6tables 规则被重置，需要重新添加！"
}

function generate_secure_key() {
    openssl rand -base64 32 | tr -d '=' | tr '+/' '-_'
}

function generate_and_replace_security_key() {
   echo -e "${Info} 正在生成新的安全密钥..."
   
   if [[ ! -f ${AURORA_DOCKER_YML} ]]; then
       echo -e "${Error} docker-compose.yml 文件不存在！"
       return 1
   fi
   
   cp ${AURORA_DOCKER_YML} ${AURORA_DOCKER_YML_BACKUP}
   echo -e "${Info} 已创建配置文件备份: ${AURORA_DOCKER_YML_BACKUP}"
   
   NEW_SECURITY_KEY=$(generate_secure_key)
   
   if [[ -z "${NEW_SECURITY_KEY}" ]]; then
       echo -e "${Error} 生成安全密钥失败！"
       return 1
   fi
   
   sed -i "s/SECREY_KEY:.*$/SECREY_KEY: '${NEW_SECURITY_KEY}'/" ${AURORA_DOCKER_YML}
   
   if grep -q "SECREY_KEY:.*${NEW_SECURITY_KEY}" ${AURORA_DOCKER_YML}; then
       echo -e "${Info} 安全密钥更新成功！"
       echo -e "${Tip} 如需回退，请使用备份文件: ${AURORA_DOCKER_YML_BACKUP}"
       return 0
   else
       echo -e "${Error} 安全密钥更新失败！"
       cp ${AURORA_DOCKER_YML_BACKUP} ${AURORA_DOCKER_YML}
       return 1
   fi
}

function check_and_update_security() {
   if [[ ! -f ${AURORA_DOCKER_YML} ]]; then
       echo -e "${Warning} docker-compose.yml 文件不存在，跳过安全检查"
       return 0
   fi
   
   # Check if default security key is present in SECREY_KEY line
   if grep -q "SECREY_KEY:.*${DEFAULT_SECURITY_KEY}" ${AURORA_DOCKER_YML}; then
       echo -e "${Warning} 检测到默认安全密钥 '${DEFAULT_SECURITY_KEY}'，这存在安全风险！"
       generate_and_replace_security_key
       return $?
   fi
}

function setup_audit_cron() {
    CRON_LINE="10 3 * * * ${AURORA_AUDIT_DIR}/snapshot.sh"
    if ! command -v crontab > /dev/null 2>&1; then
        if [[ $OS_FAMILY == "debian" ]]; then
            ($INSTALL cron || ($UPDATE && $INSTALL cron)) > /dev/null 2>&1
        elif [[ $OS_FAMILY == "centos" ]]; then
            ($INSTALL cronie || ($UPDATE && $INSTALL cronie)) > /dev/null 2>&1
        fi
    fi
    if command -v crontab > /dev/null 2>&1; then
        [[ $OS_FAMILY == "debian" ]] && systemctl enable --now cron > /dev/null 2>&1
        [[ $OS_FAMILY == "centos" ]] && systemctl enable --now crond > /dev/null 2>&1
        (crontab -l 2> /dev/null | grep -v "${AURORA_AUDIT_DIR}/snapshot.sh"; echo "${CRON_LINE}") | crontab - && \
        echo -e "${Info} 已添加每日流量快照定时任务（每天 03:10）"
    else
        echo -e "${Tip} 未检测到 crontab，请手动添加定时任务："
        echo -e "${Tip} ${CRON_LINE}"
    fi
}

function remove_audit_cron() {
    command -v crontab > /dev/null 2>&1 || return 0
    (crontab -l 2> /dev/null | grep -v "${AURORA_AUDIT_DIR}/snapshot.sh") | crontab - > /dev/null 2>&1
}

function setup_audit_files() {
    local TOKEN=$(audit_token)
    mkdir -p ${AURORA_AUDIT_WEB}/${TOKEN}/data || return 1
    chmod 755 ${AURORA_AUDIT_DIR} ${AURORA_AUDIT_WEB} ${AURORA_AUDIT_WEB}/${TOKEN}

    cat > ${AURORA_AUDIT_DIR}/snapshot.py << 'PYEOF'
#!/usr/bin/env python3
import csv
import os
import sys
from datetime import date, timedelta

KEEP_DAYS = 45
OUT_DIR = "/audit-data"
OUT_FILE = os.path.join(OUT_DIR, "history.csv")
HEADER = ["date", "port_id", "server_id", "num", "down", "up", "acc_down", "acc_up"]


def fail(msg):
    print("[snapshot] " + msg, file=sys.stderr)
    sys.exit(1)


def main():
    dsn = os.environ.get("DATABASE_URL")
    if not dsn:
        fail("DATABASE_URL not found")
    try:
        import psycopg2
    except Exception as exc:
        fail("psycopg2 unavailable: %s" % exc)
    try:
        conn = psycopg2.connect(dsn)
    except Exception as exc:
        fail("connect database failed: %s" % exc)
    cur = conn.cursor()
    cur.execute(
        "SELECT column_name FROM information_schema.columns "
        "WHERE table_name = 'port_usage'"
    )
    cols = set(row[0] for row in cur.fetchall())
    if "download_accumulate" in cols and "upload_accumulate" in cols:
        acc_down = "COALESCE(u.download_accumulate, 0)"
        acc_up = "COALESCE(u.upload_accumulate, 0)"
    else:
        acc_down = "0"
        acc_up = "0"
    sql = (
        "SELECT p.id, p.server_id, p.num, "
        "COALESCE(u.download, 0), COALESCE(u.upload, 0), "
        + acc_down + ", " + acc_up +
        " FROM port p LEFT JOIN port_usage u ON u.port_id = p.id "
        "ORDER BY p.server_id, p.num"
    )
    cur.execute(sql)
    rows = cur.fetchall()
    cur.close()
    conn.close()

    today = date.today()
    today_str = today.isoformat()
    cutoff = (today - timedelta(days=KEEP_DAYS - 1)).isoformat()

    kept = []
    if os.path.isfile(OUT_FILE):
        try:
            with open(OUT_FILE, "r", newline="") as fp:
                for row in csv.reader(fp):
                    if not row or row[0] == "date" or len(row) < 6:
                        continue
                    if row[0] < cutoff or row[0] == today_str:
                        continue
                    while len(row) < len(HEADER):
                        row.append("0")
                    kept.append(row[:len(HEADER)])
        except Exception as exc:
            fail("read history failed: %s" % exc)

    try:
        os.makedirs(OUT_DIR, exist_ok=True)
        tmp = OUT_FILE + ".tmp"
        with open(tmp, "w", newline="") as fp:
            writer = csv.writer(fp)
            writer.writerow(HEADER)
            for row in kept:
                writer.writerow(row)
            for row in rows:
                writer.writerow([
                    today_str, row[0], row[1], row[2],
                    int(row[3] or 0), int(row[4] or 0),
                    int(row[5] or 0), int(row[6] or 0),
                ])
        os.replace(tmp, OUT_FILE)
    except Exception as exc:
        fail("write history failed: %s" % exc)

    print("[snapshot] %s saved %d ports" % (today_str, len(rows)))


if __name__ == "__main__":
    main()
PYEOF

    cat > ${AURORA_AUDIT_DIR}/snapshot.sh << SHEOF
#!/bin/bash
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
cd ${AURORA_HOME}
${DOCKER_COMPOSE_CMD} run --rm --no-deps -T worker python /audit/snapshot.py >> ${AURORA_AUDIT_DIR}/snapshot.log 2>&1
SHEOF

    cat > ${AURORA_AUDIT_DIR}/clean_stale.py << 'PYEOF'
import os
import subprocess
import sys

import psycopg2

QUERY = """
SELECT s.id, s.name, COALESCE(s.ansible_host, ''), COALESCE(s.ansible_port, 22),
       COALESCE(s.ansible_user, 'root'), COALESCE(s.ssh_password, ''),
       string_agg(p.num::text, ',' ORDER BY p.num)
FROM server s
JOIN port p ON p.server_id = s.id
LEFT JOIN port_forward_rule r ON r.port_id = p.id
WHERE r.id IS NULL
GROUP BY s.id, s.name, s.ansible_host, s.ansible_port, s.ansible_user, s.ssh_password
ORDER BY s.id
"""


def fetch():
    dsn = os.environ.get("DATABASE_URL", "")
    if not dsn:
        print("[错误] 未读取到 DATABASE_URL")
        sys.exit(1)
    conn = psycopg2.connect(dsn)
    try:
        with conn.cursor() as cur:
            cur.execute(QUERY)
            return cur.fetchall()
    finally:
        conn.close()


def ssh_exec(host, port, user, pwd, remote, timeout=300):
    env = os.environ.copy()
    env["SSHPASS"] = pwd
    cmd = [
        "sshpass", "-e", "ssh",
        "-o", "StrictHostKeyChecking=no",
        "-o", "UserKnownHostsFile=/dev/null",
        "-o", "ConnectTimeout=15",
        "-o", "LogLevel=ERROR",
        "-p", str(port), "%s@%s" % (user, host), remote,
    ]
    return subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=timeout)


def count_running(host, port, user, pwd, ports):
    sudo = "" if user == "root" else "sudo -n "
    remote = (
        "n=0; for p in {ports}; do {sudo}systemctl is-active --quiet aurora@$p.service "
        "&& n=$((n + 1)); done; echo $n"
    ).format(ports=" ".join(ports), sudo=sudo)
    try:
        res = ssh_exec(host, port, user, pwd, remote, timeout=120)
    except Exception:
        return -1
    if res.returncode != 0:
        return -1
    out = (res.stdout or "").strip().split()
    return int(out[-1]) if out and out[-1].isdigit() else -1


def main():
    rows = [r for r in fetch() if r[6]]
    if not rows:
        print("[完成] 没有残留服务：所有端口都有转发规则")
        return
    if "--list" in sys.argv:
        for sid, name, host, port, user, pwd, nums in rows:
            ports = nums.split(",")
            running = count_running(host, port, user, pwd, ports) if (host and pwd) else -1
            print("\t".join([
                str(sid), name, host, str(port), user,
                "1" if pwd else "0", str(len(ports)), str(running), " ".join(ports),
            ]))
        return
    if "--clean" not in sys.argv:
        print("用法: clean_stale.py --list | --clean")
        return
    for sid, name, host, port, user, pwd, nums in rows:
        if not host:
            print("[跳过] %s: 未配置连接地址" % name)
            continue
        if not pwd:
            print("[跳过] %s: 未保存 SSH 密码" % name)
            continue
        ports = nums.split(",")
        sudo = "" if user == "root" else "sudo -n "
        remote = (
            "B=$(systemctl list-units --type=service --all --no-legend 2>/dev/null "
            "| grep -c 'aurora@.* running '); "
            "NEED=\"\"; for p in {ports}; do "
            "[ -f /etc/systemd/system/aurora@$p.service ] && NEED=\"$NEED $p\"; done; "
            "IPTS=$(iptables -S 2>/dev/null | grep -oE 'comment \"[A-Z-]+ [0-9]+->' "
            "| grep -oE '[0-9]+'); "
            "for p in {ports}; do case \" $IPTS \" in *\" $p \"*) NEED=\"$NEED $p\";; esac; done; "
            "for p in $(echo $NEED | tr ' ' '\\n' | sort -u); do "
            "{sudo}systemctl disable --now aurora@$p.service > /dev/null 2>&1; done; "
            "for p in $(echo $IPTS | tr ' ' '\\n' | sort -u); do "
            "case \" {ports} \" in *\" $p \"*) "
            "/usr/local/bin/iptables.sh delete $p > /dev/null 2>&1;; esac; done; "
            "{sudo}systemctl daemon-reload; "
            "A=$(systemctl list-units --type=service --all --no-legend 2>/dev/null "
            "| grep -c 'aurora@.* running '); echo \"$B $A\""
        ).format(ports=" ".join(ports), sudo=sudo)
        try:
            res = ssh_exec(host, port, user, pwd, remote, timeout=900)
        except Exception as exc:
            print("[失败] %s: %s" % (name, exc))
            continue
        out = (res.stdout or "").split()
        if res.returncode == 0 and len(out) >= 2:
            print("[完成] %s: 扫描 %d 个无规则端口，运行中服务 %s -> %s" % (name, len(ports), out[0], out[1]))
        else:
            err = (res.stderr or "").strip().splitlines()
            print("[失败] %s: %s" % (name, err[-1] if err else "exit %d" % res.returncode))


if __name__ == "__main__":
    main()
PYEOF

    cat > ${AURORA_AUDIT_DIR}/redeploy.py << 'RDEOF'
#!/usr/bin/env python3
# 通过面板 API 重下发全部转发规则（与前端"重建规则"同款官方接口）
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

BASE = os.environ.get("AURORA_API_BASE", "http://nginx")
EMAIL = os.environ.get("AURORA_ADMIN_EMAIL", "")
PASSWORD = os.environ.get("AURORA_ADMIN_PASSWORD", "")


def request(path, token=None, form=None, method="GET"):
    headers = {}
    data = None
    if form is not None:
        data = urllib.parse.urlencode(form).encode("utf-8")
        headers["Content-Type"] = "application/x-www-form-urlencoded"
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(
        BASE + path, data=data, headers=headers, method=method
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            return True, json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        try:
            detail = exc.read().decode("utf-8", "replace")[:300]
        except Exception:
            detail = ""
        return False, "HTTP %s: %s" % (exc.code, detail)
    except Exception as exc:
        return False, str(exc)


def main():
    if not EMAIL or not PASSWORD:
        print("[错误] 未设置 AURORA_ADMIN_EMAIL / AURORA_ADMIN_PASSWORD")
        sys.exit(1)
    ok, result = request(
        "/api/token",
        form={"username": EMAIL, "password": PASSWORD},
        method="POST",
    )
    if not ok:
        print("[错误] 登录失败：%s" % result)
        sys.exit(1)
    token = result.get("access_token")
    if not token:
        print("[错误] 登录失败：响应中没有 access_token")
        sys.exit(1)
    print("[信息] 登录成功，正在获取服务器列表 ...")
    ok, servers = request("/api/v1/servers", token=token)
    if not ok:
        print("[错误] 获取服务器列表失败：%s" % servers)
        sys.exit(1)
    if not servers:
        print("[完成] 面板中没有服务器，无需下发")
        return
    print("[信息] 共 %d 台服务器：" % len(servers))
    for server in servers:
        print("  - id=%s %s (%s)" % (
            server.get("id"), server.get("name"),
            server.get("address") or server.get("host") or "",
        ))
    total = 0
    failed = []
    for server in servers:
        sid = server.get("id")
        name = server.get("name")
        ok, rules = request(
            "/api/v1/servers/%s/forward_rules" % sid,
            token=token, method="POST",
        )
        if not ok:
            failed.append(str(name))
            print("[失败] %s (id=%s)：%s" % (name, sid, rules))
        else:
            count = len(rules) if isinstance(rules, list) else 0
            total += count
            print("[已入队] %s (id=%s)：转发规则 %d 条" % (name, sid, count))
    print("[完成] 共入队 %d 条转发规则%s" % (
        total,
        ("，失败服务器：%s" % ", ".join(failed)) if failed else "",
    ))
    print("[提示] worker 会逐条执行下发（ansible），端口多时耗时较长；")
    print("       可用菜单 9 查看实时日志，或在面板里刷新查看规则状态。")


if __name__ == "__main__":
    main()
RDEOF

    cat > ${AURORA_AUDIT_WEB}/${TOKEN}/index.html << 'HTMLEOF'
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>低流量端口清理 - 极光面板</title>
<style>
:root{--bg:#0f172a;--card:#1e293b;--line:#334155;--text:#e2e8f0;--muted:#94a3b8;--danger:#ef4444}
*{box-sizing:border-box}
body{margin:0;padding:24px;background:var(--bg);color:var(--text);font:14px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI","Microsoft YaHei",sans-serif}
h1{font-size:20px;margin:0 0 12px}
.warn{background:#7f1d1d;border:1px solid #b91c1c;padding:10px 14px;border-radius:8px;margin-bottom:16px;color:#fecaca}
.card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:16px;margin-bottom:16px}
.row{display:flex;flex-wrap:wrap;gap:12px;align-items:center}
select,input[type=number]{background:#0f172a;color:var(--text);border:1px solid var(--line);border-radius:6px;padding:6px 8px}
button{background:#0284c7;color:#fff;border:0;border-radius:6px;padding:8px 14px;cursor:pointer}
button:disabled{opacity:.45;cursor:not-allowed}
button.danger{background:var(--danger)}
button.ghost{background:#334155}
table{width:100%;border-collapse:collapse;font-size:13px}
th,td{border-bottom:1px solid var(--line);padding:8px;text-align:left;vertical-align:middle}
th{color:var(--muted);font-weight:600;white-space:nowrap}
tr.low{background:rgba(239,68,68,.08)}
.tag{display:inline-block;padding:1px 6px;border-radius:4px;font-size:12px;background:#334155}
.tag.low{background:#7f1d1d;color:#fecaca}
.muted{color:var(--muted)}
.banner{padding:8px 12px;border-radius:8px;margin-bottom:12px;background:#1e3a8a;border:1px solid #1d4ed8}
.banner.err{background:#7f1d1d;border-color:#b91c1c}
#status{margin-left:auto;color:var(--muted)}
</style>
</head>
<body>
<h1>低流量端口清理</h1>
<div class="warn">警告：关闭端口 = 删除该端口的转发规则，规则会从服务器上彻底移除，无法恢复。请在确认后操作。</div>
<div id="banner" class="banner">正在加载...</div>
<div class="card">
  <div class="row">
    <span>统计区间</span>
    <select id="range">
      <option value="7">过去 7 天</option>
      <option value="30">过去 30 天</option>
    </select>
    <span>少于</span>
    <input id="threshold" type="number" value="1" min="0" step="0.1" style="width:90px" />
    <span>MB 视为低流量</span>
    <button id="refresh" class="ghost">刷新数据</button>
    <span id="status"></span>
  </div>
</div>
<div class="card">
  <div class="row" style="margin-bottom:12px">
    <button id="selectLow" class="ghost">全选低流量端口</button>
    <button id="clearSel" class="ghost">取消全选</button>
    <button id="closeSel" class="danger">关闭选中端口</button>
    <button id="closeLow" class="danger">一键关闭低流量端口</button>
  </div>
  <div style="overflow:auto">
    <table>
      <thead>
        <tr>
          <th style="width:36px"><input type="checkbox" id="checkAll" /></th>
          <th>服务器</th>
          <th>端口</th>
          <th>备注</th>
          <th>功能</th>
          <th>本期流量</th>
          <th>区间流量</th>
          <th>状态</th>
        </tr>
      </thead>
      <tbody id="tbody"></tbody>
    </table>
  </div>
</div>
<script>
var MB = 1024 * 1024;
var API = '/api/v1';
var state = { rows: [], window: 7, series: {}, dates: [], historyError: '' };

function getToken() {
  try {
    var raw = localStorage.getItem('auth');
    if (raw) {
      var obj = JSON.parse(raw);
      if (obj && typeof obj === 'object' && obj.token) return obj.token;
      if (typeof obj === 'string' && obj) return obj;
    }
  } catch (e) {}
  var t = localStorage.getItem('token');
  if (!t || t === 'undefined' || t === 'null') return '';
  return t.replace(/^"|"$/g, '');
}

function request(path, options) {
  var token = getToken();
  if (!token) return Promise.reject(new Error('未登录：请先在极光面板登录'));
  var opts = options || {};
  var headers = { Authorization: 'Bearer ' + token };
  if (opts.headers) { for (var k in opts.headers) headers[k] = opts.headers[k]; }
  return fetch(API + path, {
    method: opts.method || 'GET',
    headers: headers
  }).then(function (res) {
    if (res.status === 401 || res.status === 403) throw new Error('鉴权失败，请重新登录面板');
    if (!res.ok) throw new Error('请求失败 HTTP ' + res.status);
    return res;
  });
}

function getJSON(path) {
  return request(path).then(function (res) { return res.json(); });
}

function setStatus(text) {
  document.getElementById('status').textContent = text || '';
}

function esc(v) {
  return String(v === null || v === undefined ? '' : v)
    .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
}

function fmtBytes(n) {
  if (n === null || n === undefined) return '—';
  if (n < 1024) return n + ' B';
  if (n < MB) return (n / 1024).toFixed(1) + ' KB';
  if (n < 1024 * MB) return (n / MB).toFixed(2) + ' MB';
  return (n / 1024 / MB).toFixed(2) + ' GB';
}

function pad(n) { return n < 10 ? '0' + n : '' + n; }

function fmtDate(d) {
  return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate());
}

function cutoffDate(days) {
  var now = new Date();
  return fmtDate(new Date(now.getFullYear(), now.getMonth(), now.getDate() - (days - 1)));
}

function parseHistory(text) {
  var series = {};
  var dates = {};
  var lines = text.split(/\r?\n/);
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i];
    if (!line || line.indexOf('date,') === 0) continue;
    var c = line.split(',');
    if (c.length < 6) continue;
    var d = c[0], pid = c[1];
    var down = Number(c[4]), up = Number(c[5]);
    var ad = c.length > 6 ? Number(c[6]) : 0;
    var au = c.length > 7 ? Number(c[7]) : 0;
    if (!d || !pid || isNaN(down) || isNaN(up)) continue;
    if (!series[pid]) series[pid] = [];
    series[pid].push({ date: d, down: down, up: up, accDown: ad || 0, accUp: au || 0 });
    dates[d] = true;
  }
  for (var k in series) series[k].sort(function (a, b) { return a.date < b.date ? -1 : 1; });
  state.series = series;
  state.dates = Object.keys(dates).sort();
}

function loadHistory() {
  state.historyError = '';
  return fetch('./data/history.csv?t=' + Date.now(), { cache: 'no-store' }).then(function (res) {
    if (!res.ok) throw new Error('HTTP ' + res.status);
    return res.text();
  }).then(function (text) {
    parseHistory(text);
  }).catch(function (e) {
    state.series = {};
    state.dates = [];
    state.historyError = '未读取到流量历史数据（' + e.message + '），请确认每日快照任务已运行。你仍可手动勾选端口关闭；「一键关闭低流量端口」将按「本期流量」判断。';
  });
}

function deltaSum(seq, key) {
  var sum = 0;
  for (var i = 1; i < seq.length; i++) {
    var d = seq[i][key] - seq[i - 1][key];
    if (d > 0) sum += d;
  }
  return sum;
}

function intervalTraffic(portId, liveDown, liveUp) {
  var arr = state.series[String(portId)];
  if (!arr || !arr.length) return null;
  var cut = cutoffDate(state.window);
  var seq = arr.filter(function (x) { return x.date >= cut; });
  if (seq.length < 2) return null;
  var period = deltaSum(seq, 'down') + deltaSum(seq, 'up');
  var acc = deltaSum(seq, 'accDown') + deltaSum(seq, 'accUp');
  var last = seq[seq.length - 1];
  var live = Math.max(0, liveDown - last.down) + Math.max(0, liveUp - last.up);
  return Math.max(period, acc) + live;
}

function renderBanner() {
  var el = document.getElementById('banner');
  if (state.historyError) {
    el.className = 'banner err';
    el.textContent = state.historyError;
    return;
  }
  var n = state.dates.length;
  if (!n) {
    el.className = 'banner err';
    el.textContent = '暂无任何流量快照，暂无法计算区间流量。你仍可手动勾选端口关闭；使用「一键关闭低流量端口」时将按「本期流量」判断。';
    return;
  }
  var first = state.dates[0], last = state.dates[n - 1];
  if (n < 2) {
    el.className = 'banner err';
    el.textContent = '目前仅有 1 天快照（' + first + '），暂无法计算区间流量。你仍可手动勾选端口关闭；使用「一键关闭低流量端口」时将按「本期流量」判断。';
    return;
  }
  el.className = 'banner';
  el.textContent = '已记录 ' + n + ' 天快照：' + first + ' ~ ' + last + '。区间流量 = 窗口内快照增量累加 + 最近快照至当前的实时流量；计数器复位等异常可能导致低估，请谨慎。';
}

function render() {
  var tbody = document.getElementById('tbody');
  var threshold = Number(document.getElementById('threshold').value) * MB;
  if (!(threshold > 0)) threshold = MB;
  var rows = state.rows.filter(function (r) { return r.hasRule; }).map(function (r) {
    return { d: r, interval: intervalTraffic(r.portId, r.down, r.up) };
  });
  rows.sort(function (a, b) {
    var x = a.interval === null ? Infinity : a.interval;
    var y = b.interval === null ? Infinity : b.interval;
    return x - y;
  });
  document.getElementById('closeSel').disabled = false;
  document.getElementById('selectLow').disabled = false;
  document.getElementById('closeLow').disabled = false;
  if (!rows.length) {
    tbody.innerHTML = '<tr><td colspan="8" class="muted">没有可关闭的端口（仅列出已配置转发规则的端口）。</td></tr>';
    return;
  }
  var html = '';
  for (var i = 0; i < rows.length; i++) {
    var r = rows[i].d, interval = rows[i].interval;
    var current = r.down + r.up;
    var low = interval !== null ? interval < threshold : current < threshold;
    var numText = esc(r.num);
    if (r.innerNum !== r.num) numText += ' <span class="muted">(' + esc(r.innerNum) + ')</span>';
    html += '<tr class="' + (low ? 'low' : '') + '">' +
      '<td><input type="checkbox" class="row-check" data-sid="' + r.serverId + '" data-pid="' + r.portId +
      '" data-interval="' + (interval === null ? '' : interval) + '" data-current="' + current +
      '" data-label="' + esc(r.serverName + ' / ' + r.num) + '" /></td>' +
      '<td>' + esc(r.serverName) + '</td>' +
      '<td>' + numText + '</td>' +
      '<td>' + (esc(r.notes) || '<span class="muted">—</span>') + '</td>' +
      '<td>' + (esc(r.method) || '<span class="muted">—</span>') + '</td>' +
      '<td>' + fmtBytes(current) + '</td>' +
      '<td>' + (interval === null ? '<span class="muted">数据不足</span>' : fmtBytes(interval)) + '</td>' +
      '<td>' + (low ? '<span class="tag low">' + (interval === null ? '本期低流量' : '低流量') + '</span>' : '<span class="tag">—</span>') + '</td>' +
      '</tr>';
  }
  tbody.innerHTML = html;
}

function load() {
  setStatus('正在加载端口列表...');
  return getJSON('/servers').then(function (servers) {
    var list = Array.isArray(servers) ? servers : [];
    var jobs = list.map(function (s) {
      return getJSON('/servers/' + s.id + '/ports').then(function (ports) {
        return { server: s, ports: Array.isArray(ports) ? ports : [] };
      }).catch(function () {
        return { server: s, ports: [] };
      });
    });
    return Promise.all(jobs);
  }).then(function (groups) {
    var rows = [];
    for (var i = 0; i < groups.length; i++) {
      var s = groups[i].server;
      var ports = groups[i].ports;
      for (var j = 0; j < ports.length; j++) {
        var p = ports[j];
        var usage = p.usage || {};
        rows.push({
          serverId: s.id,
          serverName: s.name || ('#' + s.id),
          portId: p.id,
          num: p.external_num || p.num,
          innerNum: p.num,
          notes: p.notes || '',
          method: p.forward_rule ? (p.forward_rule.method || '') : '',
          hasRule: !!p.forward_rule,
          down: Number(usage.download || 0),
          up: Number(usage.upload || 0)
        });
      }
    }
    state.rows = rows;
    return loadHistory();
  }).then(function () {
    renderBanner();
    render();
    setStatus('加载完成');
  }).catch(function (e) {
    setStatus('');
    var el = document.getElementById('banner');
    el.className = 'banner err';
    el.textContent = '加载失败：' + e.message;
  });
}

function updateSelCount() {
  var n = document.querySelectorAll('input.row-check:checked').length;
  setStatus(n ? ('已选中 ' + n + ' 个端口') : '');
}

function rowTrafficValue(cb) {
  if (cb.dataset.interval !== '') return Number(cb.dataset.interval);
  return Number(cb.dataset.current);
}

function selectLow() {
  var threshold = currentThreshold();
  var boxes = document.querySelectorAll('input.row-check');
  for (var i = 0; i < boxes.length; i++) {
    boxes[i].checked = rowTrafficValue(boxes[i]) < threshold;
  }
  updateSelCount();
}

function currentThreshold() {
  var t = Number(document.getElementById('threshold').value) * MB;
  return t > 0 ? t : MB;
}

function closeSelected() {
  var boxes = Array.prototype.slice.call(document.querySelectorAll('input.row-check:checked'));
  if (!boxes.length) { setStatus('请先勾选要关闭的端口'); return; }
  closeBoxes(boxes);
}

function closeLow() {
  var threshold = currentThreshold();
  var boxes = Array.prototype.slice.call(document.querySelectorAll('input.row-check')).filter(function (cb) {
    return rowTrafficValue(cb) < threshold;
  });
  if (!boxes.length) { setStatus('没有低于阈值的端口'); return; }
  closeBoxes(boxes);
}

function closeBoxes(boxes) {
  var names = boxes.map(function (b) { return b.dataset.label; }).join('\n');
  if (!confirm('确认关闭以下 ' + boxes.length + ' 个端口？\n\n' + names + '\n\n此操作会删除转发规则，且不可恢复！')) return;
  var ok = 0, fail = 0;
  var chain = Promise.resolve();
  boxes.forEach(function (b, idx) {
    chain = chain.then(function () {
      setStatus('正在关闭 ' + (idx + 1) + '/' + boxes.length + ' ...');
      return request('/servers/' + b.dataset.sid + '/ports/' + b.dataset.pid + '/forward_rule', { method: 'DELETE' })
        .then(function () { ok++; })
        .catch(function () { fail++; });
    });
  });
  chain.then(function () {
    setStatus('完成：成功 ' + ok + ' 个' + (fail ? '，失败 ' + fail + ' 个' : ''));
    return load();
  });
}

document.getElementById('refresh').addEventListener('click', load);
document.getElementById('range').addEventListener('change', function (e) {
  state.window = Number(e.target.value) || 7;
  render();
});
document.getElementById('threshold').addEventListener('input', function () { render(); });
document.getElementById('selectLow').addEventListener('click', selectLow);
document.getElementById('clearSel').addEventListener('click', function () {
  document.querySelectorAll('input.row-check').forEach(function (cb) { cb.checked = false; });
  document.getElementById('checkAll').checked = false;
  updateSelCount();
});
document.getElementById('checkAll').addEventListener('change', function (e) {
  document.querySelectorAll('input.row-check').forEach(function (cb) {
    if (!cb.disabled) cb.checked = e.target.checked;
  });
  updateSelCount();
});
document.getElementById('tbody').addEventListener('change', updateSelCount);
document.getElementById('closeSel').addEventListener('click', closeSelected);
document.getElementById('closeLow').addEventListener('click', closeLow);

load();
</script>
</body>
</html>
HTMLEOF

    chmod 755 ${AURORA_AUDIT_DIR}/snapshot.sh
    chmod 644 ${AURORA_AUDIT_DIR}/snapshot.py ${AURORA_AUDIT_DIR}/clean_stale.py ${AURORA_AUDIT_DIR}/redeploy.py ${AURORA_AUDIT_WEB}/${TOKEN}/index.html
    chmod 777 ${AURORA_AUDIT_WEB}/${TOKEN}/data
    setup_audit_cron
    echo -e "${Info} 低流量端口清理页面文件已生成：${AURORA_AUDIT_WEB}/${TOKEN}/index.html"
}

function audit_mounts_ready() {
    local WORKER_CID=$($DOCKER_COMPOSE_CMD ps -q worker 2> /dev/null)
    local NGINX_CID=$($DOCKER_COMPOSE_CMD ps -q nginx 2> /dev/null)
    [[ -n $WORKER_CID && -n $NGINX_CID ]] || return 1
    docker inspect -f '{{range .Mounts}}{{.Destination}} {{end}}' ${WORKER_CID} 2> /dev/null | grep -q '/audit-data' || return 1
    docker inspect -f '{{range .Mounts}}{{.Destination}} {{end}}' ${NGINX_CID} 2> /dev/null | grep -q '/audit' || return 1
    return 0
}

function worker_mem_ok() {
    local WORKER_CID=$($DOCKER_COMPOSE_CMD ps -q worker 2> /dev/null)
    [[ -n $WORKER_CID ]] || return 1
    # 512m = 536870912 字节，与 apply_override 中的 mem_limit 保持一致
    [[ $(docker inspect -f '{{.HostConfig.Memory}}' ${WORKER_CID} 2> /dev/null) == "536870912" ]]
}

function setup_audit() {
    check_install || exit 1
    cd ${AURORA_HOME}
    apply_override
    setup_audit_files || exit 1
    read_port
    if audit_mounts_ready && worker_mem_ok; then
        echo -e "${Info} 容器挂载与内存配置已就绪，跳过重启（避免 worker 再次全量同步）"
    else
        echo -e "${Info} 容器配置有变化，正在重启相关容器（worker 会重新同步一次流量，CPU 可能短暂升高）..."
        $DOCKER_COMPOSE_CMD up -d
    fi
    echo -e "${Info} 正在采集首次流量快照 ..."
    ${AURORA_AUDIT_DIR}/snapshot.sh
    echo -e "${Info} 低流量端口清理页面已就绪！"
    echo -e "${Tip} 访问地址: http://${IP:+$IP:}${PORT}/audit/$(cat ${AURORA_AUDIT_TOKEN_FILE})/index.html"
    echo -e "${Tip} 每天 03:10 自动采集快照，至少积累 2 天后才能计算 7/30 天区间流量。"
}

function redeploy_rules() {
    [[ -f ${AURORA_AUDIT_DIR}/redeploy.py ]] || setup_audit_files
    cd ${AURORA_HOME} || exit 1
    local EMAIL=${AURORA_ADMIN_EMAIL}
    local PASSWORD=${AURORA_ADMIN_PASSWORD}
    [[ -z $EMAIL ]] && read -r -e -p "请输入管理员邮箱: " EMAIL
    [[ -z $PASSWORD ]] && { read -r -s -p "请输入管理员密码: " PASSWORD; echo; }
    [[ -z $EMAIL || -z $PASSWORD ]] && echo -e "${Error} 邮箱或密码不能为空！" && return 1
    echo -e "${Tip} 将调用面板官方接口，对每台服务器的全部转发规则重新下发（ansible 逐条执行）。"
    echo -e "${Tip} 正在使用中的端口服务会重启，连接会短暂闪断；端口较多时耗时较长。"
    read -r -e -p "确认重下发全部转发规则？[y/N]: " CONFIRM
    [[ $CONFIRM != "y" && $CONFIRM != "Y" ]] && echo -e "${Info} 已取消。" && return
    echo -e "${Info} 开始重下发 ..."
    $DOCKER_COMPOSE_CMD run --rm --no-deps -T \
        -e AURORA_ADMIN_EMAIL="$EMAIL" \
        -e AURORA_ADMIN_PASSWORD="$PASSWORD" \
        worker python /audit/redeploy.py
}

function clean_stale_services() {
    check_install || exit 1
    check_run && exit 1
    echo -e "————————————"
    echo -e " 1. 清理远程残留服务（面板无转发规则但远程仍在运行）"
    echo -e " 2. 重下发全部转发规则（远程重装/换机后批量恢复）"
    echo -e " 0. 取消"
    echo -e "————————————"
    read -r -e -p " 请输入数字 [0-2]: " num && echo
    case "$num" in
        1)
            clean_stale_menu
            ;;
        2)
            redeploy_rules
            ;;
        *)
            echo -e "${Info} 已取消。"
            ;;
    esac
}

function clean_stale_menu() {
    check_install || exit 1
    check_run && exit 1
    [[ -f ${AURORA_AUDIT_DIR}/clean_stale.py ]] || setup_audit_files
    cd ${AURORA_HOME} || exit 1
    local LIST=$($DOCKER_COMPOSE_CMD run --rm --no-deps -T worker python /audit/clean_stale.py --list 2> /dev/null)
    if [[ -z $LIST ]]; then
        echo -e "${Info} 未发现残留服务：所有端口都有转发规则。"
        return
    fi
    echo -e "${Tip} 以下端口在面板中没有转发规则，但远程可能仍在运行："
    local TOTAL=0
    local TOTAL_RUNNING=0
    local SID NAME HOST PORT USER HASPWD COUNT RUNNING NUMS PREVIEW RUNTXT
    while IFS=$'\t' read -r SID NAME HOST PORT USER HASPWD COUNT RUNNING NUMS; do
        [[ -z $SID ]] && continue
        PREVIEW=$(echo $NUMS | cut -d' ' -f1-15)
        [[ $COUNT -gt 15 ]] && PREVIEW="${PREVIEW} ..."
        [[ $RUNNING == "-1" ]] && RUNTXT="未知" || RUNTXT="${RUNNING} 个"
        echo -e "  ${NAME} (${HOST}) 无规则端口 ${COUNT} 个，远程运行中 ${RUNTXT}: ${PREVIEW}"
        [[ $HASPWD == "0" ]] && echo -e "    ${Error} 该服务器未保存 SSH 密码，将跳过"
        TOTAL=$((TOTAL + COUNT))
        TOTAL_RUNNING=$((TOTAL_RUNNING + ${RUNNING//-1/0}))
    done <<< "$LIST"
    echo -e "${Tip} 合计 ${TOTAL} 个无规则端口（远程运行中 ${TOTAL_RUNNING} 个），停止后对应转发立即中断且不可恢复。"
    read -r -e -p "确认清理？[y/N]: " CONFIRM
    [[ $CONFIRM != "y" && $CONFIRM != "Y" ]] && echo -e "${Info} 已取消。" && return
    echo -e "${Info} 正在清理，端口较多时可能需要几分钟 ..."
    $DOCKER_COMPOSE_CMD run --rm --no-deps -T worker python /audit/clean_stale.py --clean
    echo -e "${Info} 清理结束，可在面板刷新端口列表确认。"
}

function welcome_aurora() {
    check_system
    check_docker_compose
    check_and_update_security
    echo -e "${Green_font_prefix}
            极光面板 一键脚本
    --------------------------------
    1.  安装 极光面板 ${AURORA_VERSION}
    2.  更新 极光面板 ${AURORA_VERSION}
    3.  卸载 极光面板
    ————————————
    4.  启动 极光面板
    5.  停止 极光面板
    6.  重启 极光面板
    ————————————
    7.  查看 后端实时日志
    8.  查看 前端实时日志
    9.  查看 全部实时日志
    10. 导出 全部日志
    ————————————
    11. 备份 数据库
    12. 还原 数据库
    13. 添加 管理员用户
    14. 修改 面板访问端口（默认 ${AURORA_DEF_PORT}）
    15. 修改 面板流量同步间隔（默认 ${AURORA_DEF_TRAFF_MIN} 分钟）
    16. 修改 DDNS同步间隔（默认 ${AURORA_DEF_DDNS_MIN} 分钟）
    17. 开启 IPV6 支持（需要本机支持 IPV6）
    ————————————
    18. 修改安全密钥（默认 ${DEFAULT_SECURITY_KEY}十分不安全，建议定期更换）
    19. 低流量端口清理页面（安装/更新）
    20. 远程对账（清理残留服务 / 重下发全部转发规则）
    ————————————
    0.  退出脚本
    ————————————
    ${Font_color_suffix}"
    read -r -e -p " 请输入数字 [1-20]: " num && echo
    case "$num" in
        1)
            install
            ;;
        2)
            update
            ;;
        3)
            uninstall
            ;;
        4)
            start
            ;;
        5)
            stop
            ;;
        6)
            restart
            ;;
        7)
            backend_logs
            ;;
        8)
            frontend_logs
            ;;
        9)
            all_logs
            ;;
        10)
            export_logs
            ;;
        11)
            backup
            ;;
        12)
            restore
            ;;
        13)
            add_superu
            ;;
        14)
            change_port
            ;;
        15)
            set_traffic_interval
            ;;
        16)
            set_ddns_interval
            ;;
        17)
            enable_ipv6
            ;;
        18)
            generate_and_replace_security_key
            ;;
        19)
            setup_audit
            ;;
        20)
            clean_stale_services
            ;;
        0)
            exit 0
            ;;
        *)
            echo -e "${Error} 请输入正确数字 [1-20]"
            ;;
    esac
}

welcome_aurora
