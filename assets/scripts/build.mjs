import { cp, mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const output = resolve(root, '../priv/static/assets');
const temporary = await mkdtemp(join(tmpdir(), 'aapv-assets-'));
try {
  const result = spawnSync(process.execPath, [join(root, 'node_modules/typescript/bin/tsc'), '-p', join(root, 'tsconfig.build.json'), '--outDir', temporary], { stdio: 'inherit' });
  if (result.status !== 0) throw new Error('Native TypeScript build failed');
  await mkdir(output, { recursive: true });
  await cp(join(temporary, 'owner.js'), join(output, 'owner.js'));
  await cp(join(temporary, 'owner_assistant.js'), join(output, 'owner_assistant.js'));
  const widget = join(output, 'widget/v2');
  await mkdir(widget, { recursive: true });
  for (const name of ['index', 'view', 'state', 'types', 'transport', 'public_transport', 'owner_transport', 'placement', 'locales']) {
    await cp(join(temporary, 'widget', `${name}.js`), join(widget, `${name}.js`));
  }
  await cp(join(root, 'css/widget.css'), join(widget, 'widget.css'));
  await cp(join(root, 'css/tokens.css'), join(output, 'tokens.css'));
  await cp(join(root, 'css/owner.css'), join(output, 'owner.css'));
  await writeFile(join(output, 'build.json'), JSON.stringify({ format: 1, entries: ['owner.js', 'owner_assistant.js', 'owner.css', 'tokens.css', 'widget/v2/index.js'] }) + '\n');
  console.log('Built owner and shared widget browser assets');
} finally {
  await rm(temporary, { recursive: true, force: true });
}
