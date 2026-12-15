import { filmGuideCatalog, guideMovie, guideMovieByTitle, HttpError } from "./catalog.mjs";

const aliases = {
  Thriller: ["thriller", "триллер", "triller", "tugshuur", "түгшүүр", "psychological"],
  Mystery: ["mystery", "нууцлаг", "nuutslag", "plot twist", "санаанд оромгүй", "sanaand oromgui"],
  Horror: ["horror", "аймш", "aimsh", "aimshgiin", "scary"],
  "Sci-Fi": ["sci-fi", "sci fi", "science fiction", "шинжлэх ухаан", "shinjleh uhaan"],
  Comedy: ["comedy", "funny", "feel-good", "feel good", "инээд", "ineed", "ineedmiin", "hugjiltei", "хөгжилтэй"],
  Romance: ["romance", "romantic", "романс", "хайр дурлал", "hair durlal"],
  Action: ["action", "тулаант", "tulaant"], Drama: ["drama", "драм", "dram", "гуниг", "gunig", "sad", "moving", "setgel hudulgum", "сэтгэл хөдөлгөм", "gun utgatai", "гүн утгатай"],
  Animation: ["animation", "animated", "хүүхэлдэйн", "huuheldein"],
  Adventure: ["adventure", "адал явдал", "adal yavdal"], Crime: ["crime", "гэмт хэрэг", "gemt hereg"],
  Fantasy: ["fantasy", "уран зөгнөл", "uran zognol"], Documentary: ["documentary", "баримтат", "barimtat"],
  Family: ["family", "kids", "гэр бүл", "ger bul", "ger buleeree", "хүүхдэд", "huuhded"],
  History: ["history", "historical", "түүхэн", "tuuhen"], Music: ["music", "хөгжимт", "hogjimt"],
  War: ["war", "дайны", "dainii"], Western: ["western", "вестерн"],
};

function matchesAlias(text, alias) {
  if (/[^\x00-\x7F]/.test(alias)) return text.includes(alias);
  return new RegExp(`\\b${alias}\\b`).test(text);
}

export function parseMovieRequest(message) {
  const text = message.toLowerCase().replace(/[–—]/g, "-");
  const title = message.match(/(?:similar to|(?:films?|movies?) like)\s+(.+)|(.+?)\s+(?:шиг|shig|төстэй|tostei|tustei)(?:\s|$)/iu);
  const similarTo = (title?.[1] ?? title?.[2])?.split(/[,;]|\s+(?:under|over|before|after|since|from|rated)\s+/i)[0]
    .replace(/^[\s"'“”]+|[\s"'“”?.!]+$/g, "").trim();
  const actorMatch = message.match(/(?:starring|actor:|cast:|жүжигчин[: ]|jujigchin[: ])\s*(.+)|(?:movies?|films?)\s+with\s+(.+)|^(.+?)\s+(?:тоглосон|togloson|togolson)(?:\s|$)/iu);
  const actor = (actorMatch?.[1] ?? actorMatch?.[2] ?? actorMatch?.[3])?.split(/[,;]|\s+(?:under|over|before|after|since|from|rated|кино|kino)\b/i)[0]
    .replace(/^[\s"'“”]+|[\s"'“”?.!]+$/g, "").trim();
  const director = (message.match(/(?:directed by|director:)\s*([^,;]+)|^(.+?)\s+(?:найруулсан|nairuulsan)(?:\s|$)/iu)?.slice(1).find(Boolean))
    ?.split(/\s+(?:under|over|before|after|since|from|rated)\s+/i)[0].trim();
  const criteria = [similarTo, actor, director].reduce((value, name) => name ? value.replace(name.toLowerCase(), "") : value, text);
  const genre = Object.keys(aliases).find(name => aliases[name].some(alias => matchesAlias(criteria, alias)));
  const age = criteria.match(/\b(\d{1,2})\s*[- ]?year[- ]?old\b|\b(\d{1,2})\s*(?:настай|nastai)/u);
  const family = /\b(?:kids|family|child friendly|family-friendly|huuhded|ger buliin|ger bul|ger buleeree)\b|хүүхдэд|гэр бүл/i.test(criteria)
    || (age != null && Number(age[1] ?? age[2]) < 18);

  const range = criteria.match(/\b((?:18|19|20)\d{2})\s*(?:-|to|аас|aas)\s*((?:18|19|20)\d{2})\b/u);
  const before = criteria.match(/\bbefore\s+((?:18|19|20)\d{2})|\b((?:18|19|20)\d{2})\s*(?:оноос өмнө|onoos omno)/u);
  const after = criteria.match(/\b(?:after|since|from)\s+((?:18|19|20)\d{2})|\b((?:18|19|20)\d{2})\s*(?:оноос хойш|onoos hoish)/u);
  const exact = criteria.match(/\b((?:18|19|20)\d{2})\b/)?.[1];
  const decade = criteria.match(/\b((?:(?:19|20)?\d0))\s*(?:['’]?s\b|[- ]?(?:аад|ээд|оод|өөд|aad|eed|ood)\b|[- ]?(?:аад|ээд|оод|өөд)(?=\s|$))/u)?.[1];
  let start, end;
  if (range) [start, end] = [Number(range[1]), Number(range[2])].sort((a, b) => a - b);
  else if (before) end = Number(before[1] ?? before[2]) - 1;
  else if (after) start = Number(after[1] ?? after[2]) + (criteria.includes("after ") ? 1 : 0);
  else if (decade) {
    start = decade.length === 4 ? Number(decade) : (Number(decade) >= 30 ? 1900 : 2000) + Number(decade);
    end = start + 9;
  }
  else if (exact) start = end = Number(exact);
  else if (/\b(?:new|recent|shine)\b|шинэ|сүүлийн үеийн/u.test(criteria)) start = new Date().getUTCFullYear() - 2;

  const duration = criteria.match(/\b(\d{1,3}(?:\.\d+)?)\s*(minutes?|mins?|минут\p{Letter}*|minut\p{Letter}*|hours?|цаг\p{Letter}*|tsag\p{Letter}*)/u);
  const minutes = duration && Math.round(Number(duration[1]) * (/^hour|^цаг|^tsag/.test(duration[2]) ? 60 : 1));
  const longer = /\b(?:over|longer|at least|urt)\b|урт|дээш/.test(criteria);
  const short = /\b(?:short|bogino)\b|богино/.test(criteria);
  const rating = criteria.match(/\b(10|[0-9](?:\.\d+)?)\s*\/\s*10\b|\b(100|\d{1,2})\s*%|\b(?:rating|rated)\s*(?:of\s*)?(10|[0-9](?:\.\d+)?)(?![\d.])|\b(10|[0-9](?:\.\d+)?)\s*(?:\+\s*)?(?:үнэлгээ|unelgee)/u);
  const minRating = rating ? (rating[2] ? Number(rating[2]) / 10 : Number(rating[1] ?? rating[3] ?? rating[4])) : undefined;
  const regions = [
    ["KR", "ko", /солонгос|\b(?:korean|solongos|south korea)\b/u],
    ["JP", "ja", /япон|\b(?:japanese|japan|yapon)\b/u],
    ["FR", "fr", /франц|\b(?:french|france|frants)\b/u],
    ["MN", "mn", /монгол|\b(?:mongolian|mongol)\b/u],
    ["IN", "hi", /энэтхэг|\b(?:indian|india|hindi|enetkheg)\b/u],
    ["ES", "es", /испани|\b(?:spanish|spain|ispani)\b/u],
    ["US", "en", /англи|\b(?:english|angli|american|usa)\b/u],
  ];
  const region = regions.find(([, , expression]) => expression.test(criteria));
  const inLanguage = /language|хэлээр|хэлтэй|heltei|heleer|english|hindi/.test(criteria);
  const mood = /ухаан зарах|гүн утгатай|\b(?:mind bending|mind-bending|thought provoking|uhaan zarah|gun utgatai)\b/u.test(criteria)
    ? "thoughtful" : undefined;
  return {
    genre: genre ?? (mood === "thoughtful" ? "Mystery" : undefined), family, actor: actor || undefined, director,
    similarTo: similarTo || undefined, start, end, minRating, mood,
    country: inLanguage ? undefined : region?.[0],
    originalLanguage: inLanguage ? region?.[1] : undefined,
    minRuntime: minutes > 0 && minutes <= 600 && longer ? minutes : undefined,
    maxRuntime: minutes > 0 && minutes <= 600 && !longer ? minutes : short ? 90 : undefined,
    runtimeExclusive: !longer && /\b(?:under|less than|shorter than|bogino|minutaas)\b|богино/u.test(criteria),
    sort: /underrated|hidden gems|дутуу үнэлэгдсэн|dutuu unelegdsen/u.test(criteria) ? "underrated"
      : /\b(?:highest rated|top rated|ondor unelgee)\b|өндөр үнэлгээ/.test(criteria) ? "rating" : "popular",
  };
}

function conversationPreferences(messages) {
  let preferences = {};
  for (const message of messages) {
    if (/^(?:шинээр эхэлье|shineer ehelie|start over|reset filters)[.!?]?$/iu.test(message.trim())) {
      preferences = {};
      continue;
    }
    // In "триллер биш, инээдмийн", only the replacement is a new constraint.
    const replacement = message.split(/\s+(?:биш|bish|instead of)(?=\s|[,;]|$)[,;]?\s*/iu);
    const next = parseMovieRequest(replacement.length > 1
      ? (/\binstead of\b/i.test(message) ? replacement[0] : replacement.at(-1))
      : message);
    const { family, sort, start, end, minRuntime, maxRuntime, runtimeExclusive, ...fields } = next;
    if (fields.similarTo && fields.similarTo !== preferences.similarTo) preferences = {};
    for (const [key, value] of Object.entries(fields)) {
      if (value !== undefined) preferences[key] = value;
    }
    if (family) preferences.family = true;
    if (sort !== "popular") preferences.sort = sort;
    if (start !== undefined || end !== undefined) Object.assign(preferences, { start, end });
    if (minRuntime !== undefined || maxRuntime !== undefined) Object.assign(preferences, { minRuntime, maxRuntime, runtimeExclusive });
  }
  return preferences;
}

const unavailableUntil = new Map();
const modelDefault = "qwen2.5:1.5b";
const format = {
  type: "object", additionalProperties: false, required: ["ids"],
  properties: { ids: { type: "array", minItems: 1, maxItems: 3, items: { type: "integer" } } },
};

function ollamaEndpoint() {
  const provider = (process.env.AI_PROVIDER || "auto").trim().toLowerCase();
  if (!["auto", "ollama"].includes(provider) || process.env.OLLAMA_ENABLED === "0" ||
      (process.env.RENDER === "true" && provider !== "ollama" && process.env.OLLAMA_ENABLED !== "1")) return null;
  const url = URL.parse(process.env.OLLAMA_BASE_URL || "http://127.0.0.1:11434");
  if (url?.protocol !== "http:" || !["localhost", "127.0.0.1", "[::1]"].includes(url.hostname)
    || url.username || url.password) return null;
  return new URL("/api/chat", url.origin);
}

async function rankWithOllama(endpoint, messages, items) {
  const model = process.env.OLLAMA_MODEL?.trim() || modelDefault;
  const provider = `${endpoint.href}|${model}`;
  const candidates = items.slice(0, 6).map(({ id, title, year, genres }) => [id, title, year, genres.join("/")]);
  const content = JSON.stringify({ requests: messages.slice(-4).map(text => text.slice(0, 160)), candidates });
  const now = Date.now();
  if ((unavailableUntil.get(provider) ?? 0) > now) return [];
  try {
      const response = await fetch(endpoint, {
        method: "POST", signal: AbortSignal.timeout(12_000), redirect: "error", cache: "no-store",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ model, stream: false, format, options: { temperature: 0, num_ctx: 2048, num_predict: 48 }, messages: [
          { role: "system", content: "Rank 1–3 movie IDs for these English or Mongolian requests. Each candidate is [id,title,year,genres]. Use only supplied IDs. Output JSON: {\"ids\":[id,...]}." },
          { role: "user", content },
        ] }),
      });
      if (!response.ok) {
        await response.body?.cancel().catch(() => {});
        throw new Error("Ollama unavailable");
      }
      const result = await response.json();
      const raw = result.message?.content?.trim().replace(/^```(?:json)?\s*|\s*```$/gi, "");
      const { ids } = JSON.parse(raw);
      if (!Array.isArray(ids)) return [];
      const indexed = new Map(candidates.map(([id], index) => [id, items[index]]));
      return [...new Set(ids.map(id => typeof id === "string" && /^\d+$/.test(id) ? Number(id) : id))]
        .filter(id => indexed.has(id)).slice(0, 3).map(id => indexed.get(id));
  } catch {
    unavailableUntil.set(provider, Date.now() + 30_000);
    return [];
  }
}

const clean = text => text.trim().toLowerCase().replace(/[.!?,]+$/u, "").replace(/\s+/g, " ");
const idList = value => Array.isArray(value)
  ? [...new Set(value.filter(id => Number.isSafeInteger(id) && id > 0))].slice(-120) : [];
const greeting = /^(?:hi|hey|hello|sain\s*(?:uu|bain uu)?|sainuu|сайн\s*(?:уу|байна уу)?|сайнуу|сайн байна уу)$/iu;
const oldFilms = /\b(?:huuchnii|huuchin|old|classic)\b|хуучн(?:ий|ы)|сонгодог/u;
const another = /\b(?:uur kino|oor kino|another(?: movie)?|more movies|different movies?)\b|өөр кино|дахиад/u;
const ordinals = /\b([1-3])\s*(?:dahi|dehi|dugaar|st|nd|rd)|([1-3])\s*(?:дахь|дэх|дугаар)|\b(first|second|third)\b|(эхний|хоёр дахь|гурав дахь)/iu;

async function interpretWithOllama(endpoint, text) {
  try {
    const response = await fetch(endpoint, {
      method: "POST", signal: AbortSignal.timeout(6500), redirect: "error", cache: "no-store",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ model: process.env.OLLAMA_MODEL?.trim() || modelDefault,
        stream: false, format: "json", options: { temperature: 0, num_predict: 100 },
        messages: [{ role: "system", content: 'Classify a cinema request in English or Mongolian (including Latin transliteration). Output a JSON object with intent (recommend or clarify), optional explicit genre (Thriller, Mystery, Horror, Sci-Fi, Comedy, Romance, Action, Drama, Animation, Adventure, Crime, Fantasy, Documentary, Family, History, Music, War, Western), optional start and end years. Do not guess constraints or recommend titles.' },
          { role: "user", content: text }] }),
    });
    if (!response.ok) return null;
    const result = JSON.parse((await response.json()).message.content);
    if (result?.intent !== "recommend") return null;
    const year = value => Number.isInteger(value) && value >= 1888 && value <= new Date().getUTCFullYear();
    const genre = Object.hasOwn(aliases, result.genre) ? result.genre : undefined;
    const start = year(result.start) ? result.start : undefined;
    const end = year(result.end) ? result.end : undefined;
    return start > end ? null : { genre, start, end };
  } catch {
    return null;
  }
}

export async function recommendations(messages, language, memory = {}) {
  const english = language === "en-US";
  const tr = (en, mn) => english ? en : mn;
  const conversation = (message, items = [], source = null) =>
    ({ mode: "conversation", source, follow_up: message, items });
  if (!Array.isArray(messages) || messages.length < 1 || messages.length > 30
    || messages.some(message => typeof message !== "string" || !message.trim() || message.trim().length > 500)) {
    throw new HttpError(400, english ? "Enter a movie request between 1 and 500 characters."
      : "Киноны хүсэлтээ 1–500 тэмдэгтээр бичнэ үү.");
  }
  const current = clean(messages.at(-1));
  if (greeting.test(current)) return conversation(tr("Hi! What kind of movie are you in the mood for today?",
    "Сайн уу! Өнөөдөр ямар төрлийн кино үзмээр байна?"));
  if (/^(?:thanks|thank you|bayarlalaa|баярлалаа)$/iu.test(current)) {
    return conversation(tr("You're welcome! Ask me about any of the films, or tell me what you’d like next.",
      "Зүгээр ээ! Санал болгосон киноны талаар асууж эсвэл дараа нь юу үзмээр байгаагаа хэлээрэй."));
  }
  const latest = parseMovieRequest(messages.at(-1));
  if (oldFilms.test(current) && latest.start === undefined && latest.end === undefined && !latest.similarTo) {
    return conversation(tr("Which era are you interested in: the 1980s, 1990s, or 2000s?",
      "Аль үеийн кино сонирхож байна? 1980, 1990 эсвэл 2000-аад оны кино юу?"));
  }
  const recent = idList(memory?.lastIds).slice(-3);
  const ordinal = current.match(ordinals);
  const compared = /(?:\bcompare\b|харьцуул|haritsuul)/iu.test(current);
  const titleQuestion = messages.at(-1).trim().match(/^(?:tell me about|what is|танилцуул[: ]|киноны тухай[: ])\s+(.+?)[.!?]*$/iu);
  const titlePair = compared && messages.at(-1).trim().match(/^(?:compare|харьцуул[: ]|haritsuul[: ])\s+(.+?)\s+(?:and|vs\.?|ба|болон)\s+(.+?)[.!?]*$/iu);
  if (ordinal || compared || titleQuestion) {
    const indexes = { first: 1, second: 2, third: 3, "эхний": 1, "хоёр дахь": 2, "гурав дахь": 3 };
    const index = Number(ordinal?.[1] ?? ordinal?.[2] ?? indexes[ordinal?.[3] ?? ordinal?.[4]]) - 1;
    const films = (await Promise.allSettled(titlePair
      ? titlePair.slice(1).map(title => guideMovieByTitle(title.trim(), language))
        : titleQuestion && !ordinal ? [guideMovieByTitle(titleQuestion[1].trim(), language)]
        : (compared ? recent.slice(0, 2) : recent.slice(index, index + 1)).map(id => guideMovie(id, language))))
      .flatMap(result => result.status === "fulfilled" && result.value?.title ? [result.value] : []);
    if (!films.length) return conversation(tr("I couldn’t find that film. Share its exact title or ask about a film in the last list.",
      "Тэр киног олсонгүй. Бүтэн нэрийг нь бичих эсвэл сүүлчийн жагсаалтаас асуугаарай."));
    const shared = films.length === 2 ? films[0].genres.filter(genre => films[1].genres.includes(genre)) : [];
    const message = films.map(item => `${item.title}: ${item.description || tr("No synopsis is available.", "Товч агуулга байхгүй байна.")}`).join("\n\n");
    return conversation(shared.length ? message + "\n\n" + tr("Shared genres: ", "Ижил төрөл: ") + shared.join(", ") : message,
      [], films[0].source);
  }
  const excluded = idList(memory?.seenIds);
  const omittedTitles = new Set(messages.flatMap(message => {
    const rejected = message.match(/(?:^|[,;])\s*(?:exclude|skip|already watched|i(?:'ve| have) seen|үзсэн|uzsen)\s*[: ]\s*([^,;]+)|^(.+?)\s+(?:үзсэн|uzsen)[.!?]?$/iu);
    return rejected ? [clean((rejected[1] ?? rejected[2]).trim().replace(/^["“]|["”]$/g, ""))] : [];
  }));
  const requests = messages.filter(message => !greeting.test(clean(message)) && !ordinals.test(clean(message)));
  const preferences = conversationPreferences(requests);
  const endpoint = ollamaEndpoint();
  const explicit = Object.values(preferences).some(value => value !== undefined);
  const recommendation = another.test(current) ||
    /\b(?:recommend|suggest|movie|movies|film|films|kino|comedy|thriller|funny)\b|кино|санал|инээд/u.test(current);
  const generic = /^(?:recommend(?: me)? a movie|suggest (?:a|some) movies?|надад кино санал болго|кино санал болго|(?:nadaa )?kino sanal bolgo)$/iu.test(current);
  if (!explicit && (!recommendation || (!generic && !another.test(current)))) {
    const parsed = endpoint ? await interpretWithOllama(endpoint, current) : null;
    if (!parsed) return conversation(tr("Tell me what kind of film you want, or name a movie you’d like to discuss.",
      "Ямар төрлийн кино үзмээр байгаагаа эсвэл ярилцах киноныхоо нэрийг бичээрэй."));
    Object.assign(preferences, parsed);
  }
  const repeated = /\b(?:same movies again|show (?:them|the same movies) again|repeat (?:the list|recommendations))\b|ижил киногоо дахин/u.test(current);
  const exclude = new Set(repeated ? [] : excluded);
  if (!repeated && /\b(?:skip|exclude|already watched|already seen|uzsen)\b|үзсэн|хас/u.test(current) && !omittedTitles.size) {
    recent.forEach(id => exclude.add(id));
  }
  const eligible = items => [...new Map(items.filter(item => !exclude.has(item.id)
    && !omittedTitles.has(clean(item.title)) && !omittedTitles.has(clean(item.original_title || ""))
    && (!preferences.genre || item.genres.includes(preferences.genre))
    && (!preferences.start || Number(item.year) >= preferences.start)
    && (!preferences.end || (item.year && Number(item.year) <= preferences.end)))
    .map(item => [item.id, item])).values()];
  let catalog;
  try {
    catalog = await filmGuideCatalog(preferences, language);
    const first = eligible(catalog.items);
    const more = first.length < 3 && catalog.has_more && (exclude.size || omittedTitles.size)
      ? await filmGuideCatalog({ ...preferences, page: 2 }, language) : null;
    catalog.items = more ? eligible([...first, ...more.items]) : first;
  } catch (error) {
    if (!(error instanceof HttpError)) throw error;
    throw new HttpError(503, english ? "The movie catalog is unavailable. Please try again."
      : "Киноны каталог түр ажиллахгүй байна. Дахин оролдоно уу.");
  }
  // Check catalog records before presenting them; do not show an unchecked card
  // when its rating/runtime lookup fails.
  const inspect = async item => item.source === "TMDB" && (item.image || item.description)
    ? guideMovie(item.id, language).then(detail => detail && ({ ...item,
      description: item.description || detail.description, duration: detail.duration }), () => null)
    : item;
  const candidates = (await Promise.all(catalog.items.slice(0, 9).map(inspect))).filter(item => item
    && (!preferences.minRuntime || Number(item.duration) >= preferences.minRuntime)
    && (!preferences.maxRuntime || (Number(item.duration) > 0 &&
      Number(item.duration) <= preferences.maxRuntime - Number(preferences.runtimeExclusive))));
  // Similarity endpoints are noisy: put shared genres ahead of unrelated results.
  if (catalog.seed) {
    const overlap = item => item.genres.filter(genre => catalog.seed.genres.includes(genre)).length;
    candidates.sort((a, b) => overlap(b) - overlap(a));
  }
  const ranked = endpoint && candidates.length ? await rankWithOllama(endpoint, requests, candidates) : [];
  const selected = ranked.length ? ranked : candidates.slice(0, 3);
  const mode = ranked.length ? "ollama" : "catalog";
  const follow_up = selected.length
    ? (english ? `Suggested from the ${catalog.source} catalog.` : `${catalog.source} каталогоос санал болгож байна.`)
    : (english ? "No matching movies were found. Try changing a filter or naming another movie."
      : "Тохирох кино олдсонгүй. Шүүлтээ өөрчлөх эсвэл өөр киноны нэр бичээрэй.");
  return { mode, source: catalog.source, follow_up, items: selected.map(item => {
    const facts = [
      catalog.seed ? tr(`TMDB relates this film to ${catalog.seed.title}.`, `TMDB-д ${catalog.seed.title} кинотой холбоотой гэж бүртгэгдсэн.`) : null,
      catalog.seed && item.genres.some(genre => catalog.seed.genres.includes(genre))
        ? tr("Shared genres: ", "Ижил төрөл: ") + item.genres.filter(genre => catalog.seed.genres.includes(genre)).join(", ") : null,
      preferences.genre ? tr("Matches your requested genre.", "Таны хүссэн төрөлд багтана.") : null,
      preferences.start || preferences.end ? tr("Fits your requested release period.", "Таны хүссэн үед гарсан кино.") : null,
      preferences.minRuntime || preferences.maxRuntime ? tr("Fits your runtime filter.", "Таны хүссэн хугацаанд багтана.") : null,
      preferences.actor ? tr(`Features ${preferences.actor}.`, `${preferences.actor} тоглосон.`) : null,
      preferences.director ? tr(`Directed by ${preferences.director}.`, `${preferences.director} найруулсан.`) : null,
      preferences.originalLanguage ? tr("Matches your requested original language.", "Таны хүссэн эх хэлээр бүтээсэн.") : null,
      preferences.country ? tr("Matches your requested country of origin.", "Таны хүссэн улсад бүтээсэн.") : null,
    ].filter(Boolean);
    return { ...item, reason: facts.join(" ") || tr("A pick from the catalog for this request.", "Таны хүсэлтэд зориулж каталогоос сонгосон кино.") };
  }) };
}
