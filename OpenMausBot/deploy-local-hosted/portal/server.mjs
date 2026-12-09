#!/usr/bin/env node
// Minimal handoff-v1 identity service for a local hosted-workspace deployment.
// It is deliberately small and dependency-free: it proves the workspace-side
// contract, not production identity. Replace it with your real IdP/portal.
import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { createServer } from "node:http";

const PORT = Number(process.env.PORT || 3000);
const WORKSPACE = process.env.PORTAL_WORKSPACE || "local";
const ORIGIN = (process.env.WORKSPACE_ORIGIN || "").replace(/\/+$/, "");
const PASSWORD = process.env.PORTAL_PASSWORD || "";
const DEFAULT_EMAIL = process.env.PORTAL_DEFAULT_EMAIL || "admin@example.test";

const CONTRACT_VERSION = 1;
const CODE_TTL_MS = 5 * 60_000;
const GRANT_TTL_MS = 24 * 60 * 60_000;
const MAX_BODY = 16 * 1024;
const MAX_PENDING = 1_000;
const MAX_GRANTS = 10_000;
const B64URL43 = /^[A-Za-z0-9_-]{43}$/;
const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;

if (!ORIGIN) {
  console.error("WORKSPACE_ORIGIN is required (for example https://localhost:18443)");
  process.exit(1);
}
if (!PASSWORD) {
  console.error("PORTAL_PASSWORD is required");
  process.exit(1);
}

/** code -> { challenge, email, role, expiresAt } */
const pending = new Map();
/** grant -> { email, role, createdAt, expiresAt } */
const grants = new Map();

const now = () => Date.now();
const random43 = () => randomBytes(32).toString("base64url");
const sha256url = (value) => createHash("sha256").update(value).digest("base64url");

function equal(a, b) {
  const x = Buffer.from(String(a));
  const y = Buffer.from(String(b));
  return x.length === y.length && timingSafeEqual(x, y);
}

function prune() {
  const t = now();
  for (const [code, entry] of pending) if (entry.expiresAt <= t) pending.delete(code);
  for (const [grant, entry] of grants) if (entry.expiresAt <= t) grants.delete(grant);
}

function baseHeaders(res, extra = {}) {
  res.setHeader("cache-control", "no-store");
  res.setHeader("referrer-policy", "no-referrer");
  res.setHeader("x-content-type-options", "nosniff");
  for (const [name, value] of Object.entries(extra)) res.setHeader(name, value);
}

function sendJson(res, status, body) {
  baseHeaders(res, { "content-type": "application/json; charset=utf-8" });
  res.writeHead(status);
  res.end(JSON.stringify(body));
}

function sendHtml(res, status, body) {
  baseHeaders(res, {
    "content-type": "text/html; charset=utf-8",
    "content-security-policy": "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'",
  });
  res.writeHead(status);
  res.end(body);
}

function redirect(res, location) {
  baseHeaders(res, { location });
  res.writeHead(302);
  res.end();
}

function escapeHtml(value) {
  return String(value).replace(/[&<>"']/g, (c) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  })[c]);
}

function page(title, body) {
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${escapeHtml(title)}</title>
<style>
  :root { color-scheme: light dark; }
  body { font: 15px/1.5 system-ui, sans-serif; max-width: 34rem; margin: 3rem auto; padding: 0 1rem; }
  label { display: block; margin: 1rem 0 .3rem; }
  input, select, button { font: inherit; width: 100%; box-sizing: border-box; padding: .55rem .65rem; }
  button { margin-top: 1.2rem; cursor: pointer; }
  .note { margin-top: 1.5rem; opacity: .75; font-size: .9em; }
  code { overflow-wrap: anywhere; }
</style></head><body>${body}</body></html>`;
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    req.on("data", (chunk) => {
      size += chunk.length;
      if (size > MAX_BODY) {
        reject(new Error("request body too large"));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => resolve(Buffer.concat(chunks).toString("utf8")));
    req.on("error", reject);
  });
}

function formValue(params, name) {
  const value = params.get(name);
  return typeof value === "string" ? value.trim() : "";
}

function validWorkspace(value) {
  return value === WORKSPACE;
}

function validEmail(value) {
  return value.length <= 320 && EMAIL.test(value);
}

function validRole(value) {
  return value === "admin" || value === "member";
}

function contractOk(value) {
  // v1 accepts an omitted version for legacy clients; anything else is a mismatch.
  return value === undefined || value === CONTRACT_VERSION;
}

function mismatch(res) {
  sendJson(res, 409, { contractVersion: CONTRACT_VERSION, error: "HOSTED_CONTRACT_MISMATCH" });
}

function connectForm({ state, challenge, error = "" }) {
  return page("Sign in to the workspace", `
    <h1>Workspace sign-in</h1>
    <p>Local development identity service for workspace <code>${escapeHtml(WORKSPACE)}</code>.</p>
    ${error ? `<p role="alert"><strong>${escapeHtml(error)}</strong></p>` : ""}
    <form method="post" action="/connect">
      <input type="hidden" name="workspace" value="${escapeHtml(WORKSPACE)}">
      <input type="hidden" name="state" value="${escapeHtml(state)}">
      <input type="hidden" name="challenge" value="${escapeHtml(challenge)}">
      <label for="email">Email</label>
      <input id="email" name="email" type="email" value="${escapeHtml(DEFAULT_EMAIL)}" required autocomplete="username">
      <label for="role">Role</label>
      <select id="role" name="role">
        <option value="admin">admin</option>
        <option value="member">member</option>
      </select>
      <label for="password">Portal password</label>
      <input id="password" name="password" type="password" required autocomplete="current-password">
      <button type="submit">Sign in</button>
    </form>
    <p class="note">This page is for local development. Put a real identity provider here for production.</p>
  `);
}

async function handleConnectGet(req, res, url) {
  const workspace = url.searchParams.get("workspace") || "";
  const state = url.searchParams.get("state") || "";
  const challenge = url.searchParams.get("challenge") || "";
  if (!validWorkspace(workspace)) return sendHtml(res, 400, page("Invalid workspace", "<h1>Invalid workspace</h1>"));
  if (!B64URL43.test(state) || !B64URL43.test(challenge)) {
    return sendHtml(res, 400, page("Invalid request", "<h1>Invalid sign-in request</h1>"));
  }
  sendHtml(res, 200, connectForm({ state, challenge }));
}

async function handleConnectPost(req, res) {
  let params;
  try {
    params = new URLSearchParams(await readBody(req));
  } catch {
    return sendHtml(res, 413, page("Request too large", "<h1>Request too large</h1>"));
  }
  const workspace = formValue(params, "workspace");
  const state = formValue(params, "state");
  const challenge = formValue(params, "challenge");
  const email = formValue(params, "email").toLowerCase();
  const role = formValue(params, "role");
  const password = formValue(params, "password");

  if (!equal(password, PASSWORD)) {
    return sendHtml(res, 401, connectForm({ state, challenge, error: "Wrong portal password." }));
  }
  if (!validWorkspace(workspace)) return sendHtml(res, 400, page("Invalid workspace", "<h1>Invalid workspace</h1>"));
  if (!B64URL43.test(state) || !B64URL43.test(challenge)) {
    return sendHtml(res, 400, page("Invalid request", "<h1>Invalid sign-in request</h1>"));
  }
  if (!validEmail(email)) return sendHtml(res, 400, connectForm({ state, challenge, error: "Enter a valid email address." }));
  if (!validRole(role)) return sendHtml(res, 400, connectForm({ state, challenge, error: "Choose a valid role." }));

  prune();
  if (pending.size >= MAX_PENDING) {
    return sendHtml(res, 429, page("Too many sign-ins", "<h1>Too many sign-ins</h1><p>Try again shortly.</p>"));
  }

  const code = random43();
  pending.set(code, { challenge, email, role, expiresAt: now() + CODE_TTL_MS });
  const target = new URL("/api/auth/hosted/callback", ORIGIN);
  target.searchParams.set("state", state);
  target.searchParams.set("code", code);
  redirect(res, target.href);
}

async function handleConsume(req, res) {
  let body;
  try {
    body = JSON.parse(await readBody(req));
  } catch {
    return sendJson(res, 400, { error: "invalid JSON" });
  }
  if (!contractOk(body?.contractVersion)) return mismatch(res);
  if (!validWorkspace(body?.workspace)) return sendJson(res, 400, { error: "unknown workspace" });

  const code = typeof body?.code === "string" ? body.code : "";
  const verifier = typeof body?.verifier === "string" ? body.verifier : "";
  if (!B64URL43.test(code) || !B64URL43.test(verifier)) return sendJson(res, 401, { error: "invalid code" });

  prune();
  const entry = pending.get(code);
  if (!entry || entry.expiresAt <= now()) return sendJson(res, 401, { error: "invalid or expired code" });
  if (!equal(sha256url(verifier), entry.challenge)) return sendJson(res, 401, { error: "verifier mismatch" });

  pending.delete(code); // single use, consumed before issuing anything
  if (grants.size >= MAX_GRANTS) {
    const oldest = grants.keys().next().value;
    if (oldest) grants.delete(oldest);
  }
  const grant = random43();
  const issuedAt = now();
  grants.set(grant, {
    email: entry.email,
    role: entry.role,
    createdAt: issuedAt,
    expiresAt: issuedAt + GRANT_TTL_MS,
  });
  sendJson(res, 200, {
    contractVersion: CONTRACT_VERSION,
    email: entry.email,
    role: entry.role,
    grant,
  });
}

async function handleCheck(req, res) {
  let body;
  try {
    body = JSON.parse(await readBody(req));
  } catch {
    return sendJson(res, 400, { error: "invalid JSON" });
  }
  if (!contractOk(body?.contractVersion)) return mismatch(res);
  if (!validWorkspace(body?.workspace)) return sendJson(res, 400, { error: "unknown workspace" });

  const grant = typeof body?.grant === "string" ? body.grant : "";
  if (!B64URL43.test(grant)) return sendJson(res, 401, { error: "invalid grant" });

  prune();
  const entry = grants.get(grant);
  if (!entry || entry.expiresAt <= now()) return sendJson(res, 401, { error: "unknown or expired grant" });
  sendJson(res, 200, {
    contractVersion: CONTRACT_VERSION,
    email: entry.email,
    role: entry.role,
  });
}

function handlePeople(req, res, url) {
  const workspace = url.searchParams.get("workspace");
  if (workspace !== null && !validWorkspace(workspace)) {
    return sendHtml(res, 400, page("Invalid workspace", "<h1>Invalid workspace</h1>"));
  }
  prune();
  const people = [...grants.values()]
    .sort((a, b) => a.email.localeCompare(b.email))
    .map((entry) => `<tr><td>${escapeHtml(entry.email)}</td><td>${escapeHtml(entry.role)}</td></tr>`)
    .join("");
  sendHtml(res, 200, page("Workspace people", `
    <h1>Workspace people</h1>
    <p>Active portal grants for <code>${escapeHtml(WORKSPACE)}</code>. Grant tokens are never shown.</p>
    <table><thead><tr><th>Email</th><th>Role</th></tr></thead><tbody>${people || "<tr><td colspan=\"2\">Nobody signed in yet.</td></tr>"}</tbody></table>
  `));
}

const server = createServer(async (req, res) => {
  try {
    const url = new URL(req.url || "/", "http://portal.invalid");
    if (req.method === "GET" && url.pathname === "/healthz") {
      prune();
      return sendJson(res, 200, { ok: true, workspace: WORKSPACE, pending: pending.size, grants: grants.size });
    }
    if (req.method === "GET" && url.pathname === "/connect") return await handleConnectGet(req, res, url);
    if (req.method === "POST" && url.pathname === "/connect") return await handleConnectPost(req, res);
    if (req.method === "POST" && url.pathname === "/api/handoff/consume") return await handleConsume(req, res);
    if (req.method === "POST" && url.pathname === "/api/handoff/check") return await handleCheck(req, res);
    if (req.method === "GET" && url.pathname === "/people") return handlePeople(req, res, url);
    sendJson(res, 404, { error: "not found" });
  } catch (error) {
    console.error("portal error:", error instanceof Error ? error.message : String(error));
    if (!res.headersSent) sendJson(res, 500, { error: "internal error" });
    else res.end();
  }
});

server.listen(PORT, "127.0.0.1", () => {
  console.log(`portal listening on 127.0.0.1:${PORT} for workspace ${WORKSPACE}`);
});

for (const signal of ["SIGTERM", "SIGINT"]) {
  process.on(signal, () => server.close(() => process.exit(0)));
}
