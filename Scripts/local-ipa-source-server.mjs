#!/usr/bin/env node

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const projectRoot = path.resolve(__dirname, '..');
const buildDir = path.resolve(process.env.IPA_DIR || path.join(projectRoot, 'build'));
const iconPath = path.join(
  projectRoot,
  'SubStoreNative/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png'
);

const args = process.argv.slice(2);
const portFlagIndex = args.indexOf('--port');
const port = Number(
  (portFlagIndex !== -1 ? args[portFlagIndex + 1] : undefined) || process.env.PORT || 8787
);
const host = process.env.HOST || '0.0.0.0';

/** @type {Map<string, { key: string, meta: ReturnType<typeof extractIpaMeta> }>} */
const plistCache = new Map();

function formatLocalDateTime(date) {
  const pad = (n) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

function formatBuildStamp(date) {
  const pad = (n) => String(n).padStart(2, '0');
  return `${date.getFullYear()}${pad(date.getMonth() + 1)}${pad(date.getDate())}${pad(date.getHours())}${pad(date.getMinutes())}`;
}

function formatBytes(bytes) {
  if (bytes >= 1024 * 1024) {
    return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
  }
  return `${(bytes / 1024).toFixed(1)} KB`;
}

function extractIpaMeta(filePath, fileName) {
  let info = {};
  try {
    const plistRaw = execFileSync('unzip', ['-p', filePath, 'Payload/*.app/Info.plist'], {
      maxBuffer: 4 * 1024 * 1024,
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    const jsonRaw = execFileSync('plutil', ['-convert', 'json', '-o', '-', '-'], {
      input: plistRaw,
      maxBuffer: 4 * 1024 * 1024,
      stdio: ['pipe', 'pipe', 'ignore'],
    });
    info = JSON.parse(jsonRaw.toString('utf8'));
  } catch {
    info = {};
  }

  const versionFromName = fileName.match(/v(\d+\.\d+\.\d+(?:[-.+][0-9A-Za-z.-]+)?)/)?.[1];
  const isLocalTest = fileName.includes('local-test');

  return {
    name: info.CFBundleDisplayName || info.CFBundleName || 'Sub Store',
    bundleIdentifier: info.CFBundleIdentifier || 'org.substore.SubStoreNative',
    shortVersion: info.CFBundleShortVersionString || versionFromName || '1.0.0',
    bundleVersion: String(info.CFBundleVersion || '1'),
    minOSVersion: info.MinimumOSVersion || '18.0',
    isLocalTest,
  };
}

function scanIpas() {
  if (!fs.existsSync(buildDir)) {
    return [];
  }

  const files = fs
    .readdirSync(buildDir)
    .filter((name) => name.toLowerCase().endsWith('.ipa'))
    .map((fileName) => {
      const filePath = path.join(buildDir, fileName);
      const stat = fs.statSync(filePath);
      const cacheKey = `${stat.mtimeMs}:${stat.size}`;
      const cached = plistCache.get(fileName);
      let meta;
      if (cached && cached.key === cacheKey) {
        meta = cached.meta;
      } else {
        meta = extractIpaMeta(filePath, fileName);
        plistCache.set(fileName, { key: cacheKey, meta });
      }
      return {
        fileName,
        filePath,
        size: stat.size,
        mtime: stat.mtime,
        mtimeMs: stat.mtimeMs,
        meta,
      };
    })
    .sort((a, b) => b.mtimeMs - a.mtimeMs);

  return files;
}

function resolveOrigin(req) {
  const reqHost = req.headers.host;
  if (reqHost) {
    return `http://${reqHost}`;
  }
  const lanIP = getLanAddresses()[0] || '127.0.0.1';
  return `http://${lanIP}:${port}`;
}

function getLanAddresses() {
  const interfaces = os.networkInterfaces();
  const addresses = [];
  for (const entries of Object.values(interfaces)) {
    for (const entry of entries || []) {
      if (entry.family === 'IPv4' && !entry.internal) {
        addresses.push(entry.address);
      }
    }
  }
  return addresses;
}

function getBonjourHost() {
  try {
    const localName = execFileSync('scutil', ['--get', 'LocalHostName'], {
      stdio: ['ignore', 'pipe', 'ignore'],
    })
      .toString('utf8')
      .trim();
    return localName ? `${localName}.local` : null;
  } catch {
    return null;
  }
}

function buildVersionEntry(item, origin) {
  const mtimeIso = item.mtime.toISOString();
  const stamp = formatBuildStamp(item.mtime);
  const label = item.meta.isLocalTest ? '本地测试构建' : '正式归档构建';
  const version = item.meta.isLocalTest
    ? `${item.meta.shortVersion}-dev.${stamp}`
    : item.meta.shortVersion;
  const buildVersion = item.meta.isLocalTest ? stamp : item.meta.bundleVersion;

  return {
    version,
    buildVersion,
    date: mtimeIso,
    localizedDescription: `${label}（${formatLocalDateTime(item.mtime)} · ${formatBytes(item.size)}）\n文件：${item.fileName}`,
    downloadURL: `${origin}/ipa/${encodeURIComponent(item.fileName)}?t=${Math.floor(item.mtimeMs)}`,
    size: item.size,
    minOSVersion: item.meta.minOSVersion,
  };
}

function buildSourcePayload(req, { localOnly = false } = {}) {
  const origin = resolveOrigin(req);
  let ipas = scanIpas();
  if (localOnly) {
    const locals = ipas.filter((item) => item.meta.isLocalTest);
    if (locals.length > 0) {
      ipas = locals;
    }
  }

  const iconURL = fs.existsSync(iconPath) ? `${origin}/icon.png` : undefined;
  const latest = ipas[0];
  const versions = ipas.map((item) => buildVersionEntry(item, origin));
  const latestVersion = versions[0];

  const apps = latest
    ? [
        {
          name: latest.meta.name,
          bundleIdentifier: latest.meta.bundleIdentifier,
          developerName: 'stevensead (Local LAN)',
          subtitle: localOnly ? 'Sub-Store iOS 本地测试包' : 'Sub-Store iOS 局域网构建源',
          localizedDescription:
            '来自本机 Mac 局域网实时扫描的 Sub-Store Native iOS 安装包，支持 LCSign / AltStore / SideStore / ESign 一键拉取与更新。',
          iconURL,
          tintColor: '#007AFF',
          screenshotURLs: [],
          // 兼容 AltStore v1 / ESign / LCSign 顶层字段
          version: latestVersion.version,
          versionDate: latestVersion.date,
          versionDescription: latestVersion.localizedDescription,
          downloadURL: latestVersion.downloadURL,
          size: latestVersion.size,
          // 标准 AltStore v2 版本列表（按修改时间倒序，最新在前）
          versions,
          appPermissions: {
            entitlements: [],
            privacy: {},
          },
        },
      ]
    : [];

  return {
    name: localOnly ? 'Sub-Store iOS 本地测试源' : 'Sub-Store iOS 局域网软件源',
    identifier: localOnly ? 'org.substore.lan.local' : 'org.substore.lan.source',
    subtitle: 'Mac 局域网实时 IPA 分发源',
    description: '实时扫描 Sub-Store-iOS/build 目录下的最新 IPA 包，无需手动传包与重启服务。',
    iconURL,
    website: origin,
    tintColor: '#007AFF',
    featuredApps: apps.map((app) => app.bundleIdentifier),
    apps,
    news: [],
  };
}

function escapeHtml(text) {
  return String(text)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
}

function renderIndexHtml(req) {
  const origin = resolveOrigin(req);
  const ipas = scanIpas();
  const sourceUrl = `${origin}/source.json`;
  const localUrl = `${origin}/local.json`;

  const rows = ipas
    .map((item) => {
      const href = `/ipa/${encodeURIComponent(item.fileName)}?t=${Math.floor(item.mtimeMs)}`;
      const badge = item.meta.isLocalTest ? '本地测试' : `v${item.meta.shortVersion}`;
      return `
        <li class="item">
          <div>
            <div class="title">${escapeHtml(item.fileName)} <span class="badge">${escapeHtml(badge)}</span></div>
            <div class="meta">${escapeHtml(item.meta.bundleIdentifier)} · ${escapeHtml(item.meta.shortVersion)} (${escapeHtml(item.meta.bundleVersion)}) · ${escapeHtml(formatBytes(item.size))} · ${escapeHtml(formatLocalDateTime(item.mtime))}</div>
          </div>
          <a class="btn" href="${href}">下载</a>
        </li>`;
    })
    .join('\n');

  return `<!doctype html>
<html lang="zh-Hans">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Sub-Store iOS 局域网软件源</title>
  <style>
    :root { color-scheme: light dark; }
    body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; max-width: 720px; margin: 24px auto; padding: 0 16px; line-height: 1.5; }
    h1 { font-size: 22px; margin-bottom: 6px; }
    .sub { color: #888; font-size: 14px; margin-bottom: 18px; }
    .card { border: 1px solid rgba(128,128,128,.25); border-radius: 14px; padding: 14px 16px; margin-bottom: 16px; }
    code { display: block; word-break: break-all; background: rgba(128,128,128,.12); padding: 8px 10px; border-radius: 8px; margin: 6px 0 10px; font-size: 13px; }
    ul { list-style: none; padding: 0; margin: 0; }
    .item { display: flex; justify-content: space-between; align-items: center; gap: 12px; padding: 12px 0; border-bottom: 1px solid rgba(128,128,128,.18); }
    .item:last-child { border-bottom: 0; }
    .title { font-weight: 600; font-size: 14px; word-break: break-all; }
    .meta { color: #888; font-size: 12px; margin-top: 2px; }
    .badge { display: inline-block; font-size: 11px; padding: 1px 6px; border-radius: 6px; background: rgba(0,122,255,.15); color: #007AFF; margin-left: 6px; }
    .btn { flex-shrink: 0; text-decoration: none; background: #007AFF; color: #fff; padding: 6px 12px; border-radius: 999px; font-size: 13px; font-weight: 500; }
  </style>
</head>
<body>
  <h1>Sub-Store iOS 局域网软件源</h1>
  <div class="sub">实时扫描 build 目录，手机端在 LCSign 添加下方软件源即可一键拉取与更新。</div>
  <div class="card">
    <strong>全部构建软件源（推荐，最新包排第一）</strong>
    <code>${escapeHtml(sourceUrl)}</code>
    <strong>仅本地测试包软件源（只看 local-test）</strong>
    <code>${escapeHtml(localUrl)}</code>
  </div>
  <div class="card">
    <strong>当前可下载 IPA（${ipas.length}）</strong>
    <ul>${rows || '<li class="item"><div class="meta">build 目录暂无 .ipa 文件</div></li>'}</ul>
  </div>
</body>
</html>`;
}

function serveFile(req, res, filePath, contentType, downloadName) {
  let stat;
  try {
    stat = fs.statSync(filePath);
  } catch {
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Not Found');
    return;
  }

  const etag = `"${Math.floor(stat.mtimeMs)}-${stat.size}"`;
  const headers = {
    'Content-Type': contentType,
    'Accept-Ranges': 'bytes',
    'Cache-Control': 'no-cache',
    'Access-Control-Allow-Origin': '*',
    ETag: etag,
    'Last-Modified': stat.mtime.toUTCString(),
  };
  if (downloadName) {
    headers['Content-Disposition'] = `attachment; filename="${encodeURIComponent(downloadName)}"`;
  }

  const rangeHeader = req.headers.range;
  if (rangeHeader && /^bytes=\d*-\d*$/.test(rangeHeader)) {
    const [startStr, endStr] = rangeHeader.replace('bytes=', '').split('-');
    let start = startStr ? Number.parseInt(startStr, 10) : 0;
    let end = endStr ? Number.parseInt(endStr, 10) : stat.size - 1;
    if (Number.isNaN(start)) start = 0;
    if (Number.isNaN(end) || end >= stat.size) end = stat.size - 1;
    if (start > end || start >= stat.size) {
      res.writeHead(416, { 'Content-Range': `bytes */${stat.size}` });
      res.end();
      return;
    }
    headers['Content-Range'] = `bytes ${start}-${end}/${stat.size}`;
    headers['Content-Length'] = String(end - start + 1);
    res.writeHead(206, headers);
    if (req.method === 'HEAD') {
      res.end();
      return;
    }
    fs.createReadStream(filePath, { start, end }).pipe(res);
    return;
  }

  headers['Content-Length'] = String(stat.size);
  res.writeHead(200, headers);
  if (req.method === 'HEAD') {
    res.end();
    return;
  }
  fs.createReadStream(filePath).pipe(res);
}

const server = http.createServer((req, res) => {
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    res.writeHead(405, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Method Not Allowed');
    return;
  }

  const parsedUrl = new URL(req.url || '/', 'http://localhost');
  const pathname = parsedUrl.pathname;

  if (pathname === '/' || pathname === '/index.html') {
    const html = renderIndexHtml(req);
    res.writeHead(200, {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-cache, no-store, must-revalidate',
      'Access-Control-Allow-Origin': '*',
    });
    res.end(req.method === 'HEAD' ? undefined : html);
    return;
  }

  if (pathname === '/source.json' || pathname === '/apps.json' || pathname === '/local.json') {
    const payload = buildSourcePayload(req, { localOnly: pathname === '/local.json' });
    const body = JSON.stringify(payload, null, 2);
    res.writeHead(200, {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-cache, no-store, must-revalidate',
      'Access-Control-Allow-Origin': '*',
    });
    res.end(req.method === 'HEAD' ? undefined : body);
    return;
  }

  if (pathname === '/icon.png') {
    serveFile(req, res, iconPath, 'image/png');
    return;
  }

  if (pathname.startsWith('/ipa/')) {
    const rawName = decodeURIComponent(pathname.slice('/ipa/'.length));
    const safeName = path.basename(rawName);
    if (safeName !== rawName || !safeName.toLowerCase().endsWith('.ipa')) {
      res.writeHead(400, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('Invalid IPA name');
      return;
    }
    const targetPath = path.join(buildDir, safeName);
    serveFile(req, res, targetPath, 'application/octet-stream', safeName);
    return;
  }

  res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
  res.end('Not Found');
});

server.listen(port, host, () => {
  const bonjour = getBonjourHost();
  const lanIPs = getLanAddresses();
  console.log(`[Sub-Store LAN IPA Source] listening on http://${host}:${port}`);
  console.log(`  Build Dir : ${buildDir}`);
  if (bonjour) {
    console.log(`  Bonjour   : http://${bonjour}:${port}/source.json`);
    console.log(`  LocalOnly : http://${bonjour}:${port}/local.json`);
  }
  for (const ip of lanIPs) {
    console.log(`  LAN IP    : http://${ip}:${port}/source.json`);
  }
});
