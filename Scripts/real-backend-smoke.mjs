#!/usr/bin/env node

import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const scriptDirectory = path.dirname(fileURLToPath(import.meta.url));
const projectDirectory = path.resolve(scriptDirectory, "..");
const backendDirectory = path.resolve(projectDirectory, "../Sub-Store/backend");
const startedAt = Date.now();
const passedChecks = [];
let backendProcess;
let dataDirectory;

function record(name) {
  passedChecks.push(name);
  process.stdout.write(`✓ ${name}\n`);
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
      const response = await fetch(`${baseURL}/api/utils/env`);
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

async function failure(baseURL, endpoint, code, options = {}) {
  const result = await request(baseURL, endpoint, options);
  assert.equal(result.value?.status, "failed", `${endpoint} 应返回业务失败`);
  assert.equal(result.value?.error?.code, code, `${endpoint} 错误码不匹配`);
  return result.value.error;
}

async function storageDownload(baseURL) {
  const response = await fetch(`${baseURL}/api/storage`);
  assert(response.ok, `/api/storage HTTP ${response.status}`);
  assert.match(
    response.headers.get("content-disposition") ?? "",
    /attachment/i
  );
  const text = await response.text();
  const value = JSON.parse(text);
  assert(value.settings && typeof value.settings === "object");
  return text;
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

async function run() {
  const port = await availablePort();
  dataDirectory = await mkdtemp(path.join(os.tmpdir(), "sub-store-ios-smoke-"));
  const baseURL = `http://127.0.0.1:${port}`;
  const prefix = `ios-smoke-${Date.now()}`;
  const names = {
    subA: `${prefix}-sub-a`,
    subARenamed: `${prefix}-sub-a-renamed`,
    subB: `${prefix}-sub-b`,
    collectionA: `${prefix}-collection-a`,
    collectionARenamed: `${prefix}-collection-a-renamed`,
    collectionB: `${prefix}-collection-b`,
    fileA: `${prefix}-file-a`,
    fileARenamed: `${prefix}-file-a-renamed`,
    fileB: `${prefix}-file-b`,
    artifactA: `${prefix}-artifact-a.yaml`,
    artifactARenamed: `${prefix}-artifact-a-renamed.yaml`,
    artifactB: `${prefix}-artifact-b.yaml`,
    marker: `${prefix}-storage-marker`,
    extra: `${prefix}-storage-extra`,
  };

  backendProcess = spawn("pnpm", ["exec", "babel-node", "src/main.js"], {
    cwd: backendDirectory,
    detached: true,
    env: {
      ...process.env,
      SUB_STORE_DATA_BASE_PATH: dataDirectory,
      SUB_STORE_BACKEND_API_HOST: "127.0.0.1",
      SUB_STORE_BACKEND_API_PORT: String(port),
    },
    stdio: ["ignore", "pipe", "pipe"],
  });
  let backendOutput = "";
  backendProcess.stdout.on("data", (chunk) => {
    backendOutput += chunk;
  });
  backendProcess.stderr.on("data", (chunk) => {
    backendOutput += chunk;
  });

  try {
    await waitForBackend(baseURL);
    const environment = await success(baseURL, "/api/utils/env?share=true");
    assert.equal(environment.backend, "Node");
    assert.equal(environment.feature?.archive, true);
    assert.equal(environment.feature?.share, true);
    record(`隔离 Node 后端 ${environment.version} 启动与能力探测`);

    await success(baseURL, "/api/settings", {
      method: "PATCH",
      body: {
        logsMaxCount: 200,
        appearanceSetting: { iconFit: "contain", iosSmokeUnknown: "preserved" },
      },
    });
    const settings = await success(baseURL, "/api/settings");
    assert.equal(settings.logsMaxCount, 200);
    assert.equal(settings.appearanceSetting.iosSmokeUnknown, "preserved");
    record("设置增量更新与未知字段保留");

    const localSubscription = (name, content) => ({
      name,
      source: "local",
      content,
      process: [],
      tag: ["ios-smoke"],
    });
    await success(baseURL, "/api/subs", {
      method: "POST",
      body: localSubscription(names.subA, "ss://YWJj@example.com:443#a"),
    });
    await success(baseURL, "/api/subs", {
      method: "POST",
      body: localSubscription(names.subB, "ss://ZGVm@example.com:443#b"),
    });
    await failure(baseURL, "/api/subs", "DUPLICATE_KEY", {
      method: "POST",
      body: localSubscription(names.subA, "duplicate"),
    });
    await success(baseURL, "/api/sort/subs", {
      method: "POST",
      body: [names.subB, names.subA],
    });
    let subscriptions = await success(baseURL, "/api/subs");
    assert.deepEqual(
      subscriptions.map((item) => item.name),
      [names.subB, names.subA]
    );
    record("Subscription 创建、重复校验与排序");

    await success(baseURL, "/api/collections", {
      method: "POST",
      body: {
        name: names.collectionA,
        subscriptions: [names.subA, names.subB],
        process: [],
        tag: ["ios-smoke"],
      },
    });
    await success(baseURL, "/api/collections", {
      method: "POST",
      body: { name: names.collectionB, subscriptions: [], process: [] },
    });
    await success(baseURL, "/api/sort/collections", {
      method: "POST",
      body: [names.collectionB, names.collectionA],
    });
    let collections = await success(baseURL, "/api/collections");
    assert.deepEqual(
      collections.map((item) => item.name),
      [names.collectionB, names.collectionA]
    );
    record("Collection 创建、读取与排序");

    await success(baseURL, "/api/files", {
      method: "POST",
      body: {
        name: names.fileA,
        type: "mihomoConfig",
        source: "local",
        sourceType: "collection",
        sourceName: names.collectionA,
        content: "proxies: []\nproxy-groups: []\n",
        process: [],
      },
    });
    await success(baseURL, "/api/files", {
      method: "POST",
      body: {
        name: names.fileB,
        type: "file",
        source: "local",
        content: "ios smoke file",
        process: [],
      },
    });
    await success(baseURL, "/api/artifacts", {
      method: "POST",
      body: {
        name: names.artifactA,
        type: "collection",
        source: names.collectionA,
        platform: "ClashMeta",
        sync: false,
        upload: false,
      },
    });
    await success(baseURL, "/api/artifacts", {
      method: "POST",
      body: {
        name: names.artifactB,
        type: "subscription",
        source: names.subB,
        platform: "JSON",
        sync: false,
        upload: false,
      },
    });

    await success(baseURL, `/api/sub/${encodeURIComponent(names.subA)}`, {
      method: "PATCH",
      body: { name: names.subARenamed, displayName: "iOS Smoke Renamed" },
    });
    let collection = await success(
      baseURL,
      `/api/collection/${encodeURIComponent(names.collectionA)}`
    );
    assert.deepEqual(collection.subscriptions, [names.subARenamed, names.subB]);
    record("Subscription 重命名与 Collection 引用级联更新");

    await success(
      baseURL,
      `/api/collection/${encodeURIComponent(names.collectionA)}`,
      { method: "PATCH", body: { name: names.collectionARenamed } }
    );
    const artifactAfterCollectionRename = await success(
      baseURL,
      `/api/artifact/${encodeURIComponent(names.artifactA)}`
    );
    const fileAfterCollectionRename = await success(
      baseURL,
      `/api/wholeFile/${encodeURIComponent(names.fileA)}`
    );
    assert.equal(
      artifactAfterCollectionRename.source,
      names.collectionARenamed
    );
    assert.equal(
      fileAfterCollectionRename.sourceName,
      names.collectionARenamed
    );
    record("Collection 重命名与 File／Artifact 引用级联更新");

    await success(baseURL, `/api/file/${encodeURIComponent(names.fileA)}`, {
      method: "PATCH",
      body: { name: names.fileARenamed, content: "proxies: []\nrules: []\n" },
    });
    await success(baseURL, "/api/sort/files", {
      method: "POST",
      body: [names.fileB, names.fileARenamed],
    });
    const files = await success(baseURL, "/api/files");
    assert.deepEqual(
      files.map((item) => item.name),
      [names.fileB, names.fileARenamed]
    );
    assert(!Object.hasOwn(files[0], "content"));
    const wholeFile = await success(
      baseURL,
      `/api/wholeFile/${encodeURIComponent(names.fileARenamed)}`
    );
    assert.equal(wholeFile.content, "proxies: []\nrules: []\n");
    record("File CRUD、摘要／完整详情分离与排序");

    await success(
      baseURL,
      `/api/artifact/${encodeURIComponent(names.artifactA)}`,
      {
        method: "PATCH",
        body: { name: names.artifactARenamed },
      }
    );
    await success(baseURL, "/api/sort/artifacts", {
      method: "POST",
      body: [names.artifactB, names.artifactARenamed],
    });
    const artifacts = await success(baseURL, "/api/artifacts");
    assert.deepEqual(
      artifacts.map((item) => item.name),
      [names.artifactB, names.artifactARenamed]
    );
    record("Artifact CRUD、重命名与排序");

    await success(
      baseURL,
      `/api/artifact/${encodeURIComponent(
        names.artifactARenamed
      )}?mode=archive`,
      { method: "DELETE" }
    );
    let archives = await success(baseURL, "/api/archives");
    let artifactArchive = archives.find(
      (entry) =>
        entry.itemType === "artifact" &&
        entry.snapshot?.name === names.artifactARenamed
    );
    assert(artifactArchive);
    await success(
      baseURL,
      `/api/archives/${encodeURIComponent(artifactArchive.id)}/restore`,
      { method: "POST" }
    );
    const restoredArtifact = await success(
      baseURL,
      `/api/artifact/${encodeURIComponent(names.artifactARenamed)}`
    );
    assert.equal(restoredArtifact.name, names.artifactARenamed);
    record("Artifact 归档与恢复");

    await success(baseURL, "/api/subs", {
      method: "POST",
      body: localSubscription(names.marker, "storage marker"),
    });
    await failure(
      baseURL,
      `/api/sub/${encodeURIComponent(names.marker)}?mode=unsupported`,
      "INVALID_DELETE_MODE",
      { method: "DELETE" }
    );
    await success(
      baseURL,
      `/api/sub/${encodeURIComponent(names.marker)}?mode=archive`,
      { method: "DELETE" }
    );
    archives = await success(baseURL, "/api/archives");
    const markerArchive = archives.find(
      (entry) =>
        entry.itemType === "sub" && entry.snapshot?.name === names.marker
    );
    assert(markerArchive);
    await success(baseURL, "/api/subs", {
      method: "POST",
      body: localSubscription(names.marker, "restore conflict"),
    });
    await failure(
      baseURL,
      `/api/archives/${encodeURIComponent(markerArchive.id)}/restore`,
      "DUPLICATE_KEY",
      { method: "POST" }
    );
    await success(
      baseURL,
      `/api/sub/${encodeURIComponent(names.marker)}?mode=permanent`,
      { method: "DELETE" }
    );
    await success(
      baseURL,
      `/api/archives/${encodeURIComponent(markerArchive.id)}/restore`,
      { method: "POST" }
    );
    record("归档删除、同名恢复冲突、保留归档与成功恢复");

    const share = await success(baseURL, "/api/token", {
      method: "POST",
      body: {
        payload: {
          type: "sub",
          name: names.marker,
          displayName: "iOS Smoke Share",
        },
        options: { mode: "count", count: 2, usedCount: 0 },
      },
    });
    assert.equal(typeof share.token, "string");
    await success(
      baseURL,
      `/api/token/${encodeURIComponent(
        share.token
      )}?type=sub&name=${encodeURIComponent(names.marker)}&mode=archive`,
      { method: "DELETE" }
    );
    archives = await success(baseURL, "/api/archives");
    const shareArchive = archives.find(
      (entry) =>
        entry.itemType === "share" && entry.snapshot?.token === share.token
    );
    assert(shareArchive);
    await success(
      baseURL,
      `/api/archives/${encodeURIComponent(shareArchive.id)}/restore`,
      { method: "POST" }
    );
    const shares = await success(
      baseURL,
      `/api/tokens?type=sub&name=${encodeURIComponent(names.marker)}`
    );
    assert(shares.some((item) => item.token === share.token));
    record("Share 创建、归档、恢复与查询");

    const backup = await storageDownload(baseURL);
    await success(baseURL, "/api/subs", {
      method: "POST",
      body: localSubscription(names.extra, "must disappear after restore"),
    });
    await failure(baseURL, "/api/storage", "INVALID_BACKUP_DATA", {
      method: "POST",
      body: { content: "not-json" },
    });
    await success(baseURL, "/api/storage", {
      method: "POST",
      body: { content: backup },
    });
    subscriptions = await success(baseURL, "/api/subs");
    assert(subscriptions.some((item) => item.name === names.marker));
    assert(!subscriptions.some((item) => item.name === names.extra));
    record("完整备份下载、非法备份拒绝与原子恢复");

    await failure(
      baseURL,
      "/api/logs?keyword=%5B&regex=true&ignoreCase=true",
      "INVALID_LOG_KEYWORD_REGEX"
    );
    const logsBeforeClear = await success(baseURL, "/api/logs?limit=200");
    assert(logsBeforeClear.total > 0);
    await success(baseURL, "/api/logs", { method: "DELETE" });
    const logsAfterClear = await success(baseURL, "/api/logs?limit=200");
    assert.equal(logsAfterClear.total, 0);
    record("日志查询、非法正则错误与破坏性清空");

    const finalCleanup = [
      ["artifact", names.artifactARenamed],
      ["artifact", names.artifactB],
      ["file", names.fileARenamed],
      ["file", names.fileB],
      ["collection", names.collectionARenamed],
      ["collection", names.collectionB],
      ["sub", names.subARenamed],
      ["sub", names.subB],
      ["sub", names.marker],
    ];
    for (const [kind, name] of finalCleanup) {
      await success(
        baseURL,
        `/api/${kind}/${encodeURIComponent(name)}?mode=permanent`,
        {
          method: "DELETE",
        }
      );
    }
    await success(
      baseURL,
      `/api/token/${encodeURIComponent(
        share.token
      )}?type=sub&name=${encodeURIComponent(names.marker)}&mode=permanent`,
      { method: "DELETE" }
    );
    archives = await success(baseURL, "/api/archives");
    for (const entry of archives) {
      await success(baseURL, `/api/archives/${encodeURIComponent(entry.id)}`, {
        method: "DELETE",
      });
    }
    assert.deepEqual(await success(baseURL, "/api/subs"), []);
    assert.deepEqual(await success(baseURL, "/api/collections"), []);
    assert.deepEqual(await success(baseURL, "/api/files"), []);
    assert.deepEqual(await success(baseURL, "/api/artifacts"), []);
    assert.deepEqual(await success(baseURL, "/api/archives"), []);
    record("永久删除与隔离数据清理");

    process.stdout.write(
      `${JSON.stringify(
        {
          status: "passed",
          backendVersion: environment.version,
          checks: passedChecks.length,
          durationSeconds: Number(((Date.now() - startedAt) / 1000).toFixed(3)),
        },
        null,
        2
      )}\n`
    );
  } catch (error) {
    process.stderr.write(`${error.stack ?? error}\n`);
    if (backendOutput)
      process.stderr.write(`\n隔离后端输出：\n${backendOutput}\n`);
    throw error;
  }
}

try {
  await run();
} finally {
  await stopBackend();
  if (dataDirectory) {
    const expectedPrefix = path.join(os.tmpdir(), "sub-store-ios-smoke-");
    assert(dataDirectory.startsWith(expectedPrefix), "拒绝清理非烟测临时目录");
    await rm(dataDirectory, { recursive: true, force: true });
  }
}
