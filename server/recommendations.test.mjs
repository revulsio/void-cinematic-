import assert from "node:assert/strict";
import { test } from "node:test";
import { parseMovieRequest, recommendations } from "./recommendations.mjs";

process.env.AI_PROVIDER = "catalog";
process.env.TMDB_ACCESS_TOKEN = "test-only";

test("greetings and ambiguous old-film requests don't search the catalog", async t => {
  const fetch = t.mock.method(globalThis, "fetch", async () => { throw Error("Unexpected network call"); });
  for (const [input, language, message] of [
    ["sainuu", "mn-MN", /Сайн уу/],
    ["Сайн уу?", "mn-MN", /Сайн уу/],
    ["Hello!", "en-US", /Hi!/],
    ["huuchnii kino", "mn-MN", /1980.*1990.*2000/],
    ["Classic movies", "en-US", /Which era/],
  ]) {
    const result = await recommendations([input], language);
    assert.equal(result.mode, "conversation");
    assert.match(result.follow_up, message);
    assert.deepEqual(result.items, []);
  }
  assert.equal(fetch.mock.callCount(), 0);
});

test("decades, romanized genres, original language and director are recognized", () => {
  for (const text of ["90 eed onii kino", "1990-ээд оны кино", "Classic movies from the 1990s"]) {
    const { start, end } = parseMovieRequest(text);
    assert.deepEqual([start, end], [1990, 1999], text);
  }
  assert.equal(parseMovieRequest("aimshgiin kino").genre, "Horror");
  assert.equal(parseMovieRequest("ineedmiin kino").genre, "Comedy");
  assert.equal(parseMovieRequest("ger buleeree uzeh kino").family, true);
  assert.equal(parseMovieRequest("French language movies").originalLanguage, "fr");
  assert.equal(parseMovieRequest("Christopher Nolan nairuulsan kino").director, "Christopher Nolan");
  assert.equal(parseMovieRequest("Movies under 90 minutes").maxRuntime, 90);
});

test("context keeps strict filters, excludes old picks, and details the second real film", async t => {
  const fixture = (id, release_date, genre_ids = [35]) => ({ id, title: `Film ${id}`, genre_ids, release_date });
  t.mock.method(globalThis, "fetch", async url => {
    if (url.pathname === "/3/movie/12") {
      return Response.json({ ...fixture(12, "1995-05-01"), overview: "An actual catalog synopsis." });
    }
    assert.equal(url.pathname, "/3/discover/movie");
    assert.equal(url.searchParams.get("with_genres"), "35");
    assert.equal(url.searchParams.get("primary_release_date.gte"), "1990-01-01");
    assert.equal(url.searchParams.get("primary_release_date.lte"), "1999-12-31");
    assert.equal(url.searchParams.get("certification.lte"), "PG-13");
    return Response.json({ results: [fixture(11, "1991-01-01"), fixture(12, "1995-05-01"),
      fixture(13, "1999-05-01"), fixture(13, "1999-05-01"), fixture(14, "1998-04-01"),
      fixture(15, "2026-01-01"), fixture(16, "1997-04-01", [27])] });
  });
  const first = await recommendations(["90 eed onii ineedmiin kino"], "mn-MN");
  assert.deepEqual(first.items.map(item => item.id), [11, 12, 13]);
  const memory = { lastIds: [11, 12, 13], seenIds: [11, 12, 13] };
  const another = await recommendations(["90 eed onii ineedmiin kino", "uur kino"], "mn-MN", memory);
  assert.deepEqual(another.items.map(item => item.id), [14]);
  const detail = await recommendations(["2 dahi kino ymar kino be"], "en-US", memory);
  assert.equal(detail.mode, "conversation");
  assert.match(detail.follow_up, /Film 12: An actual catalog synopsis/);
});

test("a failed TMDB request is localized and can be retried without cached errors", async t => {
  let attempts = 0;
  t.mock.method(globalThis, "fetch", async url => {
    assert.equal(url.pathname, "/3/discover/movie");
    return ++attempts === 1 ? new Response(null, { status: 502 }) : Response.json({ results: [] });
  });
  await assert.rejects(recommendations(["Western movies from 1972"], "en-US"), { status: 503 });
  const available = await recommendations(["Western movies from 1972"], "en-US");
  assert.match(available.follow_up, /No matching movies/);
});

test("a mature certification is not overridden by an unrated release", async t => {
  t.mock.method(globalThis, "fetch", async url => {
    const film = { id: 80032, title: "Certification fixture", release_date: "1993-02-01",
      genre_ids: [27], poster_path: "/fixture.jpg", overview: "Synopsis." };
    if (url.pathname === "/3/discover/movie") return Response.json({ results: [film] });
    assert.equal(url.pathname, "/3/movie/80032");
    return Response.json({ ...film, release_dates: { results: [{ iso_3166_1: "US",
      release_dates: [{ certification: "R" }, { certification: "NR" }] }] } });
  });
  assert.deepEqual((await recommendations(["1993 horror"], "en-US")).items, []);
});
