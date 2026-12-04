/**
 * Remove all FTP fields from every users/{uid}/preferences/current doc.
 *
 * FloFile no longer syncs FTP. This clears leftover host / username / path
 * (and any legacy password) blobs that were uploaded before that change.
 *
 * Dry-run:
 *   node functions/scripts/scrub-ftp-from-user-prefs.js
 * Apply:
 *   node functions/scripts/scrub-ftp-from-user-prefs.js --apply
 */
const fs = require("fs");
const os = require("os");
const path = require("path");
const https = require("https");
const { execFileSync } = require("child_process");

const PROJECT = "projectflo-e99c6";
const ROOT = `https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents`;

const FTP_KEYS = [
  "ftpProfiles",
  "currentFtpProfile",
  "ftpModeEnabled",
  "ftpCompleteSoundPath",
  "ftpCompleteSoundEnabled",
];

function loadToken() {
  const file = path.join(
    os.homedir(),
    ".config",
    "configstore",
    "firebase-tools.json",
  );
  const conf = JSON.parse(fs.readFileSync(file, "utf8"));
  const refresh = conf?.tokens?.refresh_token;
  if (!refresh) throw new Error("No Firebase CLI refresh token — run firebase login");

  // Public Firebase CLI OAuth client (same as firebase-tools).
  const clientId =
    "563584335869-fgrhgmd47bqnekij5i8b5pr03ho849e6.apps.googleusercontent.com";
  const clientSecret = "j9iVZfS8kkCEFUPaAeJV0sAi";
  const body = new URLSearchParams({
    client_id: clientId,
    client_secret: clientSecret,
    refresh_token: refresh,
    grant_type: "refresh_token",
  }).toString();

  return new Promise((resolve, reject) => {
    const req = https.request(
      {
        method: "POST",
        hostname: "oauth2.googleapis.com",
        path: "/token",
        headers: {
          "Content-Type": "application/x-www-form-urlencoded",
          "Content-Length": Buffer.byteLength(body),
        },
      },
      (res) => {
        let data = "";
        res.on("data", (chunk) => (data += chunk));
        res.on("end", () => {
          try {
            const json = JSON.parse(data);
            if (!json.access_token) {
              reject(new Error(`Token refresh failed: ${data}`));
              return;
            }
            resolve(json.access_token);
          } catch (error) {
            reject(error);
          }
        });
      },
    );
    req.on("error", reject);
    req.write(body);
    req.end();
  });
}

function request(method, url, token, body) {
  return new Promise((resolve, reject) => {
    const parsed = new URL(url);
    const req = https.request(
      {
        method,
        hostname: parsed.hostname,
        path: parsed.pathname + parsed.search,
        headers: {
          Authorization: `Bearer ${token}`,
          "Content-Type": "application/json",
          ...(body ? { "Content-Length": Buffer.byteLength(body) } : {}),
        },
      },
      (res) => {
        let data = "";
        res.on("data", (chunk) => (data += chunk));
        res.on("end", () => {
          const status = res.statusCode || 0;
          if (status >= 400) {
            reject(
              new Error(`${method} ${parsed.pathname} -> ${status}: ${data}`),
            );
            return;
          }
          resolve(data ? JSON.parse(data) : {});
        });
      },
    );
    req.on("error", reject);
    if (body) req.write(body);
    req.end();
  });
}

function authUsers() {
  const out = path.join(os.tmpdir(), "flofile-users-scrub-ftp.json");
  execFileSync(
    "firebase",
    ["auth:export", out, "--format=json", `--project=${PROJECT}`],
    { stdio: ["ignore", "pipe", "pipe"] },
  );
  return JSON.parse(fs.readFileSync(out, "utf8")).users || [];
}

function summarizeFtpProfiles(field) {
  if (!field?.mapValue?.fields) return { profileCount: 0, hadPassword: false };
  const profiles = field.mapValue.fields;
  let hadPassword = false;
  for (const profile of Object.values(profiles)) {
    const data = profile?.mapValue?.fields;
    if (!data) continue;
    const password = data.password?.stringValue;
    if (typeof password === "string" && password.length > 0) {
      hadPassword = true;
      break;
    }
  }
  return { profileCount: Object.keys(profiles).length, hadPassword };
}

function scrubPrefsDoc(prefsDoc) {
  const removed = [];
  const details = {};
  if (!prefsDoc.fields) {
    return { changed: false, removed, details, doc: prefsDoc };
  }

  const prefField = prefsDoc.fields.preferences;
  const prefFields = prefField?.mapValue?.fields;
  if (!prefFields) {
    return { changed: false, removed, details, doc: prefsDoc };
  }

  for (const key of FTP_KEYS) {
    if (!(key in prefFields)) continue;
    if (key === "ftpProfiles") {
      details.ftpProfiles = summarizeFtpProfiles(prefFields[key]);
    } else if (key === "currentFtpProfile") {
      details.currentFtpProfile = prefFields[key].stringValue || null;
    } else if (prefFields[key].booleanValue != null) {
      details[key] = prefFields[key].booleanValue;
    } else if (prefFields[key].stringValue != null) {
      details[key] = prefFields[key].stringValue;
    } else {
      details[key] = true;
    }
    delete prefFields[key];
    removed.push(key);
  }

  return {
    changed: removed.length > 0,
    removed,
    details,
    doc: prefsDoc,
  };
}

async function main() {
  const apply = process.argv.includes("--apply");
  const token = await loadToken();
  const report = {
    apply,
    scannedUsers: 0,
    changedUsers: 0,
    unchangedUsers: 0,
    missingPrefs: 0,
    usersWithLegacyPassword: 0,
    users: [],
  };

  for (const user of authUsers()) {
    report.scannedUsers += 1;
    const uid = user.localId;
    const email = user.email || null;
    try {
      const prefs = await request(
        "GET",
        `${ROOT}/users/${uid}/preferences/current`,
        token,
      );
      const result = scrubPrefsDoc(prefs);
      if (!result.changed) {
        report.unchangedUsers += 1;
        continue;
      }
      report.changedUsers += 1;
      if (result.details.ftpProfiles?.hadPassword) {
        report.usersWithLegacyPassword += 1;
      }
      const entry = {
        uid,
        email,
        removed: result.removed,
        details: result.details,
      };
      report.users.push(entry);
      if (apply) {
        const now = Date.now();
        prefs.fields.updatedAtMs = { integerValue: String(now) };
        await request(
          "PATCH",
          `${ROOT}/users/${uid}/preferences/current`,
          token,
          JSON.stringify({ fields: prefs.fields }),
        );
        entry.applied = true;
        entry.updatedAtMs = now;
      }
    } catch (error) {
      const message = String(error.message || error);
      if (message.includes("404")) {
        report.missingPrefs += 1;
      } else {
        report.users.push({ uid, email, error: message });
      }
    }
  }

  console.log(JSON.stringify(report, null, 2));
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
