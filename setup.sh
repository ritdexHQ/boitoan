#!/bin/bash
# =============================================================================
# Setup Script - Cài đặt lần đầu trên VPS mới
# VPS: 103.200.20.162
# Chạy script này MỘT LẦN khi cài đặt VPS mới
# Sau đó dùng deploy.sh cho các lần cập nhật tiếp theo
# =============================================================================

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

log()    { echo -e "${GREEN}[✓]${NC} $1"; }
warn()   { echo -e "${YELLOW}[!]${NC} $1"; }
error()  { echo -e "${RED}[✗]${NC} $1"; exit 1; }
info()   { echo -e "${BLUE}[→]${NC} $1"; }
header() { echo -e "\n${CYAN}══════════════════════════════════════${NC}"; echo -e "${CYAN}  $1${NC}"; echo -e "${CYAN}══════════════════════════════════════${NC}"; }

if [ "$EUID" -ne 0 ]; then
    error "Vui lòng chạy với quyền root (sudo ./setup.sh)"
fi

# ─── Nhập cấu hình ────────────────────────────────────────────────────────────
header "SETUP VPS - Huyền Cơ Bát Tự"

echo ""
read -rp "  OpenRouter API Key (bắt buộc): " OPENROUTER_KEY
if [ -z "$OPENROUTER_KEY" ]; then
    error "OpenRouter API Key không được để trống"
fi

read -rp "  Domain (bỏ trống nếu dùng IP 103.200.20.162): " SITE_DOMAIN
SITE_DOMAIN=${SITE_DOMAIN:-"103.200.20.162"}

read -rp "  AI Model [deepseek/deepseek-chat]: " AI_MODEL
AI_MODEL=${AI_MODEL:-"deepseek/deepseek-chat"}

echo ""
info "Cấu hình:"
echo "  Domain: $SITE_DOMAIN"
echo "  Model:  $AI_MODEL"
echo ""
read -rp "  Tiếp tục? (y/N): " CONFIRM
[[ "$CONFIRM" =~ ^[Yy]$ ]] || { info "Đã hủy."; exit 0; }

# ─── 1. Cập nhật hệ thống ─────────────────────────────────────────────────────
header "Bước 1: Cập nhật hệ thống"

apt-get update -qq
apt-get upgrade -y -qq
apt-get install -y -qq curl git unzip nginx ufw
log "Hệ thống đã được cập nhật"

# ─── 2. Cài Node.js 20 ────────────────────────────────────────────────────────
header "Bước 2: Cài Node.js 20 LTS"

if command -v node &>/dev/null && [ "$(node -v | sed 's/v//' | cut -d. -f1)" -ge 18 ]; then
    log "Node.js $(node -v) đã được cài"
else
    info "Đang cài Node.js 20..."
    curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
    apt-get install -y nodejs
    log "Node.js $(node -v) đã được cài"
fi

# ─── 3. Cài PM2 ───────────────────────────────────────────────────────────────
header "Bước 3: Cài PM2"

npm install -g pm2
pm2 startup systemd -u root --hp /root
systemctl enable pm2-root 2>/dev/null || true
log "PM2 $(pm2 -v) đã được cài và kích hoạt tự khởi động"

# ─── 4. Cấu hình Firewall ─────────────────────────────────────────────────────
header "Bước 4: Cấu hình Firewall (UFW)"

ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp    comment 'SSH'
ufw allow 80/tcp    comment 'HTTP'
ufw allow 443/tcp   comment 'HTTPS'
ufw --force enable
log "Firewall đã được cấu hình (22, 80, 443)"
ufw status

# ─── 5. Clone repository ──────────────────────────────────────────────────────
header "Bước 5: Clone repository"

APP_DIR="/var/www/boitoan"

if [ -d "$APP_DIR" ]; then
    warn "Thư mục $APP_DIR đã tồn tại. Đang backup..."
    mv "$APP_DIR" "${APP_DIR}_backup_$(date +%Y%m%d_%H%M%S)"
fi

git clone -b main https://github.com/ritdexhq/boitoan.git "$APP_DIR"
log "Clone thành công: $APP_DIR"

# ─── 6. Tạo file .env ─────────────────────────────────────────────────────────
header "Bước 6: Cấu hình .env"

cat > "$APP_DIR/backendjs/.env" <<ENV
# Server Configuration
PORT=8888
NODE_ENV=production

# OpenRouter AI Configuration
OPENROUTER_API_KEY=${OPENROUTER_KEY}
OPENROUTER_MODEL=${AI_MODEL}
ENV

log ".env đã được tạo"

# ─── 7. Tạo thư mục cần thiết ─────────────────────────────────────────────────
mkdir -p "$APP_DIR/logs"
mkdir -p "$APP_DIR/backendjs/data"
mkdir -p "/var/backups/boitoan"

# ─── 8. Cài dependencies & Build frontend ─────────────────────────────────────
header "Bước 8: Cài dependencies & Build frontend"

cd "$APP_DIR"
npm install --production=false
log "Dependencies đã được cài"

npm run build
log "Frontend đã được build"

# ─── 9. Cấu hình Nginx ────────────────────────────────────────────────────────
header "Bước 9: Cấu hình Nginx"

cat > /etc/nginx/sites-available/boitoan <<NGINX
server {
    listen 80;
    server_name ${SITE_DOMAIN} www.${SITE_DOMAIN};

    root ${APP_DIR}/frontend/dist;
    index index.html;

    # Gzip
    gzip on;
    gzip_types text/plain text/css application/json application/javascript text/xml application/xml image/svg+xml;
    gzip_min_length 1000;

    # Security headers
    add_header X-Frame-Options "SAMEORIGIN";
    add_header X-Content-Type-Options "nosniff";
    add_header X-XSS-Protection "1; mode=block";

    # API proxy
    location /api/ {
        proxy_pass http://127.0.0.1:8888;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_cache_bypass \$http_upgrade;
        proxy_read_timeout 120s;
    }

    # Static files
    location ~* \.(js|css|png|jpg|jpeg|gif|ico|svg|woff|woff2|ttf|eot)$ {
        expires 1y;
        add_header Cache-Control "public, immutable";
        try_files \$uri =404;
    }

    # React SPA
    location / {
        try_files \$uri \$uri/ /index.html;
    }

    server_tokens off;
}
NGINX

ln -sf /etc/nginx/sites-available/boitoan /etc/nginx/sites-enabled/boitoan
rm -f /etc/nginx/sites-enabled/default

nginx -t && log "Nginx config hợp lệ" || error "Nginx config lỗi"
systemctl enable nginx
systemctl start nginx
log "Nginx đã khởi động"

# ─── 10. Khởi động backend ────────────────────────────────────────────────────
header "Bước 10: Khởi động backend"

cd "$APP_DIR/backendjs"
pm2 start server.js \
    --name "boitoan-api" \
    --cwd "$APP_DIR/backendjs" \
    --max-memory-restart 400M \
    --restart-delay 3000 \
    --log "$APP_DIR/logs/api.log" \
    --error "$APP_DIR/logs/api-error.log" \
    --time

pm2 save
log "Backend đã khởi động và lưu cấu hình PM2"

# ─── 11. Thiết lập cron backup database ───────────────────────────────────────
header "Bước 11: Cron backup database tự động"

CRON_CMD="0 3 * * * cp /var/www/boitoan/backendjs/data/bazi_consultant.db /var/backups/boitoan/bazi_\$(date +\\%Y\\%m\\%d).db && ls -t /var/backups/boitoan/*.db | tail -n +8 | xargs rm -f 2>/dev/null"
(crontab -l 2>/dev/null | grep -v "bazi_consultant"; echo "$CRON_CMD") | crontab -
log "Cron backup lúc 3:00 AM hàng ngày (giữ 7 bản)"

# ─── Kiểm tra health ──────────────────────────────────────────────────────────
header "Kiểm tra health"

sleep 4
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:8888/api/docs" 2>/dev/null || echo "000")

if [ "$HTTP_CODE" = "200" ]; then
    log "Backend API OK (HTTP $HTTP_CODE)"
else
    warn "Backend chưa phản hồi (HTTP $HTTP_CODE)"
    warn "Xem logs: pm2 logs boitoan-api"
fi

# ─── Tóm tắt ──────────────────────────────────────────────────────────────────
header "SETUP HOÀN TẤT"

echo ""
echo -e "  ${GREEN}Website:${NC}   http://${SITE_DOMAIN}"
echo -e "  ${GREEN}API:${NC}       http://${SITE_DOMAIN}/api/docs"
echo -e "  ${GREEN}App dir:${NC}   $APP_DIR"
echo -e "  ${GREEN}Logs:${NC}      pm2 logs boitoan-api"
echo ""
echo -e "  ${YELLOW}Lần deploy tiếp theo:${NC}"
echo -e "  cd $APP_DIR && git pull && bash deploy.sh"
echo ""

pm2 status
