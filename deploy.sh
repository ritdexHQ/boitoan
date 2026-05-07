#!/bin/bash
# =============================================================================
# Deploy Script - Huyền Cơ Bát Tự (BaZi Platform)
# VPS: 103.200.20.162
# Chạy script này trên VPS để deploy hoặc update ứng dụng
# =============================================================================

set -e

# ─── Màu sắc terminal ─────────────────────────────────────────────────────────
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

# ─── Cấu hình ─────────────────────────────────────────────────────────────────
APP_DIR="/var/www/boitoan"
REPO_URL="https://github.com/ritdexhq/boitoan.git"
BRANCH="main"
APP_NAME="boitoan-api"
BACKEND_PORT=8888
NODE_MIN_VERSION=18

# ─── Kiểm tra quyền root ──────────────────────────────────────────────────────
if [ "$EUID" -ne 0 ]; then
    error "Vui lòng chạy script với quyền root (sudo ./deploy.sh)"
fi

header "DEPLOY - Huyền Cơ Bát Tự"
echo -e "  Thư mục: ${APP_DIR}"
echo -e "  Branch:  ${BRANCH}"
echo -e "  Port:    ${BACKEND_PORT}"

# ─── 1. Kiểm tra Node.js ──────────────────────────────────────────────────────
header "Bước 1: Kiểm tra Node.js"

if ! command -v node &>/dev/null; then
    warn "Node.js chưa được cài. Đang cài đặt Node.js ${NODE_MIN_VERSION}..."
    curl -fsSL https://deb.nodesource.com/setup_${NODE_MIN_VERSION}.x | bash -
    apt-get install -y nodejs
fi

NODE_VERSION=$(node -v | sed 's/v//' | cut -d. -f1)
if [ "$NODE_VERSION" -lt "$NODE_MIN_VERSION" ]; then
    error "Yêu cầu Node.js >= ${NODE_MIN_VERSION}. Phiên bản hiện tại: $(node -v)"
fi
log "Node.js $(node -v) - OK"
log "npm $(npm -v) - OK"

# ─── 2. Kiểm tra PM2 ──────────────────────────────────────────────────────────
header "Bước 2: Kiểm tra PM2"

if ! command -v pm2 &>/dev/null; then
    info "Đang cài PM2..."
    npm install -g pm2
fi
log "PM2 $(pm2 -v) - OK"

# ─── 3. Lấy source code ───────────────────────────────────────────────────────
header "Bước 3: Cập nhật source code"

if [ -d "$APP_DIR/.git" ]; then
    info "Repository đã tồn tại. Đang pull code mới..."
    cd "$APP_DIR"
    git fetch origin
    git checkout "$BRANCH"
    git pull origin "$BRANCH"
    log "Pull code thành công (branch: $BRANCH)"
else
    info "Đang clone repository..."
    mkdir -p "$(dirname "$APP_DIR")"
    git clone -b "$BRANCH" "$REPO_URL" "$APP_DIR"
    cd "$APP_DIR"
    log "Clone thành công"
fi

cd "$APP_DIR"
CURRENT_COMMIT=$(git rev-parse --short HEAD)
log "Commit hiện tại: $CURRENT_COMMIT"

# ─── 4. Cấu hình .env backend ─────────────────────────────────────────────────
header "Bước 4: Cấu hình môi trường"

ENV_FILE="$APP_DIR/backendjs/.env"

if [ ! -f "$ENV_FILE" ]; then
    warn ".env chưa tồn tại. Đang tạo từ .env.example..."
    cp "$APP_DIR/backendjs/.env.example" "$ENV_FILE"

    # Cấu hình mặc định production
    sed -i 's/NODE_ENV=development/NODE_ENV=production/' "$ENV_FILE"
    sed -i "s/PORT=8888/PORT=${BACKEND_PORT}/" "$ENV_FILE"

    warn "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    warn "QUAN TRỌNG: Hãy cấu hình OPENROUTER_API_KEY"
    warn "Chạy: nano $ENV_FILE"
    warn "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
else
    log ".env đã tồn tại - giữ nguyên cấu hình"
    # Đảm bảo NODE_ENV=production
    if ! grep -q "NODE_ENV=production" "$ENV_FILE"; then
        sed -i 's/NODE_ENV=.*/NODE_ENV=production/' "$ENV_FILE"
        log "Đã cập nhật NODE_ENV=production"
    fi
fi

# ─── 5. Cài đặt dependencies ──────────────────────────────────────────────────
header "Bước 5: Cài đặt dependencies"

cd "$APP_DIR"
info "Đang cài dependencies (root + workspaces)..."
npm install --production=false
log "Cài đặt dependencies thành công"

# ─── 6. Build frontend ────────────────────────────────────────────────────────
header "Bước 6: Build frontend"

cd "$APP_DIR"
info "Đang build React frontend..."
npm run build
log "Build frontend thành công → frontend/dist/"

# ─── 7. Cấu hình Nginx ────────────────────────────────────────────────────────
header "Bước 7: Cấu hình Nginx"

if ! command -v nginx &>/dev/null; then
    info "Đang cài Nginx..."
    apt-get update -qq
    apt-get install -y nginx
fi

NGINX_CONF="/etc/nginx/sites-available/boitoan"
NGINX_ENABLED="/etc/nginx/sites-enabled/boitoan"

# Lấy domain (dùng IP nếu không có domain)
DOMAIN=${SITE_DOMAIN:-"103.200.20.162"}

info "Cấu hình Nginx cho domain/IP: $DOMAIN"

cat > "$NGINX_CONF" <<NGINX
server {
    listen 80;
    server_name ${DOMAIN} www.${DOMAIN};

    root ${APP_DIR}/frontend/dist;
    index index.html;

    # Gzip compression
    gzip on;
    gzip_types text/plain text/css application/json application/javascript text/xml application/xml image/svg+xml;
    gzip_min_length 1000;

    # Security headers
    add_header X-Frame-Options "SAMEORIGIN";
    add_header X-Content-Type-Options "nosniff";
    add_header X-XSS-Protection "1; mode=block";

    # API - proxy đến backend Node.js
    location /api/ {
        proxy_pass http://127.0.0.1:${BACKEND_PORT};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_cache_bypass \$http_upgrade;
        proxy_read_timeout 120s;
        proxy_connect_timeout 10s;
    }

    # Static files với cache
    location ~* \.(js|css|png|jpg|jpeg|gif|ico|svg|woff|woff2|ttf|eot)$ {
        expires 1y;
        add_header Cache-Control "public, immutable";
        try_files \$uri =404;
    }

    # React SPA - fallback về index.html
    location / {
        try_files \$uri \$uri/ /index.html;
    }

    # Ẩn thông tin Nginx
    server_tokens off;
}
NGINX

# Kích hoạt site
ln -sf "$NGINX_CONF" "$NGINX_ENABLED"

# Xóa default site nếu có
if [ -f "/etc/nginx/sites-enabled/default" ]; then
    rm -f "/etc/nginx/sites-enabled/default"
    log "Đã xóa nginx default site"
fi

# Kiểm tra cấu hình nginx
nginx -t && log "Nginx config hợp lệ" || error "Nginx config lỗi"

# Reload nginx
systemctl reload nginx
log "Nginx đã được reload"

# ─── 8. Backup database ───────────────────────────────────────────────────────
header "Bước 8: Backup database"

DB_FILE="$APP_DIR/backendjs/data/bazi_consultant.db"
BACKUP_DIR="/var/backups/boitoan"

if [ -f "$DB_FILE" ]; then
    mkdir -p "$BACKUP_DIR"
    BACKUP_NAME="bazi_consultant_$(date +%Y%m%d_%H%M%S).db"
    cp "$DB_FILE" "$BACKUP_DIR/$BACKUP_NAME"
    log "Database đã được backup: $BACKUP_DIR/$BACKUP_NAME"

    # Giữ tối đa 10 bản backup
    ls -t "$BACKUP_DIR"/*.db 2>/dev/null | tail -n +11 | xargs rm -f 2>/dev/null || true
    log "Đã dọn dẹp backup cũ (giữ 10 bản gần nhất)"
else
    info "Database chưa tồn tại (sẽ được tạo khi backend khởi động)"
fi

# ─── 9. Khởi động / Restart backend với PM2 ───────────────────────────────────
header "Bước 9: Khởi động backend"

cd "$APP_DIR/backendjs"

if pm2 describe "$APP_NAME" &>/dev/null; then
    info "Đang restart $APP_NAME..."
    pm2 reload "$APP_NAME" --update-env
    log "Backend đã được restart"
else
    info "Đang khởi động $APP_NAME lần đầu..."
    pm2 start server.js \
        --name "$APP_NAME" \
        --cwd "$APP_DIR/backendjs" \
        --max-memory-restart 400M \
        --restart-delay 3000 \
        --exp-backoff-restart-delay 100 \
        --log "$APP_DIR/logs/api.log" \
        --error "$APP_DIR/logs/api-error.log" \
        --time
    log "Backend đã được khởi động"
fi

# Lưu cấu hình PM2 để tự khởi động sau reboot
pm2 save
log "PM2 config đã được lưu"

# Kích hoạt PM2 tự khởi động cùng hệ thống
pm2 startup systemd -u root --hp /root 2>/dev/null || true

# ─── 10. Tạo thư mục logs ─────────────────────────────────────────────────────
mkdir -p "$APP_DIR/logs"

# ─── Kiểm tra health ──────────────────────────────────────────────────────────
header "Kiểm tra health"

sleep 3
info "Kiểm tra backend API..."

MAX_RETRIES=5
for i in $(seq 1 $MAX_RETRIES); do
    HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:${BACKEND_PORT}/api/docs" 2>/dev/null || echo "000")
    if [ "$HTTP_CODE" = "200" ]; then
        log "Backend API đang chạy - HTTP $HTTP_CODE"
        break
    else
        if [ "$i" -eq "$MAX_RETRIES" ]; then
            warn "Backend chưa phản hồi (HTTP $HTTP_CODE). Kiểm tra logs: pm2 logs $APP_NAME"
        else
            info "Chờ backend khởi động... ($i/$MAX_RETRIES)"
            sleep 3
        fi
    fi
done

# ─── Tóm tắt deploy ───────────────────────────────────────────────────────────
header "DEPLOY HOÀN TẤT"

echo -e ""
echo -e "  ${GREEN}Commit:${NC}   $CURRENT_COMMIT"
echo -e "  ${GREEN}App dir:${NC}  $APP_DIR"
echo -e "  ${GREEN}Backend:${NC}  http://127.0.0.1:${BACKEND_PORT}"
echo -e "  ${GREEN}Website:${NC}  http://${DOMAIN}"
echo -e ""
echo -e "  ${CYAN}Lệnh hữu ích:${NC}"
echo -e "  pm2 status              - Xem trạng thái"
echo -e "  pm2 logs ${APP_NAME}    - Xem logs"
echo -e "  pm2 restart ${APP_NAME} - Restart backend"
echo -e "  nginx -t                - Kiểm tra nginx config"
echo -e ""

pm2 status
