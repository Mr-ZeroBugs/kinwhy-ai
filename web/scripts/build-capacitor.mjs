import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const WEB_ROOT = path.resolve(import.meta.dirname, "..");
const BACKUP_ROOT = path.join(WEB_ROOT, ".cap-tmp-backup");
const SERVER_ONLY_FILES = [
  "src/middleware.ts",
  "src/app/auth/callback/route.ts",
  "src/app/meal/[id]/page.tsx",
];

function ensureDir(dirPath) {
  fs.mkdirSync(dirPath, { recursive: true });
}

function moveFile(src, dest) {
  ensureDir(path.dirname(dest));
  fs.renameSync(src, dest);
}

function restoreBackups() {
  if (!fs.existsSync(BACKUP_ROOT)) return;

  for (const relPath of SERVER_ONLY_FILES) {
    const backupFile = path.join(BACKUP_ROOT, relPath);
    const originalFile = path.join(WEB_ROOT, relPath);
    if (fs.existsSync(backupFile)) {
      moveFile(backupFile, originalFile);
    }
  }

  fs.rmSync(BACKUP_ROOT, { recursive: true, force: true });
}

function stripExportOnnxModels() {
  const outModelsDir = path.join(WEB_ROOT, "out", "models");
  if (!fs.existsSync(outModelsDir)) return;
  for (const entry of fs.readdirSync(outModelsDir)) {
    if (entry.toLowerCase().endsWith(".onnx")) {
      fs.rmSync(path.join(outModelsDir, entry), { force: true });
    }
  }
}

function copyNativeOnnxAssets() {
  const androidDir = path.join(WEB_ROOT, "android");
  if (!fs.existsSync(androidDir)) return;

  const srcDir = path.join(WEB_ROOT, "public", "models");
  const destDir = path.join(androidDir, "app", "src", "main", "assets", "models");
  ensureDir(destDir);

  for (const fileName of ["segformer_v8_fp16.onnx", "model.json"]) {
    const src = path.join(srcDir, fileName);
    const dest = path.join(destDir, fileName);
    if (!fs.existsSync(src)) {
      throw new Error(`Missing model asset: ${src}`);
    }
    const srcStat = fs.statSync(src);
    if (fs.existsSync(dest)) {
      const destStat = fs.statSync(dest);
      if (
        destStat.size === srcStat.size &&
        Math.abs(destStat.mtimeMs - srcStat.mtimeMs) < 1
      ) {
        continue;
      }
    }
    fs.copyFileSync(src, dest);
    fs.utimesSync(dest, srcStat.atime, srcStat.mtime);
  }
}

function runCommand(cmd, args, extraEnv = {}) {
  const result = spawnSync(cmd, args, {
    cwd: WEB_ROOT,
    stdio: "inherit",
    shell: process.platform === "win32",
    env: { ...process.env, ...extraEnv },
  });
  if (result.error) {
    throw result.error;
  }
  if (result.status !== 0) {
    process.exit(result.status ?? 1);
  }
}

const skipSync = process.argv.includes("--skip-sync");

// Recover any leftover backup files from an interrupted previous run before starting.
restoreBackups();

// Clean stale Next.js type/export artifacts so removed server routes don't linger in .next/types.
fs.rmSync(path.join(WEB_ROOT, ".next"), { recursive: true, force: true });
fs.rmSync(path.join(WEB_ROOT, "out"), { recursive: true, force: true });

try {
  for (const relPath of SERVER_ONLY_FILES) {
    const originalFile = path.join(WEB_ROOT, relPath);
    const backupFile = path.join(BACKUP_ROOT, relPath);
    if (fs.existsSync(originalFile)) {
      moveFile(originalFile, backupFile);
    }
  }

  runCommand("npx", ["next", "build"], {
    CAPACITOR_BUILD: "1",
    NEXT_PUBLIC_CAPACITOR: "1",
  });
} finally {
  restoreBackups();
}

// Keep .onnx out of out/models/ so cap sync does not bundle a second 53 MB copy in assets/public/models/.
stripExportOnnxModels();
copyNativeOnnxAssets();

const androidDir = path.join(WEB_ROOT, "android");
if (!skipSync && fs.existsSync(androidDir)) {
  runCommand("npx", ["cap", "sync", "android"]);
}
