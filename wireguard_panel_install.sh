#!/bin/bash
# ╔══════════════════════════════════════════════════════════════════╗
# ║          WireGuard VPN Panel — Full Installation Script          ║
# ║  Server: YOUR_IP   Panel Port: 51821   WG Port: 51820    ║
# ╚══════════════════════════════════════════════════════════════════╝

set -e

# ─── Configuration ────────────────────────────────────────────────
SERVER_IP=""
WG_PORT="51820"
PANEL_PORT="51821"
ADMIN_USER=""
ADMIN_PASS=''
APP_DIR="/opt/wg-panel"
WG_IFACE="wg0"
WG_SUBNET="10.8.0.0/24"
WG_SERVER_IP="10.8.0.1"

# ─── Colors ───────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

log()   { echo -e "  ${GREEN}✓${NC} $1"; }
warn()  { echo -e "  ${YELLOW}⚠${NC} $1"; }
err()   { echo -e "  ${RED}✗${NC} $1"; exit 1; }
step()  { echo -e "\n  ${CYAN}▶${NC} ${BOLD}$1${NC}"; }

clear
echo -e "${CYAN}"
cat << 'BANNER'
  ██╗    ██╗██╗██████╗ ███████╗ ██████╗ ██╗   ██╗ █████╗ ██████╗ ██████╗
  ██║    ██║██║██╔══██╗██╔════╝██╔════╝ ██║   ██║██╔══██╗██╔══██╗██╔══██╗
  ██║ █╗ ██║██║██████╔╝█████╗  ██║  ███╗██║   ██║███████║██████╔╝██║  ██║
  ██║███╗██║██║██╔══██╗██╔══╝  ██║   ██║██║   ██║██╔══██║██╔══██╗██║  ██║
  ╚███╔███╔╝██║██║  ██║███████╗╚██████╔╝╚██████╔╝██║  ██║██║  ██║██████╔╝
   ╚══╝╚══╝ ╚═╝╚═╝  ╚═╝╚══════╝ ╚═════╝  ╚═════╝ ╚═╝  ╚═╝╚═╝  ╚═╝╚═════╝
BANNER
echo -e "${NC}"
echo -e "  ${BOLD}VPN Management Panel Installer${NC}"
echo -e "  ${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "  Server IP : ${YELLOW}$SERVER_IP${NC}"
echo -e "  WG Port   : ${YELLOW}$WG_PORT/udp${NC}"
echo -e "  Panel URL : ${YELLOW}http://$SERVER_IP:$PANEL_PORT${NC}"
echo -e "  ${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}\n"

# Root check
[[ $EUID -ne 0 ]] && err "Please run as root: sudo bash wireguard_panel_install.sh"

# ─── Step 1: Detect Interface ─────────────────────────────────────
step "Detecting network interface..."
IFACE=$(ip route | grep default | awk '{print $5}' | head -1)
[[ -z "$IFACE" ]] && IFACE="eth0"
log "Using interface: $IFACE"

# ─── Step 2: System Update & Dependencies ─────────────────────────
step "Installing system dependencies..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq wireguard wireguard-tools iptables curl wget ufw \
  openssl qrencode 2>/dev/null || true
log "System packages installed"

# ─── Step 3: Install Node.js 20 ───────────────────────────────────
step "Installing Node.js 20..."
if ! command -v node &>/dev/null || [[ "$(node -e 'process.exit(parseInt(process.version.slice(1)) < 18 ? 1 : 0)' && echo ok)" != "ok" ]]; then
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash - 2>/dev/null
  apt-get install -y -qq nodejs 2>/dev/null
fi
log "Node.js $(node --version) installed"

# ─── Step 4: WireGuard Keys ───────────────────────────────────────
step "Generating WireGuard server keys..."
SERVER_PRIVATE_KEY=$(wg genkey)
SERVER_PUBLIC_KEY=$(echo "$SERVER_PRIVATE_KEY" | wg pubkey)
log "Keys generated"

# ─── Step 5: WireGuard Server Config ─────────────────────────────
step "Writing WireGuard configuration..."
mkdir -p /etc/wireguard

# Save server block separately (used when rebuilding full config)
cat > /etc/wireguard/.wg0.server << EOF
[Interface]
PrivateKey = $SERVER_PRIVATE_KEY
Address = $WG_SERVER_IP/24
ListenPort = $WG_PORT
PostUp = iptables -A FORWARD -i $WG_IFACE -j ACCEPT; iptables -A FORWARD -o $WG_IFACE -j ACCEPT; iptables -t nat -A POSTROUTING -o $IFACE -j MASQUERADE
PostDown = iptables -D FORWARD -i $WG_IFACE -j ACCEPT; iptables -D FORWARD -o $WG_IFACE -j ACCEPT; iptables -t nat -D POSTROUTING -o $IFACE -j MASQUERADE
EOF

cp /etc/wireguard/.wg0.server /etc/wireguard/wg0.conf
chmod 600 /etc/wireguard/wg0.conf /etc/wireguard/.wg0.server
log "WireGuard config written"

# ─── Step 6: IP Forwarding ────────────────────────────────────────
step "Enabling IP forwarding..."
echo "net.ipv4.ip_forward=1" > /etc/sysctl.d/99-wg.conf
echo "net.ipv6.conf.all.forwarding=1" >> /etc/sysctl.d/99-wg.conf
sysctl -p /etc/sysctl.d/99-wg.conf > /dev/null 2>&1
log "IP forwarding enabled"

# ─── Step 7: Firewall ─────────────────────────────────────────────
step "Configuring UFW firewall..."
ufw allow OpenSSH > /dev/null 2>&1 || true
ufw allow $WG_PORT/udp > /dev/null 2>&1 || true
ufw allow $PANEL_PORT/tcp > /dev/null 2>&1 || true
echo "y" | ufw enable > /dev/null 2>&1 || true
log "Firewall rules applied"

# ─── Step 8: App Directory ────────────────────────────────────────
step "Creating application structure..."
mkdir -p $APP_DIR/data $APP_DIR/public/downloads
echo '{"clients":[]}' > $APP_DIR/data/clients.json
log "Directory structure ready: $APP_DIR"

# ─── Step 9: package.json ─────────────────────────────────────────
cat > $APP_DIR/package.json << 'PKGJSON'
{
  "name": "wg-panel",
  "version": "2.0.0",
  "description": "WireGuard VPN Management Panel",
  "main": "server.js",
  "scripts": { "start": "node server.js" },
  "dependencies": {
    "express": "^4.18.2",
    "express-session": "^1.17.3",
    "qrcode": "^1.5.3",
    "node-cron": "^3.0.3",
    "uuid": "^9.0.0"
  }
}
PKGJSON

# ─── Step 10: config.json (bash-expanded) ─────────────────────────
cat > $APP_DIR/config.json << EOF
{
  "serverIp": "$SERVER_IP",
  "wgPort": $WG_PORT,
  "panelPort": $PANEL_PORT,
  "adminUser": "$ADMIN_USER",
  "adminPass": "$ADMIN_PASS",
  "wgInterface": "$WG_IFACE",
  "wgSubnet": "$WG_SUBNET",
  "wgServerIp": "$WG_SERVER_IP",
  "serverPublicKey": "$SERVER_PUBLIC_KEY",
  "networkInterface": "$IFACE"
}
EOF

# ─── Step 11: server.js ───────────────────────────────────────────
step "Writing panel server..."
cat > $APP_DIR/server.js << 'SERVERJS'
'use strict';

const express      = require('express');
const session      = require('express-session');
const QRCode       = require('qrcode');
const cron         = require('node-cron');
const { v4: uuid } = require('uuid');
const { execSync } = require('child_process');
const fs           = require('fs');
const path         = require('path');

// ── Load config ───────────────────────────────────────────────────
const CFG       = JSON.parse(fs.readFileSync(path.join(__dirname, 'config.json'), 'utf8'));
const DATA_FILE = path.join(__dirname, 'data', 'clients.json');
const WG_CONF   = '/etc/wireguard/wg0.conf';
const WG_SERVER = '/etc/wireguard/.wg0.server';

// ── Helpers ───────────────────────────────────────────────────────
const loadData = () => {
  try { return JSON.parse(fs.readFileSync(DATA_FILE, 'utf8')); }
  catch { return { clients: [] }; }
};
const saveData = d => fs.writeFileSync(DATA_FILE, JSON.stringify(d, null, 2));

const fmtBytes = bytes => {
  if (!bytes || bytes === 0) return '0 B';
  const k = 1024, s = ['B','KB','MB','GB','TB'];
  const i = Math.floor(Math.log(bytes) / Math.log(k));
  return (bytes / Math.pow(k, i)).toFixed(2) + ' ' + s[i];
};

const fmtDate = iso => {
  if (!iso) return '—';
  const d = new Date(iso);
  return d.toLocaleDateString('en-GB', { day:'2-digit', month:'short', year:'numeric' });
};

const timeAgo = iso => {
  const secs = Math.floor((Date.now() - new Date(iso)) / 1000);
  if (secs < 60) return `${secs}s ago`;
  if (secs < 3600) return `${Math.floor(secs/60)}m ago`;
  if (secs < 86400) return `${Math.floor(secs/3600)}h ago`;
  return `${Math.floor(secs/86400)}d ago`;
};

const getNextIP = clients => {
  const used = clients.map(c => parseInt(c.ip.split('.').pop()));
  for (let i = 2; i <= 254; i++) if (!used.includes(i)) return `10.8.0.${i}`;
  throw new Error('IP pool exhausted');
};

// ── WireGuard ops ─────────────────────────────────────────────────
const syncWGConfig = clients => {
  let conf = fs.readFileSync(WG_SERVER, 'utf8').trim() + '\n';
  clients.forEach(c => {
    conf += `\n[Peer]\n# Name: ${c.name}\nPublicKey = ${c.publicKey}\nAllowedIPs = ${c.ip}/32\n`;
  });
  fs.writeFileSync(WG_CONF, conf, { mode: 0o600 });
};

const addPeer = client => {
  execSync(`wg set ${CFG.wgInterface} peer ${client.publicKey} allowed-ips ${client.ip}/32`);
  const data = loadData();
  syncWGConfig(data.clients);
};

const removePeer = publicKey => {
  try { execSync(`wg set ${CFG.wgInterface} peer ${publicKey} remove`); } catch {}
  const data = loadData();
  syncWGConfig(data.clients.filter(c => c.publicKey !== publicKey));
};

const getBandwidth = () => {
  try {
    const out = execSync(`wg show ${CFG.wgInterface} transfer 2>/dev/null || echo ""`).toString();
    const stats = {};
    out.split('\n').forEach(line => {
      const p = line.trim().split(/\s+/);
      if (p.length >= 3) stats[p[0]] = { rx: parseInt(p[1])||0, tx: parseInt(p[2])||0 };
    });
    return stats;
  } catch { return {}; }
};

const getHandshakes = () => {
  try {
    const out = execSync(`wg show ${CFG.wgInterface} latest-handshakes 2>/dev/null || echo ""`).toString();
    const hs = {};
    out.split('\n').forEach(line => {
      const p = line.trim().split(/\s+/);
      if (p.length >= 2) hs[p[0]] = parseInt(p[1])||0;
    });
    return hs;
  } catch { return {}; }
};

const generateClientConf = client => `[Interface]
PrivateKey = ${client.privateKey}
Address = ${client.ip}/32
DNS = 1.1.1.1, 8.8.8.8

[Peer]
PublicKey = ${CFG.serverPublicKey}
Endpoint = ${CFG.serverIp}:${CFG.wgPort}
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25`;

// ── Expiry cron ───────────────────────────────────────────────────
const purgeExpired = () => {
  const data = loadData();
  const now = Date.now();
  const before = data.clients.length;
  data.clients = data.clients.filter(c => {
    if (c.expiresAt && new Date(c.expiresAt).getTime() < now) {
      removePeer(c.publicKey);
      console.log(`[EXPIRED] Removed: ${c.name}`);
      return false;
    }
    return true;
  });
  if (data.clients.length !== before) { saveData(data); syncWGConfig(data.clients); }
};
cron.schedule('* * * * *', purgeExpired);

// ── Express app ───────────────────────────────────────────────────
const app = express();
app.use(express.json());
app.use(express.urlencoded({ extended: true }));
app.use(session({
  secret: 'wgp-' + Math.random().toString(36),
  resave: false, saveUninitialized: false,
  cookie: { maxAge: 24 * 3600 * 1000 }
}));

const auth = (req, res, next) => req.session.user ? next() : res.redirect('/login');

// ── Login ─────────────────────────────────────────────────────────
app.get('/login', (req, res) => {
  if (req.session.user) return res.redirect('/');
  res.send(loginPage());
});

app.post('/login', (req, res) => {
  const { username, password } = req.body;
  if (username === CFG.adminUser && password === CFG.adminPass) {
    req.session.user = username;
    return res.redirect('/');
  }
  res.send(loginPage('Invalid credentials. Please try again.'));
});

app.get('/logout', (req, res) => { req.session.destroy(); res.redirect('/login'); });

// ── Dashboard ─────────────────────────────────────────────────────
app.get('/', auth, (req, res) => res.send(dashboardPage()));

// ── API: Stats ────────────────────────────────────────────────────
app.get('/api/stats', auth, (req, res) => {
  const { clients } = loadData();
  const bw  = getBandwidth();
  const now = Date.now();
  let totalRx=0, totalTx=0, active=0, expired=0, online=0;
  const hs = getHandshakes();
  clients.forEach(c => {
    const s = bw[c.publicKey] || {};
    totalRx += s.rx||0; totalTx += s.tx||0;
    if (c.expiresAt && new Date(c.expiresAt).getTime() < now) expired++;
    else active++;
    if (hs[c.publicKey] && (now/1000 - hs[c.publicKey]) < 180) online++;
  });
  res.json({
    total: clients.length, active, expired, online,
    totalRx: fmtBytes(totalRx), totalTx: fmtBytes(totalTx),
    totalBw: fmtBytes(totalRx+totalTx)
  });
});

// ── API: Clients list ─────────────────────────────────────────────
app.get('/api/clients', auth, (req, res) => {
  const { clients } = loadData();
  const bw = getBandwidth();
  const hs = getHandshakes();
  const now = Date.now();
  const result = clients.map(c => {
    const s  = bw[c.publicKey] || { rx:0, tx:0 };
    const ts = hs[c.publicKey] || 0;
    const isExpired = c.expiresAt && new Date(c.expiresAt).getTime() < now;
    const isOnline  = ts > 0 && (now/1000 - ts) < 180;
    const expiresIn = c.expiresAt ? (() => {
      const ms = new Date(c.expiresAt).getTime() - now;
      if (ms < 0) return 'Expired';
      const d = Math.floor(ms/86400000);
      const h = Math.floor((ms%86400000)/3600000);
      return d > 0 ? `${d}d ${h}h` : `${h}h`;
    })() : 'Never';
    return {
      id: c.id, name: c.name, ip: c.ip,
      createdAt: c.createdAt, expiresAt: c.expiresAt,
      createdAgo: timeAgo(c.createdAt),
      expiresDate: fmtDate(c.expiresAt),
      expiresIn,
      rx: fmtBytes(s.rx), tx: fmtBytes(s.tx),
      total: fmtBytes(s.rx+s.tx),
      rxRaw: s.rx, txRaw: s.tx,
      isExpired, isOnline
    };
  });
  res.json({ clients: result });
});

// ── API: Add client ───────────────────────────────────────────────
app.post('/api/clients', auth, (req, res) => {
  try {
    const { name, expiry } = req.body;
    if (!name || name.trim().length < 1) return res.status(400).json({ error: 'Name is required' });
    const safe = name.trim().replace(/[^a-zA-Z0-9_\-]/g, '_');
    const data = loadData();
    if (data.clients.find(c => c.name.toLowerCase() === safe.toLowerCase()))
      return res.status(400).json({ error: 'Client name already exists' });

    const privateKey = execSync('wg genkey').toString().trim();
    const publicKey  = execSync(`echo "${privateKey}" | wg pubkey`).toString().trim();
    const ip         = getNextIP(data.clients);

    let expiresAt = null;
    if (expiry && expiry !== 'never') {
      const d = new Date(); d.setDate(d.getDate() + parseInt(expiry));
      expiresAt = d.toISOString();
    }

    const client = { id: uuid(), name: safe, ip, privateKey, publicKey,
                     createdAt: new Date().toISOString(), expiresAt };

    addPeer(client);
    data.clients.push(client);
    saveData(data);
    res.json({ success: true, id: client.id });
  } catch (e) { res.status(500).json({ error: e.message }); }
});

// ── API: Delete client ────────────────────────────────────────────
app.delete('/api/clients/:id', auth, (req, res) => {
  const data = loadData();
  const idx  = data.clients.findIndex(c => c.id === req.params.id);
  if (idx === -1) return res.status(404).json({ error: 'Not found' });
  removePeer(data.clients[idx].publicKey);
  data.clients.splice(idx, 1);
  saveData(data);
  res.json({ success: true });
});

// ── API: QR code ──────────────────────────────────────────────────
app.get('/api/clients/:id/qr', auth, async (req, res) => {
  const { clients } = loadData();
  const c = clients.find(x => x.id === req.params.id);
  if (!c) return res.status(404).end();
  try {
    const buf = await QRCode.toBuffer(generateClientConf(c), {
      width: 512, margin: 2,
      color: { dark: '#000000', light: '#ffffff' }
    });
    res.set('Content-Type', 'image/png');
    res.set('Content-Disposition', `attachment; filename="${c.name}-qr.png"`);
    res.send(buf);
  } catch (e) { res.status(500).json({ error: e.message }); }
});

// ── API: Config download ──────────────────────────────────────────
app.get('/api/clients/:id/config', auth, (req, res) => {
  const { clients } = loadData();
  const c = clients.find(x => x.id === req.params.id);
  if (!c) return res.status(404).end();
  res.set('Content-Type', 'text/plain; charset=utf-8');
  res.set('Content-Disposition', `attachment; filename="${c.name}.conf"`);
  res.send(generateClientConf(c));
});

// ── HTML templates ────────────────────────────────────────────────
function loginPage(error = '') {
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>WireGuard VPN — Login</title>
<style>
*{margin:0;padding:0;box-sizing:border-box}
:root{--bg:#0a0f1e;--card:#111827;--border:#1f2d45;--accent:#3b82f6;--accent2:#6366f1;--text:#e2e8f0;--muted:#64748b;--danger:#ef4444;--success:#22c55e;--warn:#f59e0b}
body{background:var(--bg);color:var(--text);font-family:'Inter',system-ui,-apple-system,sans-serif;min-height:100vh;display:flex;align-items:center;justify-content:center;background-image:radial-gradient(ellipse at 20% 50%,rgba(59,130,246,.08) 0,transparent 60%),radial-gradient(ellipse at 80% 20%,rgba(99,102,241,.08) 0,transparent 60%)}
.login-wrap{width:100%;max-width:420px;padding:1.5rem}
.logo{text-align:center;margin-bottom:2rem}
.logo-icon{width:64px;height:64px;background:linear-gradient(135deg,var(--accent),var(--accent2));border-radius:18px;display:flex;align-items:center;justify-content:center;margin:0 auto 1rem;font-size:2rem;box-shadow:0 8px 32px rgba(59,130,246,.3)}
.logo h1{font-size:1.5rem;font-weight:700;background:linear-gradient(135deg,var(--accent),var(--accent2));-webkit-background-clip:text;-webkit-text-fill-color:transparent}
.logo p{color:var(--muted);font-size:.875rem;margin-top:.25rem}
.card{background:var(--card);border:1px solid var(--border);border-radius:20px;padding:2rem;box-shadow:0 25px 50px rgba(0,0,0,.5)}
.field{margin-bottom:1.25rem}
label{display:block;font-size:.8rem;font-weight:600;text-transform:uppercase;letter-spacing:.05em;color:var(--muted);margin-bottom:.5rem}
input{width:100%;padding:.75rem 1rem;background:rgba(255,255,255,.05);border:1px solid var(--border);border-radius:10px;color:var(--text);font-size:.95rem;outline:none;transition:.2s}
input:focus{border-color:var(--accent);box-shadow:0 0 0 3px rgba(59,130,246,.15)}
.btn{width:100%;padding:.875rem;background:linear-gradient(135deg,var(--accent),var(--accent2));border:none;border-radius:10px;color:#fff;font-size:1rem;font-weight:600;cursor:pointer;transition:.2s;letter-spacing:.02em}
.btn:hover{transform:translateY(-1px);box-shadow:0 8px 20px rgba(59,130,246,.4)}
.btn:active{transform:translateY(0)}
.error{background:rgba(239,68,68,.1);border:1px solid rgba(239,68,68,.3);color:var(--danger);padding:.75rem 1rem;border-radius:10px;font-size:.875rem;margin-bottom:1.25rem;display:flex;align-items:center;gap:.5rem}
.footer{text-align:center;margin-top:1.5rem;color:var(--muted);font-size:.8rem}
</style>
</head>
<body>
<div class="login-wrap">
  <div class="logo">
    <div class="logo-icon">🔒</div>
    <h1>WireGuard Panel</h1>
    <p>Secure VPN Management</p>
  </div>
  <div class="card">
    ${error ? `<div class="error">⚠ ${error}</div>` : ''}
    <form method="POST" action="/login">
      <div class="field">
        <label>Username</label>
        <input name="username" type="text" placeholder="Enter username" autocomplete="username" required autofocus>
      </div>
      <div class="field">
        <label>Password</label>
        <input name="password" type="password" placeholder="Enter password" autocomplete="current-password" required>
      </div>
      <button class="btn" type="submit">Sign In →</button>
    </form>
  </div>
  <div class="footer">WireGuard VPN Panel v2.0 · Secured</div>
</div>
</body>
</html>`;
}

function dashboardPage() {
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>WireGuard VPN Panel</title>
<style>
*{margin:0;padding:0;box-sizing:border-box}
:root{--bg:#0a0f1e;--bg2:#0d1423;--card:#111827;--card2:#141e30;--border:#1f2d45;--accent:#3b82f6;--accent2:#6366f1;--green:#22c55e;--red:#ef4444;--yellow:#f59e0b;--text:#e2e8f0;--muted:#64748b;--muted2:#475569}
body{background:var(--bg);color:var(--text);font-family:'Inter',system-ui,-apple-system,sans-serif;min-height:100vh}
body::before{content:'';position:fixed;inset:0;background:radial-gradient(ellipse 80% 50% at 10% 10%,rgba(59,130,246,.06) 0,transparent 60%),radial-gradient(ellipse 60% 40% at 90% 80%,rgba(99,102,241,.06) 0,transparent 60%);pointer-events:none;z-index:0}

/* ── Nav ── */
nav{position:sticky;top:0;z-index:100;background:rgba(10,15,30,.8);backdrop-filter:blur(12px);border-bottom:1px solid var(--border);padding:0 1.5rem}
.nav-inner{max-width:1200px;margin:0 auto;height:64px;display:flex;align-items:center;justify-content:space-between}
.nav-logo{display:flex;align-items:center;gap:.75rem;font-size:1.1rem;font-weight:700}
.nav-logo-icon{width:36px;height:36px;background:linear-gradient(135deg,var(--accent),var(--accent2));border-radius:10px;display:flex;align-items:center;justify-content:center;font-size:1.1rem}
.nav-right{display:flex;align-items:center;gap:1rem}
.nav-status{display:flex;align-items:center;gap:.5rem;font-size:.8rem;color:var(--muted)}
.pulse{width:8px;height:8px;background:var(--green);border-radius:50%;animation:pulse 2s infinite}
@keyframes pulse{0%,100%{box-shadow:0 0 0 0 rgba(34,197,94,.5)}50%{box-shadow:0 0 0 6px rgba(34,197,94,0)}}
.btn-logout{padding:.4rem 1rem;background:rgba(239,68,68,.1);border:1px solid rgba(239,68,68,.2);border-radius:8px;color:var(--red);font-size:.82rem;font-weight:600;cursor:pointer;text-decoration:none;transition:.2s}
.btn-logout:hover{background:rgba(239,68,68,.2)}

/* ── Layout ── */
main{max-width:1200px;margin:0 auto;padding:2rem 1.5rem;position:relative;z-index:1}
.page-title{font-size:1.75rem;font-weight:700;margin-bottom:.25rem}
.page-sub{color:var(--muted);font-size:.9rem;margin-bottom:2rem}

/* ── Stats ── */
.stats-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:1rem;margin-bottom:2rem}
.stat-card{background:var(--card);border:1px solid var(--border);border-radius:16px;padding:1.25rem 1.5rem;position:relative;overflow:hidden;transition:.2s}
.stat-card::before{content:'';position:absolute;top:0;left:0;right:0;height:3px;border-radius:3px 3px 0 0}
.stat-card.blue::before{background:linear-gradient(90deg,var(--accent),var(--accent2))}
.stat-card.green::before{background:linear-gradient(90deg,var(--green),#16a34a)}
.stat-card.yellow::before{background:linear-gradient(90deg,var(--yellow),#d97706)}
.stat-card.red::before{background:linear-gradient(90deg,var(--red),#dc2626)}
.stat-card.purple::before{background:linear-gradient(90deg,#a855f7,#7c3aed)}
.stat-card.cyan::before{background:linear-gradient(90deg,#06b6d4,#0891b2)}
.stat-label{font-size:.75rem;text-transform:uppercase;letter-spacing:.07em;color:var(--muted);font-weight:600;margin-bottom:.5rem}
.stat-value{font-size:1.75rem;font-weight:700;line-height:1}
.stat-icon{position:absolute;right:1rem;top:50%;transform:translateY(-50%);font-size:2rem;opacity:.12}

/* ── Panel ── */
.panel{background:var(--card);border:1px solid var(--border);border-radius:20px;overflow:hidden}
.panel-header{padding:1.25rem 1.5rem;border-bottom:1px solid var(--border);display:flex;align-items:center;justify-content:space-between;gap:1rem;flex-wrap:wrap}
.panel-title{font-size:1.05rem;font-weight:700;display:flex;align-items:center;gap:.6rem}
.panel-actions{display:flex;align-items:center;gap:.75rem}
.search-box{padding:.5rem .875rem;background:rgba(255,255,255,.04);border:1px solid var(--border);border-radius:10px;color:var(--text);font-size:.875rem;outline:none;width:220px;transition:.2s}
.search-box:focus{border-color:var(--accent);box-shadow:0 0 0 3px rgba(59,130,246,.1)}
.search-box::placeholder{color:var(--muted)}
.btn-add{padding:.55rem 1.25rem;background:linear-gradient(135deg,var(--accent),var(--accent2));border:none;border-radius:10px;color:#fff;font-size:.875rem;font-weight:600;cursor:pointer;display:flex;align-items:center;gap:.4rem;transition:.2s;white-space:nowrap}
.btn-add:hover{transform:translateY(-1px);box-shadow:0 6px 16px rgba(59,130,246,.4)}
.btn-refresh{padding:.5rem .875rem;background:rgba(255,255,255,.04);border:1px solid var(--border);border-radius:10px;color:var(--muted);font-size:.875rem;cursor:pointer;transition:.2s}
.btn-refresh:hover{color:var(--text);border-color:var(--accent)}

/* ── Table ── */
.table-wrap{overflow-x:auto}
table{width:100%;border-collapse:collapse;font-size:.875rem}
th{padding:.875rem 1.25rem;text-align:left;font-size:.72rem;text-transform:uppercase;letter-spacing:.07em;color:var(--muted);font-weight:600;border-bottom:1px solid var(--border);background:rgba(255,255,255,.02);white-space:nowrap}
td{padding:.9rem 1.25rem;border-bottom:1px solid rgba(31,45,69,.5);vertical-align:middle}
tr:last-child td{border-bottom:none}
tr:hover td{background:rgba(255,255,255,.025)}
.client-name{font-weight:600;color:var(--text)}
.client-ip{font-family:monospace;font-size:.82rem;color:var(--muted);background:rgba(255,255,255,.04);padding:.15rem .5rem;border-radius:5px}
.badge{display:inline-flex;align-items:center;gap:.35rem;padding:.2rem .65rem;border-radius:999px;font-size:.72rem;font-weight:700;text-transform:uppercase;letter-spacing:.05em}
.badge-online{background:rgba(34,197,94,.12);color:var(--green);border:1px solid rgba(34,197,94,.2)}
.badge-offline{background:rgba(100,116,139,.1);color:var(--muted);border:1px solid rgba(100,116,139,.2)}
.badge-expired{background:rgba(239,68,68,.1);color:var(--red);border:1px solid rgba(239,68,68,.2)}
.badge-active{background:rgba(59,130,246,.1);color:var(--accent);border:1px solid rgba(59,130,246,.2)}
.bw-cell{display:flex;flex-direction:column;gap:.2rem}
.bw-row{display:flex;align-items:center;gap:.35rem;font-size:.78rem;color:var(--muted)}
.bw-row span{color:var(--text);font-weight:500}
.expire-soon{color:var(--yellow)}
.expire-normal{color:var(--muted)}
.actions{display:flex;align-items:center;gap:.4rem}
.btn-icon{width:32px;height:32px;display:flex;align-items:center;justify-content:center;border-radius:8px;border:1px solid var(--border);background:transparent;cursor:pointer;transition:.2s;font-size:.9rem;color:var(--muted);position:relative}
.btn-icon:hover{transform:translateY(-1px)}
.btn-icon.qr:hover{background:rgba(99,102,241,.15);border-color:rgba(99,102,241,.3);color:#a5b4fc}
.btn-icon.dl:hover{background:rgba(34,197,94,.12);border-color:rgba(34,197,94,.25);color:var(--green)}
.btn-icon.del:hover{background:rgba(239,68,68,.12);border-color:rgba(239,68,68,.25);color:var(--red)}
.tooltip{position:absolute;bottom:calc(100% + 6px);left:50%;transform:translateX(-50%);background:#1e293b;color:#e2e8f0;padding:.25rem .6rem;border-radius:5px;font-size:.7rem;white-space:nowrap;pointer-events:none;opacity:0;transition:.15s;border:1px solid var(--border)}
.btn-icon:hover .tooltip{opacity:1}
.empty-state{text-align:center;padding:4rem 2rem;color:var(--muted)}
.empty-icon{font-size:3rem;margin-bottom:1rem;opacity:.4}
.empty-state h3{font-size:1.1rem;color:var(--text);margin-bottom:.4rem}
.empty-state p{font-size:.875rem}

/* ── Modal ── */
.overlay{position:fixed;inset:0;background:rgba(0,0,0,.7);backdrop-filter:blur(4px);z-index:200;display:none;align-items:center;justify-content:center;padding:1.5rem}
.overlay.open{display:flex}
.modal{background:var(--card);border:1px solid var(--border);border-radius:20px;width:100%;max-width:460px;overflow:hidden;animation:slideUp .2s ease}
@keyframes slideUp{from{transform:translateY(20px);opacity:0}to{transform:none;opacity:1}}
.modal-head{padding:1.5rem;border-bottom:1px solid var(--border);display:flex;align-items:center;justify-content:space-between}
.modal-head h2{font-size:1.1rem;font-weight:700;display:flex;align-items:center;gap:.5rem}
.modal-close{width:32px;height:32px;display:flex;align-items:center;justify-content:center;border-radius:8px;border:1px solid var(--border);background:transparent;color:var(--muted);cursor:pointer;font-size:1.1rem;transition:.2s}
.modal-close:hover{background:rgba(239,68,68,.1);color:var(--red);border-color:rgba(239,68,68,.2)}
.modal-body{padding:1.5rem}
.field{margin-bottom:1.25rem}
.field label{display:block;font-size:.77rem;font-weight:600;text-transform:uppercase;letter-spacing:.06em;color:var(--muted);margin-bottom:.5rem}
.field input,.field select{width:100%;padding:.75rem 1rem;background:rgba(255,255,255,.05);border:1px solid var(--border);border-radius:10px;color:var(--text);font-size:.9rem;outline:none;transition:.2s;-webkit-appearance:none}
.field input:focus,.field select:focus{border-color:var(--accent);box-shadow:0 0 0 3px rgba(59,130,246,.12)}
.field select option{background:#1e293b}
.expiry-grid{display:grid;grid-template-columns:repeat(3,1fr);gap:.5rem}
.expiry-opt{position:relative}
.expiry-opt input{position:absolute;opacity:0;width:0;height:0}
.expiry-opt label{display:flex;flex-direction:column;align-items:center;padding:.65rem .5rem;border-radius:10px;border:2px solid var(--border);cursor:pointer;transition:.2s;text-align:center}
.expiry-opt label:hover{border-color:var(--accent);background:rgba(59,130,246,.06)}
.expiry-opt input:checked + label{border-color:var(--accent);background:rgba(59,130,246,.12);color:var(--accent)}
.expiry-opt .exp-days{font-size:1.1rem;font-weight:700}
.expiry-opt .exp-label{font-size:.68rem;color:var(--muted);margin-top:.1rem}
.expiry-opt input:checked + label .exp-label{color:rgba(59,130,246,.7)}
.modal-foot{padding:1rem 1.5rem;border-top:1px solid var(--border);display:flex;gap:.75rem;justify-content:flex-end}
.btn-cancel{padding:.65rem 1.25rem;background:transparent;border:1px solid var(--border);border-radius:10px;color:var(--muted);font-size:.875rem;font-weight:600;cursor:pointer;transition:.2s}
.btn-cancel:hover{border-color:var(--text);color:var(--text)}
.btn-submit{padding:.65rem 1.5rem;background:linear-gradient(135deg,var(--accent),var(--accent2));border:none;border-radius:10px;color:#fff;font-size:.875rem;font-weight:600;cursor:pointer;transition:.2s;display:flex;align-items:center;gap:.4rem}
.btn-submit:hover{transform:translateY(-1px);box-shadow:0 6px 16px rgba(59,130,246,.4)}
.btn-submit:disabled{opacity:.6;pointer-events:none}
.alert{padding:.75rem 1rem;border-radius:10px;font-size:.85rem;margin-bottom:1rem;display:none;align-items:center;gap:.5rem}
.alert.err{background:rgba(239,68,68,.1);border:1px solid rgba(239,68,68,.25);color:var(--red)}
.alert.ok{background:rgba(34,197,94,.1);border:1px solid rgba(34,197,94,.25);color:var(--green)}
.alert.show{display:flex}

/* ── QR Modal ── */
.qr-container{text-align:center;padding:.5rem 0}
.qr-container img{border-radius:12px;max-width:260px;border:4px solid #fff}
.qr-name{font-weight:700;font-size:1.05rem;margin-bottom.4rem}
.qr-ip{font-family:monospace;font-size:.85rem;color:var(--muted);margin-bottom:1.25rem}
.qr-btns{display:flex;gap:.75rem;justify-content:center;flex-wrap:wrap}
.qr-btn{padding:.55rem 1.1rem;border-radius:10px;font-size:.85rem;font-weight:600;cursor:pointer;text-decoration:none;transition:.2s;display:inline-flex;align-items:center;gap:.4rem}
.qr-btn.primary{background:linear-gradient(135deg,var(--accent),var(--accent2));color:#fff;border:none}
.qr-btn.secondary{background:transparent;border:1px solid var(--border);color:var(--text)}
.qr-btn:hover{transform:translateY(-1px)}

/* ── Misc ── */
.spin{animation:spin 1s linear infinite;display:inline-block}
@keyframes spin{to{transform:rotate(360deg)}}
.refresh-time{font-size:.75rem;color:var(--muted);display:flex;align-items:center;gap:.4rem}
</style>
</head>
<body>

<nav>
  <div class="nav-inner">
    <div class="nav-logo">
      <div class="nav-logo-icon">🔒</div>
      WireGuard VPN Panel
    </div>
    <div class="nav-right">
      <div class="nav-status"><div class="pulse"></div><span id="statusText">Loading…</span></div>
      <a href="/logout" class="btn-logout">⎋ Logout</a>
    </div>
  </div>
</nav>

<main>
  <div class="page-title">VPN Dashboard</div>
  <div class="page-sub">Manage WireGuard clients, bandwidth, and expiry settings</div>

  <!-- Stats -->
  <div class="stats-grid">
    <div class="stat-card blue"><div class="stat-label">Total Clients</div><div class="stat-value" id="s-total">—</div><div class="stat-icon">👥</div></div>
    <div class="stat-card green"><div class="stat-label">Active</div><div class="stat-value" id="s-active">—</div><div class="stat-icon">✅</div></div>
    <div class="stat-card red"><div class="stat-label">Expired</div><div class="stat-value" id="s-expired">—</div><div class="stat-icon">⏰</div></div>
    <div class="stat-card purple"><div class="stat-label">Online Now</div><div class="stat-value" id="s-online">—</div><div class="stat-icon">🌐</div></div>
    <div class="stat-card cyan"><div class="stat-label">Total Download</div><div class="stat-value" id="s-rx" style="font-size:1.3rem">—</div><div class="stat-icon">⬇</div></div>
    <div class="stat-card yellow"><div class="stat-label">Total Upload</div><div class="stat-value" id="s-tx" style="font-size:1.3rem">—</div><div class="stat-icon">⬆</div></div>
  </div>

  <!-- Clients Panel -->
  <div class="panel">
    <div class="panel-header">
      <div class="panel-title">📋 VPN Clients</div>
      <div class="panel-actions">
        <div class="refresh-time">Auto-refresh <span id="countdown">30</span>s</div>
        <button class="btn-refresh" onclick="loadAll()">↻ Refresh</button>
        <input class="search-box" type="text" id="search" placeholder="🔍 Search clients…" oninput="filterClients()">
        <button class="btn-add" onclick="openAddModal()">＋ Add Client</button>
      </div>
    </div>
    <div class="table-wrap">
      <table id="clients-table">
        <thead>
          <tr>
            <th>Client</th>
            <th>IP Address</th>
            <th>Status</th>
            <th>Created</th>
            <th>Expires</th>
            <th>Time Left</th>
            <th>⬇ Download</th>
            <th>⬆ Upload</th>
            <th>Total BW</th>
            <th>Actions</th>
          </tr>
        </thead>
        <tbody id="clients-body">
          <tr><td colspan="10"><div class="empty-state"><div class="spin">⟳</div></div></td></tr>
        </tbody>
      </table>
    </div>
  </div>
</main>

<!-- Add Client Modal -->
<div class="overlay" id="addModal">
  <div class="modal">
    <div class="modal-head">
      <h2>➕ Add New Client</h2>
      <button class="modal-close" onclick="closeModal('addModal')">✕</button>
    </div>
    <div class="modal-body">
      <div class="alert err" id="addErr"></div>
      <div class="field">
        <label>Client Name</label>
        <input id="clientName" type="text" placeholder="e.g. iPhone_John" maxlength="40" autofocus>
      </div>
      <div class="field">
        <label>Expiry Duration</label>
        <div class="expiry-grid">
          <div class="expiry-opt"><input type="radio" name="expiry" id="e1" value="1"><label for="e1"><span class="exp-days">1</span><span class="exp-label">Day</span></label></div>
          <div class="expiry-opt"><input type="radio" name="expiry" id="e7" value="7" checked><label for="e7"><span class="exp-days">7</span><span class="exp-label">Days</span></label></div>
          <div class="expiry-opt"><input type="radio" name="expiry" id="e30" value="30"><label for="e30"><span class="exp-days">30</span><span class="exp-label">Days</span></label></div>
          <div class="expiry-opt"><input type="radio" name="expiry" id="e90" value="90"><label for="e90"><span class="exp-days">90</span><span class="exp-label">Days</span></label></div>
          <div class="expiry-opt"><input type="radio" name="expiry" id="e180" value="180"><label for="e180"><span class="exp-days">180</span><span class="exp-label">Days</span></label></div>
          <div class="expiry-opt"><input type="radio" name="expiry" id="enever" value="never"><label for="enever"><span class="exp-days">∞</span><span class="exp-label">Never</span></label></div>
        </div>
      </div>
    </div>
    <div class="modal-foot">
      <button class="btn-cancel" onclick="closeModal('addModal')">Cancel</button>
      <button class="btn-submit" id="addBtn" onclick="addClient()">✓ Create Client</button>
    </div>
  </div>
</div>

<!-- QR Modal -->
<div class="overlay" id="qrModal">
  <div class="modal">
    <div class="modal-head">
      <h2>📱 QR Code</h2>
      <button class="modal-close" onclick="closeModal('qrModal')">✕</button>
    </div>
    <div class="modal-body">
      <div class="qr-container">
        <div class="qr-name" id="qrName"></div>
        <div class="qr-ip" id="qrIp"></div>
        <img id="qrImg" src="" alt="QR Code" style="margin-bottom:1.25rem">
        <div class="qr-btns">
          <a class="qr-btn primary" id="qrDownload" href="#" download>⬇ Save QR Image</a>
          <a class="qr-btn secondary" id="confDownload" href="#" download>📄 Download .conf</a>
        </div>
      </div>
    </div>
  </div>
</div>

<!-- Delete Confirm Modal -->
<div class="overlay" id="delModal">
  <div class="modal">
    <div class="modal-head">
      <h2>🗑 Delete Client</h2>
      <button class="modal-close" onclick="closeModal('delModal')">✕</button>
    </div>
    <div class="modal-body">
      <p style="color:var(--muted)">Are you sure you want to permanently delete <strong id="delName" style="color:var(--text)"></strong>? This action cannot be undone.</p>
    </div>
    <div class="modal-foot">
      <button class="btn-cancel" onclick="closeModal('delModal')">Cancel</button>
      <button class="btn-submit" id="delBtn" style="background:linear-gradient(135deg,#ef4444,#dc2626)" onclick="confirmDelete()">🗑 Delete</button>
    </div>
  </div>
</div>

<script>
let allClients = [];
let deleteTarget = null;
let countdownVal = 30;
let countdownTimer;

async function loadStats() {
  try {
    const r = await fetch('/api/stats');
    const d = await r.json();
    document.getElementById('s-total').textContent   = d.total;
    document.getElementById('s-active').textContent  = d.active;
    document.getElementById('s-expired').textContent = d.expired;
    document.getElementById('s-online').textContent  = d.online;
    document.getElementById('s-rx').textContent      = d.totalRx;
    document.getElementById('s-tx').textContent      = d.totalTx;
    document.getElementById('statusText').textContent = 'VPN Online · ' + d.online + ' connected';
  } catch {}
}

async function loadClients() {
  try {
    const r = await fetch('/api/clients');
    const d = await r.json();
    allClients = d.clients;
    renderClients(allClients);
  } catch { renderClients([]); }
}

function loadAll() {
  loadStats();
  loadClients();
  resetCountdown();
}

function renderClients(clients) {
  const tbody = document.getElementById('clients-body');
  if (!clients.length) {
    tbody.innerHTML = \`<tr><td colspan="10"><div class="empty-state">
      <div class="empty-icon">🔒</div>
      <h3>No Clients Yet</h3>
      <p>Click "Add Client" to create your first VPN client.</p>
    </div></td></tr>\`;
    return;
  }
  tbody.innerHTML = clients.map(c => {
    const statusBadge = c.isExpired
      ? '<span class="badge badge-expired">● Expired</span>'
      : c.isOnline
        ? '<span class="badge badge-online">● Online</span>'
        : '<span class="badge badge-offline">● Offline</span>';
    const timeLeft = c.isExpired
      ? '<span style="color:var(--red);font-weight:600">Expired</span>'
      : c.expiresIn === 'Never'
        ? '<span style="color:var(--muted)">∞ Never</span>'
        : \`<span class="\${c.expiresIn.includes('d') && parseInt(c.expiresIn) <= 3 ? 'expire-soon' : 'expire-normal'}">\${c.expiresIn}</span>\`;
    return \`<tr>
      <td><div class="client-name">\${c.name}</div></td>
      <td><span class="client-ip">\${c.ip}</span></td>
      <td>\${statusBadge}</td>
      <td style="color:var(--muted);font-size:.82rem">\${c.createdAgo}</td>
      <td style="font-size:.82rem">\${c.expiresDate}</td>
      <td style="font-size:.82rem">\${timeLeft}</td>
      <td style="color:var(--text);font-size:.82rem">\${c.rx}</td>
      <td style="color:var(--text);font-size:.82rem">\${c.tx}</td>
      <td style="font-weight:600;font-size:.82rem">\${c.total}</td>
      <td>
        <div class="actions">
          <button class="btn-icon qr" onclick="showQR('\${c.id}','\${c.name}','\${c.ip}')">
            <span>📱</span><span class="tooltip">QR Code</span>
          </button>
          <a class="btn-icon dl" href="/api/clients/\${c.id}/config" download="\${c.name}.conf">
            <span>⬇</span><span class="tooltip">Download .conf</span>
          </a>
          <button class="btn-icon del" onclick="openDelete('\${c.id}','\${c.name}')">
            <span>🗑</span><span class="tooltip">Delete</span>
          </button>
        </div>
      </td>
    </tr>\`;
  }).join('');
}

function filterClients() {
  const q = document.getElementById('search').value.toLowerCase();
  const filtered = allClients.filter(c =>
    c.name.toLowerCase().includes(q) || c.ip.includes(q)
  );
  renderClients(filtered);
}

function openAddModal() {
  document.getElementById('clientName').value = '';
  document.getElementById('addErr').classList.remove('show');
  document.getElementById('e7').checked = true;
  openModal('addModal');
  setTimeout(() => document.getElementById('clientName').focus(), 100);
}

async function addClient() {
  const name   = document.getElementById('clientName').value.trim();
  const expiry = document.querySelector('input[name="expiry"]:checked')?.value || '7';
  const errEl  = document.getElementById('addErr');
  const btn    = document.getElementById('addBtn');

  if (!name) { showErr(errEl, 'Please enter a client name'); return; }
  btn.disabled = true; btn.innerHTML = '<span class="spin">⟳</span> Creating…';

  try {
    const r  = await fetch('/api/clients', {
      method: 'POST', headers: {'Content-Type':'application/json'},
      body: JSON.stringify({ name, expiry })
    });
    const d = await r.json();
    if (!r.ok) { showErr(errEl, d.error || 'Error creating client'); return; }
    closeModal('addModal');
    loadAll();
  } catch (e) { showErr(errEl, 'Network error: ' + e.message); }
  finally { btn.disabled = false; btn.innerHTML = '✓ Create Client'; }
}

function showQR(id, name, ip) {
  document.getElementById('qrName').textContent = name;
  document.getElementById('qrIp').textContent   = ip;
  document.getElementById('qrImg').src          = '/api/clients/' + id + '/qr';
  document.getElementById('qrDownload').href     = '/api/clients/' + id + '/qr';
  document.getElementById('qrDownload').download = name + '-qr.png';
  document.getElementById('confDownload').href   = '/api/clients/' + id + '/config';
  document.getElementById('confDownload').download = name + '.conf';
  openModal('qrModal');
}

function openDelete(id, name) {
  deleteTarget = id;
  document.getElementById('delName').textContent = name;
  openModal('delModal');
}

async function confirmDelete() {
  if (!deleteTarget) return;
  const btn = document.getElementById('delBtn');
  btn.disabled = true; btn.innerHTML = '<span class="spin">⟳</span> Deleting…';
  try {
    await fetch('/api/clients/' + deleteTarget, { method: 'DELETE' });
    closeModal('delModal');
    loadAll();
  } catch {}
  finally { btn.disabled = false; btn.innerHTML = '🗑 Delete'; deleteTarget = null; }
}

function openModal(id)  { document.getElementById(id).classList.add('open'); }
function closeModal(id) { document.getElementById(id).classList.remove('open'); }
function showErr(el, msg) { el.textContent = '⚠ ' + msg; el.classList.add('show'); }

document.querySelectorAll('.overlay').forEach(el => {
  el.addEventListener('click', e => { if (e.target === el) el.classList.remove('open'); });
});
document.addEventListener('keydown', e => {
  if (e.key === 'Escape') document.querySelectorAll('.overlay.open').forEach(el => el.classList.remove('open'));
  if (e.key === 'Enter' && document.getElementById('addModal').classList.contains('open')) addClient();
});

function resetCountdown() {
  countdownVal = 30;
  clearInterval(countdownTimer);
  countdownTimer = setInterval(() => {
    countdownVal--;
    document.getElementById('countdown').textContent = countdownVal;
    if (countdownVal <= 0) loadAll();
  }, 1000);
}

loadAll();
</script>
</body>
</html>`;
}

// ── Start server ──────────────────────────────────────────────────
// On startup, sync WireGuard with our stored clients
const startupData = loadData();
syncWGConfig(startupData.clients);

// Re-add any non-expired peers to live WireGuard
startupData.clients.forEach(c => {
  if (!c.expiresAt || new Date(c.expiresAt) > new Date()) {
    try { execSync(`wg set ${CFG.wgInterface} peer ${c.publicKey} allowed-ips ${c.ip}/32 2>/dev/null || true`); } catch {}
  }
});

app.listen(CFG.panelPort, '0.0.0.0', () => {
  console.log('');
  console.log('  ╔══════════════════════════════════════╗');
  console.log('  ║    WireGuard VPN Panel — Started     ║');
  console.log('  ╚══════════════════════════════════════╝');
  console.log(`  Panel URL : http://${CFG.serverIp}:${CFG.panelPort}`);
  console.log(`  WG Port   : ${CFG.wgPort}/udp`);
  console.log('');
});
SERVERJS

# ─── Step 12: Install npm packages ───────────────────────────────
step "Installing Node.js packages..."
cd $APP_DIR
npm install --production --silent 2>/dev/null
log "npm packages installed"

# ─── Step 13: Systemd service ─────────────────────────────────────
step "Creating systemd service..."
cat > /etc/systemd/system/wg-panel.service << EOF
[Unit]
Description=WireGuard VPN Management Panel
After=network.target wg-quick@wg0.service

[Service]
Type=simple
User=root
WorkingDirectory=$APP_DIR
ExecStart=/usr/bin/node $APP_DIR/server.js
Restart=always
RestartSec=5
StandardOutput=journal
StandardError=journal
Environment=NODE_ENV=production

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
log "systemd service created"

# ─── Step 14: Start WireGuard ─────────────────────────────────────
step "Starting WireGuard..."
systemctl enable wg-quick@$WG_IFACE > /dev/null 2>&1
systemctl start wg-quick@$WG_IFACE 2>/dev/null || warn "WireGuard start failed (may need reboot)"
sleep 1
if systemctl is-active --quiet wg-quick@$WG_IFACE; then
  log "WireGuard is running"
else
  warn "WireGuard not active yet — try: systemctl start wg-quick@wg0"
fi

# ─── Step 15: Start Panel ─────────────────────────────────────────
step "Starting WireGuard Panel..."
systemctl enable wg-panel > /dev/null 2>&1
systemctl start wg-panel
sleep 2
if systemctl is-active --quiet wg-panel; then
  log "Panel service is running"
else
  warn "Panel failed to start — check: journalctl -u wg-panel -n 30"
fi

# ─── Done ─────────────────────────────────────────────────────────
echo ""
echo -e "${GREEN}${BOLD}"
cat << 'DONE'
  ╔══════════════════════════════════════════════════════════════╗
  ║             ✓  Installation Complete!                       ║
  ╚══════════════════════════════════════════════════════════════╝
DONE
echo -e "${NC}"
echo -e "  ${BOLD}Access your panel:${NC}"
echo -e "  ┌─────────────────────────────────────────────────────┐"
echo -e "  │  URL      : ${CYAN}http://$SERVER_IP:$PANEL_PORT${NC}"
echo -e "  │  Username : ${YELLOW}$ADMIN_USER${NC}"
echo -e "  │  Password : ${YELLOW}$ADMIN_PASS${NC}"
echo -e "  └─────────────────────────────────────────────────────┘"
echo ""
echo -e "  ${BOLD}Useful commands:${NC}"
echo -e "  ${BLUE}systemctl status wg-panel${NC}       — check panel status"
echo -e "  ${BLUE}systemctl restart wg-panel${NC}      — restart panel"
echo -e "  ${BLUE}journalctl -u wg-panel -f${NC}       — view panel logs"
echo -e "  ${BLUE}wg show${NC}                         — show WireGuard status"
echo -e "  ${BLUE}systemctl restart wg-quick@wg0${NC}  — restart WireGuard"
echo ""
echo -e "  ${MUTED:-\033[2m}WireGuard VPN Panel — Installed on $(date)${NC}"
echo ""
