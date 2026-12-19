import fs from 'node:fs';
import path from 'node:path';
import EmbeddedPostgres from 'embedded-postgres';

const PORT = 55433;
const DB = 'choice_test';
const URL = `postgres://choice:choice@127.0.0.1:${PORT}/${DB}`;

export async function setup(): Promise<() => Promise<void>> {
  process.env.DATABASE_URL = URL;
  process.env.NODE_ENV = 'test';
  const dataDir = path.resolve(process.cwd(), '.pgtest');
  fs.rmSync(dataDir, { recursive: true, force: true });

  const pg = new EmbeddedPostgres({
    databaseDir: dataDir,
    port: PORT,
    user: 'choice',
    password: 'choice',
    persistent: false,
    autoRehydrateSymlinks: true,
    onLog: () => undefined,
    onError: () => undefined,
  });
  await pg.initialise();
  await pg.start();
  await pg.createDatabase(DB);

  const client = pg.getPgClient(DB);
  await client.connect();
  const migrationsDir = path.resolve(process.cwd(), 'migrations');
  const files = fs.readdirSync(migrationsDir).filter((f) => f.endsWith('.sql')).sort();
  for (const file of files) {
    const sql = fs.readFileSync(path.join(migrationsDir, file), 'utf8');
    await client.query(sql);
  }
  await client.end();

  return async () => {
    await pg.stop().catch(() => undefined);
    fs.rmSync(dataDir, { recursive: true, force: true });
  };
}
