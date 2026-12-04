#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Instalador do Editor Profissional (OpenChatCut PT-BR) em Servidor Linux
# Ubuntu / Debian
#
# Painel HTTPS   : https://paineljose.duckdns.org
# Redirect ativo : http://152.67.44.54 | http://152.67.44.54:8080 | http://paineljose.duckdns.org -> https://paineljose.duckdns.org
# ==============================================================================

REPO_URL="${REPO_URL:-https://github.com/josepradosoares/editor-profissional.git}"
INSTALL_DIR="${INSTALL_DIR:-/opt/editor-profissional}"
DOMAIN="${DOMAIN:-paineljose.duckdns.org}"
SERVER_IP="${SERVER_IP:-152.67.44.54}"
ALT_HTTP_PORT="${ALT_HTTP_PORT:-8080}"
APP_PORT="${APP_PORT:-5199}"
CERTBOT_EMAIL="${CERTBOT_EMAIL:-}"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Execute como root (ex.: sudo bash $0)"
  exit 1
fi

echo "==> [1/6] Atualizando pacotes e instalando dependencias base..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y --no-install-recommends \
  ca-certificates curl git gnupg lsb-release nginx certbot python3-certbot-nginx

if ! command -v docker >/dev/null 2>&1; then
  echo "==> [2/6] Instalando Docker e Docker Compose..."
  curl -fsSL https://get.docker.com | sh
  systemctl enable --now docker
else
  echo "==> [2/6] Docker ja instalado."
fi

if ! docker compose version >/dev/null 2>&1; then
  echo "==> [2/6] Instalando Docker Compose v2..."
  if ! apt-get install -y docker-compose-v2 >/dev/null 2>&1; then
    ARCH="$(uname -m)"
    mkdir -p /usr/local/lib/docker/cli-plugins
    curl -fsSL "https://github.com/docker/compose/releases/latest/download/docker-compose-linux-${ARCH}" \
      -o /usr/local/lib/docker/cli-plugins/docker-compose
    chmod +x /usr/local/lib/docker/cli-plugins/docker-compose
  fi
fi

# Garante ip_forward e DNS funcional dentro dos containers
sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || true
mkdir -p /etc/docker
if [[ ! -f /etc/docker/daemon.json ]]; then
  cat >/etc/docker/daemon.json <<'JSON'
{
  "dns": ["8.8.8.8", "1.1.1.1"]
}
JSON
  systemctl restart docker
fi

echo "==> [3/6] Baixando/atualizando o projeto em ${INSTALL_DIR}..."
if [[ -d "${INSTALL_DIR}/.git" ]]; then
  git -C "${INSTALL_DIR}" fetch origin
  git -C "${INSTALL_DIR}" checkout main
  git -C "${INSTALL_DIR}" pull --ff-only origin main
else
  rm -rf "${INSTALL_DIR}"
  git clone "${REPO_URL}" "${INSTALL_DIR}"
fi

cd "${INSTALL_DIR}"
if [[ ! -f .env.local && -f .env.example ]]; then
  cp .env.example .env.local
fi

echo "==> [4/6] Subindo o container Docker (porta interna 127.0.0.1:${APP_PORT})..."
export OPENCHATCUT_HOST_PORT="${APP_PORT}"
docker compose up -d --build

echo "==> [5/6] Configurando Nginx + SSL (Let's Encrypt) para ${DOMAIN}..."
rm -f /etc/nginx/sites-enabled/default

# Configuracao temporaria HTTP para validacao ACME do Certbot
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

CERT_DIR="/etc/letsencrypt/live/${DOMAIN}"
if [[ ! -d "${CERT_DIR}" ]]; then
  if [[ -n "${CERTBOT_EMAIL}" ]]; then
    certbot certonly --webroot -w /var/www/html -d "${DOMAIN}" \
      --non-interactive --agree-tos -m "${CERTBOT_EMAIL}"
  else
    certbot certonly --webroot -w /var/www/html -d "${DOMAIN}" \
      --non-interactive --agree-tos --register-unsafely-without-email
  fi
fi

# Configuracao final com HTTPS + Redirects de IP, porta 8080 e dominio HTTP
cat >/etc/nginx/sites-available/editor-profissional.conf <<EOF
# Redirect HTTP (porta 80) do IP e do dominio para HTTPS
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN} ${SERVER_IP} _;
    return 301 https://${DOMAIN}\$request_uri;
}

# Redirect HTTP (porta ${ALT_HTTP_PORT}) do IP e do dominio para HTTPS
server {
    listen ${ALT_HTTP_PORT};
    listen [::]:${ALT_HTTP_PORT};
    server_name ${DOMAIN} ${SERVER_IP} _;
    return 301 https://${DOMAIN}\$request_uri;
}

# Painel HTTPS principal
server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name ${DOMAIN};

    ssl_certificate     ${CERT_DIR}/fullchain.pem;
    ssl_certificate_key ${CERT_DIR}/privkey.pem;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 1d;

    # Permite upload de videos grandes (50+ min) sem erro 413
    client_max_body_size 0;

    location / {
        proxy_pass http://127.0.0.1:${APP_PORT};
        proxy_http_version 1.1;

        # O servidor valida Host/Origin locais no loopback
        proxy_set_header Host localhost:${APP_PORT};
        proxy_set_header Origin http://localhost:${APP_PORT};
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;

        # WebSocket / SSE (streaming do agente e HMR/status)
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_buffering off;

        proxy_connect_timeout 60s;
        proxy_send_timeout    3600s;
        proxy_read_timeout    3600s;
    }
}
EOF

nginx -t
systemctl reload nginx

# Garante renovacao automatica do SSL
systemctl enable --now certbot.timer >/dev/null 2>&1 || true

echo "==> [6/6] Verificando firewall (UFW, se ativo)..."
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 22/tcp >/dev/null || true
  ufw allow 80/tcp >/dev/null || true
  ufw allow 443/tcp >/dev/null || true
  ufw allow "${ALT_HTTP_PORT}/tcp" >/dev/null || true
fi

echo ""
echo "======================================================================"
echo " Instalacao concluida!"
echo " Painel HTTPS   : https://${DOMAIN}"
echo " Redirect ativo : http://${SERVER_IP} | http://${SERVER_IP}:${ALT_HTTP_PORT} | http://${DOMAIN} -> https://${DOMAIN}"
echo " Diretorio      : ${INSTALL_DIR}"
echo " Logs do app    : cd ${INSTALL_DIR} && docker compose logs -f"
echo "======================================================================"
