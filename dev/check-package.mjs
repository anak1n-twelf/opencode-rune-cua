// Package checks for opencode plugin add: the root package.json must carry the real version and
// point at files that are shipped in the package. Plain Node, no dependencies.
import { existsSync, readFileSync, statSync } from 'node:fs';
import { basename, dirname, join, relative, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('..', import.meta.url));
const errors = [];
function check(ok, message) {
	if (!ok) errors.push(message);
}

const pkg = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8'));
const toml = readFileSync(join(root, 'plugin.toml'), 'utf8');
const version = /^version\s*=\s*"([^"]+)"/m.exec(toml)?.[1];
const id = /^id\s*=\s*"([^"]+)"/m.exec(toml)?.[1];

check(typeof pkg.name === 'string' && pkg.name === pkg.name.toLowerCase(), 'package.json name must be lower case');
check(pkg.name === basename(root).toLowerCase(), 'package.json name must be the repository name in lower case');
check(typeof version === 'string' && version !== '', 'plugin.toml has a version');
check(pkg.version === version, 'package.json version ' + pkg.version + ' must match plugin.toml version ' + version);
check(pkg.license === 'MIT' && existsSync(join(root, 'LICENSE')), 'package.json license must be MIT and LICENSE must exist');
check(pkg.type === undefined || pkg.type === 'commonjs', 'no "type": "module" at the root: the GUI .js files are CommonJS');

const exports = pkg.exports ?? {};
const gui = exports['./gui-experimental'];
check(typeof gui === 'string' && basename(gui) === 'plugin.toml', 'exports["./gui-experimental"] must point at plugin.toml');
check(gui === './plugin.toml', 'plugin.toml is at the repository root, so the export must be ./plugin.toml');
for (const [key, target] of Object.entries(exports)) {
	const paths = typeof target === 'string' ? [target] : Object.values(target ?? {});
	for (const path of paths) {
		check(existsSync(join(root, path)), 'export "' + key + '" target does not exist: ' + path);
	}
}

check(Array.isArray(pkg.files) && pkg.files.length > 0, 'package.json needs a files list');
for (const entry of pkg.files ?? []) {
	check(existsSync(join(root, entry)), 'files entry does not exist: ' + entry);
}

// What the GUI loads at runtime and the optional pieces shipped beside it.
const runtime = [
	'plugin.toml', 'app.js', 'init.js', 'overlay.js', 'targets.js',
	'locales/en.json', 'locales/es.json', 'mcp/proxy.mjs', 'skill/computer-use/SKILL.md',
	'LICENSE', 'README.md', 'CHANGELOG.md',
];
const covered = (file) => (pkg.files ?? []).some((entry) => {
	const clean = entry.replace(/^\.\//, '').replace(/\/$/, '');
	return file === clean || file.startsWith(clean + '/');
});
for (const file of runtime) {
	check(existsSync(join(root, file)), 'runtime file missing from the repository: ' + file);
	check(covered(file), 'files list does not cover runtime file: ' + file);
}

// The GUI halves require @opencode/plugin and @opencode/ui, which the desktop app provides at load time.
// Installing them with the package is not needed and makes plugin add slow, so keep them out.
check(!pkg.dependencies?.['@opencode/plugin'], 'do not add @opencode/plugin: the desktop GUI host provides it');
check(!pkg.dependencies?.['@opencode/ui'], 'do not add @opencode/ui: the desktop GUI host provides it');

if (errors.length) {
	for (const error of errors) console.error('FAIL ' + error);
	process.exit(1);
}
console.log('package.json checks passed (' + pkg.name + ' ' + pkg.version + ', id ' + id + ')');
