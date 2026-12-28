#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════════
# BƯỚC 2/2 — CÀI TRCF ERP TRÊN MÁY MỚI, CHẠY THẲNG BACKEND GO (không qua NestJS)
#
#   cd ~ && curl -fsSL https://raw.githubusercontent.com/nguyentrucanhtuan/fnberp_deploy/main/install/erp-go.sh \
#     | GHCR_TOKEN=<token-nhà-cung-cấp-cấp> bash
#
# Cần Docker trước (BƯỚC 1 — install/docker.sh). CHỈ dành cho máy CHƯA có dữ liệu:
#   · quán đang chạy NestJS          → install/deploy-go.sh (chuyển sang Go, có sao lưu)
#   · quán đã chạy Go, lên bản mới   → install/deploy-go.sh --go-tag sha-<mới>
#
# Script tự làm: đăng nhập kho ảnh → sinh .env → kéo ảnh → tạo bảng (migrate up) → quyền + nhóm mẫu (seed-shop) → tài khoản
# quản trị + kho/PTTT/quầy ban đầu (init-shop) → vai database → bật hệ thống → in địa chỉ + tài khoản.
# Đứt giữa chừng: chạy lại đúng lệnh, bước nào cũng chạy lại được.
#
# Tuỳ chọn (đặt sau `bash -s --`):
#   --domain erp.quan.vn      domain thật + tự cấp HTTPS (DNS phải trỏ về máy trước)
#   --admin-email a@b.vn      email quản trị (mặc định admin@trcf.vn)
#   --admin-password 'xxx'    mật khẩu quản trị, 8–72 ký tự (mặc định theo quy ước nhà cung cấp)
#   --http-port 8080          đổi cổng HTTP nếu 80 đã bị chiếm   (--https-port tương tự)
#   --dir /duong/dan          thư mục cài (mặc định ~/fnberp)
#   --go-tag / --app-tag      ảnh backend Go / giao diện, dạng sha-xxxxxxx (mặc định: DEFAULT_*_TAG dưới đây)
#   --ghcr-token / --ghcr-user  kho ảnh (nên dùng biến GHCR_TOKEN hơn là cờ)
# ═══════════════════════════════════════════════════════════════════════════
set -euo pipefail

RAW_BASE="${TRCF_RAW_BASE:-https://raw.githubusercontent.com/nguyentrucanhtuan/fnberp_deploy/main}"
INSTALL_DIR="${TRCF_DIR:-$HOME/fnberp}"
GO_COMPOSE="docker-compose.go.yml"
# Đổi hai dòng này mỗi khi có bản mới đã chạy ổn ở một quán. Ảnh Go phải có /init-shop.
DEFAULT_GO_TAG="sha-49d23cf"
DEFAULT_APP_TAG="sha-d795931"
DOMAIN=""
ADMIN_EMAIL="admin@trcf.vn"
ADMIN_PASSWORD='1234567890@'
HTTP_PORT="80"
HTTPS_PORT="443"
GO_TAG=""
APP_TAG=""
GHCR_TOKEN="${GHCR_TOKEN:-}"
GHCR_USER="${GHCR_USER:-nguyentrucanhtuan}"

while [ $# -gt 0 ]; do
  case "$1" in
    --ghcr-token)     GHCR_TOKEN="${2:-}"; shift 2 ;;
    --ghcr-user)      GHCR_USER="${2:-}"; shift 2 ;;
    --domain)         DOMAIN="${2:-}"; shift 2 ;;
    --dir)            INSTALL_DIR="${2:-}"; shift 2 ;;
    --admin-email)    ADMIN_EMAIL="${2:-}"; shift 2 ;;
    --admin-password) ADMIN_PASSWORD="${2:-}"; shift 2 ;;
    --http-port)      HTTP_PORT="${2:-}"; shift 2 ;;
    --https-port)     HTTPS_PORT="${2:-}"; shift 2 ;;
    --go-tag)         GO_TAG="${2:-}"; shift 2 ;;
    --app-tag)        APP_TAG="${2:-}"; shift 2 ;;
    *) printf 'Tham số lạ: %s\n' "$1" >&2; exit 1 ;;
  esac
done
[ "${#ADMIN_PASSWORD}" -ge 8 ] || { echo "Mật khẩu quản trị phải từ 8 ký tự." >&2; exit 1; }
# .env do docker compose đọc: nháy đơn giữ nguyên văn mọi ký tự ($, #, khoảng trắng) trừ chính nháy đơn.
case "$ADMIN_PASSWORD$ADMIN_EMAIL" in *"'"*) echo "Email/mật khẩu quản trị không được chứa dấu nháy đơn." >&2; exit 1 ;; esac

# ── Tiện ích in ────────────────────────────────────────────────────────────
step() { printf '\n\033[1;36m▶ %s\033[0m\n' "$*"; }
ok()   { printf '  \033[1;32m✓\033[0m %s\n' "$*"; }
info() { printf '  \033[0;90m%s\033[0m\n' "$*"; }
warn() { printf '  \033[1;33m!\033[0m %s\n' "$*"; }
die()  { printf '\n\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

# ── 0. Kiểm tra môi trường ─────────────────────────────────────────────────
step "Kiểm tra máy chủ"

[ -r /etc/os-release ] || die "Không đọc được /etc/os-release — script chỉ hỗ trợ Ubuntu/Debian."
# shellcheck disable=SC1091
. /etc/os-release
case "${ID:-}${ID_LIKE:-}" in
  *ubuntu*|*debian*) : ;;
  *) die "Chỉ hỗ trợ Ubuntu/Debian (máy này: ${PRETTY_NAME:-không rõ}). Với distro khác: cài Docker thủ công rồi chạy docker compose theo README." ;;
esac
ok "Hệ điều hành: ${PRETTY_NAME:-$ID}"

case "$(uname -m)" in
  x86_64|amd64) ok "Chip: $(uname -m)" ;;
  *) die "Chip $(uname -m) chưa được hỗ trợ — phần mềm hiện chỉ có bản cho x86_64/amd64." ;;
esac

if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
else
  command -v sudo >/dev/null 2>&1 || die "Cần quyền root hoặc sudo để cài Docker."
  SUDO="sudo"
  # Xin quyền một lần ngay từ đầu (curl|bash không có stdin để hỏi giữa chừng).
  $SUDO -v </dev/tty 2>/dev/null || $SUDO -n true 2>/dev/null \
    || die "Cần sudo. Đăng nhập bằng tài khoản có quyền sudo."
fi

for c in curl openssl; do
  command -v "$c" >/dev/null 2>&1 || MISSING="${MISSING:-} $c"
done
if [ -n "${MISSING:-}" ]; then
  info "Cài gói còn thiếu:${MISSING}"
  $SUDO apt-get update -qq
  # shellcheck disable=SC2086
  $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $MISSING >/dev/null
fi
ok "Công cụ cơ bản sẵn sàng"

# ── 1. Kiểm tra Docker (do BƯỚC 1 cài, script này không tự cài) ────────────
step "Kiểm tra Docker"

DOCKER_MISSING_MSG="Máy chưa có Docker. Chạy BƯỚC 1 trước:

  curl -fsSL $RAW_BASE/install/docker.sh | bash

Xong rồi chạy lại lệnh này."

command -v docker >/dev/null 2>&1 || die "$DOCKER_MISSING_MSG"
docker compose version >/dev/null 2>&1 || die "$DOCKER_MISSING_MSG"

# Nhóm docker chỉ có hiệu lực ở phiên đăng nhập SAU khi được thêm → nếu phiên
# hiện tại chưa nói chuyện được với daemon thì dùng sudo cho mọi lệnh docker.
NEED_RELOGIN="no"
if docker info >/dev/null 2>&1; then
  DOCKER="docker"
else
  DOCKER="$SUDO docker"
  NEED_RELOGIN="yes"
fi
$DOCKER info >/dev/null 2>&1 \
  || die "Docker có nhưng chưa chạy được. Kiểm tra: sudo systemctl status docker"
ok "Docker sẵn sàng ($(docker --version | cut -d, -f1))"

# ── 2. Tải bộ cấu hình ─────────────────────────────────────────────────────
step "Bộ cấu hình → $INSTALL_DIR"

mkdir -p "$INSTALL_DIR"
cd "$INSTALL_DIR"
if [ -f docker-compose.yml ]; then
  die "$INSTALL_DIR đã có bản cài NestJS. Chuyển sang Go bằng install/deploy-go.sh (có sao lưu), đừng cài đè."
fi

envv() { { grep -E "^$1=" .env || true; } | tail -1 | cut -d= -f2- | sed "s/^'\\(.*\\)'\$/\\1/"; }
# Chạy qua `curl | bash` ⇒ stdin là chính nội dung script: MỌI lệnh docker phải `</dev/null`.
dc() { $DOCKER compose -f "$GO_COMPOSE" "$@" </dev/null; }

for f in "$GO_COMPOSE" Caddyfile; do
  curl -fsSL "$RAW_BASE/$f" -o "$f.new" || die "Không tải được $f từ $RAW_BASE (kiểm tra mạng)."
  mv "$f.new" "$f"
done
curl -fsSL "$RAW_BASE/install/deploy-go.sh" -o deploy-go.sh || die "Không tải được deploy-go.sh (kiểm tra mạng)."
ok "Đã tải $GO_COMPOSE, Caddyfile, deploy-go.sh (dùng khi cập nhật)"

# ── 3. Sinh .env ───────────────────────────────────────────────────────────
step "Cấu hình (.env)"

if [ -f .env ]; then
  ok "Đã có .env — GIỮ NGUYÊN mật khẩu, secret, địa chỉ và phiên bản cũ"
  for v in GO_BACKEND_IMAGE_TAG APP_IMAGE_TAG DB_PASSWORD JWT_SECRET_GO ADMIN_SEED_PASSWORD; do
    [ -n "$(envv $v)" ] || die ".env có sẵn nhưng thiếu $v — không phải do erp-go.sh sinh. Kiểm lại $INSTALL_DIR/.env."
  done
  if { [ -n "$GO_TAG" ] && [ "$GO_TAG" != "$(envv GO_BACKEND_IMAGE_TAG)" ]; } || { [ -n "$APP_TAG" ] && [ "$APP_TAG" != "$(envv APP_IMAGE_TAG)" ]; }; then
    die "Máy đã cài với phiên bản khác. Lên bản mới bằng: bash $INSTALL_DIR/deploy-go.sh --go-tag sha-<mới> --app-tag sha-<mới>"
  fi
else
  # .env mất mà volume database còn ⇒ mật khẩu mới không khớp dữ liệu cũ, và đó có thể là dữ liệu quán thật.
  if $DOCKER volume inspect "${COMPOSE_PROJECT_NAME:-trcf-erp}_pgdata" >/dev/null 2>&1; then
    die "Máy còn dữ liệu của một bản cài trước (volume ${COMPOSE_PROJECT_NAME:-trcf-erp}_pgdata) nhưng thiếu $INSTALL_DIR/.env. Dừng, KHÔNG đụng gì — tìm lại .env/thư mục cài cũ hoặc hỏi nhà cung cấp."
  fi
  GO_TAG="${GO_TAG:-$DEFAULT_GO_TAG}"; APP_TAG="${APP_TAG:-$DEFAULT_APP_TAG}"
  for t in "$GO_TAG" "$APP_TAG"; do
    case "$t" in sha-[0-9a-f]*) : ;; *) die "Tag ảnh phải dạng sha-<commit> (đang là '$t')." ;; esac
  done
  # Địa chỉ LAN để các máy khác trong cùng wifi truy cập được.
  LAN_IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}' | head -1 || true)"
  LAN_IP="${LAN_IP:-localhost}"
  if [ -n "$DOMAIN" ]; then
    SITE_ADDRESS="$DOMAIN"; PUBLIC_URL="https://$DOMAIN"
  else
    SITE_ADDRESS=":80"; PUBLIC_URL="http://$LAN_IP"
    [ "$HTTP_PORT" = "80" ] || PUBLIC_URL="http://$LAN_IP:$HTTP_PORT"
  fi
  umask 077
  cat > .env.new <<EOF
# TRCF ERP (backend Go) — sinh bởi install/erp-go.sh lúc $(date '+%F %T')
# ⚠️  File này chứa mật khẩu + khoá bí mật. KHÔNG chia sẻ, KHÔNG commit.
COMPOSE_FILE=$GO_COMPOSE

# ── Truy cập ──
SITE_ADDRESS=$SITE_ADDRESS
HTTP_PORT=$HTTP_PORT
HTTPS_PORT=$HTTPS_PORT
APP_URL=$PUBLIC_URL
# Để RỖNG = đường dẫn ảnh tương đối (mở ERP bằng địa chỉ nào cũng thấy ảnh).
UPLOADS_BASE_URL=

# ── Phiên bản ảnh (ghim sha, không có latest) ──
GO_BACKEND_IMAGE_TAG=$GO_TAG
APP_IMAGE_TAG=$APP_TAG

# ── Database (dữ liệu ở volume pgdata) ──
DB_USER=trcf
DB_NAME=trcf_erp
DB_PASSWORD=$(openssl rand -hex 24)
# Vai backend chạy hằng ngày (chỉ DML, chịu RLS) và vai bypass.
DB_APP_USER=trcf_app
DB_APP_PASSWORD=$(openssl rand -hex 24)
DB_BYPASS_PASSWORD=$(openssl rand -hex 24)

# ── Khoá bí mật (mỗi máy một giá trị) ──
JWT_SECRET_GO=$(openssl rand -hex 32)
JWT_EXPIRES_GO=7d
AUTH_SECRET=$(openssl rand -hex 32)

# ── Tài khoản quản trị đầu tiên ──
ADMIN_SEED_EMAIL='$ADMIN_EMAIL'
ADMIN_SEED_PASSWORD='$ADMIN_PASSWORD'

# ── Email ('log' = in ra log, không gửi thật) ──
MAIL_DRIVER=log
MAIL_FROM=onboarding@resend.dev
RESEND_API_KEY=

# ── Zalo Mini App (tuỳ chọn — xem ZALO-CHECKLIST.md) ──
ZALO_APP_SECRET=
ZALO_CHECKOUT_API_BASE=
ZALO_ALLOWED_IPS=
CORS_ALLOWED_ORIGINS=https://h5.zdn.vn
EOF
  mv .env.new .env
  ok "Đã sinh .env (mật khẩu + khoá ngẫu nhiên)"
fi

# ── 4. Đăng nhập kho ảnh ───────────────────────────────────────────────────
# Ảnh riêng tư → cần token quyền ĐỌC GÓI. Docker lưu lại thông tin đăng nhập nên
# những lần cập nhật sau thường không phải nhập lại.
if [ -n "$GHCR_TOKEN" ]; then
  step "Đăng nhập kho ảnh"
  printf '%s' "$GHCR_TOKEN" | $DOCKER login ghcr.io -u "$GHCR_USER" --password-stdin >/dev/null 2>&1 \
    || die "Token không hợp lệ hoặc đã bị thu hồi. Liên hệ nhà cung cấp để lấy token mới."
  ok "Đã đăng nhập"

  # Lệnh trên chạy dưới quyền root (qua sudo) → thông tin đăng nhập nằm ở
  # /root/.docker/config.json (đã đo: sudo đặt HOME=/root trên Ubuntu).
  # Sau khi khách đăng nhập lại và vào nhóm docker, họ gõ `docker compose pull`
  # bằng TÀI KHOẢN RIÊNG → phải có bản sao trong home của họ, nếu không sẽ báo
  # "denied" dù token vẫn còn hiệu lực.
  REAL_USER="${SUDO_USER:-$(id -un)}"
  REAL_HOME="$(getent passwd "$REAL_USER" 2>/dev/null | cut -d: -f6 || true)"
  ROOT_CFG="/root/.docker/config.json"
  if [ -n "$REAL_HOME" ] && [ "$REAL_HOME" != "/root" ] && $SUDO test -f "$ROOT_CFG"; then
    $SUDO mkdir -p "$REAL_HOME/.docker"
    # Giữ lại cấu hình cũ nếu máy đã từng đăng nhập kho ảnh khác.
    $SUDO test -f "$REAL_HOME/.docker/config.json" \
      && $SUDO cp "$REAL_HOME/.docker/config.json" "$REAL_HOME/.docker/config.json.bak" || true
    $SUDO cp "$ROOT_CFG" "$REAL_HOME/.docker/config.json"
    $SUDO chown -R "$REAL_USER:" "$REAL_HOME/.docker"
    $SUDO chmod 600 "$REAL_HOME/.docker/config.json"
    ok "Đã lưu cho tài khoản $REAL_USER — lần cập nhật sau không cần nhập token"
  fi
fi

# ── 5. Mở cổng tường lửa (nếu ufw đang bật) ────────────────────────────────
if command -v ufw >/dev/null 2>&1 && $SUDO ufw status 2>/dev/null | grep -q 'Status: active'; then
  step "Tường lửa (ufw)"
  $SUDO ufw allow "$(envv HTTP_PORT)/tcp" >/dev/null 2>&1 && ok "Mở cổng $(envv HTTP_PORT)/tcp"
  if [ -n "$DOMAIN" ]; then
    $SUDO ufw allow "$(envv HTTPS_PORT)/tcp" >/dev/null 2>&1 && ok "Mở cổng $(envv HTTPS_PORT)/tcp"
  fi
fi

# ── 6. Kéo ảnh ─────────────────────────────────────────────────────────────
step "Tải phần mềm"
for img in $(dc config --images | sort -u); do
  $DOCKER image inspect "$img" >/dev/null 2>&1 && continue
  if ! ERR="$($DOCKER pull -q "$img" </dev/null 2>&1 >/dev/null)"; then
    case "$ERR" in
      *denied*|*unauthorized*) die "Chưa có quyền tải $img. Chạy lại kèm GHCR_TOKEN=<token> nhà cung cấp cấp." ;;
      *) die "Không tải được $img: $ERR" ;;
    esac
  fi
done
ok "Đã tải backend Go + giao diện + postgres + caddy"

# ── 7. Dựng database ───────────────────────────────────────────────────────
step "Dựng database"
UP_ERR="$(dc up -d --wait postgres 2>&1)" || die "$UP_ERR
Không bật được postgres: cd $INSTALL_DIR && docker compose logs postgres"
DBU="$(envv DB_USER)"; DBN="$(envv DB_NAME)"
sql() { dc exec -T postgres psql -U "$DBU" -d "$DBN" -v ON_ERROR_STOP=1 -At -c "$1"; }
# Schema Go cũng có bảng `migrations` (rỗng, từ baseline) ⇒ NestJS = có bảng đó mà KHÔNG có goose_db_version.
[ "$(sql "select to_regclass('public.migrations') is not null and to_regclass('public.goose_db_version') is null")" = "f" ] \
  || die "Database này của bản NestJS. Chuyển sang Go bằng install/deploy-go.sh (có sao lưu)."

HAS_USER="f"
[ "$(sql "select to_regclass('public.users') is null")" = "t" ] || HAS_USER="$(sql "select exists(select 1 from public.users)")"
job() {  # $1 = service công cụ, $2 = việc, còn lại = đối số
  local svc="$1" what="$2" out; shift 2
  out="$(dc run -T --rm --no-deps "$svc" "$@" 2>&1)" || { printf '%s\n' "$out" >&2; die "$what hỏng — sửa xong chạy lại đúng lệnh cài."; }
  ok "$what"
}
if [ "$HAS_USER" = "t" ]; then
  ok "Đã dựng từ lần trước — bỏ qua (không đụng dữ liệu)"
else
  job go_migrate "Tạo bảng" up
  job go_seed    "Quyền + nhóm người dùng mẫu"
fi
# Ngoài nhánh trên: đứt đúng sau init-shop thì vai chưa có mà tài khoản đã có. Chạy lại vô hại (cùng mật khẩu trong .env).
job go_roles "Vai database (backend không chạy bằng vai chủ)"
[ "$HAS_USER" = "t" ] || job go_init "Tài khoản quản trị + kho, phương thức thanh toán, quầy, cấu hình"

# ── 8. Bật + chờ healthy ───────────────────────────────────────────────────
step "Bật hệ thống"
UP_ERR="$(dc up -d --remove-orphans 2>&1)" || { printf '%s\n' "$UP_ERR" | tail -15 >&2; die "Không bật được hệ thống (lỗi ngay trên). Hay gặp: cổng $(envv HTTP_PORT)/$(envv HTTPS_PORT) đã có chương trình khác dùng."; }
READY="no"
for i in $(seq 1 60); do
  PS="$(dc ps --format '{{.Service}} {{.Status}}' 2>/dev/null || true)"
  if grep -q '^backend .*(healthy)' <<<"$PS" && grep -q '^frontend_app .*(healthy)' <<<"$PS"; then READY="yes"; break; fi
  sleep 5
  [ $((i % 6)) -eq 0 ] && info "… vẫn đang khởi động ($((i * 5))s)"
done
dc ps --format '  {{.Service}}  {{.Status}}'
[ "$READY" = "yes" ] || die "Quá 5 phút chưa healthy. Xem: cd $INSTALL_DIR && docker compose logs --tail 100 backend"

# ── 9. In thông tin ────────────────────────────────────────────────────────
URL="$(envv APP_URL)"; EMAIL="$(envv ADMIN_SEED_EMAIL)"; PASS="$(envv ADMIN_SEED_PASSWORD)"
( umask 077; cat > thong-tin-dang-nhap.txt <<EOF
TRCF ERP — thông tin cài đặt ($(date '+%F %T'))

Địa chỉ     : $URL
Tài khoản   : $EMAIL
Mật khẩu    : $PASS   (mật khẩu lúc cài — đổi rồi thì dùng mật khẩu mới)
Thư mục cài : $INSTALL_DIR
Cập nhật    : bash $INSTALL_DIR/deploy-go.sh --go-tag sha-<mới> --app-tag sha-<mới>

⚠️  ĐỪNG chạy 'docker compose down -v' — cờ -v xoá sạch dữ liệu.
EOF
)
printf '\n\033[1;32m╔══════════════════════════════════════════════════════════╗\033[0m\n'
printf '\033[1;32m║           TRCF ERP đã cài đặt xong (backend Go)          ║\033[0m\n'
printf '\033[1;32m╚══════════════════════════════════════════════════════════╝\033[0m\n\n'
printf '  Mở trình duyệt   \033[1;36m%s\033[0m\n' "$URL"
printf '  Tài khoản        \033[1m%s\033[0m\n' "$EMAIL"
printf '  Mật khẩu         \033[1m%s\033[0m   ← đăng nhập xong ĐỔI NGAY\n' "$PASS"
printf '\n  Đã lưu tại       %s/thong-tin-dang-nhap.txt\n' "$INSTALL_DIR"
[ "$NEED_RELOGIN" = "no" ] || printf '\n  \033[1;33mĐăng xuất/đăng nhập lại (hoặc: newgrp docker) để dùng lệnh docker không cần sudo.\033[0m\n'
printf '\n'
