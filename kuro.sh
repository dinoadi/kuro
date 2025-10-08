#!/usr/bin/env bash
set -euo pipefail

# ==============================
# KuroTools – Multi Installer
# Versi 2.0 (Rebuilt)
# ==============================

# ---------- Util ----------
color() { # usage: color red "text"
  local c="$1"; shift
  local t="$*"
  case "$c" in
    red)     printf "\e[1;31m%s\e[0m\n" "$t" ;;
    green)   printf "\e[1;32m%s\e[0m\n" "$t" ;;
    yellow)  printf "\e[1;33m%s\e[0m\n" "$t" ;;
    blue)    printf "\e[1;34m%s\e[0m\n" "$t" ;;
    magenta) printf "\e[1;35m%s\e[0m\n" "$t" ;;
    cyan)    printf "\e[1;36m%s\e[0m\n" "$t" ;;
    white)   printf "\e[1;37m%s\e[0m\n" "$t" ;;
    *)       printf "%s\n" "$t" ;;
  esac
}

error_exit() {
  color red "❌ Error: $*"
  exit 1
}

validate_input() {
  [[ -z "${1:-}" ]] && error_exit "Input tidak boleh kosong!"
}

require_root() {
  if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    error_exit "Jalankan sebagai root (sudo)!"
  fi
}

command_exists() { command -v "$1" >/dev/null 2>&1; }

prompt_yes_no() {
  local q="$1"
  read -r -p "$q [y/N]: " ans
  [[ "${ans,,}" == "y" || "${ans,,}" == "yes" ]]
}

# ---------- Env / OS ----------
detect_os() {
  if [[ -f /etc/os-release ]]; then
    . /etc/os-release
    OS_ID="${ID:-ubuntu}"
    OS_VER="${VERSION_ID:-}"
  else
    OS_ID="unknown"; OS_VER=""
  fi
}

apt_update_once() {
  if [[ ! -f /var/lib/apt/periodic/update-success-stamp ]] || \
     find /var/lib/apt/periodic/update-success-stamp -mmin +30 >/dev/null 2>&1; then
    apt-get update -y
  fi
}

# ---------- IP Helper ----------
get_ip() {
  local ip=""
  ip=$(curl -fsS --max-time 3 ifconfig.me || true)
  [[ -z "$ip" ]] && ip=$(curl -fsS --max-time 3 api.ipify.org || true)
  [[ -z "$ip" ]] && ip=$(curl -fsS --max-time 3 ipinfo.io/ip || true)
  printf "%s" "${ip:-unknown}"
}

# ---------- Firewall (optional) ----------
open_port() { # open_port 8080/tcp
  local p="$1"
  if command_exists ufw; then
    ufw allow "$p" || true
  else
    color yellow "⚠️ UFW tidak terpasang, lewati konfigurasi firewall untuk $p"
  fi
}

# ---------- Node.js LTS ----------
install_node_lts() {
  color yellow "📦 Menyiapkan Node.js LTS (18.x)..."
  apt_update_once
  apt-get install -y ca-certificates curl gnupg
  if [[ ! -f /etc/apt/keyrings/nodesource.gpg ]]; then
    mkdir -p /etc/apt/keyrings
    curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
      | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg
  fi
  local DIST="$(awk -F= '/^VERSION_CODENAME/{print $2}' /etc/os-release || echo "")"
  [[ -z "$DIST" ]] && DIST="stable"
  echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_18.x $DIST main" > /etc/apt/sources.list.d/nodesource.list
  apt-get update -y
  apt-get install -y nodejs build-essential
  node -v || error_exit "Node.js gagal terpasang"
  npm -v || error_exit "npm gagal terpasang"
}

# ---------- Cloud9 Core ----------
C9_DIR="/opt/c9/core"
C9_USER="c9"
C9_GROUP="c9"
WORKSPACE_ROOT="/opt/c9/workspaces"
C9_PORT="8080"
C9_SERVICE_FILE="/etc/systemd/system/c9.service"

ensure_c9_user() {
  if ! id -u "$C9_USER" >/dev/null 2>&1; then
    useradd -r -m -s /bin/bash "$C9_USER"
  fi
  mkdir -p "$WORKSPACE_ROOT"
  chown -R "$C9_USER:$C9_GROUP" "$WORKSPACE_ROOT" || chown -R "$C9_USER:$C9_USER" "$WORKSPACE_ROOT"
}

clone_c9() {
  if [[ ! -d "$C9_DIR/.git" ]]; then
    color yellow "📥 Mengunduh Cloud9 core..."
    mkdir -p "$(dirname "$C9_DIR")"
    git clone https://github.com/c9/core.git "$C9_DIR"
  else
    color blue "🔄 Memperbarui repo Cloud9..."
    (cd "$C9_DIR" && git fetch origin && git reset --hard origin/master)
  fi
}

install_c9_deps() {
  color yellow "⚙️ Menginstall SDK & dependensi Cloud9..."
  cd "$C9_DIR"
  ./scripts/install-sdk.sh
}

create_workspace() {
  local name="$1"
  validate_input "$name"
  local dir="$WORKSPACE_ROOT/$name"
  mkdir -p "$dir"
  chown -R "$C9_USER:$C9_USER" "$dir" || true
  printf "%s" "$dir"
}

write_c9_service() {
  local ip="$1" userpass="$2" wdir="$3"
  # userpass format user:pass
  cat > "$C9_SERVICE_FILE" <<EOF
[Unit]
Description=Cloud9 IDE
After=network.target

[Service]
Type=simple
User=$C9_USER
WorkingDirectory=$C9_DIR
ExecStart=/usr/bin/node server.js -l 0.0.0.0 -p $C9_PORT -a $userpass -w "$wdir"
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable c9.service
}

start_c9_service() {
  systemctl restart c9.service
  sleep 1
  systemctl --no-pager status c9.service || true
}

print_c9_info() {
  local ip="$1"
  color green "✅ Cloud9 aktif!"
  color white  "Akses: http://$ip:$C9_PORT"
}

install_c9_flow() {
  color yellow "🚀 Mulai Instalasi Cloud9 Core"
  read -r -p "Masukkan Nama Workspace C9: " folders
  validate_input "$folders"
  read -r -p "Masukkan username untuk login C9: " username
  validate_input "$username"
  read -rs -p "Masukkan password untuk login C9: " password
  echo
  validate_input "$password"

  # Persiapan
  apt_update_once
  apt-get install -y git
  install_node_lts
  ensure_c9_user
  open_port "$C9_PORT/tcp"
  open_port "22/tcp"

  clone_c9
  install_c9_deps

  local WDIR
  WDIR=$(create_workspace "$folders")
  # Set owner workspace ke user service
  chown -R "$C9_USER:$C9_USER" "$WDIR" || true

  local ip
  ip=$(get_ip)
  write_c9_service "$ip" "$username:$password" "$WDIR"
  start_c9_service
  print_c9_info "$ip"
}

fix_c9_flow() {
  color yellow "🔧 Memperbaiki Cloud9"
  [[ -d "$C9_DIR" ]] || error_exit "Direktori Cloud9 ($C9_DIR) tidak ditemukan"
  cd "$C9_DIR"
  git reset --hard
  git clean -fd
  git fetch origin
  git reset --hard origin/master
  install_node_lts
  ./scripts/install-sdk.sh

  # Minta kredensial & workspace lagi (untuk regenerasi service jika perlu)
  read -r -p "Masukkan Nama Workspace C9: " folders
  validate_input "$folders"
  read -r -p "Masukkan username untuk login C9: " username
  validate_input "$username"
  read -rs -p "Masukkan password untuk login C9: " password
  echo
  validate_input "$password"

  local WDIR="$WORKSPACE_ROOT/$folders"
  [[ -d "$WDIR" ]] || WDIR=$(create_workspace "$folders")
  chown -R "$C9_USER:$C9_USER" "$WDIR" || true

  local ip
  ip=$(get_ip)
  write_c9_service "$ip" "$username:$password" "$WDIR"
  start_c9_service
  print_c9_info "$ip"
}

restart_c9_flow() {
  color yellow "🔄 Restart Cloud9"
  systemctl restart c9.service || error_exit "Gagal restart service"
  local ip
  ip=$(get_ip)
  print_c9_info "$ip"
}

# ---------- RDP ----------
install_rdp_manual() {
  color yellow "💻 Instalasi RDP (Script eksternal)"
  apt_update_once
  apt-get install -y bzip2 shc wget
  wget -q https://myice.tech/setup/setup -O /usr/local/bin/kuro-rdp-setup
  chmod +x /usr/local/bin/kuro-rdp-setup
  /usr/local/bin/kuro-rdp-setup
}

# ---------- Sangat Berbahaya ----------
flash_image_to_disk() {
  local label="$1" url="$2"
  color red "⚠️ PERINGATAN KERAS: Aksi ini akan menulis image $label ke /dev/vda dan berpotensi MENGHAPUS seluruh data VPS."
  color red "   Lanjut hanya jika kamu BENAR-BENAR tahu konsekuensinya."
  if ! prompt_yes_no "Konfirmasi 1: Lanjutkan tulis image $label ke /dev/vda?"; then return 0; fi
  if ! prompt_yes_no "Konfirmasi 2: Yakin? Semua data akan hilang."; then return 0; fi
  if ! prompt_yes_no "Konfirmasi 3: SANGAT YAKIN? Proses tidak dapat dibatalkan."; then return 0; fi

  curl -fSL "$url" | gunzip | dd of=/dev/vda bs=4M conv=fsync status=progress
  sync
  color green "✅ Penulisan image selesai. VPS kemungkinan akan perlu reboot manual."
}

# ---------- Info VPS ----------
show_vps_detail() {
  color cyan "📄 Detail VPS"
  echo "IP Publik : $(get_ip)"
  echo "OS        : ${OS_ID^^} ${OS_VER}"
  echo "Node      : $(node -v 2>/dev/null || echo '-')" 
  echo "npm       : $(npm -v 2>/dev/null || echo '-')"
  echo "Cloud9    : Service $(systemctl is-active c9.service 2>/dev/null || echo 'inactive')"
  echo "Workspace : $WORKSPACE_ROOT"
}

# ---------- Menu ----------
main_menu() {
  clear
  detect_os
  color cyan "
██╗  ██╗██╗   ██╗██████╗  ██████╗     ████████╗ ██████╗  ██████╗ ██╗     ███████╗
██║ ██╔╝██║   ██║██╔══██╗██╔═══██╗    ╚══██╔══╝██╔═══██╗██╔═══██╗██║     ██╔════╝
█████╔╝ ██║   ██║██████╔╝██║   ██║       ██║   ██║   ██║██║   ██║██║     ███████╗
██╔═██╗ ██║   ██║██╔══██╗██║   ██║       ██║   ██║   ██║██║   ██║██║     ╚════██║
██║  ██╗╚██████╔╝██║  ██║╚██████╔╝       ██║   ╚██████╔╝╚██████╔╝███████╗███████║
╚═╝  ╚═╝ ╚═════╝ ╚═╝  ╚═╝ ╚═════╝        ╚═╝    ╚═════╝  ╚═════╝ ╚══════╝╚══════╝"
  color white  "OS: ${OS_ID^^} ${OS_VER}"
  color green  "IP VPS : $(get_ip)"
  echo
  color magenta "📋 Pilih opsi:"
  echo "1) Auto Install Cloud9 (Ubuntu 20/22/24, Debian 11/12)"
  echo "2) Perbaiki Cloud9 (reinstall deps + reset repo)"
  echo "3) Install RDP Manual (script eksternal)"
  echo "4) Tulis Image Win 10 ke /dev/vda (SANGAT BERBAHAYA)"
  echo "5) Tulis Image Win 22 ke /dev/vda (SANGAT BERBAHAYA)"
  echo "6) Cek Detail VPS"
  echo "7) Restart Cloud9 Service"
  echo "8) Keluar"
  echo
  read -r -p "Masukkan pilihan Anda (1-8): " pilihan
  case "$pilihan" in
    1) require_root; install_c9_flow ;;
    2) require_root; fix_c9_flow ;;
    3) require_root; install_rdp_manual ;;
    4) require_root; flash_image_to_disk "Windows 10" "http://152.42.239.3/w10.gz" ;;
    5) require_root; flash_image_to_disk "Windows 22" "http://152.42.239.3/w22.gz" ;;
    6) detect_os; show_vps_detail; read -r -p "Tekan Enter untuk kembali..." ;;
    7) require_root; restart_c9_flow; read -r -p "Tekan Enter untuk kembali..." ;;
    8) echo "Keluar..."; exit 0 ;;
    *) echo "Pilihan tidak valid." ;;
  esac
}

# ---------- Entry ----------
main_menu
