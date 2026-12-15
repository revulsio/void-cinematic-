import { randomUUID } from "node:crypto";
import sharp from "sharp";
import { member } from "./auth.mjs";
import { genreIds, HttpError, itemById } from "./catalog.mjs";
import { first, query, transaction } from "./db.mjs";
import { membership } from "./membership.mjs";

export const visibilityKeys = [
  "profile", "photo", "cover", "biography", "genres", "top", "explanations",
  "watchlist", "favorites", "watched", "reviews", "diary", "stats", "activity",
];
const setting = Object.fromEntries(visibilityKeys.map(key => [key, false]));
const usernamePattern = /^(?!member-)[a-z0-9][a-z0-9_-]{2,23}$/;
const shorthand = id => `member-${id}`;
const invalid = () => new HttpError(400, "Invalid profile information.");
const notFound = () => new HttpError(404, "This profile is private or unavailable.");
const userId = value => {
  const id = typeof value === "number" || typeof value === "string" ? Number(value) : NaN;
  if (!Number.isSafeInteger(id) || id < 1) throw invalid();
  return id;
};
function plain(value, max, min = 0) {
  if (typeof value !== "string" || value.trim().length < min || value.length > max) throw invalid();
  return value.trim();
}
function list(value, max, length) {
  if (!Array.isArray(value) || value.length > max) throw invalid();
  return [...new Set(value.map(item => plain(item, length, 1)))];
}
const parse = (source, fallback) => {
  try { return JSON.parse(source ?? "null") ?? fallback; } catch { return fallback; }
};

export async function profileRecord(id) {
  return first("SELECT * FROM void_profile WHERE user_id = ?", id);
}

export async function canVisitProfile(owner, viewer) {
  if (!viewer || !owner) return false;
  if (String(owner) === String(viewer)) return true;
  const access = await first(`SELECT blocked FROM void_profile_access
    WHERE owner_id = ? AND viewer_id = ? AND blocked = FALSE AND NOT EXISTS (
      SELECT 1 FROM void_profile_access WHERE owner_id = ? AND viewer_id = ? AND blocked = TRUE
    )`, owner, viewer, viewer, owner);
  return !!access;
}

async function movies(rows, language) {
  const result = [];
  for (let index = 0; index < rows.length; index += 8) {
    result.push(...await Promise.all(rows.slice(index, index + 8).map(async row => {
      const id = Number(row.movie_id);
      try {
        return { ...row, movie_id: id, movie: await itemById(id, language) };
      } catch (error) {
        if (!(error instanceof HttpError)) throw error;
        return { ...row, movie_id: id, movie: { id, unavailable: true } };
      }
    })));
  }
  return result;
}

async function collections(id, kind, language) {
  return movies(await query(`SELECT movie_id, created_at FROM accounts_savedmovie
    WHERE user_id = ? AND kind = ? ORDER BY created_at DESC`, id, kind), language);
}

async function statistics(id, language) {
  const watched = await query("SELECT movie_id FROM void_film_diary WHERE user_id = ?", id);
  const saved = await first(`SELECT SUM(CASE WHEN kind = 'WATCHLIST' THEN 1 ELSE 0 END) AS watchlist,
    SUM(CASE WHEN kind = 'LIKED' THEN 1 ELSE 0 END) AS favorites
    FROM accounts_savedmovie WHERE user_id = ?`, id);
  const ratings = await query(`SELECT movie_id, rating FROM accounts_review WHERE user_id = ?
    UNION ALL SELECT movie_id, rating FROM void_film_diary WHERE user_id = ? AND rating IS NOT NULL`, id, id);
  const reviews = await first("SELECT COUNT(*) AS count FROM accounts_review WHERE user_id = ?", id);
  const byMovie = new Map(ratings.map(row => [Number(row.movie_id), row.rating]));
  const unique = [...new Set(watched.map(row => Number(row.movie_id)))];
  const records = await movies(unique.map(movie_id => ({ movie_id })), language);
  const details = new Map(records.map(row => [row.movie_id, row.movie]));
  const genres = new Map();
  let duration = 0;
  let completeDuration = watched.length > 0;
  for (const entry of watched) {
    const movie = details.get(Number(entry.movie_id));
    const minutes = Number(movie?.duration || 0);
    if (minutes > 0) duration += minutes;
    else completeDuration = false;
    for (const genre of movie?.genres ?? []) genres.set(genre, (genres.get(genre) || 0) + 1);
  }
  return {
    watched: unique.length, watchlist: Number(saved.watchlist || 0),
    favorites: Number(saved.favorites || 0), reviews: Number(reviews.count),
    rated: byMovie.size, average: byMovie.size ? Math.round(
      [...byMovie.values()].reduce((total, value) => total + Number(value), 0) / byMovie.size) : null,
    genre: [...genres].sort((a, b) => b[1] - a[1])[0]?.[0],
    duration: completeDuration ? duration : null,
  };
}

export async function getProfile(context) {
  const viewer = member(context);
  const target = context.params.get("id");
  const id = target == null ? Number(viewer.id) : userId(target);
  const preview = context.params.get("preview") === "1" && String(id) === String(viewer.id);
  const owner = String(id) === String(viewer.id) && !preview;
  const row = await profileRecord(id);
  const visibility = { ...setting, ...parse(row?.visibility, {}) };
  if (!owner && (!visibility.profile || (!preview && !await canVisitProfile(id, viewer.id)))) throw notFound();
  const user = await first("SELECT id, full_name, date_joined FROM accounts_user WHERE id = ? AND is_active = TRUE", id);
  if (!user) throw notFound();
  const show = key => owner || visibility[key] === true;
  const tab = context.params.get("tab") || "overview";
  const result = { id, owner, username: row?.username ?? shorthand(id),
    display_name: row?.display_name ?? user.full_name, member_since: user.date_joined };
  const style = await membership(id);
  if (style.plan !== "free") result.membership = { plan: style.plan, accent: style.accent, design: style.design };
  if (owner) {
    result.visibility = visibility;
    result.access = await query("SELECT viewer_id AS id, blocked FROM void_profile_access WHERE owner_id = ? ORDER BY viewer_id", id);
  }
  if (tab === "overview") {
    const tastes = parse(row?.tastes, {});
    if (show("biography")) {
      result.biography = row?.biography ?? "";
      result.actors = tastes.actors ?? [];
      result.directors = tastes.directors ?? [];
    }
    if (show("genres")) result.genres = tastes.genres ?? [];
    if (show("photo") || show("cover")) {
      for (const kind of ["photo", "cover"]) {
        if (show(kind)) result[kind] = (await first(
          "SELECT content FROM void_profile_media WHERE user_id = ? AND kind = ?", id, kind))?.content;
      }
    }
    if (show("top")) {
      const rows = await query("SELECT rank, movie_id, explanation FROM void_profile_top WHERE user_id = ? ORDER BY rank", id);
      result.top = await movies(rows.map(({ explanation, ...film }) =>
        show("explanations") ? { ...film, explanation } : film), context.language);
    }
    if (show("stats")) result.stats = await statistics(id, context.language);
    if (show("activity")) {
      const recent = await first("SELECT watched_on FROM void_film_diary WHERE user_id = ? ORDER BY watched_on DESC LIMIT 1", id);
      if (recent) result.activity = recent.watched_on;
    }
  } else if (["watchlist", "favorites"].includes(tab) && show(tab)) {
    result.items = await collections(id, tab === "watchlist" ? "WATCHLIST" : "LIKED", context.language);
  } else if (tab === "reviews" && show(tab)) {
    result.items = await movies(await query(`SELECT r.movie_id, r.rating, r.summary, r.updated, m.edited, m.spoiler
      FROM accounts_review r LEFT JOIN void_review_meta m ON m.user_id = r.user_id AND m.movie_id = r.movie_id
      WHERE r.user_id = ? ORDER BY r.updated DESC`, id), context.language);
  } else if (["diary", "watched"].includes(tab) && show(tab)) {
    const rows = await query(`SELECT ${tab === "diary" ? "id, movie_id, watched_on, notes, rating, rewatched"
      : "movie_id, MAX(watched_on) AS watched_on"} FROM void_film_diary WHERE user_id = ?
      ${tab === "watched" ? "GROUP BY movie_id" : ""} ORDER BY watched_on DESC`, id);
    result.items = await movies(rows, context.language);
  }
  return result;
}

export async function usernameAvailable(context) {
  const owner = member(context);
  const username = (context.params.get("username") ?? "").toLowerCase();
  return { available: usernamePattern.test(username) && !await first(
    "SELECT user_id FROM void_profile WHERE username = ? AND user_id <> ?", username, owner.id) };
}

export async function updateProfile(context, body) {
  const user = member(context);
  const action = context.params.get("section");
  if (action === "visibility") {
    const visibility = Object.fromEntries(visibilityKeys.map(key => [key, body[key] === true]));
    await query(`INSERT INTO void_profile (user_id, username, display_name, visibility)
      VALUES (?, ?, ?, ?) ON CONFLICT (user_id) DO UPDATE SET visibility = excluded.visibility`,
    user.id, shorthand(user.id), user.full_name, JSON.stringify(visibility));
  } else if (action === "top") {
    if (!Array.isArray(body.movies) || body.movies.length > 3) throw invalid();
    const entries = body.movies.map(item => {
      if (!item || typeof item !== "object") throw invalid();
      return [userId(item.movie_id), plain(item.explanation ?? "", 1000)];
    });
    if (new Set(entries.map(([id]) => id)).size !== entries.length) throw invalid();
    const existing = await query("SELECT movie_id FROM void_profile_top WHERE user_id = ?", user.id);
    const known = new Set(existing.map(row => Number(row.movie_id)));
    await Promise.all(entries.filter(([id]) => !known.has(id)).map(([id]) => itemById(id, context.language)));
    await transaction(async (run, postgres) => {
      if (postgres) await run("SELECT id FROM accounts_user WHERE id = ? FOR UPDATE", user.id);
      await run("DELETE FROM void_profile_top WHERE user_id = ?", user.id);
      for (const [index, [id, explanation]] of entries.entries()) {
        await run("INSERT INTO void_profile_top (user_id, rank, movie_id, explanation) VALUES (?, ?, ?, ?)",
          user.id, index + 1, id, explanation);
      }
    });
  } else if (action === "about") {
    const displayName = plain(body.display_name, 80, 2);
    const username = plain(body.username, 24).toLowerCase();
    if (!usernamePattern.test(username) && username !== shorthand(user.id)) throw invalid();
    const tastes = { genres: list(body.genres, 10, 30), actors: list(body.actors, 10, 100),
      directors: list(body.directors, 10, 100) };
    if (tastes.genres.some(genre => !genreIds.has(genre))) throw invalid();
    const biography = plain(body.biography, 1000);
    try {
      await query(`INSERT INTO void_profile (user_id, username, display_name, biography, tastes)
        VALUES (?, ?, ?, ?, ?) ON CONFLICT (user_id) DO UPDATE SET username = excluded.username,
          display_name = excluded.display_name, biography = excluded.biography, tastes = excluded.tastes`,
      user.id, username, displayName, biography, JSON.stringify(tastes));
    } catch (error) {
      if (error.code === "23505" || /UNIQUE constraint failed: void_profile.username/.test(error.message)) {
        throw new HttpError(409, "That profile username is unavailable.");
      }
      throw error;
    }
  } else throw invalid();
  return { ok: true };
}

export async function profileImage(context, body) {
  const user = member(context);
  const kind = context.params.get("kind");
  if (!["photo", "cover"].includes(kind)) throw invalid();
  if (body.remove === true) {
    await query("DELETE FROM void_profile_media WHERE user_id = ? AND kind = ?", user.id, kind);
    return { ok: true };
  }
  if (typeof body.content !== "string" || body.content.length > 7_000_000 ||
      !/^[A-Za-z\d+/]+={0,2}$/.test(body.content) || !["image/jpeg", "image/png", "image/webp"].includes(body.type)) throw invalid();
  const bytes = Buffer.from(body.content, "base64");
  if (!bytes.length || bytes.length > 5 * 1024 * 1024) throw new HttpError(413, "The image must be at most 5 MB.");
  let output;
  try {
    const source = sharp(bytes, { limitInputPixels: 24_000_000, failOn: "warning" });
    const meta = await source.metadata();
    if (`image/${meta.format}` !== body.type || (meta.pages ?? 1) !== 1) throw invalid();
    const coordinate = value => typeof value === "number" && value >= 0 && value <= 1 ? value : .5;
    const width = meta.autoOrient?.width ?? meta.width;
    const height = meta.autoOrient?.height ?? meta.height;
    const aspect = kind === "cover" ? 3 : 1;
    const cropWidth = Math.min(width, Math.floor(height * aspect));
    const cropHeight = Math.min(height, Math.floor(width / aspect));
    output = await source.autoOrient().extract({ width: cropWidth, height: cropHeight,
      left: Math.round((width - cropWidth) * coordinate(body.x)),
      top: Math.round((height - cropHeight) * coordinate(body.y)),
    }).resize({ width: kind === "cover" ? 1200 : 320, withoutEnlargement: true })
      .webp({ quality: 80 }).toBuffer();
  } catch {
    throw new HttpError(400, "Choose a valid JPEG, PNG or WebP image.");
  }
  await query(`INSERT INTO void_profile_media (user_id, kind, storage_name, content)
    VALUES (?, ?, ?, ?) ON CONFLICT (user_id, kind) DO UPDATE SET storage_name = excluded.storage_name,
    content = excluded.content`, user.id, kind, `${randomUUID()}.webp`, output.toString("base64"));
  return { ok: true };
}

export async function profileAccess(context, body) {
  const viewer = member(context);
  const id = userId(body.id);
  if (!id || String(id) === String(viewer.id) || !await first(
    "SELECT id FROM accounts_user WHERE id = ? AND is_active = TRUE", id)) throw notFound();
  if (body.action === "report") {
    const profile = await profileRecord(id);
    if (!parse(profile?.visibility, {}).profile || !await canVisitProfile(id, viewer.id)) throw notFound();
    await query(`INSERT INTO void_profile_report (reporter_id, target_id, reason, created_at)
      VALUES (?, ?, ?, ?) ON CONFLICT (reporter_id, target_id) DO NOTHING`,
    viewer.id, id, plain(body.reason, 500, 1), Date.now());
  } else if (body.action === "remove") {
    await query("DELETE FROM void_profile_access WHERE owner_id = ? AND viewer_id = ?", viewer.id, id);
  } else if (["allow", "block"].includes(body.action)) {
    await query(`INSERT INTO void_profile_access (owner_id, viewer_id, blocked) VALUES (?, ?, ?)
      ON CONFLICT (owner_id, viewer_id) DO UPDATE SET blocked = excluded.blocked`, viewer.id, id, body.action === "block");
  } else throw invalid();
  return { ok: true };
}

export async function diary(context, body) {
  const user = member(context);
  const id = body.id == null ? randomUUID() : plain(body.id, 36, 36);
  if (body.remove === true) {
    await query("DELETE FROM void_film_diary WHERE user_id = ? AND id = ?", user.id, id);
    return { ok: true };
  }
  const movie = userId(body.movie_id);
  const date = plain(body.watched_on, 10);
  const parsed = Date.parse(date);
  const latestLocalDay = new Date(Date.now() + 14 * 3_600_000).toISOString().slice(0, 10);
  if (!/^\d{4}-\d\d-\d\d$/.test(date) || !Number.isFinite(parsed) ||
      new Date(parsed).toISOString().slice(0, 10) !== date || date > latestLocalDay) throw invalid();
  const rating = body.rating ?? null;
  if (rating !== null && (!Number.isInteger(rating) || rating < 0 || rating > 100)) throw invalid();
  await itemById(movie, context.language);
  const values = [movie, date, plain(body.notes ?? "", 1000), rating, body.rewatched === true];
  if (body.id == null) {
    await query(`INSERT INTO void_film_diary (id, user_id, movie_id, watched_on, notes, rating, rewatched)
      VALUES (?, ?, ?, ?, ?, ?, ?)`, id, user.id, ...values);
  } else if (!await first(`UPDATE void_film_diary SET movie_id = ?, watched_on = ?, notes = ?, rating = ?,
      rewatched = ? WHERE id = ? AND user_id = ? RETURNING id`, ...values, id, user.id)) throw notFound();
  return { ok: true };
}
