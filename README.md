# PageChime — Interactive Sound Effects for Family Storytime

PageChime enhances parent-child reading by listening to a parent's narration and playing matching sound effects in real time. Read any physical children's book aloud — when the story mentions a frog, rain, a car, or a knock at the door, the app plays the corresponding sound.

## Current Scope

- Native iOS 17+ app built with Swift and SwiftUI
- Live speech recognition in English, Simplified Chinese, Traditional Chinese (Mandarin), Cantonese, Spanish, French, German, Japanese, Korean and Portuguese (the last six have no keyword list yet: they rely on photographed books, shared plans and AI)
- Two-speed analysis: an **instant local keyword path** on every partial transcript, plus a **scene-aware LLM** (with a learned phrase cache) for sounds keywords miss and for the scene's ambience
- A small Cloudflare Worker backend (`backend/`) holds the OpenAI key and only serves genuine copies of the app (App Attest)
- 58 bundled bilingual sound effects across animals, weather, vehicles, machines, actions, and environments, all generated with ElevenLabs (44.1 kHz stereo; background sounds are 30s loops). Each is the first variant of a **cloud sound library** (R2) sound: the bundled copy plays at once, offline too, and the other variants download for variety. The library also holds sounds only the LLM can choose; everything is downloaded on demand into a 200 MB on-device cache
- Cloud sounds are 44.1 kHz stereo with several variants each (never the same variant twice in a row); cloud ambience streams from disk and loops with an equal-power crossfade
- Layered ambience: up to 3 looping beds (e.g. storm + rain) that set the scene and then fade out: after 30 seconds, or, on a photographed page, after the 10-120 seconds the page analysis judged right; they change with the scene and duck under the reader's voice
- One-shot variation: slight random pitch and level on every play, and overlapping playback
- Proximity-based negation detection in the keyword path (e.g. "There was no frog" / "没有青蛙" → no sound); English keywords must start a word ("then" ≠ "hen")
- Unified 3-second per-sound cooldown to suppress repeats
- A night-time reading flow: **Home** (scan the first page, or read without scanning) → **Page scanned** (the page text with its trigger words highlighted, and the sounds that are ready) → **Reading** (a dark, dimmed "theatre" screen whose glow follows the scene, with the latest sound, the page's cue progress, pause and next page) → **The end** (minutes, pages and sounds for the story)
- Bilingual UI that follows the selected reading language; language, volume, screen dimming and the debug log live in Settings
- Debug log (Settings) showing each analysis: input text, method (Cache / LLM / Keyword / Page / No Match), wait and analysis latency, and matched sounds

## Architecture

```
┌────────────────────────────────┐
│        ContentView (UI)        │
│ home · page scanned · reading ·│
│ the end · settings + debug log │
└──────────────┬─────────────────┘
               │
┌──────────────▼─────────────────┐
│    ReadingSessionViewModel     │
│  instant keywords · cache +    │
│  scene LLM · cooldowns         │
└──┬────────┬────────┬────────┬──┘
   │        │        │        │
┌──▼───┐ ┌──▼───┐ ┌──▼─────┐ ┌▼───────────┐
│Speech│ │Sound │ │Backend │ │SoundEffect │
│Recog.│ │Cache │ │Sound   │ │Player      │
│ Svc  │ └──────┘ │Matcher │ └────────────┘
└──────┘          └──┬─────┘
                     │ HTTPS + App Attest session
          ┌──────────▼───────────┐     ┌────────┐
          │ PageChime API        │────►│ OpenAI │
          │ (Cloudflare Worker)  │     └────────┘
          └──────────────────────┘
          ┌──────────────┐   ┌──────────────┐
          │ StoryEvent   │──►│TriggerLibrary│
          │ Engine       │   └──────────────┘
          │ (instant)    │
          └──────────────┘
```

| Component | Responsibility |
|-----------|---------------|
| `SpeechRecognizerService` | Microphone capture, live speech-to-text via Apple Speech framework, auto-restart on timeouts and interruptions |
| `SoundCache` | Persistent phrase → sound cache learned from LLM results; per-language buckets, up to 5,000 entries each, LRU eviction |
| `BackendSoundMatcher` | Sends new text plus recent story context to the PageChime API; returns one-shot sounds with trigger phrases, plus the ambience set for the current scene |
| `AppAttestSessionProvider` | Proves the app is genuine with App Attest and caches the hour-long session token (Debug builds on the simulator use a local dev session instead) |
| `backend/` (Cloudflare Worker) | Owns the prompt and sound catalog (bundled sounds + the cloud library), calls OpenAI (`gpt-4o-mini`) with the server-side key, serves the library from R2, verifies App Attest, rate-limits each device |
| `StoryEventEngine` | Offline keyword matching with exclude patterns, word-start matching, proximity negation, and cooldowns |
| `TriggerLibrary` | Bilingual keyword-to-sound mappings (English + Chinese); also supplies Speech contextual strings |
| `SoundEffectPlayer` | AVAudioEngine mixer: pooled one-shot voices with random pitch/level, up to 3 ambience beds, ducking under speech. Bundled sounds are pre-decoded; cloud one-shots are decoded on first use, cloud ambience streams from its file with a crossfaded loop. Missing cloud sounds are downloaded: one-shots play only if that takes under 1.5s, ambience starts if the scene still wants it |
| `SoundLibrary` | Cloud library client: fetches `/v1/library` (ETag-cached, stored for offline use), downloads `/v1/sounds/<file>` into a 200 MB LRU cache, picks variants, and describes cloud sounds to the view model and player |
| `ReadingSessionViewModel` | Runs the instant keyword path, dispatches cache/LLM segments, applies scenes, arms scanned-page cues, tracks the story (pages, sounds, pause/resume) and the debug log |
| `ContentView` | Switches between `HomeView`, `PageReadyView`, `ReadingView` and `RecapView`, and presents the scanner and `SettingsView`. Night palette and New York serif headings (`Theme`) |

Speech, playback and analysis are injected via protocols (`SpeechRecognizing`, `SoundEffectPlaying`, `SoundMatching`) for testability.

## How Analysis Works

1. **Instant keyword path** (`StoryEventEngine`): every partial transcript is scanned locally, so obvious sounds ("frog", "thunder", "knock") play with no network wait.
2. **Segments** (`SegmentPolicy`): every LLM call repeats the whole sound catalog, so text is sent in sentence-sized pieces rather than every few words. New text goes out at once when it reaches 60 characters (Chinese: 20), or, in English, when it names a cloud sound ("wolf", "dragon") and is at least 12 characters, since only the LLM can pick those. Otherwise it waits for the reader to pause: after 0.6s if at least 30 characters are new (Chinese: 10), after 1.2s if at least 12 (4), and after 2.5s for anything.
3. **Cache** (`SoundCache`): each segment is normalized and checked against trigger phrases learned from earlier LLM results; hits play instantly.
4. **Scene LLM** (`BackendSoundMatcher` → PageChime API): every segment is also sent, via the backend, to `gpt-4o-mini` with the previous ~300 characters as context. It returns one-shot sounds for the new text and the ambience beds for the current scene (or `null` to keep the scene). Requests run concurrently and are never cancelled by newer speech.
5. **Merging**: LLM one-shots already played by the keyword path for that text are skipped; one-shots arriving more than 4s late are dropped; ambience is always applied, since it follows the scene rather than a single word. A bed plays once while the scene stays the same, then rests at least a minute before a word or a return to the scene starts it again.
6. **Prefetch**: the LLM also lists up to 6 `upcoming` sounds the story makes likely soon (the wolf once Red Riding Hood enters the forest, the giant once Jack climbs the beanstalk). `SoundLibrary` downloads one variant of each that isn't on disk yet, two at a time in the background, so cloud sounds are usually ready before the text reaches them. The debug log (Settings) shows what was prefetched.

### Photographing the Book First

Optionally, the parent photographs the whole book before reading it (**Photograph the book**: the document camera on a device, a photo picker in the simulator). Each photo is one page (or a two-page spread). `BookPreparer` prepares them in order, and the **Your book** screen shows each page's progress and any page that needs a look (no words found, or analysis failed, with **Try again**; any page can be retaken, and **+** adds more pages). Reading can start once page 1 is ready. The design, with what was measured and changed along the way, is in [docs/book-mode-design.md](docs/book-mode-design.md).

1. **Text recognition on device** (`VisionTextRecognizer`), one page at a time: Apple Vision reads the page (the reading language, plus English) in reading order. Alongside, a small copy of the photo is made (long edge 768 px, JPEG) unless **Use the pictures too** is off in Settings.
2. **Book overview** (`POST /v1/book/overview`), once, from every page's text (no pictures): the book's characters and the sounds it will need. The sounds start downloading at once, and a short brief goes along with each page's analysis.
3. **Page analysis** (`POST /v1/analyze-page`), three pages at a time, each with the brief, the end of the page before and the start of the page after, and its small picture (sent to OpenAI at low detail): it returns every sound cue in reading order with a 2-5 word trigger phrase copied from the page (the server drops any phrase that isn't really on the page), the opening ambience (from the text or the picture: rain that's drawn but not written), `elements` (things drawn that make a sound, downloaded ahead so a parent pointing at the duck hears it at once), an `arrival` sound for a page of pictures only, and sounds for the following pages. About 1.5s and $0.0002 per page with gpt-5.6-luna, the model set by `OPENAI_BOOK_MODEL` for whole-book work (measured; see the design doc, sections 8.1-8.4). Models newer than gpt-4.1 are called through the Responses API, because Chat Completions never serves their requests with a picture from the prompt cache. Live reading stays on gpt-4o-mini (`OPENAI_MODEL`), through Chat Completions.
4. **Before reading**: each page's sounds are prefetched as soon as it's analyzed. Opening a page starts its ambience (turning forward lets the current one play out unless the page sets its own; going back leaves it behind) and gives its trigger phrases to speech recognition as hints.
5. **While reading**: the app follows the reading from page to page (`PageTracker`): the last few words heard are compared with every page's text (English word pairs, Chinese 3-character runs), favouring the open page and the next one, and a page takes over when it matches clearly better twice in a row. The next page's cues are armed too, so reading straight on plays them and turns the page. A page of pictures only is reached after a 4-second pause at the end of the page before, or when the parent names something drawn on it, and plays its arrival sound. "Turned to page 3" shows briefly; if the words stop matching any page (talking about the pictures, skipping around) the screen says it lost the page, and tapping the page number picks it. The parent can also turn pages on the phone too (swipe, or the arrows). Each partial transcript is checked against the open page's cues, and a cue plays the moment its phrase is heard, with no network wait. Long phrases also match on their last three words (Chinese: last four characters) in case the start is misheard. Each cue plays once per visit to the page; ambience cues change the scene. The live analysis keeps running alongside, for anything said off the page.

**Shared plans by ISBN.** If the barcode on the back cover is photographed (`VisionBarcodeReader`, EAN-13 starting 978/979; that photo isn't a page), the app first asks `GET /v1/books/<isbn>` for another family's plan. Each page that matches one in the plan (by fingerprint: hashed word pairs; a page of pictures only by its place after a matched page) takes the plan's sounds, with the trigger phrases found again in this photo's own text by their hashes; the rest are analyzed through `POST /v1/books/<isbn>/pages`, which also adds them to the shared plan (a page already there counts one more family). The server keeps no text: see `backend/src/shared.ts`. The book screen shows how many pages came ready-made.

**Only the cover.** "Short on time? Just photograph the cover" takes the cover and the barcode. If another family shared the book, it opens page by page as if every page had been photographed: the phone has no text, but page fingerprints and hashed trigger phrases are enough to follow the reading and play each cue (speech is hashed the same way and compared). Otherwise `POST /v1/book/predict` guesses the sounds from the cover's words and picture; they're downloaded ahead, the guessed setting plays from the start, and reading works as without scanning. The screen says plainly that the sounds are a guess from the cover and that photographing every page works much better.

**Bookshelf.** Once every page is prepared, the book goes on the shelf on the home screen (`BookStore`: each book's page text, sound plan and overview as JSON, plus a 240 px cover, in Application Support on the phone). Tapping it opens the book ready to read, with no photos and no AI; long-press to rename or remove it. While a prepared page is being read, the live analysis isn't called at all: what's heard is compared with the open page and its neighbours, and only words that aren't from the book (talking about the pictures, an aside) are sent. Reading a photographed book again costs next to nothing.

**Improving a book after reading** (opt-in; `BookImprover`, `backend/src/improve.ts`; design doc 5.2-5.4). After reading a book on the shelf, the summary page asks once whether to turn this on, saying what's uploaded, what the AI does, how long the words may wait at most (7 or 30 days; they are deleted as soon as the book is improved) and whether improvements are shared; Settings changes it later. Once on, after each reading the app sends the server counts only (`POST /v1/improve/check`: sounds marked wrong, rating, sounds the plan missed, late sounds, lost page following, sounds that should have played) for the book's readings not yet sent. The server says yes if a sound was marked wrong (another or none chosen), the rating was 1-3 stars, or the problems add up to more than 15% of the sounds that should have played, or 3 or more; that last check is capped at 2 improvements per book per month for everyone (`IMPROVE_*` in wrangler.toml), and on the free plan improvements that aren't shared (sharing off, or no barcode) are limited to 2 per book and 5 in all a month (`FREE_PRIVATE_IMPROVEMENTS_*`); past that the readings stay on the phone and the app offers Plus, at most once a day. Otherwise the readings stay on the phone and add up with the next ones. On a yes the app uploads the readings with the book's pages and plan (`POST /v1/improve/upload`). A cron trigger every 10 minutes deletes readings past their retention, sends waiting books to OpenAI's Batch API with the whole-book model (half price, back within 24 hours) and collects the results: the model's changes are checked like any page analysis, what the parent marked wrong always holds, and the plan is stored as the book's next version with fingerprints and hashed phrases only (as a shared plan). The next time the book opens (or the shelf appears) the app downloads it (`GET /v1/improve/books/<id>`), finds the phrases again in its own text, and the shelf shows "v2" / "第 2 版". A book known only by its cover gets pages from the transcript, so from then on it's followed page by page. With sharing on and a barcode, improved pages fill gaps in the shared ISBN plan under the usual rules. Devices that aren't signed in are known by their App Attest key (hashed); `improve_books.account_id` is there for Apple sign-in.

**Sharing improvements across families** (`backend/src/sharing.ts`, `SharedImprovements.swift`; design doc 7, stage I). With sharing on and a barcode, what an improvement changed on each page the shared ISBN plan has (a cue added or taken out, a drawn thing, a new background) becomes that family's votes on the page. An edit is accepted when its support minus the families voting the other way reaches 2: each family counts once, or twice for the sound the parent marked wrong or chose instead, so two families agreeing, or one parent's own "that's wrong", change the shared plan; one family alone gets at most 3 edits accepted per book (`SHARE_*` in wrangler.toml). Accepted edits change the shared pages and are logged with the plan's next version; a family with the book already on its shelf gets them the next time it opens the book (`GET /v1/books/<isbn>?since=<version>`, never while reading), with the phrases found in its own text and a sound it marked wrong never put back. The book page thanks the families who improved it ("N 个家庭帮这本书变得更好") and says whether this family's improvements were shared or are waiting for another family. Turning sharing off (`POST /v1/improve/share`) withdraws votes not yet accepted; so does removing the book. Families are known to the shared plan by a hash of their device and the book, so their votes can't be linked across books.

The reading screen says why a sound is silent and what happens next: the words heard so far sit under the rings, and a notice under them explains a sound still downloading (it plays when it arrives, or instantly next time if it came too late), a failed download, no internet (sounds on the phone still play), recognition restarting after it got stuck, or a phrase the library has no sound for yet (only when nothing else played; the server returns the phrase to the app but stores only the model's description).

### Analysis Cost

Measured on a 1,400-character story read through the local API with `gpt-4o-mini` (about 14 characters per second of reading):

| | Calls | Input tokens per call (cached) | Output tokens per call | Per hour of reading |
|---|---|---|---|---|
| 30-character segments, full JSON answers | 56 | 1,213 (981) | 52 | ≈ $0.29 |
| Sentence-sized segments, empty keys left out | 33 | 1,263 (1,082) | 21 | ≈ $0.15 |

The catalog part of the prompt is identical on every call, so OpenAI serves it from its prompt cache at half price. It is still about two thirds of what's left, so the cost grows with the size of the catalog more than anything else. The worker logs token counts (never text) for each call as `analyze tokens: prompt=… cached=… output=…`.

## Privacy Design

- **Accounts are optional.** Without signing in, the PageChime API identifies a device only by an anonymous App Attest key. Settings offers **Sign in with Apple** (no name or email requested): the server keeps a hash of Apple's user ID, which devices are signed in, and the account's cloud bookshelf (below). **Delete account** in Settings removes all of it and revokes the app's Apple ID access (`docs/acceptance-stage-e.md`).
- **Transcript text goes through the PageChime API to OpenAI.** Newly recognized text snippets (plus ~300 characters of preceding story) are sent to the PageChime API on Cloudflare, which forwards them to OpenAI for sound matching and returns the result. The API does not store or log the text. Audio is never sent. Without a configured backend URL, the app uses fully local keyword matching.
- **The API stores App Attest keys and sound gaps.** Each device's attested public key and signature counter go in Cloudflare KV. When a story calls for a sound the library lacks, the model's short description of it (e.g. "a witch cackling") is counted in Cloudflare D1, with a hashed device ID so one reader counts once. The reader's text itself is never stored.
- **Cloud sounds are cached on device** in `Library/Caches/SoundLibrary` (up to 200 MB; iOS may purge it), with the library manifest in `Application Support/SoundLibrary`.
- **Photographed pages:** the text is read on device. A small copy of each photo (long edge 768 px) goes through the PageChime API to OpenAI with the text, for picture analysis; neither the API nor the app keeps it after the book is closed. **Use the pictures too** in Settings turns this off, and then only the recognized text is sent. The home screen says so before the camera opens.
- **Shared book plans keep no text.** For a book whose barcode was photographed, the server keeps, by ISBN and language, each page's sound choices, hashes of its word pairs (to recognise the page) and hashes of its trigger phrases with their length and rough position (to find them again in another family's photo). Hashes aren't encryption (someone with the book could test guesses), but nothing stored can be read as the book. No device or family information is kept with it.
- **The bookshelf is stored on device.** A photographed book's recognized page text, its sound plan and a small cover picture are kept in `Application Support/Books` so it can be read again; nothing on the shelf is uploaded unless the parent signs in. Removing a book from the shelf deletes its files.
- **Signed in, the bookshelf syncs.** Each book (title, ISBN, page text, sound plan, what was marked wrong, the small cover) is kept on the account's shelf in D1 (`backend/src/accounts.ts`), readable only by the account, so another iPhone or iPad with the same Apple ID gets it. It never goes into the shared plans. Reading records stay on the phone. A deleted book leaves only a tombstone (its ID and time) so other devices remove it too.
- **Learned phrases are stored on device.** `SoundCache` persists short trigger phrases (e.g. "the dog barked") and their sound IDs to `Documents/sound_cache.json`. Each reading's record (the words heard, the sounds played, what the parent marked wrong) is kept on the phone for up to 30 days (`ReadingRecordStore`), and can be deleted in Settings; it leaves the phone only with post-reading improvement on (below).
- **Post-reading improvement is off until the family turns it on** (summary page or Settings). Then a book's readings (words heard, sounds played, what was marked wrong, the rating) and its pages' words are uploaded only when the improvement rule calls for it, kept in D1 only until the book is improved (or the improvement fails for good), then deleted; one still waiting is deleted by the cron trigger after the retention chosen (7 days by default, or 30), and sent to OpenAI through the Batch API (requests with `store: false`; the batch's input and output files are deleted once collected). What's kept after that is the improved plan: fingerprints, hashed phrases and sound choices, no text. Settings can delete every uploaded reading at once; removing a book from the shelf deletes it on the server too. Readings recorded before it was turned on are never sent.
- **Live transcript and debug logs are in memory only** and are cleared when the session stops or the app terminates.
- **No analytics, advertising, or tracking SDKs.**
- **On-device speech recognition preferred.** The app requests `requiresOnDeviceRecognition = true` when the device supports it.
- **Apple Speech framework note:** Depending on the device, language, and iOS version, Apple may process speech data through Apple servers. See [Apple's Speech privacy documentation](https://developer.apple.com/documentation/speech) for details.

## How to Open and Run

### Requirements

- macOS with Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- iOS 17+ deployment target
- Physical iPhone recommended for microphone and speech recognition testing
- Node.js 20+ for the backend
- Optional: an OpenAI API key (without the backend, only keyword matching is used)

### Steps

1. Start the backend locally:

   ```bash
   cd backend
   npm install
   cp .dev.vars.example .dev.vars   # then put your OpenAI key in it
   npm run dev                      # serves http://localhost:8787
   ```

2. Generate the Xcode project: `xcodegen generate` (the project is defined in `project.yml`).
3. Open `PageChime.xcodeproj` in Xcode and select your development team under **Signing & Capabilities**.
4. Select a simulator or connected iPhone as the run destination.
5. Press **⌘R** to build and run. Press **⌘U** to run the tests (see [Testing](#testing)).

Debug builds talk to `http://localhost:8787` (`PAGECHIME_BACKEND_URL` in `project.yml`). That works from the simulator, which can't use App Attest and so gets a dev session (`ALLOW_DEV_SESSIONS=true` in `.dev.vars`). On a physical iPhone, `localhost` is the phone itself: run `npx wrangler dev --ip 0.0.0.0` and set `PAGECHIME_BACKEND_URL` to `http://<Mac name>.local:8787` (the name from `scutil --get LocalHostName`; unlike the LAN IP it doesn't change when the router hands out a new address, and `NSAllowsLocalNetworking` already allows it), or use the deployed URL (`https://pagechime-api.pagechime-app.workers.dev`), which needs no server on the Mac. The simulator can't use the deployed URL for AI analysis: it has no App Attest, and production doesn't issue dev sessions. A device always goes through App Attest, even in Debug.

> **Security note:** the OpenAI key lives only on the backend (`.dev.vars` locally, a Worker secret in production). An older `PageChime/Config/Secrets.swift` is no longer compiled in and can be deleted.

### Testing

| Layer | What it covers | Needs |
|---|---|---|
| Backend (`npm test` in `backend/`) | Worker routes, prompt parsing, App Attest, tokens, sound gaps, library build, audio checks and batch planning, post-reading improvement (the 5.4 rule, uploads, retention, the Batch API flow against a fake OpenAI), sharing improvements (the voting rule, versions, credits, withdrawal) | Nothing |
| App unit tests (`PageChimeTests`) | Keyword engine, view model (segments, cache, LLM merging, page cues, pause/resume, story totals), sound library, player, backend client, on-device text recognition, the onboarding demo sentences | Nothing |
| Live tests (`LiveBackendTests`, `LivePipelineTests`) | The real pipeline against a running backend: a rendered page goes through Vision text recognition and page analysis, a scripted reader reads it, and every cue must play in reading order; reading without scanning must get keyword sounds and an LLM scene; library download and streaming | `npm run dev` in `backend/` with the library uploaded |
| Story runs (`StoryRunTests`) | A whole original story (farm, forest with a wolf, storm, night; English and Chinese) read at a parent's pace through the live pipeline. Prints a line-by-line report: which sounds played, how late, through which path (keyword, LLM, cache, page), extra sounds and the analysis log. Keyword sounds must play at once and never twice for one mention. With spoken audio it also runs the story through Apple's real speech recognition and reports what each word was heard as and how long recognition took | The backend; for the speech runs, `PAGECHIME_STORY_AUDIO` (a folder with `en.wav` and `zh.wav`, e.g. made with `say`) and speech recognition allowed in the simulator |
| UI end-to-end tests (`PageChimeUITests`) | The app driven through its screens: first-launch onboarding (skip, demo, replay from Settings), reading without scanning with pause, resume and the recap, scan → read → next page → recap, and Chinese | The backend, for the scanning test |

The simulator has no microphone or document camera, so tests replace exactly those two: launched with `-ui-testing` (Debug builds only), the app reads `UITEST_SPEECH` with a scripted reader that grows the transcript a word at a time (`||` marks a page break, where it waits for the next start) and "photographs" the book in `UITEST_PAGES` by rendering each page as a photo. Everything after that (text recognition, the backend, cue matching, playback) is the real code.

Live and scanning tests are skipped unless `PAGECHIME_LIVE_BACKEND` is set. Run the backend with the free limits off (`npx wrangler dev --var FREE_LIMITS:false`): the simulator counts as a free device, so after a few runs a day its live readings and new-book pictures are used up and those tests get no AI. Then:

```bash
TEST_RUNNER_PAGECHIME_LIVE_BACKEND=http://localhost:8787 xcodebuild test -project PageChime.xcodeproj -scheme PageChime -destination 'platform=iOS Simulator,name=iPhone 17'
```

Add `-only-testing:PageChimeUITests` to run just the UI tests (about 1.5 minutes), or `-only-testing:PageChimeTests/StoryRunTests` for the story runs (about 3 minutes, 5 with speech audio; read the report in the test log). What can't run in the simulator, and still needs a device: real speech recognition and microphone input, App Attest, the document camera, screen dimming, and how the sounds actually sound.

### Deploying the Backend

```bash
cd backend
npx wrangler login
npx wrangler kv namespace create DEVICE_KEYS   # copy the id into wrangler.toml
npx wrangler d1 create pagechime-gaps          # copy the database_id into wrangler.toml
npx wrangler secret put OPENAI_API_KEY
npx wrangler secret put TOKEN_SECRET           # any long random string
npx wrangler secret put ADMIN_TOKEN            # optional: opens the cost dashboard
npx wrangler secret put APPLE_SIGNIN_KEY < AuthKey_XXXXXXXXXX.p8   # Sign in with Apple key, to revoke on account deletion
npx wrangler secret put APPLE_SIGNIN_KEY_ID    # its Key ID
npm run deploy
```

Create the sound bucket once with `npx wrangler r2 bucket create pagechime-sounds`. Post-reading improvement needs the cron trigger in `wrangler.toml` (deployed with the worker) and an OpenAI key allowed to use the Files and Batch APIs (a restricted key needs those scopes, write); without them, books wait in the queue and the worker logs why. Then set `PAGECHIME_BACKEND_URL` for Release in `project.yml` to the deployed `https://pagechime-api.<subdomain>.workers.dev` URL. Keep `ALLOW_DEV_SESSIONS = "false"` in production. Consider a monthly spending limit on the OpenAI project as a backstop.

### What the AI Costs

Every OpenAI call's token counts (never text) go to the `USAGE` D1 database, by day, endpoint and model, and by device (hashed). Open `https://<worker>/admin/usage` in a browser (any user name, `ADMIN_TOKEN` as the password) for the cost dashboard: estimated cost, calls, tokens and cost per call by endpoint, by day, and the heaviest devices. `GET /v1/admin/usage?days=30` with `Authorization: Bearer <ADMIN_TOKEN>` returns the same as JSON. Locally: `npx wrangler dev --var ADMIN_TOKEN:<anything>`, then `http://localhost:8787/admin/usage`.

Post-reading improvement shows as the `improve-batch` endpoint, priced at half the list price (Batch API). `GET /v1/admin/improve?days=30` (same Bearer token) lists improvements by reason and status, the thresholds in force, and improved books whose share of problems didn't go down at the new version (by a hash), which need another approach.

A device that has used `DAILY_TOKEN_CAP` tokens (wrangler.toml, 1,500,000 by default) in a UTC day gets `429 {"code": "daily_limit"}` from the AI endpoints until the next day; the library and shared plans still work. The app then plays keyword sounds only, says so once, and stops live analysis for the day.

### Running on a Physical iPhone

1. Connect your iPhone via USB or Wi-Fi.
2. In Xcode, select your device as the run destination.
3. If prompted, trust the developer profile on the device: **Settings → General → VPN & Device Management**.
4. Grant microphone and speech recognition permissions when prompted.

### Simulator Limitations

- The iOS Simulator does not have a real microphone — speech recognition will not produce results.
- Sound playback works in the simulator.
- Use a physical device to test the full reading flow.

## Required iOS Permissions

| Permission | Key | Purpose |
|-----------|-----|---------|
| Microphone | `NSMicrophoneUsageDescription` | Capture the parent's narration |
| Speech Recognition | `NSSpeechRecognitionUsageDescription` | Convert speech to text for event detection |
| Camera | `NSCameraUsageDescription` | Optional: scan the page about to be read |

## Cloud Sound Library

Cloud sounds need no app update. Put source audio (any format ffmpeg reads) in a folder with a `sounds.json`:

```json
[
  {
    "id": "wolf_howl",
    "kind": "oneShot",
    "name": "wolf",
    "category": "animal",
    "description": "a lone wolf howling at night",
    "files": ["wolf_howl_1.wav", "wolf_howl_2.wav", "wolf_howl_3.wav"]
  }
]
```

`kind` is `oneShot` or `ambience`; `category` is one of animal, weather, vehicle, action, environment, object (it picks the icon); `description` is what the LLM sees; each file is one variant. Then build and upload (requires ffmpeg):

```bash
cd backend
node scripts/build-library.mjs path/to/sounds --upload local    # for `npm run dev`
node scripts/build-library.mjs path/to/sounds --upload remote   # for production
```

The script converts each file to 44.1 kHz stereo AAC, normalizes loudness (one-shots −18 LUFS, ambience −26 LUFS so beds sit under the voice), trims leading silence from one-shots, names files by content hash, and uploads the manifest last. Ambience works best at 30s or longer: the player crossfades the end of the file into its start. The source folder is the source of truth: each build replaces the manifest. Only use audio licensed for commercial redistribution, and record its source.

A cloud sound may reuse a bundled ID (e.g. `thunder`) to add variants: the bundled version plays at once and a cloud variant is downloaded for next time.

### Generating Sounds with ElevenLabs

Batches of new sounds are generated from a prompt list such as `backend/library/batches/test-1.json` (an id, kind, name, category, description, ElevenLabs `prompt`, `variants` and `duration` per sound). Put `ELEVENLABS_API_KEY=...` in `backend/.env.local` (gitignored), then:

```bash
cd backend
node scripts/generate-sounds.mjs library/batches/test-1.json --dry-run   # count variants and credits
node scripts/generate-sounds.mjs library/batches/test-1.json             # generate and check
node scripts/build-library.mjs library-src/* --upload local       # every batch folder → one library
```

Each sound gets several variants, and the app picks a different one each time it plays, so repeated sounds don't feel canned. There is no manual review step: every variant is checked automatically (`scripts/audio-qc.mjs`) and the results go to `qc.json`.

- **Rejected** (moved to `rejected/`, left out of `sounds.json`): almost silent, much shorter than requested, or mostly silence. Run the script again to regenerate only those.
- **Kept with a warning**: very quiet (normalizing adds a lot of gain), clipping, a late start, or an ambience loop whose first and last seconds differ a lot. `review.html` lists only these, for an optional listen.

Runs are resumable: existing files are never generated twice. `--check-only` reruns the checks without calling ElevenLabs. Sound Effects cost 40 credits per second of audio; the 13-sound test batch (34 variants) used about 14,800 credits and comes to about 7 MB in the library. The app downloads variants only as they are needed, into a 200 MB cache.

`build-library.mjs` takes any number of source folders. A sound in several of them gets all their variants (and the description from the last), so a later batch can add variants to an existing sound.

### Growing the Library from What Stories Ask For

When the new text calls for a sound no catalog entry fits (a witch cackling, penguins waddling), the analysis model reports it as `missing`, and the API counts it in the `GAPS` D1 database: how often it was asked for and by how many devices. The app never sees this list.

```bash
cd backend
node scripts/plan-batch.mjs --dry-run              # most wanted gaps (local D1; --remote for production)
node scripts/plan-batch.mjs                        # write library/batches/gaps-<date>.json
node scripts/generate-sounds.mjs library/batches/gaps-<date>.json
node scripts/build-library.mjs library-src/* --upload remote
```

`plan-batch.mjs` keeps gaps reported by at least 2 devices (`--min-devices`), at most 20 per batch (`--limit`), and skips anything already bundled, built or planned. It then has `gpt-4o` write each ElevenLabs prompt, description, category and length, and drop gaps that an existing sound already covers or that don't suit young children. A batch file is plain JSON, so it can be edited before generating.

## How to Add a Bundled Sound

1. Generate the sound into the cloud library (see [Generating Sounds with ElevenLabs](#generating-sounds-with-elevenlabs)), then copy its first variant from `backend/library-dist/sounds/` to `PageChime/Resources/Sounds/<sound_id>.m4a` and regenerate the project (`xcodegen generate`). Bundled files play through the same full-quality path as cloud files; ambience streams with the crossfaded loop.
2. Add a `TriggerEntry` in `PageChime/Services/TriggerLibrary.swift`:

```swift
TriggerEntry(
    entity: "wolf",
    soundID: "wolf_howl",
    eventType: .animal,
    intensity: .normal,
    cooldownSeconds: 15,
    isAmbience: false,
    keywords: [
        "en": ["wolf", "wolves"],
        "zh": ["狼"]
    ],
    excludePatterns: ["zh": ["狼狈"]]   // optional
)
```

3. Add the sound ID and a short description to `CATALOG` in `backend/src/catalog.ts` (mark ambience with `ambience: true`) and redeploy the backend, so the LLM can return it.
4. Note where it came from in `Resources/Sounds/ATTRIBUTION.md` if it isn't generated.

Steps 2 and 3 are both required for a bundled sound: LLM results are only played if the app knows the ID, from `TriggerLibrary` or the cloud library (so older app versions safely ignore IDs they don't know), and the keyword fallback only knows sounds in `TriggerLibrary`. (`cooldownSeconds` on `TriggerEntry` is currently unused; a unified 3s cooldown applies.)

## How to Add a New Language

Everything that differs between reading languages is in one place, the language's `ReadingLanguage.Profile` (`PageChime/Models/ReadingLanguage.swift`): its name, speech recognition locales (and whether any other locale of the language code will do), Vision text recognition languages, whether it's written without spaces (then it's split into characters, with Chinese-sized segments, n-grams and cue suffixes), its keyword keys, negation words, tokenizer language, date locale and hint rules. To add one:

1. Add a case and its profile. The raw value is what the server and saved books use; never change it.
2. Optionally, keywords: an array under the new key in each `TriggerEntry`'s `keywords` (and `excludePatterns`), or, for words only some readers say, in `RegionalKeywords` (`TriggerLibrary+Regional.swift`). Without keywords the language still works through scanned books and the AI.
3. Backend: add it to `PLAN_LANGUAGES` in `backend/src/shared.ts` (which written language its shared plans are kept under) and, if it's written without spaces, to `CHARACTER_LANGUAGES` there (the app uses the profile's `isCharacterBased`). If the profile folds accents or widths (`foldsAccents`, `foldsWidth`), add it to `ACCENT_FOLDING` / `WIDTH_FOLDING` there too, so the app and the server hash the same words; add test vectors to both `backend/test/shared.test.mjs` and `MoreLanguagesTests.swift`.
4. Without a keyword list, set `hasKeywordLibrary: false`: the home screen, the three ways, the reading screen and the recap then say that sounds wait for AI. `StarterKeywords` (`TriggerLibrary+Starter.swift`) holds only the onboarding demo's three words, and `DemoSentence.for` needs the language's demo line.
4. A demo sentence in `DemoSentence.for` (onboarding), matched by its keywords.

**UI text** is in `PageChime/Localizable.xcstrings` (English, Simplified and Traditional Chinese, and machine translations marked *needs review* in Spanish, French, German, Japanese, Korean and Portuguese from `scripts/translations-stage-k.py`; permission prompts in `InfoPlist.xcstrings`; plural words as plural variations, never as English arguments) and follows the app's language, not the reading language, so a family in Germany can read a Chinese book with a German UI. Write new strings as `String(localized: "…")` and add the translations in Xcode's catalog editor. Older `copy("English", "中文")` calls still work (Traditional converted from the Chinese at run time); `python3 scripts/copy-to-catalog.py` moves every literal one into the catalog, with a zh-Hant translation converted from the Simplified one (`scripts/traditional.swift` holds the Taiwan/Hong Kong word choices). It never overwrites a translation that's already there.

**Chinese scripts.** Simplified (`zh`), Traditional Mandarin (`zh-Hant`, speech `zh-TW`) and Cantonese (`yue`, speech `zh-HK`, then `yue-CN`) share the Chinese keywords, which are written Simplified: before matching, text is folded Traditional → Simplified one character for one (`ChineseScript.fold`, positions unchanged), so 貓頭鷹 matches 猫头鹰 and a Traditional book read with a Simplified recognizer still matches. Speech hints are given Traditional to Traditional readers. Shared plans hash the characters as printed (the server has no script conversion), so they are kept per written language: Simplified books under `zh`, Traditional ones under `zh-Hant`, shared by Mandarin and Cantonese readers of the same edition. Page tracking compares characters as recognized, so it works best when the recognizer writes the book's script (zh-TW and zh-HK write Traditional).

## Known Limitations

- **Network latency for non-keyword sounds.** Sounds only the LLM recognizes wait on a backend + OpenAI round-trip (about 1–2s); one-shots later than 4s are dropped. The debug log (Settings) shows actual latency.
- **App Attest on devices is untested so far.** The server-side verification is unit-tested against a synthetic certificate chain and the real Apple root parses, but no real device attestation has been verified yet.
- **Cache matching is substring-based.** A learned phrase matches whenever it appears inside new text, regardless of context.
- **Keyword matching is prefix-based.** English keywords must start a word, but "frogman" still matches "frog". Exclude patterns cover some Chinese cases (e.g. 牛奶 is not a cow).
- **The LLM prompt lists every sound.** Fine for hundreds of sounds; a much larger library needs description-based retrieval.
- **First use of a cloud sound may wait for a download.** Prefetch usually gets there first, but a sound the LLM didn't foresee is downloaded when first needed; one-shots that take more than 1.5s are skipped (and cached for next time).
- **Keyword negation only looks before the keyword.** The keyword engine checks ~15 characters (English) or 5 characters (Chinese) before a keyword. "There was no frog" is suppressed, but "The frog did not croak" still triggers. This is deliberate: Chinese recognition produces no punctuation, so sentence-level negation would suppress every keyword in the transcript.
- **No question handling.** Questions like "What sound does a frog make?" trigger immediately, without delay.
- **No background listening.** The app works in the foreground only. Screen sleep is disabled during active sessions.
- **Apple Speech recognition limits.** Recognition tasks may time out after ~60 seconds; the app auto-restarts them. Network-based recognition may be used when on-device is unavailable.

## Background Microphone Limitations

iOS restricts background microphone access to specific app categories (VoIP, navigation, music). PageChime does not qualify for these entitlements without misrepresenting its purpose. Future versions could explore:

- `UIBackgroundModes: audio` for continued playback (not recording)
- Picture-in-Picture or Live Activities as visual anchors
- A companion Apple Watch app for background listening

For now, keep the app in the foreground during reading sessions.

## Future Ideas (Not Implemented)

- **Local semantic model** — A Core ML or on-device model to replace the network LLM for lower latency and full offline use.
- **Camera-based page understanding** — Detect book pages and preload relevant sounds.
- **AR animation** — Visual effects overlaid on the book via the camera.
- **Parent voice cloning** — Character voices generated from the parent's voice.
- **Subscription and VIP features** — Premium sounds, languages, or models.
