#!/usr/bin/env node
/**
 * repo-stats: a README card with how much code is in a repo and how many Claude Code tokens went into it.
 * One file, no dependencies, Node 18+. To use it in another repo, copy this file there and run:
 *
 *   node scripts/repo-stats.mjs           update the card (the first run also adds it to README.md)
 *   node scripts/repo-stats.mjs --hook    update it on every commit made in this clone
 *
 * Code: tracked files, without docs, data, lock files and minified files (SKIP below).
 * Tokens: Claude Code's logs on this computer, counting replies made while it was working inside this repo's folder. Claude Code deletes old
 * logs, so daily totals are kept in .repo-stats/tokens.json: commit it. It holds dates and counts only. Several computers add up.
 */
import {execFileSync} from 'node:child_process';
import {createHash, randomUUID} from 'node:crypto';
import {chmodSync, createReadStream, existsSync, mkdirSync, readFileSync, readdirSync, realpathSync, writeFileSync} from 'node:fs';
import {homedir} from 'node:os';
import path from 'node:path';
import {createInterface} from 'node:readline';
import {fileURLToPath} from 'node:url';

const SKIP = /\.(md|mdx|txt|csv|tsv|json|jsonl|svg|lock|map|snap)$|\.min\.(js|css)$|(^|\/)(pnpm-lock\.yaml|go\.sum)$|(^|\/)(node_modules|vendor|dist)\//i;
const git = (...args) => execFileSync('git', args, {encoding: 'utf8', maxBuffer: 1 << 30, input: '', stdio: ['pipe', 'pipe', 'ignore']}).trim();
const root = realpathSync(git('rev-parse', '--show-toplevel'));
process.chdir(root);
const out = path.join(root, '.repo-stats'), ledgerFile = path.join(out, 'tokens.json');

/* ---------- code ---------- */
const numstat = (...args) => {
  const sum = {added: 0, removed: 0, files: 0};
  for (const line of git('-c', 'core.quotePath=false', ...args, '--numstat', '--no-renames').split('\n')) {
    const [a, r, file] = line.split('\t');
    if (!file || a === '-' || SKIP.test(file)) continue; // '-' is a binary file
    sum.added += +a; sum.removed += +r; sum.files++;
  }
  return sum;
};
function code() {
  const now = numstat('diff', '--cached', git('hash-object', '-t', 'tree', '--stdin')); // everything tracked, including what is staged
  let past = {added: 0, removed: 0}, commits = 0;
  try { commits = +git('rev-list', '--count', '--no-merges', 'HEAD'); past = numstat('log', '--no-merges', '--format='); } catch { return {...now, lines: now.added, commits}; }
  const staged = numstat('diff', '--cached');
  if (git('rev-parse', '--is-shallow-repository') === 'true') console.warn('This is a shallow clone: lines added and commits are incomplete.');
  return {lines: now.added, files: now.files, added: past.added + staged.added, removed: past.removed + staged.removed, commits};
}

/* ---------- tokens ---------- */
const logs = (dir) => !existsSync(dir) ? [] : readdirSync(dir, {withFileTypes: true}).flatMap((e) =>
  e.isDirectory() ? logs(path.join(dir, e.name)) : e.name.endsWith('.jsonl') ? [path.join(dir, e.name)] : []);
/** Which computer and folder the counts come from, as a random-looking key, so two computers never overwrite each other's days. */
function source() {
  const file = path.join(homedir(), '.config', 'repo-stats', 'id');
  if (!existsSync(file)) { mkdirSync(path.dirname(file), {recursive: true}); writeFileSync(file, randomUUID()); }
  return createHash('sha256').update(readFileSync(file, 'utf8') + root).digest('hex').slice(0, 10);
}
async function tokens() {
  const folders = git('worktree', 'list', '--porcelain').split('\n').filter((l) => l.startsWith('worktree ')).map((l) => path.resolve(l.slice(9))).concat(root);
  const inside = (cwd) => folders.some((f) => cwd === f || cwd.startsWith(f + path.sep));
  const replies = new Map(); // one reply is logged several times while it is written, and again in resumed sessions
  for (const file of logs(path.join(process.env.CLAUDE_CONFIG_DIR || path.join(homedir(), '.claude'), 'projects'))) {
    for await (const line of createInterface({input: createReadStream(file), crlfDelay: Infinity})) {
      if (!line.includes('"usage"')) continue;
      let e; try { e = JSON.parse(line); } catch { continue; }
      const u = e.message?.usage;
      if (e.type !== 'assistant' || !u || !e.timestamp || !inside(e.cwd || '')) continue;
      const key = `${e.message.id}:${e.requestId}`, old = replies.get(key);
      const count = [u.output_tokens || 0, (u.input_tokens || 0) + (u.cache_creation_input_tokens || 0), u.cache_read_input_tokens || 0];
      replies.set(key, {day: old?.day ?? e.timestamp.slice(0, 10), count: old ? count.map((n, i) => Math.max(n, old.count[i])) : count});
    }
  }
  const ledger = existsSync(ledgerFile) ? JSON.parse(readFileSync(ledgerFile, 'utf8')) : {};
  const days = {};
  for (const {day, count} of replies.values()) days[day] = count.map((n, i) => n + (days[day]?.[i] ?? 0));
  if (replies.size) {
    const mine = ledger[source()] ??= {};
    for (const [day, count] of Object.entries(days)) mine[day] = count.map((n, i) => Math.max(n, mine[day]?.[i] ?? 0)); // logs only ever disappear
  }
  const all = Object.values(ledger).flatMap((d) => Object.entries(d)), total = (i) => all.reduce((n, [, c]) => n + c[i], 0);
  const sorted = Object.fromEntries(Object.keys(ledger).sort().map((k) => [k, Object.fromEntries(Object.entries(ledger[k]).sort(([a], [b]) => (a < b ? -1 : 1)))]));
  // One day per line: short diffs, easy merges. Each day is [written, read, read again from cache].
  const text = JSON.stringify(sorted, null, 1).replace(/\[\s+(\d+),\s+(\d+),\s+(\d+)\s+\]/g, '[$1, $2, $3]') + '\n';
  return {written: total(0), read: total(1), cached: total(2), since: all.map(([d]) => d).sort()[0], text};
}

/* ---------- card ---------- */
const short = (n) => new Intl.NumberFormat('en', {notation: 'compact', maximumFractionDigits: n >= 1e5 && n < 1e6 ? 0 : 1}).format(n);
const date = (d) => new Intl.DateTimeFormat('en-GB', {day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC'}).format(new Date(d));
const plural = (n, word) => `${short(n)} ${word}${n === 1 ? '' : 's'}`;
function card(c, t) {
  const tiles = [
    ['Lines of code', short(c.lines), `in ${plural(c.files, 'file')}`],
    ['Lines added', short(c.added), `${short(c.removed)} removed, ${plural(c.commits, 'commit')}`],
    ['Tokens Claude wrote', short(t.written), t.since ? `since ${date(t.since)}` : 'no Claude Code logs yet'],
    ['Tokens Claude read', short(t.read), `plus ${short(t.cached)} from cache`],
  ];
  const w = 200, label = tiles.map(([a, b, x]) => `${a}: ${b}, ${x}`).join('. ');
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w * 4} 116" width="${w * 4}" height="116" role="img" aria-label="${label}">
<title>${label}</title>
<style>.b{fill:#fff;stroke:#d0d7de}.d{stroke:#d0d7de}.n{fill:#1f2328;font-size:28px;font-weight:600}.l{fill:#59636e;font-size:13px}text{font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif}
@media(prefers-color-scheme:dark){.b{fill:#0d1117;stroke:#3d444d}.d{stroke:#3d444d}.n{fill:#f0f6fc}.l{fill:#9198a1}}</style>
<rect class="b" x=".5" y=".5" width="${w * 4 - 1}" height="115" rx="8"/>
${tiles.map(([a, b, x], i) => `${i ? `<path class="d" d="M${i * w} 20v76"/>` : ''}<text class="l" x="${i * w + 20}" y="34">${a}</text><text class="n" x="${i * w + 20}" y="68">${b}</text><text class="l" x="${i * w + 20}" y="92">${x}</text>`).join('\n')}
</svg>
`;
}
function addToReadme() {
  const name = readdirSync(root).find((f) => /^readme\.md$/i.test(f)) ?? 'README.md';
  const text = existsSync(name) ? readFileSync(name, 'utf8') : `# ${path.basename(root)}\n`;
  if (text.includes('.repo-stats/card.svg')) return;
  const image = '![Lines of code and Claude tokens in this repo](.repo-stats/card.svg)\n', heading = /^# .*\r?\n/m.exec(text);
  const at = heading ? heading.index + heading[0].length : 0;
  writeFileSync(name, `${text.slice(0, at)}${at ? '\n' : ''}${image}${at ? '' : '\n'}${text.slice(at)}`);
  console.log(`Added the card to ${name}.`);
}
function installHook() {
  const file = path.resolve(git('rev-parse', '--git-path', 'hooks/pre-commit')), script = path.relative(root, realpathSync(fileURLToPath(import.meta.url))).split(path.sep).join('/');
  const line = `node "${script}" >/dev/null && git add .repo-stats || true # repo-stats never blocks a commit`;
  if (existsSync(file)) return console.log(readFileSync(file, 'utf8').includes('repo-stats') ? 'The hook is already on.' : `You already have a pre-commit hook. Add this line to ${file}:\n${line}`);
  mkdirSync(path.dirname(file), {recursive: true});
  writeFileSync(file, `#!/bin/sh\n${line}\n`); chmodSync(file, 0o755);
  console.log('The card now updates on every commit in this clone.');
}

const c = code(), t = await tokens();
mkdirSync(out, {recursive: true});
writeFileSync(ledgerFile, t.text);
writeFileSync(path.join(out, 'card.svg'), card(c, t));
addToReadme();
if (process.argv.includes('--hook')) installHook();
console.log(`Code: ${c.lines} lines in ${c.files} files, ${c.added} added, ${c.removed} removed, ${c.commits} commits.\nClaude: ${t.written} tokens written, ${t.read} read, ${t.cached} read again from cache${t.since ? `, since ${t.since}` : ''}.`);
