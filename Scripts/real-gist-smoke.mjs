#!/usr/bin/env node

import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const TOKEN_ENV = "SUB_STORE_GIST_SMOKE_TOKEN";
const CONFIRM_ENV = "SUB_STORE_GIST_SMOKE_CONFIRM";
const REQUIRED_CONFIRMATION = "DELETE_CREATED_GISTS";
const GITHUB_API = "https://api.github.com";
const GITHUB_API_VERSION = "2022-11-28";
const BACKUP_DESCRIPTION = "Auto Generated Sub-Store Backup";
const ARTIFACT_DESCRIPTION = "Sub-Store Artifacts Repository";
const ARTIFACT_PLACEHOLDER = ".sub-store-placeholder";
const TARGET_DESCRIPTIONS = new Set([BACKUP_DESCRIPTION, ARTIFACT_DESCRIPTION]);

const scriptDirectory = path.dirname(fileURLToPath(import.meta.url));
const projectDirectory = path.resolve(scriptDirectory, "..");
const backendDirectory = path.resolve(projectDirectory, "../Sub-Store/backend");
const token = process.env[TOKEN_ENV]?.trim() ?? "";
const confirmation = process.env[CONFIRM_ENV]?.trim() ?? "";
const startedAt = Date.now();
const passedChecks = [];
const createdGistIDs = [];
let backendProcess;
let backendOutput = "";
let dataDirectory;

function usage() {
  return [
    "真实 Gist 烟测默认拒绝执行。请创建专用、可销毁且具备 Gist 读写删除权限的 GitHub Token，",
    "确认该账号当前没有 Sub-Store 同名 Gist，然后显式执行：",
    `${TOKEN_ENV}=<专用Token> ${CONFIRM_ENV}=${REQUIRED_CONFIRMATION} ./Scripts/real-gist-smoke.mjs`,
    "脚本会创建并最终永久删除两个私有 Gist；禁止使用生产 Token。",
  ].join("\n");
}

function validateGuard() {
  if (!token || confirmation !== REQUIRED_CONFIRMATION) {
    const error = new Error(usage());
    error.exitCode = 2;
    throw error;
  }
  assert(token.length >= 20, `${TOKEN_ENV} 格式异常，拒绝发起网络请求`);
}

function redact(value) {
  let result = String(value ?? "");
  if (token) result = result.split(token).join("<已隐藏 Token>");
  return result.replace(
    /\b(?:token|Bearer)\s+[A-Za-z0-9_\-.]+/gi,
    "Bearer <已隐藏 Token>"
  );
}

function describeError(error) {
  const current = error?.stack ?? error;
  if (!(error instanceof AggregateError)) return String(current);
  return [current, ...error.errors.map((item) => describeError(item))].join(
    "\n---\n"
  );
}

function record(name) {
  passedChecks.push(name);
  process.stdout.write(`✓ ${name}\n`);
}

async function githubRequest(endpoint, options = {}) {
  const response = await fetch(`${GITHUB_API}${endpoint}`, {
    method: options.method ?? "GET",
    headers: {
      Accept: "application/vnd.github+json",
      Authorization: `Bearer ${token}`,
      "User-Agent": "Sub-Store-iOS-real-gist-smoke",
      "X-GitHub-Api-Version": GITHUB_API_VERSION,
      ...options.headers,
    },
    body: options.body === undefined ? undefined : JSON.stringify(options.body),
    signal: AbortSignal.timeout(30_000),
  });
  const text = await response.text();
  let value;
  try {
    value = text ? JSON.parse(text) : undefined;
  } catch {
    value = text;
  }
  if (!response.ok) {
    throw new Error(
      `GitHub API ${options.method ?? "GET"} ${endpoint} HTTP ${
        response.status
      }：${typeof value === "object" ? value?.message : value}`
    );
  }
  return { response, value };
}

async function deleteGist(id) {
  await githubRequest(`/gists/${encodeURIComponent(id)}`, { method: "DELETE" });
  const response = await fetch(
    `${GITHUB_API}/gists/${encodeURIComponent(id)}`,
    {
      headers: {
        Accept: "application/vnd.github+json",
        Authorization: `Bearer ${token}`,
        "User-Agent": "Sub-Store-iOS-real-gist-smoke",
        "X-GitHub-Api-Version": GITHUB_API_VERSION,
      },
      signal: AbortSignal.timeout(30_000),
    }
  );
  assert.equal(response.status, 404, `Gist ${id} 删除后仍可访问`);
}

async function createPrivateGist(description, files) {
  const { value } = await githubRequest("/gists", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: { description, public: false, files },
  });
  assert.equal(typeof value?.id, "string", `${description} 未返回 Gist ID`);
  createdGistIDs.push(value.id);
  assert.equal(value?.public, false, `${description} 必须是私有 Gist`);
  return value;
}

async function preflightGists() {
  const { value: user } = await githubRequest("/user");
  assert.equal(typeof user?.login, "string", "Token 未返回 GitHub 用户信息");
  const { value: gists } = await githubRequest("/gists?per_page=100&page=1");
  assert(Array.isArray(gists), "GitHub Gist 列表响应格式异常");
  const conflicts = gists.filter((gist) =>
    TARGET_DESCRIPTIONS.has(gist?.description)
  );
  assert.equal(
    conflicts.length,
    0,
    `发现 ${conflicts.length} 个既有 Sub-Store Gist，拒绝覆盖；请改用没有同名 Gist 的专用账号`
  );
  record("专用 Token 有效且不存在同名 Gist");
  return user.login;
}

async function availablePort() {
  return new Promise((resolve, reject) => {
    const server = net.createServer();
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => {
      const address = server.address();
      assert(address && typeof address === "object");
      const port = address.port;
      server.close((error) => (error ? reject(error) : resolve(port)));
    });
  });
}

async function waitForBackend(baseURL) {
  const deadline = Date.now() + 30_000;
  let lastError;
  while (Date.now() < deadline) {
    if (backendProcess?.exitCode != null) {
      throw new Error(`隔离后端提前退出，退出码 ${backendProcess.exitCode}`);
    }
    try {
      const response = await fetch(`${baseURL}/api/utils/env`, {
        signal: AbortSignal.timeout(2_000),
      });
      if (response.ok) return;
    } catch (error) {
      lastError = error;
    }
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  throw new Error(`隔离后端启动超时：${lastError?.message ?? "未知错误"}`);
}

async function request(baseURL, endpoint, options = {}) {
  const headers = { Accept: "application/json", ...options.headers };
  let body;
  if (options.body !== undefined) {
    headers["Content-Type"] = "application/json";
    body = JSON.stringify(options.body);
  }
  const response = await fetch(`${baseURL}${endpoint}`, {
    method: options.method ?? "GET",
    headers,
    body,
    signal: AbortSignal.timeout(options.timeout ?? 180_000),
  });
  const text = await response.text();
  let value;
  try {
    value = text ? JSON.parse(text) : undefined;
  } catch {
    throw new Error(
      `${options.method ?? "GET"} ${endpoint} 返回了非 JSON：${text}`
    );
  }
  return { response, value, text };
}

async function success(baseURL, endpoint, options = {}) {
  const result = await request(baseURL, endpoint, options);
  assert.equal(
    result.value?.status,
    "success",
    `${options.method ?? "GET"} ${endpoint} 失败：${result.text}`
  );
  assert(
    result.response.ok,
    `${options.method ?? "GET"} ${endpoint} HTTP ${result.response.status}`
  );
  return result.value.data;
}

async function stopBackend() {
  if (!backendProcess?.pid) return;
  const processGroup = -backendProcess.pid;
  const groupExists = () => {
    try {
      process.kill(processGroup, 0);
      return true;
    } catch (error) {
      if (error?.code === "ESRCH") return false;
      throw error;
    }
  };
  const signalGroup = (signal) => {
    try {
      process.kill(processGroup, signal);
    } catch (error) {
      if (error?.code !== "ESRCH") throw error;
    }
  };

  signalGroup("SIGTERM");
  const deadline = Date.now() + 3_000;
  while (groupExists() && Date.now() < deadline) {
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  if (groupExists()) signalGroup("SIGKILL");
}

function isolatedBackendEnvironment(port) {
  const environment = Object.fromEntries(
    Object.entries(process.env).filter(([key]) => !key.startsWith("SUB_STORE_"))
  );
  return {
    ...environment,
    SUB_STORE_DATA_BASE_PATH: dataDirectory,
    SUB_STORE_BACKEND_API_HOST: "127.0.0.1",
    SUB_STORE_BACKEND_API_PORT: String(port),
  };
}

async function run() {
  validateGuard();
  const githubUser = await preflightGists();
  const marker = `ios-gist-smoke-${Date.now()}`;
  const artifactName = `${marker}.txt`;
  const fileName = `${marker}-source`;
  const subscriptionName = `${marker}-backup`;
  const extraSubscriptionName = `${marker}-extra`;
  const firstContent = `${marker}:single`;
  const secondContent = `${marker}:batch`;

  await createPrivateGist(BACKUP_DESCRIPTION, {
    ".sub-store-smoke-owner": { content: marker },
  });
  await createPrivateGist(ARTIFACT_DESCRIPTION, {
    [ARTIFACT_PLACEHOLDER]: { content: marker },
  });
  record("创建两个专属私有 Gist");

  const port = await availablePort();
  dataDirectory = await mkdtemp(path.join(os.tmpdir(), "sub-store-ios-gist-"));
  const baseURL = `http://127.0.0.1:${port}`;
  backendProcess = spawn("pnpm", ["exec", "babel-node", "src/main.js"], {
    cwd: backendDirectory,
    detached: true,
    env: isolatedBackendEnvironment(port),
    stdio: ["ignore", "pipe", "pipe"],
  });
  backendProcess.stdout.on("data", (chunk) => {
    backendOutput += chunk;
  });
  backendProcess.stderr.on("data", (chunk) => {
    backendOutput += chunk;
  });
  await waitForBackend(baseURL);

  const environment = await success(baseURL, "/api/utils/env");
  assert.equal(environment.backend, "Node");
  assert.equal(JSON.stringify(environment).includes(token), false);
  record(`隔离 Node 后端 ${environment.version} 启动且环境不暴露 Token`);

  await success(baseURL, "/api/settings", {
    method: "PATCH",
    body: {
      gistToken: token,
      syncPlatform: "github",
      gistUpload: "base64",
      gistDownloadTokenStrategy: "keep",
      artifactSyncBatchSize: 1,
    },
  });
  const settings = await success(baseURL, "/api/settings");
  assert.equal(settings.gistToken, token);
  assert.equal(settings.artifactStoreStatus, "VALID");
  record("真实 GitHub 设置与 Artifact Store 探测");

  await success(baseURL, "/api/subs", {
    method: "POST",
    body: {
      name: subscriptionName,
      source: "local",
      content: marker,
      process: [],
    },
  });
  await success(baseURL, "/api/utils/backup?action=upload&encode=base64");
  const backupGist = await locateOwnedGist(BACKUP_DESCRIPTION);
  assert(backupGist.files?.["Sub-Store"], "远端备份缺少 Sub-Store 文件");

  await success(baseURL, "/api/subs", {
    method: "POST",
    body: {
      name: extraSubscriptionName,
      source: "local",
      content: "must disappear",
      process: [],
    },
  });
  await success(
    baseURL,
    "/api/utils/backup?action=download&tokenStrategy=keep"
  );
  const subscriptions = await success(baseURL, "/api/subs");
  assert(subscriptions.some((item) => item.name === subscriptionName));
  assert(!subscriptions.some((item) => item.name === extraSubscriptionName));
  const restoredSettings = await success(baseURL, "/api/settings");
  assert.equal(restoredSettings.gistToken, token);
  assert.equal(restoredSettings.gistDownloadTokenStrategy, "keep");
  record("Gist 备份上传、下载恢复与本地 Token 保留");

  await success(baseURL, "/api/files", {
    method: "POST",
    body: {
      name: fileName,
      type: "file",
      source: "local",
      content: firstContent,
      process: [],
    },
  });
  await success(baseURL, "/api/artifacts", {
    method: "POST",
    body: {
      name: artifactName,
      type: "file",
      source: fileName,
      platform: "JSON",
      sync: true,
      upload: true,
    },
  });
  const syncedArtifact = await success(
    baseURL,
    `/api/sync/artifact/${encodeURIComponent(artifactName)}`
  );
  assert.equal(typeof syncedArtifact.url, "string");
  assert.equal(
    await gistFileContent(ARTIFACT_DESCRIPTION, artifactName),
    firstContent
  );
  record("Artifact 单项同步与远端正文校验");

  await success(baseURL, `/api/file/${encodeURIComponent(fileName)}`, {
    method: "PATCH",
    body: { content: secondContent },
  });
  await success(baseURL, "/api/sync/artifacts");
  assert.equal(
    await gistFileContent(ARTIFACT_DESCRIPTION, artifactName),
    secondContent
  );
  record("Artifact 批量同步与远端覆盖校验");

  await success(baseURL, "/api/artifacts", {
    method: "PUT",
    body: [],
  });
  await success(baseURL, "/api/artifacts/restore");
  const restoredArtifacts = await success(baseURL, "/api/artifacts");
  const restoredArtifact = restoredArtifacts.find(
    (item) => item.name === artifactName
  );
  assert.equal(typeof restoredArtifact?.url, "string");
  const deletion = await success(
    baseURL,
    `/api/artifact/${encodeURIComponent(artifactName)}?mode=permanent`,
    { method: "DELETE" }
  );
  assert.equal(deletion.remote.attempted, true);
  assert.equal(deletion.remote.status, "placeholder_retained");
  const artifactGist = await locateOwnedGist(ARTIFACT_DESCRIPTION);
  assert.deepEqual(Object.keys(artifactGist.files ?? {}), [
    ARTIFACT_PLACEHOLDER,
  ]);
  record("Artifact 远端恢复、删除与占位文件保留");

  return {
    status: "passed",
    backendVersion: environment.version,
    githubUser,
    checks: passedChecks.length,
    durationSeconds: Number(((Date.now() - startedAt) / 1000).toFixed(3)),
  };
}

async function locateOwnedGist(description) {
  const { value: gists } = await githubRequest("/gists?per_page=100&page=1");
  const gist = gists.find(
    (item) =>
      item.description === description && createdGistIDs.includes(item.id)
  );
  assert(gist, `找不到本次创建的 ${description}`);
  const { value } = await githubRequest(
    `/gists/${encodeURIComponent(gist.id)}`
  );
  return value;
}

async function gistFileContent(description, filename) {
  const gist = await locateOwnedGist(description);
  const file = gist.files?.[filename];
  assert(file, `${description} 缺少文件 ${filename}`);
  if (!file.truncated && typeof file.content === "string") return file.content;
  const response = await fetch(file.raw_url, {
    headers: { Authorization: `Bearer ${token}` },
    signal: AbortSignal.timeout(30_000),
  });
  assert(response.ok, `${filename} 原始内容 HTTP ${response.status}`);
  return response.text();
}

async function cleanup() {
  const errors = [];
  try {
    await stopBackend();
  } catch (error) {
    errors.push(error);
  }
  if (dataDirectory) {
    try {
      const expectedPrefix = path.join(os.tmpdir(), "sub-store-ios-gist-");
      assert(
        dataDirectory.startsWith(expectedPrefix),
        "拒绝清理非烟测临时目录"
      );
      await rm(dataDirectory, { recursive: true, force: true });
    } catch (error) {
      errors.push(error);
    }
  }
  for (const id of [...createdGistIDs].reverse()) {
    try {
      await deleteGist(id);
    } catch (error) {
      errors.push(
        new Error(`删除烟测 Gist ${id} 失败：${error.message ?? error}`)
      );
    }
  }
  if (errors.length > 0) throw new AggregateError(errors, "烟测清理失败");
}

let result;
let runError;
try {
  result = await run();
} catch (error) {
  runError = error;
}

try {
  await cleanup();
} catch (error) {
  runError = runError
    ? new AggregateError([runError, error], "真实 Gist 烟测及清理失败")
    : error;
}

if (runError) {
  process.stderr.write(
    `${redact(
      runError.exitCode === 2 ? runError.message : describeError(runError)
    )}\n`
  );
  if (backendOutput) {
    process.stderr.write(`\n隔离后端输出：\n${redact(backendOutput)}\n`);
  }
  process.exitCode = runError.exitCode ?? 1;
} else {
  record("专属 Gist、后端进程与临时数据全部清理");
  result.checks = passedChecks.length;
  result.durationSeconds = Number(((Date.now() - startedAt) / 1000).toFixed(3));
  process.stdout.write(`${JSON.stringify(result, null, 2)}\n`);
}
