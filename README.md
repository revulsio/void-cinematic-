# Void Cinema

Монгол, англи хэлтэй Flutter кино каталог. Next.js нь веб апп болон API-г нэг хаягаас үйлчилнэ. Хэрэглэгч бүртгүүлэх, профайл үүсгэх, кино хадгалах, үнэлэх, тэмдэглэл хөтлөх боломжтой.

## Локал ажиллуулах

Node.js 24+ болон Flutter суулгаад төслийн үндсэн хавтсаас:

```powershell
npm.cmd ci
if (-not (Test-Path .env)) { Copy-Item .env.example .env }

Push-Location flutter_app
flutter pub get
flutter build web --base-href /flutter/
Pop-Location
npm.cmd run dev
```

[Void Cinema](http://127.0.0.1:5001/flutter/) · [Health check](http://127.0.0.1:5001/health) · [Flutter гарын авлага](flutter_app/README.md)

[.env.example](.env.example)-ийг лавлагаа болгон ашиглана:

- `TMDB_ACCESS_TOKEN`: TMDB каталог. Түлхүүргүй үед зөвхөн Studio Ghibli каталог ажиллана.
- `BREVO_API_KEY`, `BREVO_SENDER_EMAIL`, `VOID_SECRET_KEY`: имэйл баталгаажуулалт, нууц үг сэргээх тохиргоо. `BREVO_SENDER_EMAIL` нь Brevo-д баталгаажсан хаяг байна.
- Локал өгөгдөл SQLite-д хадгалагдана. Dev Tunnel ашиглах бол тухайн туннелийн бүтэн HTTPS origin-ийг `VOID_TRUSTED_ORIGINS`-д нэмээд Next.js-ийг дахин асаана. Wildcard ашиглахгүй.

## Render дээр байршуулах

Render-д GitHub репогоо холбоод **New → Web Service → Node** сонгоно. Root directory-г репогийн үндсэн хавтсаар үлдээнэ. `.env`, API түлхүүр, SQLite файлыг Git-д нэмэхгүй.

**Build Command**

```sh
npm ci && flutter_sdk="$(mktemp -d)" && git clone --depth 1 --branch 3.47.5 https://github.com/flutter/flutter.git "$flutter_sdk" && (cd flutter_app && "$flutter_sdk/bin/flutter" pub get && "$flutter_sdk/bin/flutter" build web --base-href /flutter/) && npm run build
```

**Start Command**

```sh
npx --no-install next start --hostname 0.0.0.0 --port "$PORT"
```

**Health Check Path:** `/health`

Render-ийн **Environment** хэсэгт локал тохиргооны түлхүүрүүдээс гадна:

| Хувьсагч | Утга |
| --- | --- |
| `NODE_VERSION` | `24.21.0` |
| `VOID_PUBLIC_ORIGIN` | Render-ийн HTTPS origin, жишээ нь `https://your-service.onrender.com` — `/flutter/` нэмэхгүй |
| `VOID_SECURE_COOKIES` | `1` |
| `AI_PROVIDER` | `catalog` — Render Free дээр Ollama шаардахгүй |
| `POSTGRES_HOST`, `POSTGRES_PORT`, `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD` | Ижил region дахь PostgreSQL-ийн дотоод холболтын утгууд |

Шинэ PostgreSQL сан ашиглавал хүснэгтүүд автоматаар үүснэ; локал SQLite өгөгдөл шилжихгүй. Түр demo-д PostgreSQL тохируулахгүй байж болно, гэхдээ Render restart эсвэл redeploy хийхэд SQLite-д хадгалсан өгөгдөл алдагдана.

Deploy дууссаны дараа `/health`, `/flutter/` болон бүртгэл, имэйл баталгаажуулалтыг шалгана.

### VOID AI — Кино зөвлөх

Локал орчинд `AI_PROVIDER=auto`, `OLLAMA_BASE_URL=http://127.0.0.1:11434`,
`OLLAMA_MODEL=qwen2.5:1.5b` нь үндсэн тохиргоо. Ollama боломжгүй үед шүүлтүүртэй
каталогийн хариуг тусад нь тэмдэглэнэ. Мэндчилгээ болон тодруулах асуултад
зөвлөмж шууд үүсгэхгүй. Чатын түүх зөвхөн нээлттэй дэлгэцийн санах ойд
байх бөгөөд шинэ чат эхлүүлэх эсвэл яриа цэвэрлэхэд арилна.

## Vercel дээр байршуулах

`revulsio/MovieDB_Improved` репог Next.js preset, үндсэн root directory-той
импортлоно. Production Branch нь `void-cinema-vercel` байна. Build Command override
хийхгүй: `vercel.json` Flutter Web болон Next.js-ийг хамтад нь build хийнэ.

Vercel-ийн runtime файлд бичих боломжгүй тул байнгын PostgreSQL ашиглана.
Project → Environment Variables хэсэгт `POSTGRES_HOST`, `POSTGRES_PORT`,
`POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_SSLMODE`-ийг
PostgreSQL үйлчилгээний өгсөн утгаар тохируулна. Дотоод Render hostname биш,
Vercel-ээс хүрэх PostgreSQL endpoint ашиглана. Одоо байгаа SQLite өгөгдөл
автоматаар шилжихгүй.

Серверийн шаардлагатай TMDB, Brevo, MDPay болон session-ийн тохиргоог
Vercel-д тусад нь оруулна. Локал `.env`-г бүхлээр нь импортлохгүй.
`AI_PROVIDER=catalog`-аар ажиллуулж, deploy дууссаны дараа `/health`,
`/flutter/membership` болон нэвтрэлтийг шалгана.

## Тест

```powershell
npm.cmd test
npm.cmd run build
Push-Location flutter_app
flutter analyze
flutter test
Pop-Location
```
### MDPay демо гишүүнчлэл

MDPay нь үндсэн демо төлбөрийн үйлчилгээ. Серверийн `.env` файлд
`MDPAY_API_URL=https://mdpay-web.vercel.app/api/merchant`, `MDPAY_DEMO_MODE=true`
болон `MDPAY_API_KEY`-г тохируулна. Түлхүүрийг Flutter build, Git эсвэл
браузерт бүү оруул. QPay тохиргоо шаардахгүй; QPay сонголт нийтэд харагдахгүй.
Зөвхөн симуляцын хэтэвч ашиглана. Бодит мөнгө болон автомат төлбөр байхгүй.

Сервер нэхэмжлэл үүсгэхэд үнэ, MNT валют, reference-ийг шалгана. Хүчинтэй
төлөгдөөгүй нэхэмжлэл байвал дахин нээнэ. Нэхэмжлэл тодорхой татгалзсан бол
шууд, үүссэн эсэх нь тодорхойгүй бол 30 секундийн дараа дахин оролдож болно.
MDPay ижил invoice ID-д `PAID` гэж хариулсан үед л сервер эрхийг нэг удаа
олгоно. MDPay нэхэмжлэлийн дүн, валют, reference үүссэний дараа өөрчлөгдөхгүйг
үйлчилгээ үзүүлэгч баталсны дараа л серверт `MDPAY_INVOICE_IMMUTABILITY_CONFIRMED=true`
тохируулна. Баталгаа байхгүй бол төлсөн гүйлгээг хяналт шаардлагатай төлөвөөр
хадгалж, гишүүнчлэлийг автоматаар идэвхжүүлэхгүй. Баталгаа тохируулсны дараа
хадгалсан нэхэмжлэлийг төлбөрийн түүхээс дахин шалгаж болно.
Буцах холбоос, браузераас ирсэн төлөвт итгэхгүй. Checkout нээлттэй
үед төлбөр автоматаар шалгагдана; түүхээс нээгээд гараар шалгаж болно.
Серверийн логт зөвхөн MDPay ажиллагаа, HTTP код, алдааны ангилал бичигдэнэ.
