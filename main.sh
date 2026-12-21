#!/bin/bash
set -o pipefail

# Warna dan format
Green="\e[92;1m"
RED="\033[1;31m"
YELLOW="\033[33m"
BLUE="\033[36m"
FONT="\033[0m"
GREENBG="\033[42;37m"
REDBG="\033[41;37m"
OK="${Green}--->${FONT}"
ERROR="${RED}[ERROR]${FONT}"
GRAY="\e[1;30m"
NC="\e[0m"
red="\e[1;31m"
green="\e[0;32m"

# 1. Validasi root, arsitektur, OS, dan virtualisasi sebelum apt
if [[ "${EUID}" -ne 0 ]]; then
    echo -e "${ERROR} Skrip ini harus dijalankan sebagai root"
    exit 1
fi

ARCH="$(uname -m)"
if [[ "$ARCH" != "x86_64" ]]; then
    echo -e "${ERROR} Arsitektur tidak didukung: ${YELLOW}${ARCH}${NC}"
    exit 1
fi

if [[ ! -r /etc/os-release ]]; then
    echo -e "${ERROR} File /etc/os-release tidak ditemukan"
    exit 1
fi
# shellcheck disable=SC1091
source /etc/os-release
OS_ID="${ID,,}"
OS_Name="${PRETTY_NAME:-$ID}"

if [[ "$OS_ID" != "ubuntu" && "$OS_ID" != "debian" ]]; then
    echo -e "${ERROR} OS tidak didukung: ${YELLOW}${OS_Name}${NC}"
    exit 1
fi

if command -v systemd-detect-virt >/dev/null 2>&1 && [[ "$(systemd-detect-virt)" == "openvz" ]]; then
    echo -e "${ERROR} OpenVZ tidak didukung"
    exit 1
fi

# 2. Update lebih dulu sebelum upgrade, lalu perbaiki typo curls -> curl
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get upgrade -y
apt-get install -y curl wget wondershaper jq

TIME="$(date '+%d %b %Y')"
TIMES="10"
# Token Telegram dipindah ke environment variable agar tidak bocor di repo publik
CHATID="${TG_CHATID:-}"
KEY="${TG_BOT_TOKEN:-}"
URL="https://api.telegram.org/bot${KEY}/sendMessage"

# Ambil IP publik satu kali saja
MYIP="$(curl -fsS --max-time 10 https://ipv4.icanhazip.com \
    || curl -fsS --max-time 10 https://ipinfo.io/ip \
    || wget -qO- --timeout=10 https://ipinfo.io/ip \
    || true)"
MYIP="${MYIP//[[:space:]]/}"

if [[ -z "$MYIP" ]]; then
    echo -e "${ERROR} Alamat IP publik tidak terdeteksi"
    exit 1
fi
export IP="$MYIP"
export ipsaya="$MYIP"

clear
echo -e "${YELLOW}----------------------------------------------------------${NC}"
echo -e "\033[96;1m               AUTOSCRIPT SFVpn STORE            \033[0m"
echo -e "${YELLOW}----------------------------------------------------------${NC}"
echo ""
echo -e "${OK} Arsitektur didukung: ${green}${ARCH}${NC}"
echo -e "${OK} OS didukung: ${green}${OS_Name}${NC}"
echo -e "${OK} IP Address: ${green}${MYIP}${NC}"
echo ""
read -rp "$(echo -e "Press ${GRAY}[ ${NC}${green}Enter${NC} ${GRAY}]${NC} For Starting Installation") "
clear

# 3. Cek izin IP dalam satu request dan pencocokan IP presisi
PERM_URL="https://raw.githubusercontent.com/traderabal2/permission/main/ip"
MYIP_ESC="${MYIP//./\\.}"
perm_line="$(curl -fsSL --max-time 15 "$PERM_URL" \
    | grep -E "(^|[[:space:]])${MYIP_ESC}([[:space:]]|$)" \
    | head -n1 || true)"

if [[ -z "$perm_line" ]]; then
    echo -e "${ERROR} IP ${MYIP} tidak terdaftar pada daftar izin"
    exit 1
fi

username="$(awk '{print $2}' <<< "$perm_line")"
expx="$(awk '{print $3}' <<< "$perm_line")"
Exp1="$(awk '{print $4}' <<< "$perm_line")"
valid_date="${Exp1:-$expx}"

echo "$username" > /usr/bin/user
echo "$expx" > /usr/bin/e

if [[ -f /usr/bin/ver ]]; then
    oid="$(cat /usr/bin/ver)"
else
    oid=""
fi

today="$(date +'%Y-%m-%d')"
DATE="$today"
Info="(${green}Active${NC})"
Error="(${RED}Expired${NC})"

today_ts="$(date -d "$today" +%s)"
if [[ -n "$valid_date" ]] && valid_ts="$(date -d "$valid_date" +%s 2>/dev/null)"; then
    certificate="$(((valid_ts - today_ts) / 86400))"
    if (( today_ts < valid_ts )); then
        sts="${Info}"
    else
        sts="${Error}"
        echo -e "${ERROR} Masa aktif skrip berakhir pada ${valid_date}"
        exit 1
    fi
else
    sts="${Error}"
    echo -e "${ERROR} Format tanggal kedaluwarsa tidak valid: ${valid_date:-kosong}"
    exit 1
fi

datediff() {
    local d1 d2
    d1="$(date -d "$1" +%s 2>/dev/null)" || return 1
    d2="$(date -d "$2" +%s 2>/dev/null)" || return 1
    echo -e "${NC}Expiry In   : $(((d1 - d2) / 86400)) Days"
}

REPO="https://raw.githubusercontent.com/traderabal2/potato/main/"
start="$(date +%s)"

secs_to_human() {
    echo "Installation time : $(($1 / 3600)) hours $((($1 / 60) % 60)) minutes $(($1 % 60)) seconds"
}

print_ok() {
    echo -e "${OK} ${BLUE}$1${FONT}"
}

print_install() {
    echo -e "${green} =============================== ${FONT}"
    echo -e "${YELLOW} # $1 ${FONT}"
    echo -e "${green} =============================== ${FONT}"
    sleep 1
}

print_error() {
    echo -e "${ERROR} ${REDBG} $1 ${FONT}"
}

print_success() {
    local rc=$?
    if [[ $rc -eq 0 ]]; then
        echo -e "${green} =============================== ${FONT}"
        echo -e "${Green} # $1 berhasil dipasang${FONT}"
        echo -e "${green} =============================== ${FONT}"
        sleep 2
    else
        print_error "$1 gagal dipasang"
        return "$rc"
    fi
}

is_root() {
    if [[ "$UID" -eq 0 ]]; then
        print_ok "Root user memulai proses instalasi"
    else
        print_error "Silakan jalankan skrip sebagai user root"
        exit 1
    fi
}

print_install "Membuat direktori xray"
mkdir -p /etc/xray /var/log/xray /var/lib/kyt
echo "$MYIP" > /etc/xray/ipvps
touch /etc/xray/domain /var/log/xray/access.log /var/log/xray/error.log
chown -R www-data:www-data /var/log/xray
chmod 750 /var/log/xray

# 4. Perbaikan parsing RAM
mem_used=0
mem_total=0
while IFS=":" read -r a b; do
    val="${b%kB}"
    val="${val//[[:space:]]/}"
    [[ -z "$val" ]] && continue
    case "$a" in
        "MemTotal")
            mem_total="$val"
            ((mem_used += val))
            ;;
        "Shmem")
            ((mem_used += val))
            ;;
        "MemFree" | "Buffers" | "Cached" | "SReclaimable")
            ((mem_used -= val))
            ;;
    esac
done < /proc/meminfo
Ram_Usage="$((mem_used / 1024))"
Ram_Total="$((mem_total / 1024))"

export tanggal="$(date +'%d-%m-%Y - %X')"
export OS_Name
export Kernel="$(uname -r)"
export Arch="$ARCH"

# 5. Gunakan repo HAProxy bawaan OS agar kompatibel di Ubuntu/Debian modern
first_setup() {
    timedatectl set-timezone Asia/Jakarta
    echo iptables-persistent iptables-persistent/autosave_v4 boolean true | debconf-set-selections
    echo iptables-persistent iptables-persistent/autosave_v6 boolean true | debconf-set-selections

    print_install "Menyiapkan HAProxy dan dependensi"
    apt-get update -y
    apt-get install -y --no-install-recommends software-properties-common haproxy
    print_success "HAProxy dan dependensi"
}

nginx_install() {
    print_install "Setup nginx untuk ${OS_Name}"
    apt-get install -y nginx
    print_success "Nginx"
}

# 6. Hapus paket usang/duplikat dan tidak menghapus firewall ufw/firewalld
base_package() {
    clear
    print_install "Menginstall paket yang dibutuhkan"
    apt-get update -y
    apt-get upgrade -y
    apt-get dist-upgrade -y

    apt-get install -y --no-install-recommends \
        zip unzip p7zip-full pwgen openssl netcat-openbsd socat cron bash-completion \
        figlet chrony sudo debconf-utils software-properties-common speedtest-cli \
        vnstat libnss3-dev libnspr4-dev pkg-config libpam0g-dev libcap-ng-dev \
        libcap-ng-utils libselinux1-dev libcurl4-openssl-dev flex bison make \
        libnss3-tools libevent-dev bc rsyslog dos2unix zlib1g-dev libssl-dev \
        libsqlite3-dev sed dirmngr libxml-parser-perl build-essential gcc g++ \
        python3 python3-pip htop lsof tar wget curl ruby libc6 util-linux \
        msmtp-mta ca-certificates bsd-mailx iptables iptables-persistent \
        netfilter-persistent net-tools gnupg lsb-release shc cmake git screen \
        xz-utils apt-transport-https dnsutils jq openvpn easy-rsa

    systemctl enable --now chrony
    chronyc sourcestats -v || true
    chronyc tracking -v || true

    apt-get clean
    apt-get autoremove -y
    apt-get remove --purge -y exim4 || true
    print_success "Paket yang dibutuhkan"
}

pasang_domain() {
    clear
    echo -e "    ----------------------------------"
    echo -e "   |\e[1;32mPlease Select a Domain Type Below \e[0m|"
    echo -e "    ----------------------------------"
    echo -e "     \e[1;32m1)\e[0m Your Domain"
    echo -e "     \e[1;32m2)\e[0m Random Domain"
    echo -e "   ------------------------------------"
    read -rp "   Please select numbers 1-2 or Enter for Random : " host
    echo ""

    mkdir -p /var/lib/kyt /etc/xray
    if [[ "$host" == "1" ]]; then
        clear
        echo -e "   \e[1;36m_______________________________${NC}"
        echo -e "   \e[1;32m      CHANGES DOMAIN ${NC}"
        echo -e "   \e[1;36m_______________________________${NC}"
        echo ""
        read -rp "   INPUT YOUR DOMAIN : " host1
        host1="${host1//[[:space:]]/}"
        if [[ -z "$host1" ]]; then
            print_error "Domain tidak boleh kosong"
            exit 1
        fi
        echo "IP=${MYIP}" > /var/lib/kyt/ipvps.conf
        echo "$host1" > /etc/xray/domain
        echo "$host1" > /root/domain
        export domain="$host1"
    else
        print_install "Menyiapkan random domain"
        wget -qO /root/cf.sh "${REPO}Fls/cf.sh" || {
            print_error "Gagal mengunduh cf.sh"
            exit 1
        }
        chmod +x /root/cf.sh
        /root/cf.sh
        rm -f /root/cf.sh
        if [[ -f /root/domain ]]; then
            export domain="$(cat /root/domain)"
        elif [[ -f /etc/xray/domain ]]; then
            export domain="$(cat /etc/xray/domain)"
        fi
        clear
    fi
}

restart_system() {
    # Hanya kirim notifikasi jika TG_CHATID dan TG_BOT_TOKEN disediakan
    if [[ -z "$CHATID" || -z "$KEY" ]]; then
        return 0
    fi

    local usrsc expsc timezone domain_now text reply_markup
    usrsc="${username:-unknown}"
    expsc="${expx:-unknown}"
    domain_now="${domain:-$(cat /root/domain 2>/dev/null || cat /etc/xray/domain 2>/dev/null || echo '-')}"
    timezone="$(date '+%H:%M:%S')"

    text="────────────────────
<b>🟢 NOTIFICATIONS INSTALL 🟢</b>
────────────────────
<code>ID     : ${usrsc}</code>
<code>Domain : ${domain_now}</code>
<code>Date   : ${TIME}</code>
<code>Time   : ${timezone}</code>
<code>Ip vps : ${ipsaya}</code>
<code>Exp Sc : ${expsc}</code>
────────────────────
<i>Automatic Notification</i>"
    reply_markup='{"inline_keyboard":[[{"text":"ᴏʀᴅᴇʀ","url":"https://t.me/SFvpn"},{"text":"Contact","url":"https://wa.me/62816384682"}]]}'

    curl -fsS --max-time "$TIMES" \
        -d "chat_id=${CHATID}" \
        -d "disable_web_page_preview=1" \
        -d "parse_mode=html" \
        --data-urlencode "text=${text}" \
        --data-urlencode "reply_markup=${reply_markup}" \
        "$URL" >/dev/null || print_error "Notifikasi Telegram gagal dikirim"
}

pasang_ssl() {
    clear
    print_install "Memasang SSL pada domain"
    rm -f /etc/xray/xray.key /etc/xray/xray.crt

    domain="$(cat /root/domain 2>/dev/null || cat /etc/xray/domain 2>/dev/null || true)"
    if [[ -z "$domain" ]]; then
        print_error "Domain belum diset di /root/domain"
        exit 1
    fi

    systemctl stop nginx 2>/dev/null || true
    local port80_pids
    port80_pids="$(lsof -t -i:80 2>/dev/null || true)"
    if [[ -n "$port80_pids" ]]; then
        kill $port80_pids 2>/dev/null || true
        sleep 1
    fi

    rm -rf /root/.acme.sh
    mkdir -p /root/.acme.sh
    curl -fsSL https://raw.githubusercontent.com/acmesh-official/acme.sh/master/acme.sh \
        -o /root/.acme.sh/acme.sh
    chmod +x /root/.acme.sh/acme.sh

    /root/.acme.sh/acme.sh --upgrade --auto-upgrade
    /root/.acme.sh/acme.sh --set-default-ca --server letsencrypt
    /root/.acme.sh/acme.sh --issue -d "$domain" --standalone -k ec-256
    /root/.acme.sh/acme.sh --installcert -d "$domain" \
        --fullchainpath /etc/xray/xray.crt \
        --keypath /etc/xray/xray.key \
        --ecc

    # Perketat permission private key agar tidak 777
    chown root:www-data /etc/xray/xray.key /etc/xray/xray.crt
    chmod 640 /etc/xray/xray.key
    chmod 644 /etc/xray/xray.crt
    print_success "SSL Certificate"
}

make_folder_xray() {
    rm -f /etc/vmess/.vmess.db /etc/vless/.vless.db /etc/trojan/.trojan.db \
          /etc/shadowsocks/.shadowsocks.db /etc/ssh/.ssh.db /etc/bot/.bot.db \
          /etc/noobz/.noobz.db

    mkdir -p /etc/bot /etc/xray /etc/vmess /etc/vless /etc/trojan \
             /etc/shadowsocks /etc/ssh /etc/noobz /usr/bin/xray /var/log/xray \
             /var/www/html \
             /etc/kyt/files/vmess/ip /etc/kyt/files/vless/ip \
             /etc/kyt/files/trojan/ip /etc/kyt/files/ssh/ip \
             /etc/files/vmess /etc/files/vless /etc/files/trojan /etc/files/ssh

    chown -R www-data:www-data /var/log/xray
    chmod 750 /var/log/xray
    touch /etc/xray/domain /var/log/xray/access.log /var/log/xray/error.log /etc/bot/.bot.db

    local db
    for db in /etc/vmess/.vmess.db /etc/vless/.vless.db /etc/trojan/.trojan.db \
              /etc/shadowsocks/.shadowsocks.db /etc/ssh/.ssh.db /etc/noobz/.noobz.db; do
        echo "& plughin Account" > "$db"
    done
}

install_xray() {
    clear
    print_install "Menginstall Xray-core versi terbaru"
    local domainSock_dir="/run/xray"
    mkdir -p "$domainSock_dir"
    chown www-data:www-data "$domainSock_dir"

    local latest_version
    latest_version="$(curl -fsSL https://api.github.com/repos/XTLS/Xray-core/releases/latest \
        | jq -r '.tag_name // empty' | sed 's/^v//' || true)"

    if [[ -n "$latest_version" ]]; then
        bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" \
            @ install -u www-data --version "$latest_version"
    else
        bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" \
            @ install -u www-data
    fi

    wget -qO /etc/xray/config.json "${REPO}Cfg/config.json" \
        || print_error "Gagal mengunduh config.json"
    wget -qO /etc/systemd/system/runn.service "${REPO}Fls/runn.service" \
        || print_error "Gagal mengunduh runn.service"

    # Bagian lanjutan main.sh setelah baris ini terpotong saat pengambilan file
}
