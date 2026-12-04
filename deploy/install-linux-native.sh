#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Instalador Nativo (SEM Docker) - Editor Profissional (OpenChatCut PT-BR)
# Remove Docker (preservando dados existentes), instala Node.js 24, systemd e Nginx + SSL
#
# Painel HTTPS   : https://paineljose.duckdns.org
# Redirect ativo : http://152.67.44.54 | http://152.67.44.54:8080 | http://paineljose.duckdns.org -> https://paineljose.duckdns.org
# ==============================================================================

REPO_URL="${REPO_URL:-https://github.com/josepradosoares/editor-profissional.git}"
INSTALL_DIR="${INSTALL_DIR:-/opt/editor-profissional}"
DATA_DIR="${DATA_DIR:-/var/lib/editor-profissional}"
APP_USER="${APP_USER:-editor}"
DOMAIN="${DOMAIN:-paineljose.duckdns.org}"
SERVER_IP="${SERVER_IP:-152.67.44.54}"
ALT_HTTP_PORT="${ALT_HTTP_PORT:-8080}"
APP_PORT="${APP_PORT:-5199}"
CERTBOT_EMAIL="${CERTBOT_EMAIL:-}"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Execute como root (ex.: sudo bash $0)"
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive

echo "==> [1/7] Preservando dados existentes (se houver Docker rodando) e removendo Docker..."
mkdir -p "${DATA_DIR}"

if command -v docker >/dev/null 2>&1; then
  # Copia dados do volume Docker antes de remover, se existir
  DOCKER_VOL_DATA="/var/lib/docker/volumes/openchatcut_openchatcut-data/_data"
  if [[ -d "${DOCKER_VOL_DATA}" ]] && [[ -n "$(ls -A "${DOCKER_VOL_DATA}" 2>/dev/null || true)" ]]; then
    echo "    Copiando projetos e configuracoes do volume Docker para ${DATA_DIR}..."
    cp -a "${DOCKER_VOL_DATA}/." "${DATA_DIR}/"
  fi

  if [[ -f "${INSTALL_DIR}/docker-compose.yml" ]]; then
    (cd "${INSTALL_DIR}" && docker compose down >/dev/null 2>&1) || true
  fi

  systemctl stop docker docker.socket containerd >/dev/null 2>&1 || true
  apt-get purge -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-compose-v2 docker.io docker-compose >/dev/null 2>&1 || true
  apt-get autoremove -y --purge >/dev/null 2>&1 || true
  rm -rf /var/lib/docker /var/lib/containerd /etc/docker
fi

echo "==> [2/7] Instalando dependencias de sistema e bibliotecas do Chromium/Remotion..."
apt-get update -y
apt-get install -y --no-install-recommends \
  ca-certificates curl git gnupg lsb-release nginx certbot python3-certbot-nginx \
  fonts-liberation fonts-noto-cjk fonts-noto-color-emoji

# Instala libs graficas do Chromium tratando nomes padrao e sufixo t64 (Ubuntu 24+/26+)
CHROMIUM_LIBS=(
  libasound2 libatk-bridge2.0-0 libatk1.0-0 libcairo2 libcups2 libdbus-1-3
  libdrm2 libgbm1 libgomp1 libnss3 libpango-1.0-0 libxcomposite1 libxdamage1
  libxfixes3 libxkbcommon0 libxrandr2
)
for pkg in "${CHROMIUM_LIBS[@]}"; do
  apt-get install -y --no-install-recommends "${pkg}" >/dev/null 2>&1 \
    || apt-get install -y --no-install-recommends "${pkg}t64" >/dev/null 2>&1 \
    || echo "    Aviso: pacote opcional ${pkg} nao encontrado neste Ubuntu, seguindo..."
done

echo "==> [3/7] Instalando Node.js 24 LTS..."
NEED_NODE=1
if command -v node >/dev/null 2>&1; then
  NODE_MAJOR="$(node -v | sed -E 's/^v([0-9]+).*/\1/')"
  if [[ "${NODE_MAJOR}" == "24" ]]; then
    NEED_NODE=0
    echo "    Node.js $(node -v) ja instalado."
  fi
fi

if [[ "${NEED_NODE}" == "1" ]]; then
  curl -fsSL https://deb.nodesource.com/setup_24.x | bash -
  apt-get install -y nodejs
  echo "    Node.js $(node -v) instalado."
fi

echo "==> [4/7] Baixando/atualizando o projeto em ${INSTALL_DIR}..."
if ! id -u "${APP_USER}" >/dev/null 2>&1; then
  useradd --system --create-home --shell /bin/bash "${APP_USER}"
fi

if [[ -d "${INSTALL_DIR}/.git" ]]; then
  git -C "${INSTALL_DIR}" fetch origin
  git -C "${INSTALL_DIR}" checkout main
  git -C "${INSTALL_DIR}" reset --hard origin/main
else
  rm -rf "${INSTALL_DIR}"
  git clone "${REPO_URL}" "${INSTALL_DIR}"
fi

if [[ ! -f "${INSTALL_DIR}/.env.local" && -f "${INSTALL_DIR}/.env.example" ]]; then
  cp "${INSTALL_DIR}/.env.example" "${INSTALL_DIR}/.env.local"
fi

chown -R "${APP_USER}:${APP_USER}" "${INSTALL_DIR}" "${DATA_DIR}"

echo "==> [5/7] Instalando dependencias npm, modelos e Chromium do Remotion..."
su - "${APP_USER}" -c "cd '${INSTALL_DIR}' && ONNXRUNTIME_NODE_INSTALL=skip npm ci --no-audit --no-fund"
su - "${APP_USER}" -c "cd '${INSTALL_DIR}' && npm run sync:mediapipe && npm run sync:whisper-cli && npm run verify:server-tool-catalog"
su - "${APP_USER}" -c "cd '${INSTALL_DIR}' && node --input-type=module -e \"const { ensureBrowser } = await import('@remotion/renderer'); await ensureBrowser({ chromeMode: 'headless-shell', logLevel: 'info' });\"" || echo "    Aviso: Chromium do Remotion sera baixado na primeira exportacao."

echo "==> [6/7] Criando servico systemd (editor-profissional)..."
cat >/etc/systemd/system/editor-profissional.service <<EOF
[Unit]
Description=Editor Profissional (OpenChatCut PT-BR)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${APP_USER}
Group=${APP_USER}
WorkingDirectory=${INSTALL_DIR}
Environment=NODE_ENV=development
Environment=NODE_OPTIONS=--max-old-space-size=640
Environment=BROWSER=none
Environment=OPENCHATCUT_DATA_DIR=${DATA_DIR}
Environment=OPENCHATCUT_SETTINGS_FILE=${DATA_DIR}/settings.env
EnvironmentFile=-${INSTALL_DIR}/.env.local
ExecStart=/usr/bin/node ${INSTALL_DIR}/node_modules/vite/bin/vite.js --config config/vite.config.ts --host 127.0.0.1 --port ${APP_PORT} --strictPort
Restart=always
RestartSec=5
OOMScoreAdjust=-500
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now editor-profissional

echo "==> [7/7] Configurando Nginx + SSL para ${DOMAIN}..."
rm -f /etc/nginx/sites-enabled/default
CERT_DIR="/etc/letsencrypt/live/${DOMAIN}"

if [[ ! -d "${CERT_DIR}" ]]; then
  cat >/etc/nginx/sites-available/editor-profissional.conf <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN} ${SERVER_IP};

    location /.well-known/acme-challenge/ {
        root /var/www/html;
    }

    location / {
        return 301 https://${DOMAIN}\$request_uri;
    }
}
EOF
  ln -sf /etc/nginx/sites-available/editor-profissional.conf /etc/nginx/sites-enabled/editor-profissional.conf
  nginx -t
  systemctl enable --now nginx
  systemctl reload nginx

  if [[ -n "${CERTBOT_EMAIL}" ]]; then
    certbot certonly --webroot -w /var/www/html -d "${DOMAIN}" \
      --non-interactive --agree-tos -m "${CERTBOT_EMAIL}"
  else
    certbot certonly --webroot -w /var/www/html -d "${DOMAIN}" \
      --non-interactive --agree-tos --register-unsafely-without-email
  fi
fi

cat >/etc/nginx/sites-available/editor-profissional.conf <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN} ${SERVER_IP} _;
    return 301 https://${DOMAIN}\$request_uri;
}

server {
    listen ${ALT_HTTP_PORT};
    listen [::]:${ALT_HTTP_PORT};
    server_name ${DOMAIN} ${SERVER_IP} _;
    return 301 https://${DOMAIN}\$request_uri;
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name ${DOMAIN};

    ssl_certificate     ${CERT_DIR}/fullchain.pem;
    ssl_certificate_key ${CERT_DIR}/privkey.pem;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 1d;

    client_max_body_size 0;

    location / {
        proxy_pass http://127.0.0.1:${APP_PORT};
        proxy_http_version 1.1;

        proxy_set_header Host localhost:${APP_PORT};
        proxy_set_header Origin http://localhost:${APP_PORT};
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;

        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_buffering off;

        proxy_connect_timeout 60s;
        proxy_send_timeout    3600s;
        proxy_read_timeout    3600s;
    }
}
EOF

ln -sf /etc/nginx/sites-available/editor-profissional.conf /etc/nginx/sites-enabled/editor-profissional.conf
nginx -t
systemctl enable --now nginx
systemctl reload nginx
systemctl enable --now certbot.timer >/dev/null 2>&1 || true

if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 22/tcp >/dev/null || true
  ufw allow 80/tcp >/dev/null || true
  ufw allow 443/tcp >/dev/null || true
  ufw allow "${ALT_HTTP_PORT}/tcp" >/dev/null || true
fi

echo ""
echo "======================================================================"
echo " Instalacao nativa concluida (Docker removido)!"
echo " Painel HTTPS   : https://${DOMAIN}"
echo " Redirect ativo : http://${SERVER_IP} | http://${SERVER_IP}:${ALT_HTTP_PORT} | http://${DOMAIN} -> https://${DOMAIN}"
echo " Servico        : systemctl status editor-profissional"
echo " Logs em tempo  : journalctl -u editor-profissional -f"
echo "======================================================================"
