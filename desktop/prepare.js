// Prepares desktop/ for electron-builder (run by .github/workflows/build-exe.yml).
//
//   node desktop/prepare.js find-site   prints the folder that holds the built site
//   node desktop/prepare.js configure   writes the app name, version and build settings
//
// Site folder: firebase.json hosting public (if set), else a build output folder
// (dist, build, out) when package.json has a build script, else public/.
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const readJson = (p) => { try { return JSON.parse(fs.readFileSync(p, 'utf8')); } catch { return null; } };
const isDir = (p) => { try { return fs.statSync(p).isDirectory(); } catch { return false; } };
const hasIndex = (p) => { try { return fs.statSync(path.join(p, 'index.html')).isFile(); } catch { return false; } };

function hostingPublic() {
  const cfg = readJson(path.join(root, 'firebase.json'));
  if (!cfg || !cfg.hosting) return '';
  const h = Array.isArray(cfg.hosting) ? cfg.hosting[0] : cfg.hosting;
  return h && typeof h.public === 'string' ? h.public : '';
}

function findSite() {
  const pkg = readJson(path.join(root, 'package.json'));
  const hasBuild = !!(pkg && pkg.scripts && pkg.scripts.build);
  const candidates = [];
  const fb = hostingPublic();
  if (fb) candidates.push(fb);
  if (hasBuild) candidates.push('dist', 'build', 'out');
  candidates.push('public');
  for (const c of candidates) {
    const p = path.resolve(root, c);
    if (isDir(p) && hasIndex(p)) return c;
  }
  for (const c of candidates) {
    if (isDir(path.resolve(root, c))) return c;
  }
  return '';
}

function safeName(s) {
  return String(s || 'app').replace(/[^A-Za-z0-9._-]+/g, '-').replace(/^-+|-+$/g, '') || 'app';
}

function configure() {
  const site = process.env.SITE_DIR || findSite();
  if (!site) throw new Error('No site folder found (looked for public/ and build output folders).');
  const siteAbs = path.resolve(root, site);
  if (!hasIndex(siteAbs)) throw new Error('Site folder ' + site + ' has no index.html.');

  const appName = safeName(process.env.APP_NAME || path.basename(root));
  const rootPkg = readJson(path.join(root, 'package.json'));
  let version = rootPkg && typeof rootPkg.version === 'string' ? rootPkg.version.trim().replace(/^v/, '') : '';
  if (!/^\d+\.\d+\.\d+/.test(version)) version = '0.0.' + String(process.env.RUN_NUMBER || '0').replace(/\D/g, '');
  version = version.split('+')[0];

  const pkgPath = path.join(__dirname, 'package.json');
  const pkg = readJson(pkgPath) || {};
  pkg.version = version;
  pkg.build = {
    appId: 'com.ncvbot.' + appName.toLowerCase().replace(/[^a-z0-9]/g, ''),
    productName: appName,
    directories: { output: 'release' },
    files: ['main.js', 'site/**/*', 'package.json'],
    asar: true,
    win: { target: [{ target: 'portable', arch: ['x64'] }, { target: 'nsis', arch: ['x64'] }] },
    portable: { artifactName: appName + '-' + version + '-portable.exe' },
    nsis: { artifactName: appName + '-' + version + '-setup.exe', oneClick: false, allowToChangeInstallationDirectory: true },
  };
  fs.writeFileSync(pkgPath, JSON.stringify(pkg, null, 2) + '\n');

  const dest = path.join(__dirname, 'site');
  fs.rmSync(dest, { recursive: true, force: true });
  fs.cpSync(siteAbs, dest, { recursive: true });
  console.log('App ' + appName + ' ' + version + ' from ' + site + '/');
}

const cmd = process.argv[2];
try {
  if (cmd === 'find-site') {
    const s = findSite();
    if (!s) { console.error('No site folder found.'); process.exit(1); }
    console.log(s);
  } else if (cmd === 'configure') {
    configure();
  } else {
    console.error('Usage: node desktop/prepare.js find-site|configure');
    process.exit(2);
  }
} catch (err) {
  console.error(err.message || String(err));
  process.exit(1);
}
