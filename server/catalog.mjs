export class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

const genres = new Map([[53,"Thriller"],[27,"Horror"],[28,"Action"],[18,"Drama"],[10749,"Romance"],[35,"Comedy"],[878,"Sci-Fi"],[9648,"Mystery"],[12,"Adventure"],[80,"Crime"],[16,"Animation"],[14,"Fantasy"],[99,"Documentary"],[10751,"Family"],[36,"History"],[10402,"Music"],[10770,"TV Movie"],[10752,"War"],[37,"Western"]]);
export const genreIds = new Map([...genres].map(([id, name]) => [name, id]));
const offset = 4_000_000_000;
const cache = new Map();
const token = () => (process.env.TMDB_ACCESS_TOKEN || "").trim().replace(/^Bearer\s+/, "");
const image = (path, size) => path?.startsWith("/") ? `https://image.tmdb.org/t/p/${size}${path}` : null;

async function getJson(url, headers, ttl, service) {
  const key = String(url);
  const existing = cache.get(key);
  if (existing?.until > Date.now()) return existing.promise;
  if (cache.size >= 500) cache.delete(cache.keys().next().value);
  const promise = (async () => {
    try {
      const response = await fetch(url, { headers, signal: AbortSignal.timeout(8000), cache: "no-store" });
      if (!response.ok) throw new Error(String(response.status));
      return await response.json();
    } catch {
      throw new HttpError(503, `${service} is temporarily unavailable.`);
    }
  })();
  cache.set(key, { promise, until: Date.now() + ttl });
  try {
    return await promise;
  } catch (error) {
    if (cache.get(key)?.promise === promise) cache.delete(key);
    throw error;
  }
}

function tmdb(path, query) {
  if (!token()) throw new HttpError(503, "TMDB_ACCESS_TOKEN is not configured on the server.");
  const url = new URL(`https://api.themoviedb.org/3/${path}`);
  url.search = new URLSearchParams(query).toString();
  return getJson(url, { Authorization: `Bearer ${token()}` }, 300_000, "TMDB");
}

const ghibli = () => getJson("https://ghibliapi.vercel.app/films", {}, 900_000, "The Studio Ghibli catalog");
const ghibliId = raw => offset + Number.parseInt(raw.id.slice(0, 8), 16);

function ghibliImage(value, size) {
  if (!value) return null;
  const url = new URL(value);
  if (["www.themoviedb.org", "image.tmdb.org"].includes(url.hostname) && url.pathname.startsWith("/t/p/")) {
    return image("/" + url.pathname.split("/").at(-1), size);
  }
  return url.protocol === "https:" ? value : null;
}

function ghibliMovie(raw) {
  return {
    id: ghibliId(raw), title: raw.title, year: raw.release_date, description: raw.description || "",
    image: ghibliImage(raw.image, "w500"), backdrop: ghibliImage(raw.movie_banner, "w1280"),
    rating: /^\d+$/.test(raw.rt_score) ? Number(raw.rt_score) : null,
    genres: ["Animation"], duration: raw.running_time, director: raw.director,
    source: "Studio Ghibli API", rating_source: "Rotten Tomatoes",
  };
}

function movie(raw) {
  return {
    id: raw.id, title: raw.title || raw.original_title || "", original_title: raw.original_title,
    year: (raw.release_date || "").slice(0, 4),
    description: raw.overview || "", image: image(raw.poster_path, "w500"), backdrop: image(raw.backdrop_path, "w1280"),
    duration: raw.runtime,
    rating: raw.vote_count ? Math.round(raw.vote_average * 10) : null,
    genres: (raw.genre_ids || raw.genres?.map(item => item.id) || []).map(id => genres.get(id)).filter(Boolean),
    source: "TMDB",
  };
}

// TMDB returns the original title when a requested translation is absent.
// Keep readable Mongolian/Latin names, including existing English fallbacks.
function readableTitle(value) {
  return typeof value === "string" && value.trim() !== "" &&
    [...value].every(char => !/\p{Letter}/u.test(char) || /[\p{Script=Latin}\p{Script=Cyrillic}]/u.test(char));
}

function mergeEnglish(raw, english) {
  return {
    ...raw,
    title: readableTitle(raw.title) ? raw.title : readableTitle(english?.title) ? english.title : raw.title,
    overview: raw.overview || english?.overview,
  };
}

function needsEnglishTitle(raw) {
  return !readableTitle(raw.title || raw.original_title);
}

async function englishFallback(path, query) {
  try {
    return await tmdb(path, { ...query, language: "en-US" });
  } catch (error) {
    if (!(error instanceof HttpError)) throw error;
    return null;
  }
}

async function browseTmdb(path, query) {
  const result = await tmdb(path, query);
  const isFilm = raw => !raw.media_type || raw.media_type === "movie";
  if (query.language !== "mn-MN" ||
      !result.results?.some(raw => isFilm(raw) && needsEnglishTitle(raw))) return result;
  // One extra request per page, not one request for each film. IDs are the
  // join key because translations can change ranking and result order.
  const english = await englishFallback(path, query);
  const byId = new Map((english?.results || []).filter(isFilm).map(raw => [raw.id, raw]));
  return { ...result, results: result.results.map(raw => isFilm(raw) ? mergeEnglish(raw, byId.get(raw.id)) : raw) };
}

export async function searchSuggestions(q, language) {
  if (!token()) {
    if (!q) return { movies: [], people: [], genres: ["Animation"] };
    const result = await browse({ q, language });
    return { movies: result.items.slice(0, 8), people: [], genres: result.genres };
  }
  const supportedGenres = [...genreIds.keys()];
  if (!q) {
    const trending = await browseTmdb("trending/movie/week", { language });
    return { movies: (trending.results || []).filter(raw => !raw.adult).slice(0, 8).map(movie),
      people: [], genres: supportedGenres };
  }
  const result = await browseTmdb("search/multi", { language, query: q, include_adult: "false" });
  const entries = (result.results || []).filter(raw => !raw.adult);
  const people = entries.filter(raw => raw.media_type === "person").slice(0, 4);
  const direct = entries.filter(raw => raw.media_type === "movie");
  const knownFilms = matches => matches.flatMap(raw => raw.known_for || [])
    .filter(raw => raw.media_type === "movie" && !raw.adult);
  const needle = q.toLowerCase();
  const exact = raw => [raw.name, raw.original_name, raw.title, raw.original_title]
    .some(value => value?.toLowerCase() === needle);
  const films = [...direct.filter(exact), ...knownFilms(people.filter(exact)), ...direct, ...knownFilms(people)];
  const seen = new Set();
  const unique = films.filter(raw => !seen.has(raw.id) && seen.add(raw.id));
  return { movies: unique.filter(raw => raw.title || raw.original_title).slice(0, 8).map(movie),
    people: people.map(raw => ({ id: raw.id, name: raw.name, image: image(raw.profile_path, "w185"),
      department: raw.known_for_department })), genres: supportedGenres };
}

function sortItems(items, sort) {
  if (sort === "title") items.sort((a, b) => a.title.localeCompare(b.title));
  if (sort === "rating") items.sort((a, b) => (b.rating || 0) - (a.rating || 0));
  if (sort === "newest") items.sort((a, b) => b.year.localeCompare(a.year));
  if (sort === "oldest") items.sort((a, b) => a.year.localeCompare(b.year));
  return items;
}

export async function browse({ q = "", genre = "", start, end, sort = "popular", page = 1, language, short = false,
  minRating, minRuntime, maxRuntime, actorId, directorId, country, originalLanguage, family = false, guide = false }) {
  if (!token()) {
    const needle = q.toLowerCase();
    const films = (await ghibli()).filter(raw => (!genre || genre === "Animation")
      && (!short || (Number(raw.running_time) > 0 && Number(raw.running_time) < 90))
      && (!minRuntime || Number(raw.running_time) >= minRuntime)
      && (!maxRuntime || (Number(raw.running_time) > 0 && Number(raw.running_time) <= maxRuntime))
      && !minRating && !actorId && !directorId && !family && !country && !originalLanguage
      && (!start || Number(raw.release_date) >= start) && (!end || Number(raw.release_date) <= end)
      && [raw.title, raw.original_title, raw.director, raw.producer, raw.release_date]
        .some(value => String(value || "").toLowerCase().includes(needle)));
    const items = sortItems(films.map(ghibliMovie), sort === "popular" ? "rating" : sort);
    return { items: items.slice((page - 1) * 20, page * 20), has_more: page * 20 < items.length, genres: ["Animation"], source: "Studio Ghibli API" };
  }
  const query = { page, language, include_adult: "false" };
  let result;
  let items;
  if (q) {
    result = await browseTmdb("search/movie", { ...query, query: q });
    items = sortItems((result.results || []).map(movie).filter(item => (!genre || item.genres.includes(genre))
      && (!start || Number(item.year) >= start) && (!end || (item.year && Number(item.year) <= end))), sort);
  } else if (sort === "trending" && !genre && !start && !end && !short) {
    result = await browseTmdb("trending/movie/week", { page, language });
    items = (result.results || []).filter(raw => !raw.adult).map(movie);
  } else {
    const orders = { popular: "popularity.desc", newest: "primary_release_date.desc", oldest: "primary_release_date.asc", title: "title.asc", rating: "vote_average.desc" };
    query.sort_by = Object.hasOwn(orders, sort) ? orders[sort] : orders.popular;
    query.include_video = "false";
    if (sort === "rating") query["vote_count.gte"] = 50;
    if (genre) query.with_genres = genreIds.get(genre);
    if (actorId) query.with_cast = actorId;
    if (directorId) query.with_crew = directorId;
    if (country) query.with_origin_country = country;
    if (originalLanguage) query.with_original_language = originalLanguage;
    if (sort === "underrated") {
      query.sort_by = "vote_average.desc";
      query["vote_count.gte"] = 50;
      query["vote_count.lte"] = 1500;
    }
    if (minRating) {
      query["vote_average.gte"] = minRating;
      query["vote_count.gte"] ??= 10;
    }
    if (minRuntime) query["with_runtime.gte"] = minRuntime;
    if (maxRuntime) query["with_runtime.lte"] = maxRuntime;
    if (family || guide) {
      query.certification_country = "US";
      query["certification.lte"] = family ? "PG" : "PG-13";
    }
    if (short) {
      query["with_runtime.gte"] = 1;
      query["with_runtime.lte"] = 89;
    }
    if (start) query["primary_release_date.gte"] = `${start}-01-01`;
    query["primary_release_date.lte"] = end ? `${end}-12-31` : new Date().toISOString().slice(0, 10);
    result = await browseTmdb("discover/movie", query);
    items = (result.results || []).filter(raw => !raw.adult).map(movie);
  }
  return { items, has_more: page < Math.min(500, result.total_pages || 0), genres: [...genreIds.keys()], source: "TMDB" };
}

export async function filmGuideCatalog(preferences, language) {
  const { actor, director, similarTo, ...filters } = preferences;
  if (!token()) {
    if (actor || director || similarTo) return { items: [], source: "Studio Ghibli API" };
    return browse({ ...filters, language });
  }
  const normalize = value => (value || "").trim().toLowerCase();
  const lookup = async (kind, title) => {
    // Search in English as well as original titles, regardless of display language.
    const result = await tmdb(`search/${kind}`, { query: title, language: "en-US", include_adult: "false" });
    const candidates = (result.results || []).filter(raw => !raw.adult && Number.isSafeInteger(raw.id));
    return candidates.find(raw => [raw.title, raw.original_title, raw.name, raw.original_name]
      .some(name => normalize(name) === normalize(title))) ?? candidates[0];
  };
  const actorMatch = actor ? await lookup("person", actor) : null;
  const directorMatch = director ? await lookup("person", director) : null;
  if ((actor && !actorMatch) || (director && !directorMatch)) return { items: [], source: "TMDB" };
  if (!similarTo) {
    const result = await browse({ ...filters, actorId: actorMatch?.id, directorId: directorMatch?.id, language, guide: true });
    if (!directorMatch) return result;
    const credits = await tmdb(`person/${directorMatch.id}/movie_credits`, { language: "en-US" });
    const directed = new Set((credits.crew || []).filter(person => person.job === "Director").map(person => person.id));
    return { ...result, items: result.items.filter(item => directed.has(item.id)) };
  }

  const seed = await lookup("movie", similarTo);
  if (!seed) return { items: [], source: "TMDB" };
  const sources = await Promise.allSettled(["recommendations", "similar"].map(section =>
    browseTmdb(`movie/${seed.id}/${section}`, { language, include_adult: "false" })));
  if (sources.every(result => result.status === "rejected")) throw sources[0].reason;
  const { genre, minRating, start, end, minRuntime, maxRuntime, family, country } = filters;
  const seen = new Set([seed.id]);
  const related = sources.flatMap(result => result.status === "fulfilled" ? result.value.results || [] : [])
    .filter(raw => !raw.adult && Number.isSafeInteger(raw.id) && !seen.has(raw.id) && seen.add(raw.id)
      && (!filters.originalLanguage || raw.original_language === filters.originalLanguage))
    .map(movie)
    .filter(item => (!genre || item.genres.includes(genre))
      && (!minRating || (item.rating ?? 0) >= minRating * 10)
      && (!start || Number(item.year) >= start) && (!end || (item.year && Number(item.year) <= end)));
  if (!actorMatch && !directorMatch && !minRuntime && !maxRuntime && !family && !country) return { items: related, source: "TMDB", seed: movie(seed) };

  const checked = await Promise.allSettled(related.slice(0, 9).map(async item => {
    const append = [family && "release_dates", (actorMatch || directorMatch) && "credits"].filter(Boolean).join(",");
    const detail = await tmdb(`movie/${item.id}`, { language, ...(append && { append_to_response: append }) });
    const runtime = detail.runtime;
    const usRatings = detail.release_dates?.results?.find(release => release.iso_3166_1 === "US")?.release_dates ?? [];
    return !detail.adult
      && (!minRuntime || runtime >= minRuntime)
      && (!maxRuntime || (runtime > 0 && runtime <= maxRuntime))
      && (!family || usRatings.some(release => ["G", "PG"].includes(release.certification)))
      && (!country || detail.origin_country?.includes(country))
      && (!actorMatch || detail.credits?.cast?.some(member => member.id === actorMatch.id))
      && (!directorMatch || detail.credits?.crew?.some(member => member.id === directorMatch.id && member.job === "Director"))
      ? { ...item, duration: runtime } : null;
  }));
  return { items: checked.flatMap(result => result.status === "fulfilled" && result.value ? [result.value] : []), source: "TMDB", seed: movie(seed) };
}

export async function guideMovie(id, language) {
  if (id >= offset) return itemById(id, language);
  const path = `movie/${id}`;
  let detail = await tmdb(path, { language, append_to_response: "release_dates" });
  const ratings = detail.release_dates?.results?.find(region => region.iso_3166_1 === "US")?.release_dates ?? [];
  const certificates = ratings.map(entry => entry.certification).filter(Boolean);
  const mature = certificates.some(cert => ["R", "NC-17", "X"].includes(cert));
  if (detail.adult || (mature && !certificates.some(cert => ["G", "PG", "PG-13"].includes(cert)))) return null;
  if (language !== "en-US" && !detail.overview) {
    const fallback = await englishFallback(path, {});
    if (fallback?.overview) detail = { ...detail, overview: fallback.overview };
  }
  return { ...movie(detail), duration: detail.runtime };
}

export async function guideMovieByTitle(title, language) {
  if (!token()) return null;
  const result = await tmdb("search/movie", { query: title, language, include_adult: "false" });
  const key = title.toLowerCase();
  const found = result.results?.find(raw => !raw.adult && [raw.title, raw.original_title].some(name => name?.toLowerCase() === key));
  return found ? guideMovie(found.id, language) : null;
}

async function ghibliRecord(id) {
  const raw = (await ghibli()).find(record => ghibliId(record) === id);
  if (!raw) throw new HttpError(503, "This film is no longer available.");
  return raw;
}

export async function itemById(id, language) {
  if (id >= offset) return ghibliMovie(await ghibliRecord(id));
  const path = `movie/${id}`;
  const raw = await tmdb(path, { language });
  return { ...movie(language === "mn-MN" && needsEnglishTitle(raw)
    ? mergeEnglish(raw, await englishFallback(path, {}))
    : raw), duration: raw.runtime };
}

export async function shortPicks(items, language) {
  const picks = [];
  // Discover's runtime metadata can disagree with the movie detail record.
  // Check a bounded number of candidates before promising a short runtime.
  const candidates = items.slice(0, 9);
  for (let index = 0; index < candidates.length && picks.length < 3; index += 3) {
    const batch = await Promise.all(candidates.slice(index, index + 3).map(async item => {
      try {
        const runtime = item.id >= offset ? Number(item.duration)
          : (await tmdb(`movie/${item.id}`, { language })).runtime;
        return runtime > 0 && runtime < 90 ? { ...item, duration: runtime } : null;
      } catch (error) {
        if (!(error instanceof HttpError)) throw error;
        return null;
      }
    }));
    picks.push(...batch.filter(Boolean));
  }
  return picks.slice(0, 3);
}

const credit = raw => ({
  id: Number.isSafeInteger(raw.id) && raw.id > 0 && raw.id < offset ? raw.id : null,
  name: raw.name, image: image(raw.profile_path, "w342"),
  roles: raw.character ? [raw.character] : [], job: raw.job || null,
});

export async function details(id, language) {
  if (id >= offset) {
    const raw = await ghibliRecord(id);
    return { ...ghibliMovie(raw), crew: {
      ACTED_IN: [], DIRECTED: raw.director ? [{ name: raw.director }] : [],
      WROTE: [], PRODUCED: raw.producer ? [{ name: raw.producer }] : [],
    }, similar: [] };
  }
  const path = `movie/${id}`;
  const mongolian = language === "mn-MN";
  const raw = await tmdb(path, {
    language, append_to_response: "credits,videos,recommendations,similar,images,release_dates" + (mongolian ? ",translations" : ""),
    include_video_language: "en,mn",
    include_image_language: "null,en,mn",
  });
  const recommendations = raw.recommendations?.results || [];
  const similar = raw.similar?.results || [];
  const related = [...new Map([...recommendations, ...similar]
    .filter(item => item.id !== id && !item.adult)
    .map(item => [item.id, item])).values()].slice(0, 18);
  const english = mongolian ? raw.translations?.translations
    ?.filter(entry => entry.iso_639_1 === "en")
    .sort((a, b) => Number(b.iso_3166_1 === "US") - Number(a.iso_3166_1 === "US")) : [];
  const translation = mergeEnglish(raw, {
    title: english?.find(entry => readableTitle(entry.data?.title))?.data.title,
    overview: english?.find(entry => entry.data?.overview?.trim())?.data.overview,
  });
  const relatedEnglish = mongolian && related.some(needsEnglishTitle)
    ? await Promise.all(["recommendations", "similar"].map(section => englishFallback(`${path}/${section}`, {}))) : [];
  const relatedById = new Map(relatedEnglish.flatMap(page => page?.results || []).map(item => [item.id, item]));
  const crew = raw.credits?.crew || [];
  const directors = crew.filter(item => item.job === "Director").map(credit);
  const videos = (raw.videos?.results || [])
    .filter(item => item.site === "YouTube" && ["Trailer", "Teaser"].includes(item.type) && /^[\w-]{11}$/.test(item.key))
    .sort((a, b) => Number(b.type === "Trailer") - Number(a.type === "Trailer")
      || Number(b.official) - Number(a.official)
      || Number(b.iso_639_1 === language.slice(0, 2)) - Number(a.iso_639_1 === language.slice(0, 2)));
  const trailers = [...new Map(videos.map(item => [item.key, item])).values()].slice(0, 12);
  const releases = raw.release_dates?.results || [];
  const certification = (mongolian ? ["MN", "US"] : ["US"])
    .flatMap(country => releases.find(entry => entry.iso_3166_1 === country)?.release_dates || [])
    .find(entry => entry.certification?.trim())?.certification;
  const gallery = (items, size, limit) => (items || []).slice(0, limit).flatMap(item => {
    const preview = image(item.file_path, size);
    return preview ? [{ preview, full: image(item.file_path, "original"), backdrop: size === "w780" }] : [];
  });
  return {
    ...movie(translation), director: directors[0]?.name ?? null, duration: raw.runtime,
    certification, release_date: raw.release_date,
    original_language: raw.spoken_languages?.find(item => item.iso_639_1 === raw.original_language)?.english_name || raw.original_language,
    budget: raw.budget || null, revenue: raw.revenue || null,
    production_companies: (raw.production_companies || []).map(item => item.name),
    images: [...gallery(raw.images?.backdrops, "w780", 12), ...gallery(raw.images?.posters, "w342", 6)],
    crew: {
      ACTED_IN: (raw.credits?.cast || []).slice(0, 18).map(credit), DIRECTED: directors,
      WROTE: crew.filter(item => item.department === "Writing").slice(0, 8).map(credit),
      PRODUCED: crew.filter(item => item.job === "Producer").slice(0, 8).map(credit),
    },
    trailer_link: trailers[0] ? `https://www.youtube.com/watch?v=${trailers[0].key}` : null,
    videos: trailers.map(item => ({ key: item.key, name: item.name, official: item.official, type: item.type })),
    similar: related.map(item => movie(mergeEnglish(item, relatedById.get(item.id)))),
  };
}

export async function person(name, language, id) {
  const filmography = { ACTED_IN: [], DIRECTED: [], WROTE: [], PRODUCED: [] };
  if (!token()) {
    if (id) throw new HttpError(503, "TMDB is temporarily unavailable.");
    const films = await ghibli();
    const matching = role => films.filter(film => film[role]?.toLowerCase() === name.toLowerCase()).map(ghibliMovie);
    filmography.DIRECTED = matching("director");
    filmography.PRODUCED = matching("producer");
    if (filmography.DIRECTED.length || filmography.PRODUCED.length) return { name, filmography };
  } else {
    const search = id ? null : await tmdb("search/person", { query: name, language, include_adult: "false" });
    const matchId = id ?? search?.results?.find(item => !item.adult && item.name?.toLowerCase() === name.toLowerCase())?.id;
    if (matchId) {
      const path = `person/${matchId}`;
      const raw = await tmdb(path, { language, append_to_response: "combined_credits,images,external_ids" });
      if (raw.adult || !raw.name) throw new HttpError(404, "No matching person.");
      const fallback = language === "mn-MN" && !raw.biography?.trim() ? await englishFallback(path, {}) : null;
      const credits = raw.combined_credits;
      const cast = credits?.cast || [];
      const crew = credits?.crew || [];
      const grouped = (items, role) => {
        const byId = new Map();
        for (const item of items) {
          if (item.media_type !== "movie" || item.adult || !Number.isSafeInteger(item.id) ||
              item.id <= 0 || item.id >= offset || !(item.title || item.original_title)) continue;
          const entry = byId.get(item.id) ?? { ...movie(item), release_date: item.release_date || null, roles: [] };
          if (item[role] && !entry.roles.includes(item[role])) entry.roles.push(item[role]);
          byId.set(item.id, entry);
        }
        return [...byId.values()].sort((a, b) => (b.release_date || "").localeCompare(a.release_date || ""));
      };
      filmography.ACTED_IN = grouped(cast, "character");
      filmography.DIRECTED = grouped(crew.filter(item => item.department === "Directing"), "job");
      filmography.WROTE = grouped(crew.filter(item => item.department === "Writing"), "job");
      filmography.PRODUCED = grouped(crew.filter(item => item.department === "Production"), "job");
      const films = grouped([...cast, ...crew], "job");
      const popularity = new Map([...cast, ...crew].map(item => [item.id, item.popularity]));
      const today = new Date().toISOString().slice(0, 10);
      const knownFor = films.filter(item => item.release_date && item.release_date <= today && item.image)
        .sort((a, b) => (popularity.get(b.id) || 0) - (popularity.get(a.id) || 0)).slice(0, 8);
      const external = raw.external_ids || {};
      const links = { TMDB: `https://www.themoviedb.org/person/${matchId}` };
      if (/^nm\d+$/.test(external.imdb_id)) links.IMDb = `https://www.imdb.com/name/${external.imdb_id}/`;
      for (const [key, label, base] of [
        ["instagram_id", "Instagram", "https://www.instagram.com/"],
        ["facebook_id", "Facebook", "https://www.facebook.com/"],
        ["twitter_id", "X", "https://x.com/"],
      ]) {
        if (external[key] && /^[\w.-]+$/.test(external[key])) links[label] = base + external[key];
      }
      const website = typeof raw.homepage === "string" ? URL.parse(raw.homepage) : null;
      if (website && ["http:", "https:"].includes(website.protocol) && !website.username && !website.password) links.Website = website.href;
      return {
        id: matchId, name: raw.name, born: raw.birthday?.slice(0, 4) || null,
        birthday: raw.birthday, deathday: raw.deathday, birthplace: raw.place_of_birth,
        department: raw.known_for_department, popularity: raw.popularity,
        biography: raw.biography?.trim() || fallback?.biography?.trim(),
        image: image(raw.profile_path, "h632"),
        images: (raw.images?.profiles || []).flatMap(item => item.file_path
          ? [{ preview: image(item.file_path, "w185"), full: image(item.file_path, "original") }] : []),
        links, filmography, films, known_for: knownFor,
        upcoming: films.filter(item => item.release_date && item.release_date > today).reverse(),
      };
    }
  }
  throw new HttpError(404, "No matching person.");
}
