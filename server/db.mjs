import { DatabaseSync } from "node:sqlite";
import pg from "pg";

function connect() {
  const databaseName = process.env.POSTGRES_DB || (process.env.VERCEL === "1" && process.env.POSTGRES_DATABASE);
  if (databaseName) {
    const sslMode = process.env.POSTGRES_SSLMODE || "prefer";
    const options = {
      database: databaseName, user: process.env.POSTGRES_USER,
      password: process.env.POSTGRES_PASSWORD, host: process.env.POSTGRES_HOST || "localhost",
      port: Number(process.env.POSTGRES_PORT || 5432),
      connectionTimeoutMillis: 5000,
    };
    const tls = { rejectUnauthorized: !["allow", "prefer", "require"].includes(sslMode) };
    let pool = new pg.Pool({ ...options, ssl: sslMode === "disable" || sslMode === "allow" ? false : tls });
    pool.on("error", error => console.error("Idle PostgreSQL connection failed", error.code || error.message));
    const run = async (connection, sql, args) => {
      let index = 0;
      return (await connection.query(sql.replaceAll("?", () => "$" + ++index), args)).rows;
    };
    return {
      postgres: true,
      async ready() {
        try {
          await pool.query("SELECT 1");
        } catch (error) {
          const retryWithoutTls = sslMode === "prefer" && error.message === "The server does not support SSL connections";
          const retryWithTls = sslMode === "allow" && error.code === "28000";
          if (!retryWithoutTls && !retryWithTls) throw error;
          await pool.end();
          pool = new pg.Pool({ ...options, ssl: retryWithTls ? tls : false });
          pool.on("error", poolError => console.error("Idle PostgreSQL connection failed", poolError.code || poolError.message));
          await pool.query("SELECT 1");
        }
      },
      close: () => pool.end(),
      query: (sql, args = []) => run(pool, sql, args),
      async transaction(action) {
        const client = await pool.connect();
        try {
          await client.query("BEGIN");
          const result = await action((sql, ...args) => run(client, sql, args), true);
          await client.query("COMMIT");
          return result;
        } catch (error) {
          await client.query("ROLLBACK");
          throw error;
        } finally {
          client.release();
        }
      },
    };
  }
  if (process.env.VERCEL === "1") {
    throw new Error("Vercel requires a persistent PostgreSQL database. Set POSTGRES_DB or POSTGRES_DATABASE and its connection settings.");
  }
  const sqlite = new DatabaseSync(process.env.VOID_SQLITE_PATH || "voidcinema.sqlite3");
  sqlite.exec("PRAGMA busy_timeout = 5000; PRAGMA journal_mode = WAL;");
  let pending = Promise.resolve();
  const enqueue = action => {
    const operation = pending.then(action);
    pending = operation.catch(() => {});
    return operation;
  };
  const run = (sql, args) => {
    const statement = sqlite.prepare(sql);
    const bindings = args.map(value => typeof value === "boolean" ? Number(value) : value);
    if (statement.columns().length) return statement.all(...bindings);
    statement.run(...bindings);
    return [];
  };
  return {
    postgres: false,
    close: () => sqlite.close(),
    query: (sql, args = []) => enqueue(() => run(sql, args)),
    transaction: action => enqueue(async () => {
      sqlite.exec("BEGIN IMMEDIATE");
      try {
        const result = await action((sql, ...args) => run(sql, args), false);
        sqlite.exec("COMMIT");
        return result;
      } catch (error) {
        sqlite.exec("ROLLBACK");
        throw error;
      }
    }),
  };
}

async function initialize(db) {
  await db.ready?.();
  const serial = db.postgres ? "BIGSERIAL" : "INTEGER";
  const timestamp = db.postgres ? "TIMESTAMPTZ" : "TEXT";
  // Keep the existing table and column names so no import or rewrite is required.
  await db.query(`CREATE TABLE IF NOT EXISTS accounts_user (
    id ${serial} PRIMARY KEY, password TEXT NOT NULL, last_login ${timestamp},
    is_superuser BOOLEAN NOT NULL, username TEXT NOT NULL UNIQUE, first_name TEXT NOT NULL,
    last_name TEXT NOT NULL, email TEXT NOT NULL UNIQUE, is_staff BOOLEAN NOT NULL,
    is_active BOOLEAN NOT NULL, date_joined ${timestamp} NOT NULL, full_name TEXT NOT NULL,
    email_verified BOOLEAN NOT NULL, terms_accepted_at ${timestamp}, code_hash TEXT NOT NULL,
    code_expires_at ${timestamp}, code_sent_at ${timestamp}, code_attempts INTEGER NOT NULL
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS accounts_savedmovie (
    id ${serial} PRIMARY KEY, user_id BIGINT NOT NULL REFERENCES accounts_user(id),
    movie_id BIGINT NOT NULL, kind TEXT NOT NULL, created_at ${timestamp} NOT NULL,
    UNIQUE (user_id, movie_id, kind)
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS accounts_review (
    id ${serial} PRIMARY KEY, user_id BIGINT NOT NULL REFERENCES accounts_user(id),
    movie_id BIGINT NOT NULL, rating INTEGER NOT NULL CHECK (rating BETWEEN 0 AND 100),
    summary TEXT NOT NULL, updated ${timestamp} NOT NULL, UNIQUE (user_id, movie_id)
  )`);
  await db.query("CREATE INDEX IF NOT EXISTS accounts_review_movie_lookup ON accounts_review(movie_id)");
  await db.query(`CREATE TABLE IF NOT EXISTS void_web_session (
    token_hash TEXT PRIMARY KEY, user_id BIGINT REFERENCES accounts_user(id) ON DELETE CASCADE,
    pending_email TEXT, csrf TEXT NOT NULL, expires_at BIGINT NOT NULL
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_web_rate (
    scope TEXT NOT NULL, client TEXT NOT NULL, bucket BIGINT NOT NULL, hits INTEGER NOT NULL,
    PRIMARY KEY (scope, client, bucket)
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_password_reset (
    user_id BIGINT PRIMARY KEY REFERENCES accounts_user(id) ON DELETE CASCADE,
    token_hash TEXT NOT NULL, sent_at BIGINT NOT NULL, expires_at BIGINT NOT NULL
  )`);
  if (db.postgres) {
    await db.query("ALTER TABLE void_password_reset ADD COLUMN IF NOT EXISTS attempts INTEGER NOT NULL DEFAULT 0");
  } else if (!(await db.query("PRAGMA table_info(void_password_reset)")).some(column => column.name === "attempts")) {
    try {
      await db.query("ALTER TABLE void_password_reset ADD COLUMN attempts INTEGER NOT NULL DEFAULT 0");
    } catch (error) {
      if (!/duplicate column name: attempts/i.test(error.message)) throw error;
    }
  }
  await db.query(`CREATE TABLE IF NOT EXISTS void_profile (
    user_id BIGINT PRIMARY KEY REFERENCES accounts_user(id) ON DELETE CASCADE,
    username TEXT NOT NULL UNIQUE, display_name TEXT NOT NULL,
    biography TEXT NOT NULL DEFAULT '', tastes TEXT NOT NULL DEFAULT '{}',
    visibility TEXT NOT NULL DEFAULT '{}'
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_profile_top (
    user_id BIGINT NOT NULL REFERENCES accounts_user(id) ON DELETE CASCADE,
    rank INTEGER NOT NULL CHECK (rank BETWEEN 1 AND 3), movie_id BIGINT NOT NULL,
    explanation TEXT NOT NULL, PRIMARY KEY (user_id, rank), UNIQUE(user_id, movie_id)
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_profile_media (
    user_id BIGINT NOT NULL REFERENCES accounts_user(id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK (kind IN ('photo','cover')), storage_name TEXT NOT NULL UNIQUE,
    content TEXT NOT NULL, PRIMARY KEY (user_id, kind)
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_profile_access (
    owner_id BIGINT NOT NULL REFERENCES accounts_user(id) ON DELETE CASCADE,
    viewer_id BIGINT NOT NULL REFERENCES accounts_user(id) ON DELETE CASCADE,
    blocked BOOLEAN NOT NULL, CHECK (owner_id <> viewer_id),
    PRIMARY KEY (owner_id, viewer_id)
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_profile_report (
    reporter_id BIGINT NOT NULL REFERENCES accounts_user(id) ON DELETE CASCADE,
    target_id BIGINT NOT NULL REFERENCES accounts_user(id) ON DELETE CASCADE,
    reason TEXT NOT NULL, created_at BIGINT NOT NULL, PRIMARY KEY (reporter_id, target_id)
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_film_diary (
    id TEXT PRIMARY KEY, user_id BIGINT NOT NULL REFERENCES accounts_user(id) ON DELETE CASCADE,
    movie_id BIGINT NOT NULL, watched_on TEXT NOT NULL, notes TEXT NOT NULL,
    rating INTEGER CHECK (rating BETWEEN 0 AND 100), rewatched BOOLEAN NOT NULL
  )`);
  await db.query("CREATE INDEX IF NOT EXISTS void_film_diary_owner ON void_film_diary(user_id, watched_on)");
  await db.query(`CREATE TABLE IF NOT EXISTS void_review_meta (
    user_id BIGINT NOT NULL REFERENCES accounts_user(id) ON DELETE CASCADE,
    movie_id BIGINT NOT NULL, edited BOOLEAN NOT NULL, spoiler BOOLEAN NOT NULL,
    PRIMARY KEY (user_id, movie_id),
    FOREIGN KEY (user_id, movie_id) REFERENCES accounts_review(user_id, movie_id) ON DELETE CASCADE
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_email_change (
    user_id BIGINT PRIMARY KEY REFERENCES accounts_user(id) ON DELETE CASCADE,
    new_email TEXT NOT NULL, digest TEXT NOT NULL, sent_at BIGINT NOT NULL,
    expires_at BIGINT NOT NULL, attempts INTEGER NOT NULL
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_membership_plan (
    id TEXT PRIMARY KEY, amount INTEGER NOT NULL, days INTEGER NOT NULL
  )`);
  await db.query(`INSERT INTO void_membership_plan (id, amount, days)
    VALUES ('free', 0, 0), ('plus', 4900, 30), ('infinity', 9900, 30)
    ON CONFLICT (id) DO NOTHING`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_membership_payment (
    reference TEXT PRIMARY KEY, user_id BIGINT NOT NULL REFERENCES accounts_user(id) ON DELETE CASCADE,
    plan TEXT NOT NULL REFERENCES void_membership_plan(id), amount INTEGER NOT NULL,
    invoice_id TEXT UNIQUE, status TEXT NOT NULL, created_at BIGINT NOT NULL,
    expires_at BIGINT NOT NULL, paid_at BIGINT, payment_url TEXT, qr_code TEXT
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_membership_grant (
    id TEXT PRIMARY KEY, user_id BIGINT NOT NULL REFERENCES accounts_user(id) ON DELETE CASCADE,
    plan TEXT NOT NULL REFERENCES void_membership_plan(id), starts_at BIGINT NOT NULL,
    ends_at BIGINT NOT NULL, revoked_at BIGINT
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_membership_audit (
    id TEXT PRIMARY KEY, actor_id BIGINT NOT NULL, user_id BIGINT NOT NULL,
    action TEXT NOT NULL, created_at BIGINT NOT NULL
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_membership_style (
    user_id BIGINT PRIMARY KEY REFERENCES accounts_user(id) ON DELETE CASCADE,
    accent TEXT NOT NULL
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_membership_design (
    user_id BIGINT PRIMARY KEY REFERENCES accounts_user(id) ON DELETE CASCADE,
    design TEXT NOT NULL
  )`);
  await db.query(`CREATE TABLE IF NOT EXISTS void_custom_collection (
    id TEXT PRIMARY KEY, user_id BIGINT NOT NULL REFERENCES accounts_user(id) ON DELETE CASCADE,
    title TEXT NOT NULL, movie_ids TEXT NOT NULL, created_at BIGINT NOT NULL
  )`);
  await db.query("CREATE INDEX IF NOT EXISTS void_membership_grant_owner ON void_membership_grant(user_id, ends_at)");
  await db.query("CREATE INDEX IF NOT EXISTS void_membership_payment_owner ON void_membership_payment(user_id, created_at)");
  return db;
}

export function database() {
  // Do not reuse the pre-transaction adapter from a running Next dev session.
  return globalThis.__voidCinemaProfileDatabase ??= Promise.resolve().then(async () => {
    const db = connect();
    try {
      return await initialize(db);
    } catch (error) {
      await db.close();
      throw error;
    }
  }).catch(error => {
    delete globalThis.__voidCinemaProfileDatabase;
    throw error;
  });
}

export async function closeDatabase() {
  const pending = globalThis.__voidCinemaProfileDatabase;
  if (!pending) return;
  delete globalThis.__voidCinemaProfileDatabase;
  await (await pending).close();
}

export async function query(sql, ...args) {
  return (await database()).query(sql, args);
}

export async function first(sql, ...args) {
  return (await query(sql, ...args))[0];
}

export async function transaction(action) {
  return (await database()).transaction(action);
}

export async function createUser({ email, username = email, name, password, admin = false }) {
  const time = timestampNow();
  return first(`INSERT INTO accounts_user
    (username, email, full_name, password, date_joined, terms_accepted_at, is_staff, is_superuser,
      is_active, email_verified, first_name, last_name, code_hash, code_attempts)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, TRUE, ?, '', '', '', 0)
    ON CONFLICT DO NOTHING RETURNING *`, username, email, name, password, time, admin ? null : time, admin, admin, admin);
}

// Django's SQLite timestamps use a space, not an ISO T. Keep sort order compatible.
export function timestampNow(time = Date.now()) {
  return new Date(time).toISOString().replace("T", " ").replace("Z", "");
}
