# Laravel PHP → Laravel for Rust: concept map

Reference for porting Laravel PHP apps to Laravel for Rust. Built from `laravel/rust-framework` 0.1.0 docs and source (Dec 2026); a trial port against `laravel-rust` 0.1.4 found every API used here still valid, but 20 doc files had changed. Treat this as an index: confirm details in the installed version's docs (`.agents/skills/writing-laravel-rust-apps/scripts/docs-path.sh` in the app). Every Rust name below is copied from the docs or source; anything absent is marked **NOT FOUND in docs** (or "source only: <path>"). When in doubt, open the doc named in each section header.

Conventions: `PHP` block = Laravel idiom, `Rust` block = framework equivalent. **Files** = where code lives in the Rust app. **Gotchas** = deliberate differences. Global truths: no facades (free functions / extractors / task-local context instead), no reflection autowiring (explicit container factories), typed config structs instead of `config('a.b')`, `Result` + `?` instead of exceptions, async everywhere (`.await`), migrations compile into the binary, columns are checked at compile time, no named routes (URLs come from handler paths), only `make:migration` is a documented generator (`make:user` was in 0.1.0 source but not in 0.1.4).

## Addenda from trial ports (verified on laravel-rust 0.1.4)

Things a real port needed that the sections below don't cover. Each was checked against the 0.1.4 docs or crate source.

**SQLite connection.** The skeleton's `src/config/database.rs` registers one connection named `postgres` and calls `.apply_env(env)`. For SQLite, rename that connection to match `DB_CONNECTION` (`sqlite`), switch the Cargo feature to `database-sqlite`, and keep the PHP file location with `DATABASE_URL=sqlite://database/database.sqlite?mode=rwc`. Tests with `refresh_database` then run on SQLite with nothing else (no Postgres needed). They leave numbered copies (`database/database_N.sqlite`); gitignore them.

**Root Blade view → `resources/views/app.html`.**

| PHP (`app.blade.php`) | Rust |
|---|---|
| `@vite([...])`, `@viteReactRefresh` | the skeleton's `app.html` Vite tags (keep its entry names, point them at the same `resources/js/app.tsx`) |
| `<x-inertia::head>` / `@inertiaHead` | server-rendered head from `with_head` / `head::merge` (see below) |
| `<x-inertia::app />` / `@inertia` | the skeleton's app root element |
| `@fonts` (laravel-vite-plugin) | plain `<link>` tags, or the skeleton's font setup |
| `@class([...])` with `$appearance` | handle in the template or move to the client |

**Page titles.** PHP: a `title` callback in `app.tsx` plus `<Head title>` in each page. Rust: set a title template once with `with_head(|head, config| head.defaults(Head::new().title_template(..)))` and per page with `head::merge(Head::new().title(..))` in the handler, then delete `<Head title>` and the client callback. The page's `data-page` gains a `head` prop. Read `head.md` in the installed docs for the exact signatures.

**AppServiceProvider defaults.**
- `Date::use(CarbonImmutable::class)`: drop it; Jiff values are immutable.
- `DB::prohibitDestructiveCommands(isProduction)`: production already requires `--force`; note it as dropped.
- `Password::defaults(...)`: becomes validation rules on the register/reset input structs.
- `Model::shouldBeStrict()`: mostly compile-time already; reading a relation you didn't load panics.

**Config details.**
- `#[env("X", separator = ",")]` trims each item and drops empties, the same as PHP's `array_filter(array_map('trim', explode(',', ..)))`.
- `default = vec![..]` works for `Vec<String>`: expressions are used verbatim and string literals get `.into()`.
- Per-test config, the PHP `beforeEach(fn () => config([...]))`, becomes a per-test app factory in `src/testing.rs` (`with_env` / `with_envs`). See the Configuration section's per-test env override.

**HTTP client fakes.** `client::fake()` returns `laravel::http::client::HttpFake`. Name that type in helper signatures; `FakeHttp` is wrong.

**Cache `remember` and failures.** PHP apps rely on `Cache::remember` not storing `null`, so a failed lookup isn't cached. Don't assume Rust's `remember` behaves the same for `None` or errors. Use an explicit `get`, then `put` only on success.

**Timestamps on SQLite.** The framework writes RFC 3339 text (`2026-12-01T23:58:36.807358+00:00`); PHP wrote `2026-12-01 23:58:37`. Decoding accepts both (`laravel-rust-database` `decode_timestamp`), but text comparison and ordering across a mixed column break.

**Framework-owned tables differ from PHP's by design.** In `cache::tables!()`, `queue::tables!()` and the skeleton's sessions table:
- Times are `datetime`, not integer epochs.
- `failed_jobs` has `job_id`/`error` instead of `uuid`/`exception`.
- There is an extra `job_batch_jobs` table and no `failed_job_ids`.
- The skeleton has no `password_reset_tokens` (reset tokens live in the cache).

The Rust migrator uses the same `migrations` table, and the skeleton's migration filenames match Laravel's defaults. On an existing PHP database those framework migrations therefore count as already run and the Rust-shaped tables are never created. Write a forward migration to drop and recreate them before turning on DB-backed cache, queue or session drivers.

**Route list.**
- `route:list` doesn't show the `/up` health route; test it with a request.
- It always shows the framework's `/_workflow/resume`.
- Every `laravel <cmd>` runs as `cargo run -- <cmd>` without the CLI.

**MCP / AI.** There's no MCP or `laravel/ai` support: grepping `mcp` across the 0.1.4 docs, src and crates finds nothing. The options are a hand-written JSON-RPC handler, an MCP crate (only if the framework can mount a Tower service, so check), keeping PHP behind a proxy for that path, or dropping it.

**API shapes that cost a compile round each (0.1.4):**
- `exists_where(..)` (PHP `whereHas`) needs `use laravel::model::Relation;` in scope.
- A single rule builder goes in an array: `[Rule::exists(..).filter(..)]`. A one-element tuple is rejected.
- `ValidatesRequest::rules` takes `&self` (`validation.md`, around line 469).
- Comparing against a custom environment name: `Environment::as_str()` (core `config/app.rs`).
- After `factory().count(n)` there are no per-field setters; use `for_(..)` or `state(..)`.
- PHP `has('a.b', fn ($q) => ..)` in Inertia assertions → `scope("a.b", ..)`.
- A nullable password column: `Option<PasswordHash>` works. PHP's mutator hashed `''`, Rust stores NULL; decide which behaviour you want.
- PHP's `filters` prop (`Request::only('search', 'trashed')`): a `#[laravel::query]` struct that also derives `Serialize`, passed straight back as the prop.
- Catch-all routes (`{path}` with `->where('path', '.*')`) → `{*path}`.
- `contains()` escapes `%`/`_` (database `column.rs`); `.like(format!("%{x}%"))` matches PHP and also works on `Option<String>` columns.
- The Inertia server writes protocol v3 markup (`inertia-laravel-rust` `response.rs`); v1/v2 clients render blank.
- The test helper's page-exists check reads lowercase `resources/js/pages` only (`laravel-rust` `src/testing/response.rs`).

**API apps (trial 3, RealWorld JSON API):**
- `laravel::errors::Status` (not `laravel::Status`); the query builder type is `laravel::db::Builder<T>`.
- A has-many accessor returns the query directly; there's no `.query()` after it.
- Faker: `boolean(u8)` takes a percentage; `unique()` has no `sentence()`.
- The test client's `.token(..)` sends `Authorization: Bearer ..`. For other schemes (`Token ..`), set the header by hand.
- Policies: `#[policy]`; `user.can(..)` returns `bool`.
- No equivalent for `syncWithoutDetaching` or `firstOrCreate`: check existence, then insert, inside a transaction.
- `Query<T>` rejects a bad optional parameter with 400. PHP's validator answers 422, so parse leniently and validate yourself where clients depend on 422.
- `RequestGuard` (authentication.md) can't read the body, runs only on routes that require login, and `laravel::auth::unauthenticated()` is private. Token auth that also reads the body or query, or allows optional auth, is a middleware plus a request extension.
- `DB_TIME_PRECISION=0` makes timestamps serialise like Carbon's `...000000Z` once formatted. The SQLite write format (RFC 3339) can't be changed in 0.1.4, so rows written by PHP and Rust sort wrongly together as text.
- Laravel 9 and earlier: messages and attribute naming differ. Lists show raw (`tagList.0`) in the 9.x wording, the framework rewords them, and the "(and N more errors)" summary differs.

**Not available (add to the list below):** Glide or any image-manipulation server. The options are a small resize/crop handler on the `image` crate behind the same `/img/{*path}` URL, proxying `/img` to PHP, or serving originals.

**Sandbox notes:** `npm --cache $TMPDIR/npm-cache` when `~/.npm` isn't writable. `cargo clippy --fix` needs a local TCP bind; fix lints by hand if binding is blocked.

## Table of contents

- **Core**
  - [Project structure & bootstrapping](#project-structure--bootstrapping--docs-structuremd-installationmd-lifecyclemd-migrationsmd-routingmd-inertiamd-testingmd)
  - [Request lifecycle](#request-lifecycle--docs-lifecyclemd)
  - [The prelude](#the-prelude--docs-preludemd)
  - [Configuration & environment](#configuration--environment--docs-configurationmd-installationmd-deploymentmd)
  - [Service container](#service-container--docs-containermd-lifecyclemd)
  - [Task-local context](#task-local-context--docs-contextmd-lifecyclemd)
  - [Packages / service providers](#packages--service-providers--docs-packagesmd)
  - [Artisan commands → Console](#artisan-commands--console--docs-consolemd-examplesconsolers)
  - [Processes](#processes--docs-processesmd)
  - [Concurrency & tasks (Rust-only)](#concurrency--tasks-rust-only--docs-tasksmd)
  - [Lottery](#lottery--docs-lotterymd)
  - [Strings / helpers](#strings--helpers--docs-stringsmd)
  - [Dates & time (Carbon → Jiff)](#dates--time-carbon--jiff--docs-timemd)
  - [URL generation](#url-generation--docs-urlsmd-templatesmd)
  - [Head / meta tags](#head--meta-tags--docs-headmd)
  - [Development workflow](#development-workflow--docs-developmentmd-installationmd)
  - [Deployment](#deployment--docs-deploymentmd-installationmd)
  - [Documentation index](#documentation-index--docs-documentationmd)
- **HTTP**
  - [Routing](#routing--docs-routingmd)
  - [Handlers (controllers) & extractors](#handlers-controllers--extractors--docs-handlersmd)
  - [Middleware](#middleware--docs-middlewaremd)
  - [Requests](#requests--docs-requestsmd)
  - [Validation & FormRequest](#validation--formrequest--docs-validationmd)
  - [Responses, redirects, JSON, files, streams](#responses-redirects-json-files-streams--docs-responsesmd)
  - [Views & templates (Blade -> MiniJinja)](#views--templates-blade---minijinja--docs-viewsmd-templatesmd)
  - [Inertia](#inertia--docs-inertiamd-paginationmd)
  - [Session & flash](#session--flash--docs-sessionmd)
  - [Cookies](#cookies--docs-cookiesmd)
  - [CSRF](#csrf--docs-csrfmd)
  - [Rate limiting](#rate-limiting--docs-rate-limitingmd-middlewaremd)
  - [Errors / exception handler](#errors--exception-handler--docs-errorsmd)
  - [Logging](#logging--docs-loggingmd)
  - [Tracing (OpenTelemetry)](#tracing-opentelemetry--docs-tracingmd)
  - [Pagination](#pagination--docs-paginationmd)
- **Data**
  - [Eloquent models: definition, naming, keys, field types](#eloquent-models-definition-naming-keys-field-types--docs-modelsmd)
  - [Retrieving models](#retrieving-models--docs-modelsmd)
  - [Scopes (local / global)](#scopes-local--global--docs-modelsmd-model-relationshipsmd)
  - [Soft deletes](#soft-deletes--docs-schemamd)
  - [Mass assignment, create!/update! macros, builders](#mass-assignment-createupdate-macros-builders--docs-modelsmd)
  - [Model hooks, events, observers](#model-hooks-events-observers--docs-modelsmd)
  - [Serialization](#serialization--docs-modelsmd-model-relationshipsmd)
  - [Route model binding](#route-model-binding--docs-modelsmd)
  - [Relationships: declaring](#relationships-declaring--docs-model-relationshipsmd)
  - [Polymorphic relationships](#polymorphic-relationships--docs-model-relationshipsmd)
  - [Eager loading, counts, existence filters](#eager-loading-counts-existence-filters--docs-model-relationshipsmd)
  - [Related writes: create via relation, attach/detach/sync](#related-writes-create-via-relation-attachdetachsync--docs-model-relationshipsmd)
  - [Database: connections, raw queries, transactions](#database-connections-raw-queries-transactions--docs-databasemd)
  - [Query builder](#query-builder--docs-queriesmd)
  - [Migrations & schema builder](#migrations--schema-builder--docs-migrationsmd-schemamd)
  - [Seeders](#seeders--docs-seedingmd)
  - [Factories](#factories--docs-factoriesmd)
  - [Scout search](#scout-search--docs-searchmd)
  - [Testing](#testing--docs-testingmd--fakes-from-subsystem-docs)
- **Auth & I/O**
  - [Authentication](#authentication--docs-authenticationmd)
  - [Authorization](#authorization--docs-authorizationmd)
  - [Password reset](#password-reset--docs-passwordsmd)
  - [Email verification](#email-verification--docs-verificationmd)
  - [Social login (Socialite)](#social-login-socialite--docs-social-loginmd)
  - [Hashing](#hashing--docs-hashingmd)
  - [Encryption](#encryption--docs-encryptionmd)
  - [Cache](#cache--docs-cachemd)
  - [Redis](#redis--docs-redismd)
  - [Feature flags (Pennant)](#feature-flags-pennant--docs-feature-flagsmd)
  - [File storage](#file-storage--docs-filesystemmd)
  - [HTTP client](#http-client--docs-http-clientmd)
- **Async & messaging**
  - [Queues: config & drivers](#queues-config--drivers--docs-queuesmd)
  - [Queues: defining & dispatching jobs](#queues-defining--dispatching-jobs--docs-queuesmd)
  - [Queues: inside a job, failures, middleware](#queues-inside-a-job-failures-middleware--docs-queuesmd)
  - [Queues: chains & batches](#queues-chains--batches--docs-queuesmd)
  - [Queues: workers & failed jobs](#queues-workers--failed-jobs--docs-queuesmd)
  - [Queues: testing](#queues-testing--docs-queuesmd)
  - [Workflows (Rust-only durable functions)](#workflows-rust-only-durable-functions--docs-workflowsmd)
  - [Events & listeners](#events--listeners--docs-eventsmd)
  - [Broadcasting](#broadcasting--docs-broadcastingmd)
  - [WebSockets / Reverb](#websockets--reverb--docs-websocketsmd)
  - [Notifications](#notifications--docs-notificationsmd-smsmd-slackmd)
  - [Mail](#mail--docs-mailmd)
  - [SMS](#sms--docs-smsmd)
  - [Slack](#slack--docs-slackmd)
  - [Task scheduling](#task-scheduling--docs-schedulingmd)
- **Appendices**
  - [Not available / no direct equivalent](#not-available--no-direct-equivalent)
  - [Rust-only features](#rust-only-features)
  - [Commands](#commands)


---

# Part: Core

## Project structure & bootstrapping  (docs: structure.md, installation.md, lifecycle.md, migrations.md, routing.md, inertia.md, testing.md)

| PHP Laravel | Rust app |
| --- | --- |
| `composer.json` | `Cargo.toml` (deps + framework Cargo features; crate is `laravel-rust`, imported as `laravel::`) |
| `bootstrap/app.php` | `src/app.rs` → `pub fn configure() -> ApplicationBuilder` |
| `public/index.php` + `artisan` | `src/main.rs` (one binary: no args = serve, `<cmd>` = console command) |
| `app/` | `src/` (lib name MUST stay `app`: `use app::models::User`) |
| `routes/web.php`, `routes/api.php`, `routes/channels.php` | `src/routes/web.rs`, `src/routes/api.rs`, `src/routes/channels.rs` |
| `app/Http/Controllers` | `src/http/handlers/` (one module per resource, e.g. `handlers::posts`) |
| `app/Http/Middleware` | `src/http/middleware/` (incl. `HandleInertiaRequests`) |
| `app/Models` | `src/models/` |
| `config/*.php` | `src/config/` (`database.rs`, `cors.rs`, `services.rs`, `mod.rs`) |
| `app/Console/Commands` + `routes/console.php` | `src/console/` (`mod.rs` declares commands AND holds the schedule) |
| `app/Events`, `app/Listeners` | `src/events/`, `src/listeners/` (`#[listener]` fns) |
| `app/Jobs`, `app/Mail`, `app/Notifications`, `app/Policies` | `src/jobs/`, `src/mail/`, `src/notifications.rs`, `src/policies/` |
| service classes | `src/services/` (`#[singleton]`/`#[bind]`) ; feature flags `src/features.rs` ; actions `src/actions/` (agent skill convention) |
| `database/migrations/*.php` | `database/migrations/*.rs` (compiled INTO the binary) ; `database/seeders/` ; `database/schema/` |
| `resources/js/Pages` | `resources/js/pages/*.tsx` ; `resources/js/app.tsx` ; `resources/views/app.html` (root view) ; `resources/css/app.css` ; `resources/images/` |
| `storage/app/public`, `storage/app/private`, `storage/logs` | same paths |
| `tests/Feature/*.php` | `tests/*.rs` (each file = separate crate; sees only `pub` modules of `src/lib.rs`); `src/testing.rs` builds the test app |
| (none) | `build.rs` — reruns build when migrations change |
| (none) | `src/lib.rs` — declares every module (`pub mod jobs;`) |
| (none) | `.cargo/config.toml` (shared `build-dir`), `AGENTS.md`, `CLAUDE.md`, `.agents/skills/` |

```php
// public/index.php / artisan
$app = require_once __DIR__.'/../bootstrap/app.php';
```
```rust
// src/main.rs
use std::process::ExitCode;

fn main() -> ExitCode {
    app::configure().run()
}
```
```php
// bootstrap/app.php
return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(web: __DIR__.'/../routes/web.php', api: __DIR__.'/../routes/api.php', health: '/up')
    ->withMiddleware(fn (Middleware $m) => $m->web(append: [HandleInertiaRequests::class]))->create();
```
```rust
// src/app.rs  (assembled from structure/installation/migrations/routing/inertia/authentication docs)
use laravel::Application;
use laravel::foundation::ApplicationBuilder;

pub fn configure() -> ApplicationBuilder {
    Application::configure()
        .with_migrations(laravel::db::migrations!("database/migrations"))
        .with_schema(laravel::db::schema!("database/schema"))
        .with_providers(|providers| { providers.add(example_package::InspireServiceProvider); })
        .with_auth(|auth, _| { auth.session::<model::Users<User>>(); })
        .with_routing(|routing, _| {
            routing
                .web(routes::web::routes)
                .api(routes::api::routes)
                .health("/up");
        })
        .with_middleware(|middleware, _| {
            middleware.web(|web| {
                web.append(inertia::middleware(HandleInertiaRequests));
            });
        })
}
```
```rust
// build.rs
fn main() {
    println!("cargo::rerun-if-changed=database/migrations");
    println!("cargo::rerun-if-changed=database/schema");
}
```
```rust
// src/lib.rs + src/jobs/mod.rs — adding a module
pub mod jobs;
// src/jobs/mod.rs
mod send_welcome_email;
pub use send_welcome_email::SendWelcomeEmail;
```
```rust
// src/testing.rs (trimmed)
pub fn create() -> Application { configure().create() }
pub fn configure() -> ApplicationBuilder {
    crate::configure()
        .for_testing(env!("CARGO_MANIFEST_DIR"))
        .with_envs([("APP_ENV", "testing"), ("CACHE_STORE", "memory"), ("QUEUE_CONNECTION", "sync") /* ... */])
        .refresh_database()
}
```
- **Cargo features** (on `laravel-rust`): default `inertia`, `minijinja`; `database-postgres` (default in new apps) | `database-mysql` | `database-sqlite` (each implies `database`); `redis`, `s3`, `sqs`, `ses`, `reverb`, `search`, `opentelemetry` (source: Cargo.toml `[features]`).
- **Builder callbacks** in `src/app.rs`: `with_config`, `with_services`, `with_routing`, `with_middleware`, `with_views`, `with_events`, `with_commands`, `with_schedule`, `with_ticks`, `with_errors`, `with_logging`, `with_head`, `with_migrations`, `with_schema`, `with_auth`, `with_providers`, `booted`.
- **Gotchas:**
  - Discovery is by attribute, not by registration: `#[command]`, `#[singleton]`, `#[bind]`, `#[listener]`, jobs, feature flags, `#[derive(Section)]` are found automatically — BUT only if the module is declared with `mod`. Forgetting a `mod` line silently skips the file (no warning).
  - `console` module stays private (tests run commands by name); make modules `pub` only when tests need their items.
  - Migrations are compiled in: new migration file → `build.rs` triggers rebuild; `migrations!` does not scan subdirectories.
  - New apps ship Inertia + React + TypeScript + Tailwind + Vite Plus; Blade replaced by MiniJinja `.html` views.
  - Default DB is PostgreSQL `postgres://postgres@127.0.0.1/laravel`; tests need Postgres.

## Request lifecycle  (docs: lifecycle.md)
- **Startup order:** (1) config: env + `.env` → provider `config` defaults → your `#[config::section]` files (yours override packages); (2) providers `register`; (3) app registers (`#[singleton]/#[bind]`, listeners, commands discovered; then `with_*` callbacks, always AFTER every provider); (4) validation — invalid env var, conflicting routes, schedule referencing missing command → app refuses to start.
- **Boot:** each provider's `async fn boot` then `booted` callbacks; once per process; error stops app. Services are built lazily on first `Inject<T>`/`resolve`, not at boot.
- **Request:** HTTP kernel (strips forwarded headers unless trusted proxy; assigns request ID + task-local context) → global middleware (trusted hosts, CORS, trim strings, method spoofing) → router (no match → file in `public/` → fallback route → 404) → route-file group (`web`: cookies, session, CSRF, `HandleInertiaRequests`; `api`: empty) → route middleware → handler → back out in reverse. Handler `Err`/panic is rendered to a response before middleware see it; middleware panic → error response; server never dies on one request.
- Default bind `127.0.0.1:8000`.
```php
// App\Providers\AppServiceProvider::boot()
```
```rust
// src/app.rs — apps have no own provider; use the same hooks
Application::configure().booted(async |app| { app.resolve::<Stripe>().await?; Ok(()) })
```
- **Gotchas:** no `AppServiceProvider` in apps; `with_services`/`booted` in `src/app.rs` play that role. Providers are for packages.

## The prelude  (docs: prelude.md)
```php
use Illuminate\Http\Request; use Illuminate\Support\Facades\Route; // per-file imports / global helpers
```
```rust
use laravel::prelude::*;

#[derive(Deserialize)]
pub struct Rename { name: Option<String> }

pub async fn store(request: Request) -> laravel::Result<Redirect> {
    let name = request.parse::<Rename>()?.name.or_abort(422)?;
    Ok(Redirect::back())
}
```
- **Types:** `Request`, `Response`, `Redirect`, `Json`, `Query`, `StatusCode`, `Router`, `Params`, `Session`, `Inject`, `Application`, `Valid`, `Authenticated`; macros `route!`, `redirect!`, `data!`; fn `view`.
- **Extension-trait methods:** `.context()`/`.with_context()` on results; `.or_abort()` on options; `can`/`authorize`; `features`; `Rule::unique`/`Rule::exists`; `Str` methods (`.snake()` ...); `Dates` (`.is_past()` ...); `ToSpan` (`5.minutes()`); `with_cookie`/`without_cookie`; `load`/`with` eager loading.
- **Testing prelude:** `use laravel::testing::prelude::*;` adds `get`/`post`/..., `command`, `assert_database_has`..., `json!`.
- **Gotchas:** methods come from traits → "method not found" usually means missing prelude import. Prelude deliberately excludes `Result`/`Error`: write `laravel::Result<T>` / `laravel::Error`. Everything else: import from its module (`laravel::foundation::ServiceProvider`, `laravel::view::View`).

## Configuration & environment  (docs: configuration.md, installation.md, deployment.md)
```php
env('STRIPE_KEY'); config('app.name'); app()->environment('local');
```
```rust
let config = laravel::config();
format!("Welcome to {}", config.app.name);

use laravel::config::app::Environment;
let environment = &laravel::config().app.env;
if environment.is_local() { /* ... */ }
if matches!(environment, Environment::Local | Environment::Staging) { /* ... */ }
```
```php
// config/database.php — extra connection
'reporting' => ['url' => env('REPORTING_DATABASE_URL')],
```
```rust
// src/config/database.rs
use laravel::config::database::{ConnectionConfig, Database};
use laravel::config::{self, Env};

#[config::section]
fn database(env: &Env) -> Database {
    let mut database = Database::from_env(env);
    database.add_connection("reporting",
        ConnectionConfig::new(env.get("REPORTING_DATABASE_URL").unwrap_or_default()));
    database
}
// src/config/mod.rs
mod cache;
```
```rust
// reading env inside a config file (the ONLY env() equivalent)
let lifetime: u64 = env.get("SESSION_LIFETIME").unwrap_or(120);
let domain: Option<String> = env.get("SESSION_DOMAIN");
let stripe_key: String = env.require("STRIPE_KEY");
```
```php
// config/services.php
'stripe' => ['key' => env('STRIPE_KEY'), 'timeout' => env('STRIPE_TIMEOUT', 10)],
config('services.stripe.key');
```
```rust
// src/config/services.rs
use laravel::config::Section;
use laravel::time::ExactDuration;

#[derive(Clone, Section)]
pub struct Stripe {
    #[env("STRIPE_KEY", required)]
    pub key: String,
    #[env("STRIPE_ACCOUNT")]
    pub account: Option<String>,
    #[env("STRIPE_TIMEOUT", seconds, default = 10)]
    pub timeout: ExactDuration,
}
// in a handler:
pub async fn store(stripe: Section<Stripe>) -> laravel::Result<Redirect> { /* stripe.key */ }
// anywhere else (job, command):
let key = &laravel::config().section::<Stripe>().key;
```
- `#[env(..)]` options: `required`, `default = ..`, `seconds`/`minutes`, `separator = ","` (for `Vec<String>`).
- Framework sections are typed fields: `config.app`, `config.session`, `config.mail`...; `Section<App>` works in handlers.
```php
config(['session.lifetime' => 120]); // runtime override
```
```rust
Application::configure().with_config(|config, _| {
    config.session.lifetime = 2.hours().into();
    config.section_mut::<InspireConfig>().header = false;
})
```
```php
storage_path('app/invoices/1234.pdf'); public_path('images/logo.svg');
```
```rust
let app = &laravel::config().app;
let invoice = app.storage_path("app/invoices/1234.pdf");
let logo = app.public_path("images/logo.svg");
// source also: app.resource_path(..)  (crates/core/src/config/app.rs)
```
```rust
// per-test env override
fn short_sessions() -> Application {
    app::testing::configure().with_env("SESSION_LIFETIME", "5").create()
}
#[laravel::test(app = short_sessions)]
async fn sessions_expire_after_five_minutes(app: Application) {
    assert_eq!(app.config().session.lifetime, 5.minutes());
}
```
- **Env vars:** `APP_NAME`, `APP_ENV` (`local`/`testing`/`staging`/`production`/other; **unset = production**), `APP_DEBUG`, `APP_KEY` (`base64:...`), `APP_URL`, `APP_BASE_PATH`, `APP_SIGNED_URL_IGNORE`, `DB_CONNECTION`, `DATABASE_URL`, `DB_MAX_CONNECTIONS`, `SERVER_HOST`, `SERVER_PORT`, `SERVER_SHUTDOWN_TIMEOUT`, `SERVER_MAX_CONNECTIONS`, `INERTIA_SSR`.
- `.env` syntax: `"..."` for spaces, `${NAME}` interpolation, `'...'` keeps `$` literal. Real env vars beat `.env`. Tests read `.env.testing` if present else `.env`.
- **Files:** `src/config/*.rs`, `.env`, `.env.example`, `.env.testing`.
- **Gotchas:**
  - No `env()` helper in app code; env is read only via `Env` in `#[config::section]` fns or `#[env]` on `Section` fields. Misspelled settings = compile errors.
  - Invalid/missing required env → app refuses to start with a list of all problems.
  - Service providers can't call `laravel::config()` (not yet available) — use `app.config()` on `Registrar`.
  - `APP_BASE_PATH` in `.env` does NOT work (must be process env).
  - Production behaviour: destructive commands prompt (`--force`), trusted host = `APP_URL` + subdomains.
  - Debug mode also hot-reloads views.

## Service container  (docs: container.md, lifecycle.md)
```php
$this->app->singleton(Stripe::class, fn ($app) => new Stripe(config('services.stripe.key')));
```
```rust
// src/app.rs
Application::configure().with_services(|app| {
    app.singleton(async |app| {
        let key = &app.config().section::<StripeConfig>().key;
        Ok(Stripe::new(key))
    });
})
```
```php
$this->app->instance(Pricing::class, new Pricing(0.07));
$this->app->bind(TenantReports::class, fn () => new TenantReports(Context::get('tenant')));
```
```rust
app.instance(Pricing::new(0.07));
app.bind(async |_app| {
    let tenant: Option<String> = context::get("tenant");
    Ok(TenantReports::new(tenant))
});
```
```php
$this->app->singleton(Checkout::class, fn ($app) => new Checkout($app->make(Stripe::class)));
```
```rust
app.singleton(async |app| {
    let stripe = app.resolve::<Stripe>().await?; // Arc<Stripe>
    Ok(Checkout::new(stripe))                     // field: stripe: Arc<Stripe>
});
```
```php
$this->app->singleton(Geocoder::class, Mapbox::class); // interface binding
```
```rust
// trait needs async-trait = "0.1" for async methods through dyn
#[async_trait]
pub trait Geocoder: Send + Sync {
    async fn locate(&self, address: &str) -> laravel::Result<Coordinates>;
}
app.singleton_as(async |app| {
    let token = &app.config().section::<MapboxConfig>().token;
    Ok(Arc::new(Mapbox::new(token)) as Arc<dyn Geocoder>)
});
pub async fn show(geocoder: Inject<dyn Geocoder>) -> laravel::Result<String> { /* ... */ }
// also: bind_as, instance_as
```
```rust
// attribute registration next to the code (no src/app.rs entry)
use laravel::container::singleton;
#[singleton]
async fn stripe(config: Section<StripeConfig>) -> laravel::Result<Stripe> { Ok(Stripe::new(&config.key)) }

use laravel::container::bind;
#[bind]
async fn tenant_reports() -> laravel::Result<TenantReports> {
    Ok(TenantReports::new(laravel::context::get("tenant")))
}

#[singleton(as = dyn Geocoder)]
async fn mapbox(config: Section<MapboxConfig>) -> laravel::Result<Mapbox> { Ok(Mapbox::new(&config.token)) }
```
```php
public function store(Stripe $stripe) {...}   // method injection
app(Stripe::class); resolve(Stripe::class);
```
```rust
pub async fn store(stripe: Inject<Stripe>) -> laravel::Result<Redirect> {
    stripe.charge(2_000).await?;
    Ok(Redirect::back())
}
let stripe = laravel::resolve::<Stripe>().await?; // anywhere in app context
```
```php
$this->swap(Geocoder::class, new FakeGeocoder); // tests
```
```rust
// tests (source: src/testing.rs): app.swap(service) / app.swap_as(Arc<dyn T>)
```
- Replacing: registering the same type again replaces it; app registrations run after packages', so `app.instance(Stripe::new("sk_test_..."))` overrides a package's.
- **Files:** `src/services/*.rs`, `src/app.rs`.
- **Gotchas:**
  - No reflection autowiring: constructors never auto-resolved; factories are explicit async closures returning `laravel::Result<T>`; resolve deps manually with `app.resolve::<T>().await?`.
  - Lookup is by exact type: register `Stripe`, not `Arc<Stripe>`. A struct's traits are never bound automatically — register contracts separately.
  - Factory failure: caller gets the error, next request retries. To fail fast, resolve in `booted`.
  - Singletons shared across all requests: never store per-request data in fields; use `AtomicU64`/`Mutex`; holding a std `Mutex` across `.await` won't compile (use `tokio::sync::Mutex`; `#[laravel::routing::debug_handler]` explains).
  - Don't register stateless domain logic; write plain `pub async fn` in e.g. `src/orders.rs`.
  - `Inject<T>` works in handlers, middleware fns, jobs, listeners, commands, ticks.
  - `register` (providers) cannot resolve services.

## Task-local context  (docs: context.md, lifecycle.md)
```php
Context::add('tenant', $tenant); Context::get('tenant'); Context::has('tenant'); Context::forget('tenant');
Context::addHidden('plan', 'pro'); Context::getHidden('plan');
```
```rust
use laravel::context;
laravel::context::add("tenant", tenant);
let tenant: Option<String> = context::get("tenant");
context::has("tenant"); context::forget("tenant");
context::add_hidden("plan", "pro");
let plan: Option<String> = context::get_hidden("plan");
context::forget_hidden("plan");
// source only: context::all() (crates/core/src/context/values.rs)
```
```php
once(fn () => User::count());
```
```rust
#[laravel::once]
pub async fn user_count() -> laravel::Result<u64> { User::query().count().await }

#[laravel::once] // keyed by args (owned + Hash)
pub async fn find_user(id: i64) -> laravel::Result<Option<User>> { User::find(id).await }

laravel::once_for(id, async |id| User::find(id).await).await // inline; closure can't capture
```
```rust
// helpers that read context: laravel::config(), laravel::url::route, laravel::url::to, laravel::resolve
pub fn profile_url(user: &User) -> laravel::Result<String> { laravel::url::route(users::show, user.id) }
```
- **Gotchas:**
  - Facades are replaced by free functions reading a Tokio task-local context per request/command/job/scheduled task/test. Outside it they panic ("can only be used inside the application ... `Application::scope` ... `laravel::task::spawn`").
  - `tokio::spawn` loses context → use `laravel::task::spawn`.
  - Context values are logged with every log line (non-hidden), cleared at request end, propagated into dispatched queued jobs.
  - `once` is per-request memo; caches errors too; return must be `Clone` (wrap large values in `Arc`).
  - Request/session are never globals: take `Request`/`Session` as handler args.

## Packages / service providers  (docs: packages.md)
```php
class InspireServiceProvider extends ServiceProvider { public function register() {} public function boot() {} }
```
```rust
use laravel::config::{Config, Env};
use laravel::container::{Container, Registrar};
use laravel::foundation::ServiceProvider;

pub struct InspireServiceProvider;
impl ServiceProvider for InspireServiceProvider {
    fn config(&self, config: &mut Config, env: &Env) { config.discover(env!("CARGO_CRATE_NAME"), env); }
    fn register(&self, app: &mut Registrar) { app.discover(env!("CARGO_CRATE_NAME")); }
    async fn boot(&self, app: &Container) -> laravel::Result<()> { Ok(()) }
}
```
```php
// config/app.php 'providers' / auto-discovery via composer extra.laravel
```
```rust
Application::configure().with_providers(|providers| { providers.add(example_package::InspireServiceProvider); })
```
```php
$this->mergeConfigFrom(__DIR__.'/../config/inspire.php', 'inspire');
```
```rust
#[derive(Debug, Clone, Section)]
pub struct InspireConfig {
    #[env("INSPIRE_HEADER", default = true)] pub header: bool,
    #[env("INSPIRE_QUOTES", separator = "|")] pub quotes: Vec<String>,
}
// or config.set(..) in ServiceProvider::config
```
```php
$this->loadRoutesFrom(...); $this->loadViewsFrom(__DIR__.'/../resources/views', 'inspire');
$this->loadMigrationsFrom(...); $this->commands([...]); $this->publishes([...], 'public');
```
```rust
fn register(&self, app: &mut Registrar) {
    app.routing().web(|route| { route.get("/inspire", inspire); });
    app.views().namespace("inspire", laravel::embed!("resources/views"));
    app.routing().assets("inspire", laravel::embed!("public"));   // served at /vendor/inspire/<path>
    app.migrations().add(laravel::db::migrations!("database/migrations"));
    app.commands().add::<ListQuotes>();
    app.schedule().command("billing:sync-invoices").daily_at("08:00");
    app.middleware().web(|web| { web.append(AddInspiration); });
    app.errors().dont_report::<CardDeclined>();
    app.logging().layer(telemetry_layer());
}
```
- Registrar builders ↔ app callbacks: `routing()`↔`with_routing`, `middleware()`↔`with_middleware`, `views()`↔`with_views`, `events()`↔`with_events`, `commands()`↔`with_commands`, `schedule()`↔`with_schedule`, `ticks()`↔`with_ticks`, `errors()`↔`with_errors`, `logging()`↔`with_logging`, `head()`↔`with_head`, `migrations()`↔`with_migrations`, `sessions()/cache()/mail()/queue()/features()`↔`with_services`.
- Override package view: `resources/views/vendor/inspire/quote.html`; package asset: `public/vendor/inspire/`; remove package middleware: `web.remove::<AddInspiration>()`.
- Package `Cargo.toml`: `laravel-rust = { version = "0.1", default-features = false, features = ["database"] }`; include built assets: `include = ["src/**", "resources/views/**", "dist/**", ...]`; package `build.rs` watching `database/migrations`.
- Domain errors with status: `#[derive(Debug, thiserror::Error, Status)] #[error("...")] #[status(402)]`.
- **Gotchas:**
  - No `vendor:publish`: config is env-driven Sections + `section_mut` overrides; views/assets embedded with `laravel::embed!` and overridden by placing files under `vendor/<ns>/`; migrations run from the package (no copying).
  - Providers must be registered explicitly in `src/app.rs` (no auto-discovery).
  - Packages cannot register auth guards.
  - Keep `default-features = false` in packages (feature unification).
  - Package tests: no `src/app.rs`; build `Application::configure().for_testing(env!("CARGO_MANIFEST_DIR")).with_providers(..)` in `tests/package.rs` / `tests/common/mod.rs`.

## Artisan commands → Console  (docs: console.md, examples/console.rs)
```php
protected $signature = 'posts:publish {id} {--force}';
public function handle() { $this->info("..."); }
```
```rust
// src/console/publish_post.rs  (declare with `mod` in src/console/mod.rs)
use laravel::console::{Console, command};
use laravel::model::update;

/// Publish a draft post.
#[command("posts:publish")]
pub async fn publish_post(
    /// The ID of the post to publish.
    id: i64,
    /// Publish the post again if it's already published.
    #[arg(long)]
    force: bool,
    console: &mut Console,
) -> laravel::Result<()> {
    let mut post = Post::find_or_fail(id).await?;
    update!(post { published_at: laravel::now() }).await?;
    console.success(format!("Post `{id}` published."));
    Ok(())
}
```
- Args/options via clap: plain param = positional; `#[arg(long)]`, `#[arg(short, long)]`, `#[arg(required = true)] ids: Vec<i64>`, `#[arg(long, value_name = "VOTES", default_value_t = 0)]`; `Option<T>` optional; `Vec<T>` repeated; `#[arg(value_enum)]` with `clap::ValueEnum`; `#[command(flatten)]` with `clap::Args`; command attrs `#[command("posts:publish", visible_alias = "publish")]`. snake_case → `--kebab-case`. Import clap as `laravel::console::clap`.
- Injectable params (not parsed): `&mut Console`, `Inject<T>`, `Section<T>`, `&Application`.
- Exit codes: `()`/`Ok(())`→0; return `u8` or `laravel::Result<u8>`; `Err`/panic → stderr + reported + exit 1; Ctrl+C in prompt → `PromptError::Cancelled` → 130.
```rust
// command struct (must register explicitly)
#[derive(clap::Parser)]
#[command(name = "posts:publish")]
pub struct PublishPost { id: i64 }

#[laravel::console::command]
impl PublishPost {
    async fn handle(self, console: &mut Console) -> laravel::Result<()> { Ok(()) }
}
// src/app.rs
Application::configure().with_commands(|commands, _config| { commands.add::<PublishPost>(); })
```
```php
$this->info(); $this->warn(); $this->error(); $this->line(); $this->newLine(); $this->table([...], $rows);
```
```rust
console.info("Importing users..."); console.warn(".."); console.error(".."); console.step(".."); console.success("..");
console.line("Import complete."); console.new_line();
console.table(["Name", "Email"], users.iter().map(|user| [&user.name, &user.email]));
console.note("Next steps", "Review your configuration, then run the import.");
console.markup("<fg=black;bg=cyan> Notice </> <fg=emerald-400;options=bold>Ready</>"); // + escape_markup
console.verbose(".."); console.very_verbose(".."); console.debug(".."); console.is_verbose();
```
```php
$this->ask('Name?'); $this->secret('Password'); $this->confirm('Create?', true); $this->choice('Queue?', ['default','high']);
```
```rust
let name = console.ask("What is the user's name?").required(true).await?;
let password = console.password("Choose a password").required(true).await?;
if !console.confirm("Create the user?").default(true).await? { return Ok(()); }
let queue = console.choice("Which queue?", ["default", "high"]).default("default").await?;
let roles = console.multiselect("Which roles?", ["admin", "editor", "viewer"]).default(["editor"]).await?;
// .validate(|v: &String| ..), .placeholder(..), .autocomplete([..]), .multiline(), .searchable(), Choice::new(v, "Label").hint(..)
```
```php
$bar = $this->output->createProgressBar(count($drafts)); $bar->advance(); $bar->finish();
```
```rust
let mut progress = console.progress(drafts.len() as u64, "Deleting drafts...")?;
progress.advance(1);
progress.finish("Drafts deleted.")?;
let spinner = console.spinner("Loading users...")?; spinner.finish("Users loaded.")?;
console.progress_each("Deleting drafts", drafts, async |draft, mut progress| { draft.delete().await }).await?;
let users = console.spin("Loading users...", async || User::all().await).await?;
// progress_group for several
```
```php
$this->trap([SIGTERM, SIGINT], fn () => $this->shouldKeepRunning = false);
```
```rust
let shutdown = console.trap_shutdown()?; if shutdown.is_requested() { return Ok(130); }
console.trap(Signal::Hangup, move |_| { flag.store(true, Ordering::Relaxed); })?;
#[command("feeds:watch", long_running, with_ticks)] // daemon-style command
```
```php
Artisan::call('posts:publish', ['id' => 1]); // + $this->artisan() in tests
```
```rust
// tests only:
app.command(&format!("posts:publish {}", post.id)).await.assert_successful().assert_error_output_contains("published.");
app.command_args(["posts:publish", "42", "--force"]);
app.command("user:create").expects_question("What is the user's name?", "Taylor").expects_password(..).expects_confirmation(..);
app.command("posts:prune").sends_signal(Signal::Interrupt);
```
- **Files:** `src/console/*.rs`, `src/console/mod.rs` (mod lines + schedule).
- **Gotchas:**
  - No `$signature` string DSL: signature is the function's params; descriptions are doc comments.
  - stdout vs stderr split: `line`/`table` → stdout; `info`/`warn`/`error`/`step`/`success`/`note`/progress → stderr (matters for test assertions).
  - Unattended: `--no-interaction`/`-n` (auto when stdin not a TTY) requires every prompt to have `.default(..)` else `PromptError::NonInteractive`.
  - Commands have context but no request/session.
  - `task::background` inside a command: command waits for it (up to `SERVER_SHUTDOWN_TIMEOUT`).
  - Commands run real side effects in tests (`key:generate` without `--show` writes `.env`).

## Processes  (docs: processes.md)
```php
$result = Process::run('git log -1');
$result->successful(); $result->output(); $result->errorOutput(); $result->exitCode();
```
```rust
use laravel::process;
let result = process::run(["git", "log", "-1", "--format=%h %s"]).await?;
result.successful(); result.failed(); result.exit_code(); result.output(); result.error_output();
result.see_in_output("Merge"); result.output_bytes();
```
```php
Process::run('git pull')->throw();
Process::path(base_path())->timeout(120)->env([...])->input('...')->run('bash import.sh');
```
```rust
let result = process::run(["git", "pull"]).await?.ensure_successful()?; // ProcessFailed
use laravel::process::Process;
Process::new(["bash", "import.sh"])
    .path("scripts").timeout(2.minutes()).idle_timeout(30.seconds())
    .env("IMPORT_PATH", "storage/imports").envs([("BATCH_SIZE", "500")]).remove_env("AWS_SECRET_ACCESS_KEY")
    .input("Taylor\nAbigail\n").run().await?;
Process::shell("cat storage/logs/*.log | grep -c ERROR").run().await?;
// .forever(), .without_inheriting_env(), .quietly(), .on_output(|output| match output.kind() { OutputKind::Stdout => .., OutputKind::Stderr => .. })
```
```php
$process = Process::start('bash import.sh'); $process->wait(); $process->signal(SIGUSR2); $process->stop(10);
```
```rust
let import = Process::new(["bash", "import.sh"]).forever().start()?;   // RunningProcess
let result = import.wait().await?.ensure_successful()?;
import.chunks();                         // async stream (laravel::stream::StreamExt)
server.wait_until(|output| output.text().contains("Listening")).await;
server.stop(10.seconds()).await?; server.signal(Signal::User2)?; // id(), running()
```
```php
Process::concurrently(fn ($pool) => [$pool->command('a'), $pool->command('b')]);
```
```rust
let (users, posts) = task::try_join!(process::run(["bash", "import-users.sh"]), process::run(["bash", "import-posts.sh"]))?;
```
```php
Process::fake(['git *' => 'a1b2c3']); Process::assertRan('git pull'); Process::preventStrayProcesses();
```
```rust
let processes = process::fake()
    .with("git rev-parse *", "a1b2c3\n")
    .with("bash import.sh", process::result().output("..").exit_code(1))
    .with("ls *", process::sequence(["first\n", "second\n"]))
    .with("ffmpeg *", process::result().timed_out())
    .with("convert *", process::result().failed_to_start(io::ErrorKind::NotFound))
    .prevent_stray_processes();
processes.assert_ran("git pull").assert_ran_times("git pull", 1).assert_not_ran("git push")
    .assert_ran_in_order(["git pull", "bash import.sh"]).assert_ran_where(|p| p.program() == "convert");
processes.assert_nothing_ran();
```
- **Gotchas:** pass args as array (no shell) — `Process::shell` only for pipes/globs, never interpolate input. Non-zero exit is `Ok(result)`; start failure / timeout are `Err` (`ProcessTimedOut`, `io::Error`; use `downcast_ref`). Default timeout 60s. Default cwd = base path. stdin closed if no `input`. Dropping `RunningProcess`/cancelling future kills child (+ process group). Fake handle must stay alive.

## Concurrency & tasks (Rust-only)  (docs: tasks.md)
```php
Concurrency::run([fn () => DB::table('users')->count(), fn () => DB::table('orders')->count()]);
```
```rust
use laravel::task;
let (users, orders) = task::try_join!(db::table("users").count(), db::table("orders").count())?;
// task::join! (non-Result), task::select! (race), task::timeout(3.seconds(), fut).await?? (TimedOut → 504)
task::sleep(500.milliseconds()).await;
```
```php
defer(fn () => Http::post(...)); // or dispatch()->afterResponse()
```
```rust
task::background(async move {
    client::post("https://example.com/webhooks/shipped").json(json!({ "order_id": id })).ensure_successful().await?;
    Ok(())
})?;
let handle = task::spawn(async { db::table("orders").count().await }); let orders = handle.await??;
let csv = task::spawn_blocking(move || { String::from("id,total\n") }).await?;
```
```rust
// ticks: per-process repeating callbacks (server + queue workers)
Application::configure().with_ticks(|ticks, _| {
    ticks.every(10.seconds(), flush_view_counts)
        .name("flush-view-counts").when(|host| host.is_server()).run_on_shutdown(); // .immediately(), .jitter(..)
})
// Host::Server | Host::Worker { queues, .. } | Host::Command(..); laravel::foundation::host()
// test: app.tick("flush-view-counts").await?;
```
- **Gotchas:** always use `laravel::task::*` not `tokio::spawn` (context/span propagation). `background` work: no retries, lost on crash → use queues for must-succeed work; awaited on graceful shutdown. `spawn` errors are not auto-reported; dropping handle doesn't cancel. Std mutex across await won't compile.

## Lottery  (docs: lottery.md)
```php
Lottery::odds(1, 20)->winner(fn () => ...)->loser(fn () => ...)->choose();
```
```rust
use laravel::lottery::Lottery;
let survey = Lottery::odds(1, 20).draw(); // bool
```
```php
Lottery::alwaysWin(); Lottery::alwaysLose(); Lottery::fix([true, false]); Lottery::determineResultsNormally();
```
```rust
Lottery::always_win(); Lottery::always_lose(); Lottery::fix([true, false]); Lottery::determine_results_normally();
```
- **Gotchas:** no `winner`/`loser`/`choose` callbacks — `draw()` returns `bool`, branch yourself (source `crates/core/src/lottery.rs` has only `odds`, `draw`, `always_win`, `always_lose`, `fix`, `determine_results_normally`). Fakes are per-test-app. Session GC also draws (2/100) → `fix` order is fragile in HTTP tests.

## Strings / helpers  (docs: strings.md)
```php
Str::slug('My First Post'); Str::headline('first_name'); Str::plural(Str::snake('BlogPost')); Str::limit($s, 20);
```
```rust
use laravel::prelude::*; // or use laravel::str::Str
let slug = "My First Post".slug();
let label = "first_name".headline();
let table = "BlogPost".snake().plural();
let preview = "Thanks for the detailed write-up on queues".limit(20);
```
- Case: `snake`, `kebab`, `studly`, `camel`, `title`, `headline`, `upper_first`, `lower_first`, `split_upper`, `slug`, `slug_with("_")`, `ascii`.
- Plurals: `plural`, `singular` (English).
- Substrings (return `&str`): `after`, `after_last`, `before`, `before_last`, `between`, `between_first`, `chop_start`, `chop_end`, `take`.
- Replace: `start`, `finish`, `replace_last`, `replace_start`, `replace_end`, `swap(&[("a","b")])`; all/first → std `replace` / `replacen(.., 1)`.
- Shorten: `limit`, `limit_with`, `words`, `words_with`, `excerpt(phrase, radius) -> Option`, `word_wrap`, `word_count`.
- Pad/mask/clean: `pad_start`, `pad_end`, `pad_both`, `mask('*', 3..)`, `squish`, `deduplicate('/')`, `digits`.
- Match: `resembles("posts/*")` (Str::is equivalent); else std `contains`/`starts_with`/`ends_with`, `regex` crate.
```php
Str::random(40); Str::password(16); Str::uuid(); Str::orderedUuid(); Str::ulid();
```
```rust
use laravel::str::{self, Ulid, Uuid};
let token: String = str::random(40);
let password: String = str::password(16);
let id: Uuid = str::uuid();
let ordered: Uuid = str::uuid7();
let ulid: Ulid = str::ulid();
```
- **Gotchas:** methods are on `&str`/`String` via `Str` trait (no `Str::` static calls, no fluent `Str::of()`/`Stringable`). Unicode-char based lengths. Slicing methods borrow, transforming methods allocate.
- **Collections:** no `Collection`/`collect()` type — use Rust `Vec` + iterators (`iter().map().filter().collect()`); grep `Collection` in src/crates: 0 public types; `Arr::`: 0 hits.

## Dates & time (Carbon → Jiff)  (docs: time.md)
```php
now(); today(); now()->year; Carbon::now()->tz('America/Chicago');
```
```rust
let now = laravel::now();                 // ZonedDateTime, UTC
now.year(); now.date(); now.weekday();
laravel::time::today();                   // civil::Date
let chicago = laravel::now().in_tz("America/Chicago")?;
```
```php
$date->format('F j, Y'); $date->addWeek(); $date->subDays(3); $date->startOfDay();
```
```rust
use laravel::time::{Dates, ToSpan, Unit};
now.format("%B %-d, %Y");                 // strftime, panics on bad format
now.plus(1.week()); now.minus(3.days()); now.plus(2.hours().minutes(30)); now.plus(1.month());
now.start_of_day()?; now.end_of_day()?; now.first_of_month()?; now.last_of_month()?; now.round(Unit::Minute)?;
```
```php
$d->isPast(); $d->isFuture(); $d->isToday(); $d->isSameDay($o); $d->between($a, $b); $a->diffInDays($b); $d->diffForHumans();
```
```rust
user.created_at.plus(30.days()).is_past();  // is_future, is_today, is_tomorrow, is_yesterday, is_weekend, is_weekday
event.starts_at.is_same_day(&event.ends_at); laravel::now().is_between(&starts_at, &ends_at); // inclusive
laravel::now().timestamp().diff_in_days(&trial_ends_at); // diff_in_hours/_minutes/_seconds
let elapsed = finished_at.since(&started_at)?; let remaining = laravel::now().until((Unit::Day, &deadline))?;
user.created_at.for_humans();  user.created_at.compact_for_humans(); // "3m ago"
```
```php
Carbon::parse('2026-10-05'); Carbon::createFromFormat('d/m/Y', $s); Carbon::create(2026,10,5,14,30);
```
```rust
use laravel::time::{Timestamp, ZonedDateTime, civil};
let timestamp: Timestamp = "2026-10-05T19:30:00Z".parse()?;
let date: civil::Date = "2026-10-05".parse()?;
civil::Date::strptime("%d/%m/%Y", &input)?;
let meeting = civil::date(2026, 10, 5).at(14, 30, 0, 0).in_tz("America/Chicago")?;
```
```php
Cache::put('users:count', $count, now()->addMinutes(10));
```
```rust
cache::put("users:count", count, 10.minutes()).await?;  // spans everywhere; ExactDuration for config
```
```php
$this->travel(31)->days(); Carbon::setTestNow(...); $this->freezeTime();
```
```rust
app.travel(31.days());
// source only: app.freeze_time(), app.freeze_second() (src/testing.rs)
```
- Templates: `{{ post.created_at|date }}`, `|date("%b %-d, %H:%M")`, `|date(tz="America/Chicago")`, `|for_humans`.
- Model fields: `Timestamp` for `timestamps()`/`soft_deletes()` cols; `civil::Date` for `date`; microsecond precision (`DB_TIME_PRECISION`); serde RFC 3339.
- **Gotchas:** no app-wide timezone (always UTC; convert with `in_tz` for display); never use `ZonedDateTime::now()`/`SystemTime::now()` (breaks `travel`); immutable (`plus` returns new); many ops return `Result` (`?`); user-input spans → `checked_add`/`checked_sub`; PHP `date()` format letters → strftime `%` directives.

## URL generation  (docs: urls.md, templates.md)
```php
route('users.show', 1); route('users.index', ['page' => 2]);
```
```rust
use laravel::prelude::*;
let url = route!(users::show, 1)?;                    // handler path, not a name
route!(users::index, page = 2)?;                      // unmatched named → query string
route!(users::show, user = 1, tab = "posts")?;
route!(users::index, "utm-source" = "newsletter")?;
route!(archive::show, 2026, None::<u8>)?;             // optional params
route!(users::show, "acme", 42)?;                     // domain params first
route!(comments::index, &post)?;                      // model → key / route_key / {post:slug}
laravel::url::route(users::show, user.id)             // fn form
```
```rust
// custom param type
impl RouteParam for Category { fn to_route_param(&self) -> String { /* .. */ } }
```
```php
url('/about'); url()->current(); url()->full(); url()->previous(); asset('css/app.css'); @vite('resources/css/app.css')
```
```rust
use laravel::url;
let url = url::to("/about");
request.url(); request.full_url(); request.session()?.previous_url();
// source: request.full_url_with_query(..), request.full_url_without_query(..) (crates/http/src/http/request.rs)
url::vendor_asset("inspire", "inspire.css");          // package assets, hashed ?id=
```
```html
{{ url("/about") }}  {{ route("posts::show", post) }}  {{ vite("resources/css/app.css") }}  {{ vite_react_refresh() }}  {{ vendor_asset("inspire", "inspire.css") }}
```
```php
URL::signedRoute('unsubscribe', ['user' => 1]); URL::temporarySignedRoute('invoices.download', now()->addMinutes(30), [42]);
Route::get(...)->middleware('signed'); $request->hasValidSignature();
```
```rust
let url = url::signed_route(newsletter::unsubscribe, 1)?;
let url = url::temporary_signed_route(invoices::download, 30.minutes(), 42)?;
use laravel::http::middleware::ValidateSignature;
route.get("/unsubscribe/{user}", newsletter::unsubscribe).middleware(ValidateSignature);
route.get(..).middleware(ValidateSignature::ignore(["utm_source", "utm_campaign"]));
laravel::abort_unless(request.has_valid_signature(), 403)?;
// custom 403: errors.render(|invalid: &InvalidSignature, _request, status| ..) ; InvalidSignature::Expired | ::Incorrect
```
```php
redirect()->route('users.show', 1);
```
```rust
redirect!(users::show, 1)
```
- **Gotchas:** no route names — URLs reference handler fns (compile-time checked); `route!` returns `Result` (use `?`). Templates name handlers as strings by trailing path (`"posts::show"`). Outside requests URLs use `APP_URL`. Signed URLs need `APP_KEY`; reserve `signature`/`expires`; signature covers URL not body; `APP_SIGNED_URL_IGNORE`; behind TLS LB must `trust_proxies` or signatures fail.

## Head / meta tags  (docs: head.md)
```php
// Blade: <title>{{ $title }}</title> / SEO packages / Inertia <Head>
```
```rust
use laravel::head::{self, Head};
head::merge(Head::new().title(&product.name).description(&product.summary));
head::merge(&product); // impl From<&Product> for Head
```
```html
<!-- resources/views/layouts/app.html -->
{{ head() }}            <!-- Inertia root view uses {{ inertia_head }}; app.tsx: createInertiaApp({ serverHead: true }) -->
```
```rust
// src/app.rs defaults
use laravel::head::{Head, OgType, Robots, TwitterCard};
Application::configure().with_head(|head, config| {
    head.defaults(Head::new().description("..").canonical().og_type(OgType::Website)
        .og_site_name(&config.app.name).twitter_card(TwitterCard::SummaryLargeImage));
    head.errors(Head::new().robots([Robots::NoIndex, Robots::Follow]));
    head.error(404, Head::new().description("The page you are looking for could not be found."));
})
// per route / group
route.view("/contact", "contact").with_head(Head::new().title("Contact Us"));
route.with_head(Head::new().robots(Robots::None)).prefix("/admin").group(|route| { .. });
```
- `Head` methods: `title`, `title_template("%s | ..")`, `exact_title`, `description`, `canonical`, `canonical_with_query(["page"])`, `canonical_url(..)`, `robots(..)`, `hidden_from_robots`, `og_type`, `og_site_name`, `og_image(OgImage::new(..).alt(..).size(1200, 630))`, `og_title`, `og_description`, `twitter_card`, `twitter_title`, `twitter_description`, `twitter_image`, `theme_color`, `theme_color_for(Media::Dark, ..)`, `icon(Icon::new(..).mime(ImageType::Svg))`, `apple_touch_icon`, `manifest`, `preconnect`, `preload(.., Preload::Font)`, `alternate("fr", ..)`, `feed(Feed::atom(..).title(..))`, `meta(name, content)`, `link(Link::new(rel, href).attr(..))`, `paginated(&products)`, `prev_page`, `next_page`, `schema(..)`.
- JSON-LD: `laravel::head::schema::{Article, BlogPosting, Product, Offer, Brand, Breadcrumbs, Faq, Organization, Person, WebPage, WebSite, Thing, Availability, Schema}`.
- Test: `.assert_head().title(..).meta(..).link(..).schema("Product").has(..).missing("robots")`.
- **Gotchas:** default title template `%s · {APP_NAME}`; merge precedence app name < defaults < group < route < `head::merge` calls < error metadata; page OG images replace defaults; relative image URLs made absolute; empty schema field errors in debug. Don't use Inertia client `title` callback.

## Development workflow  (docs: development.md, installation.md)
- `laravel dev` = server + queue worker + Vite Plus; rebuild/restart on `src/`, `Cargo.toml`, `Cargo.lock`, `.env` changes; Vite HMR for `resources/`; view edits reload page.
- Individual: `npm run dev:server`, `npm run dev:queue`, `npm run dev:vite`.
- Cargo hygiene: `.cargo/config.toml` `[build] build-dir = "{cargo-cache-home}/build/laravel-rust"`; `[profile.dev] debug = "line-tables-only"`, `[profile.dev.package."*"] debug = false`.
- Agent docs: `AGENTS.md`, `CLAUDE.md` (imports `@AGENTS.md`), `.agents/skills/{writing-laravel-rust-apps,testing-laravel-rust-apps,inertia-frontend}`; version-matched docs bundled in the `laravel-rust` crate.
- **Gotchas:** `cargo clean` (no flags) wipes the shared cache for ALL Laravel apps; use `--workspace`. Rust ≥ 1.99. Herd's `laravel` binary can shadow the Laravel CLI (`laravel --version` must print `Laravel CLI`).

## Deployment  (docs: deployment.md, installation.md)
- Single release binary `target/release/<project-name>` with migrations embedded. Ship next to it: `public/`, `resources/views/`, `storage/`, `bootstrap/ssr/` (if SSR). Start from app dir or set `APP_BASE_PATH` (process env).
- Prod env minimum: `APP_ENV=production`, `APP_DEBUG=false`, `APP_KEY=base64:...`, `APP_URL`, `DATABASE_URL`. Container: `SERVER_HOST=0.0.0.0`, `SERVER_PORT=8000`. `SERVER_SHUTDOWN_TIMEOUT` (20s; then 503), `SERVER_MAX_CONNECTIONS` (8192; 0 = unlimited).
- Health check `/up` (200 once started; `.health("/up")` in `with_routing`).
- Trust LB: `.with_middleware(|middleware, _| { middleware.trust_proxies(["10.0.0.0/8"]); })`.
- SIGTERM → graceful drain; event streams closed; ticks `run_on_shutdown` fire last.
- Laravel Cloud: listens on Cloud-provided addr; per-env `APP_KEY`; queues: `sqs` feature + `QUEUE_CONNECTION=cloud`; scheduler toggle runs `schedule:run`; multi-instance → `on_one_runner` + shared `CACHE_STORE` (e.g. `database`); use managed Reverb not `reverb:start`.
- **Gotchas:** no PHP-FPM/opcache/`config:cache`/`route:cache`/`optimize` — compile instead. Workers run the code they were compiled with: restart on every deploy. `migrate` prompts in prod → `--force`; run from one server only.

## Documentation index  (docs: documentation.md)
- `documentation.md` is the docs sidebar/table of contents (Getting Started, Architecture Concepts, The Basics, Frontend, Digging Deeper, Database, Models, Security, Communication, Utilities, Testing). Agents locate the installed copy with `.agents/skills/writing-laravel-rust-apps/scripts/docs-path.sh` and read `<docs>/documentation.md` first.


---

# Part: HTTP

## Routing  (docs: routing.md)

```php
Route::get('/greeting', fn () => 'Hello World');
```
```rust
// src/routes/web.rs
use laravel::prelude::*;
pub fn routes(route: &mut Router) {
    route.get("/greeting", async || "Hello World");
}
```
```php
Route::get('/users/{user}', [UserController::class, 'show']);
```
```rust
use crate::http::handlers::users;
route.get("/users/{user}", users::show);   // also post/put/patch/delete/options
```
```php
Route::match(['get','post'], '/search', ...); Route::any('/webhooks/stripe', ...);
```
```rust
use laravel::http::Method;
route.on(&[Method::GET, Method::POST], "/search", search::show);
route.any("/webhooks/stripe", webhooks::stripe);
```
```php
Route::redirect('/here', '/there'); Route::permanentRedirect('/here', '/there');
Route::view('/about', 'about'); Route::inertia('/pricing', 'Pricing');
```
```rust
route.redirect("/here", "/there");
route.permanent_redirect("/posts/{post}", "/articles/{post}");
route.permanent_redirect("/blog/{*slug}", "https://blog.example.com/{*slug}");
route.view("/about", "about");
route.inertia("/pricing", "Pricing");
```
```php
// bootstrap/app.php ->withRouting(web:, api:, apiPrefix:, health: '/up')
```
```rust
// src/app.rs
Application::configure()
    .with_routing(|routing, config| {
        routing
            .web(routes::web::routes)          // web middleware group
            .api(routes::api::routes)          // api group, "/api" prefix
            .routes(routes::webhooks::routes)  // no group, no prefix
            .health("/up");
        routing.api(routes::api::routes).api_prefix("/api/v1");
        if config.app.debug { routing.web(routes::debug::routes); }
    })
```

### Route parameters / constraints
```php
Route::get('/posts/{post}/comments/{comment}', ...); // $post, $comment args
Route::get('/archive/{year?}', ...)->where('year', '[0-9]+');
Route::get('/files/{path}', ...)->where('path', '.*');
```
```rust
pub async fn show(Params(id): Params<u64>) -> String { format!("User {id}") }
pub async fn show_comment(Params((post, comment)): Params<(u64, u64)>) -> String { .. }
route.get("/files/{*path}", files::show);                 // wildcard, slashes included
route.get("/archive/{year?}/{month?}", archive::show);    // optional => Option<T>
#[derive(Deserialize)]
pub struct ArchiveParams { year: Option<u16>, month: Option<u8> }
pub async fn show(Params(params): Params<ArchiveParams>) -> String { .. }
// whereIn => enum param; non-parsing value => 404
#[derive(Deserialize)] #[serde(rename_all = "lowercase")]
pub enum Category { Movies, Songs, Paintings }
pub async fn show(Params(category): Params<Category>) -> &'static str { .. }
```

### Route-model binding
```php
public function show(Post $post) {}   // Route::get('/blog/{post:slug}')
```
```rust
use crate::models::Post;
pub async fn show(post: Post) -> String { post.title }      // 404 if missing
route.get("/blog/{post:slug}", posts::show);                 // custom key
pub async fn index(post: Post, Params(params): Params<CommentParams>) -> String { .. }
let post: Post = request.model("post").await?;               // in middleware / rules
```

### Named routes / URL generation (routes are identified by their handler)
```php
route('users.show', 1); redirect()->route('users.show', $user);
```
```rust
let url = route!(users::show, 1)?;              // http://localhost/users/1
let url = route!(posts::show, &post)?;          // model => route key
let url = route!(comments::show, &post, &comment)?;
let url = route!(users::show, "acme", 42)?;     // domain params first
let response = redirect!(users::show, 1);
```
```html
<a href="{{ route("posts::show", post) }}">{{ post.title }}</a>
{{ route("posts::index", page=2) }}  {{ url("/about") }}
```

### Groups / prefix / middleware / domain / head
```php
Route::prefix('admin')->middleware('auth')->group(fn () => ...);
Route::domain('{account}.example.com')->group(...);
Route::get(...)->withoutMiddleware(Authenticate::class);
```
```rust
use laravel::auth::{Authenticate, RequireVerifiedEmail};
route.prefix("/admin").middleware(Authenticate).group(|route| {
    route.get("/", admin::dashboard);
    route.get("/billing", admin::billing).middleware(RequireVerifiedEmail);
    route.get("/status", admin::status).without_middleware::<Authenticate>();
});
route.domain("{account}.example.com").group(|route| {
    route.get("/users/{user}", users::show);  // Params<(String, u64)>, domain first
});
use laravel::head::{Head, Robots};
route.get("/", welcome::show).with_head(Head::new().title("Welcome"));
```

### Resource routes
```php
Route::resource('photos', PhotoController::class)->only(['index','show'])->except(['create','edit']);
Route::resource('photos.comments', ...)->shallow(); Route::singleton('profile', ...);
```
```rust
use laravel::routing::{Action, resource};
resource!(photos);                                     // index/create/store/show/edit/update/destroy fns
resource!(invoices::{index, show});                    // only
resource!(photos).except([Action::Create, Action::Edit]);
resource!(photos::comments);                           // nested: /photos/{photo}/comments/{comment}
resource!(photos::comments).shallow();
resource!(profile).single();                           // singleton
resource!(photos)
    .middleware_for([Action::Store, Action::Update, Action::Destroy], RequireVerifiedEmail)
    .without_middleware_for::<Authenticate>([Action::Index, Action::Show]);
```

### Fallback / spoofing / current route / CORS
```php
Route::fallback(...); @method('DELETE'); $request->route('account'); $request->routeIs(...)
```
```rust
route.fallback(pages::not_found);   // default app: async || laravel::abort(404)
if let Some(account) = request.route("account") { .. }
let user_id: u64 = request.route_as("user")?;
if let Some(route) = request.current_route() { route.uri(); route.handler(); }
if request.route_is(users::show) { .. }
// src/config/cors.rs
#[config::section]
fn cors() -> Cors { Cors { paths: vec!["api/*".to_owned()], methods: Allowed::Any, origins: Allowed::only(["https://app.example.com"]),
    origin_patterns: Vec::new(), headers: Allowed::Any, exposed_headers: Vec::new(), max_age: Some(0.seconds().into()), credentials: true } }
// use laravel::config::cors::{Allowed, Cors}; OriginPattern::new(r"https://pr-\d+\.preview\.dev")
```
- **Files:** `src/routes/web.rs`, `src/routes/api.rs`, `src/app.rs` (`with_routing`), handlers in `src/http/handlers/*.rs` declared in `src/http/handlers/mod.rs`, `src/config/cors.rs`.
- **Gotchas:**
  - No string route names: link by handler fn path (`route!`/`redirect!`), compile-checked. In templates, `route("posts::show", ..)` is a string, NOT compile-checked.
  - `where()` regex constraints replaced by the param's Rust type (enum/u64); parse failure = 404.
  - Static segment beats `{param}` beats `{*wildcard}` regardless of registration order.
  - Domain routes take precedence; prod rejects hosts outside `APP_URL` unless `trust_hosts`.
  - `resource!` derives URI from module name (`blog_posts` -> `/blog-posts/{blog_post}`); a folder like `admin` is treated as a parent resource, use `prefix` group instead.
  - Nested module in `photos.rs` needs `pub mod comments;`.
  - Global middleware run before routing: `current_route()` is `None` there.
- **NOT FOUND:** `Route::pattern` global constraints, `Route::bind` custom resolver, `->withTrashed()` on routes, `->missing()` resource callback, `Route::controller()` groups, `apiResource` (module without create/edit gets API set) — NOT FOUND in docs. Source only: `scope_bindings()` / `without_scoped_bindings()` on Route/RouteGroup (crates/http/src/routing/router.rs); resource `.name("photos.comments")` and `.parameters([("users","admin_user")])` (crates/http/src/routing/resource.rs); `laravel::url::signed_route` / `temporary_signed_route` (src/url.rs, documented in urls.md, not my scope).

## Handlers (controllers) & extractors  (docs: handlers.md)

```php
class PostController { public function store(StorePostRequest $r) { ... return redirect()->route('posts.show', $post); } }
```
```rust
// src/http/handlers/posts.rs
use laravel::inertia::{self, Page, props};
use laravel::model::create;
use laravel::prelude::*;
use crate::models::Post;

#[laravel::input(fills = Post)]
#[validate(authenticated)]
pub struct NewPost {
    #[validate(required, max_length(255))]
    pub title: String,
    #[validate(required)]
    pub body: String,
}
pub async fn index() -> laravel::Result<Page> {
    let posts = Post::all().await?;
    Ok(inertia::render("Posts/Index", props! { posts }))
}
pub async fn show(post: Post) -> Page { inertia::render("Posts/Show", props! { post }) }
pub async fn store(Valid(input): Valid<NewPost>) -> laravel::Result<Redirect> {
    let post = create!(Post { ..input }).await?;
    Ok(redirect!(show, &post))
}
// src/http/handlers/mod.rs
pub mod posts;
```
Extractors: model (`Post`), `Authenticated<User>`, `Auth<User>`, `Valid<T>`, `ValidRequest<T>`, `Query<T>`, `Request`, `Session`, `Params<T>`, `Inject<T>` (service), `Section<T>` (config section), `Inertia`, `RequestId`, any Axum extractor.
```rust
pub async fn update(
    Authenticated(mut user): Authenticated<User>,
    Valid(input): Valid<EditProfile>,          // body extractor LAST
) -> laravel::Result<Redirect> {
    update!(user { ..input }).await?;
    Ok(Redirect::back())
}
use laravel::routing::debug_handler;
#[debug_handler]   // pinpoints "this function can't handle requests"
pub async fn update(session: Session, request: Request) -> Redirect { todo!() }
```
- **Files:** `src/http/handlers/<module>.rs`, `src/http/handlers/mod.rs`.
- **Gotchas:** no controller classes or constructor DI; free async fns grouped by module. Only ONE body-reading extractor (`Request`, `Valid<T>`, `ValidRequest<T>`) and it must be last. Prefer Laravel `Query<T>`/`Valid<T>` over Axum `Query`/`Form` (Axum ones skip error handling). Return `laravel::Result<T>` and use `?`.
- **NOT FOUND:** invokable controllers / `__invoke` (any fn is a handler), controller middleware (`$this->middleware()`), `HasMiddleware` — NOT FOUND in docs.

## Middleware  (docs: middleware.md)

```php
public function handle(Request $request, Closure $next) { if (...) abort(403); return $next($request); }
```
```rust
// src/http/middleware/...
use laravel::http::{Next, Request, Response, middleware};
#[middleware]
pub async fn ensure_token_is_valid(request: Request, next: Next) -> laravel::Result<Response> {
    if request.header("x-api-token") != Some("my-secret-token") { laravel::abort!(403); }
    Ok(next.run(request).await)
}
// after-middleware: code after next.run
#[middleware]
pub async fn add_server_timing(request: Request, next: Next) -> Response {
    let started = Instant::now();
    let response = next.run(request).await;
    response.with_header("server-timing", format!("app;dur={}", started.elapsed().as_millis()))
}
```
```php
// middleware params: ->middleware('role:admin')
```
```rust
#[middleware]
pub async fn ensure_role(auth: Auth<User>, request: Request, next: Next, role: Role) -> laravel::Result<Response> {
    let user = auth.user().await?;   // extractors BEFORE request, params AFTER next (must be Clone)
    laravel::abort_unless(user.is_some_and(|user| user.role == role), 403)?;
    Ok(next.run(request).await)
}
route.delete("/posts/{post}", posts::destroy).middleware(ensure_role(Role::Admin));
```
```php
->withMiddleware(fn ($m) => $m->append(..)->prepend(..)->web(append: ..)->api(prepend: ..));
```
```rust
// src/app.rs
.with_middleware(|middleware, config| {
    middleware.append(add_server_timing);           // global; also prepend
    middleware.web(|web| { web.append(add_server_timing); });
    middleware.api(|api| { api.prepend(ensure_token_is_valid); });
    middleware.replace(PreventRequestForgery::new().except(["webhooks/*"]));
    middleware.replace(TrimStrings::except(["secret"]));
    middleware.remove::<ConvertEmptyStringsToNull>();
    middleware.trust_proxies(["10.0.0.0/8"]);       // or ["*"]
    middleware.trust_hosts(["example.com", "*.example.com"]);
    middleware.append(layer(CompressionLayer::new())); // any Tower layer: laravel::http::layer
})
route.get("/billing", billing::show).middleware((Authenticate, RequireVerifiedEmail)); // tuple, ordered
use laravel::http::MiddlewareGroup;
pub fn verified() -> MiddlewareGroup { MiddlewareGroup::new().with(Authenticate).with(RequireVerifiedEmail) }
route.post("/webhooks/stripe", webhooks::stripe).without_middleware::<PreventRequestForgery>();
route.get("/x", h).without_middleware::<ensure_token_is_valid>();   // fn-name as type
```
Built-ins (`laravel::http::middleware::*`): `SecurityHeaders`, `TrustHosts`, `HandleCors`, `SpoofMethods`, `TrimStrings`, `ConvertEmptyStringsToNull` (global); `EncryptCookies`, `StartSession`, `PreventRequestForgery` (web); `LimitBody::megabytes(10)`, `LimitUploads::megabytes(500)` (`bytes`, `none()`), `Timeout::after(2.minutes())` / `Timeout::none()`, `Throttle::per_minute(60)`, `CacheHeaders::new().public().max_age(5.minutes()).etag()`.
- **Files:** `src/http/middleware/`, `src/app.rs` `with_middleware`.
- **Gotchas:** order = global -> web/api group -> route-group (outer first) -> route. Global middleware can't see session/user and can't be excluded per-route (use `replace`/`remove`, or move `SecurityHeaders` into `web`). Request body isn't loaded in middleware until `request.load_input().await?`. Defaults: body 2 MB, multipart 16 MB, 1000 fields (`SERVER_MAX_INPUT_VARS`), 20 files (`SERVER_MAX_FILE_UPLOADS`), 30 s timeout (503). No string aliases (`'auth'`, `'throttle:60,1'`) — pass values/types.
- **NOT FOUND:** terminable middleware (`terminate()`; grep `fn terminate`: only reverb hits), middleware aliases, `$middlewarePriority` (grep priority: 0 hits) — NOT FOUND in docs.

## Requests  (docs: requests.md)

```php
$request->path(); url(); fullUrl(); host(); ip(); isSecure(); method(); is('admin/*');
$request->fullUrlWithQuery(['sort'=>'name']); fullUrlWithoutQuery(['page']);
$request->header('X'); bearerToken(); cookie('theme'); accepts(); prefers(); wantsJson();
```
```rust
request.path(); request.url(); request.full_url(); request.origin(); request.host();
request.is_secure(); request.ip(); request.method() == Method::POST;
request.resembles("admin/*");
request.full_url_with_query([("sort", "name")]); request.full_url_without_query(["page"]);
request.header("user-agent");   // Option<&str>
request.bearer_token();         // Option<&str>
request.headers().get_all("accept");
request.cookie("theme");        // Option<String>, decrypted on web
request.accepts(&["text/csv"]); request.prefers(&["text/html", "text/markdown"]);
request.wants_json(); request.prefetch();
```
```php
$request->input('name'); $request->all(); $request->only(...); $request->json()->all();
```
```rust
#[derive(Deserialize)]
pub struct NewUser { name: String, email: String, #[serde(default)] subscribe: bool }
let user: NewUser = request.parse()?;     // InvalidInput => redirect back / 422
let items: Vec<Item> = request.json()?;   // top-level arrays; 400 not JSON, 422 shape
let payload = request.content().or_abort(400)?;  // raw bytes (None for multipart)
```
```php
$request->query('status');   // GET filters
```
```rust
#[laravel::query]
pub struct ProductFilters {
    #[default] q: String,
    #[default = 1] #[validate(min_value(1))] page: u32,
    status: Option<Status>,
}
pub async fn index(Query(filters): Query<ProductFilters>) -> String { .. }
request.query::<ProductFilters>().await?;
```
```php
$request->old('name'); return back()->withInput();
```
```rust
let name: Option<String> = request.old("name");
return Ok(Redirect::back().with_input(&request));
```
```php
$request->file('avatar')->store('avatars', 'public'); ->getClientOriginalName(); ->extension()
```
```rust
use laravel::http::UploadedFile;
#[laravel::input] #[validate(authenticated)]
pub struct UpdateProfile { #[validate(image, max_kilobytes(2048))] avatar: Option<UploadedFile> }
avatar.client_name(); avatar.size(); avatar.content_type(); avatar.extension(); // sniffed
avatar.bytes().await?; avatar.path();
let path = avatar.store("avatars").disk("public").await?;
let path = avatar.store_as("avatars", "profile.png").disk("public").await?;
// multiple: Vec<UploadedFile> for photos[]
```
```rust
// middleware input
request.load_input().await?; let attempt: LoginAttempt = request.parse()?;
request.transform_input(|input| { if let Some(Value::String(e)) = input.get_mut("email") { *e = e.to_lowercase(); } });
```
- **Gotchas:** no ad-hoc `$request->input('x')`; declare a struct and `parse`/`Valid<T>`. Query params never bleed into body input. `Option` = may be missing/null; `#[serde(default)]` for checkboxes. Nested `address[city]` -> nested struct. `content_type`/`extension` sniff bytes (None for CSV/text); `client_*` methods are untrusted.
- **NOT FOUND:** `$request->input()/all()/only()/except()/has()/filled()/merge()/boolean()` dynamic accessors, `hasFile()`, `$request->file()` — NOT FOUND in docs (grep `pub fn input(`/`pub fn only(` in crates/http: no Request hits). Source only: `request.ajax()` (crates/http/src/http/request.rs), `request.expects_json()` (crates/http/src/routing/request.rs).

## Validation & FormRequest  (docs: validation.md)

```php
class StorePostRequest extends FormRequest { authorize(){return true;} rules(){return ['title'=>'required|max:255|unique:posts']; } }
```
```rust
#[laravel::input(fills = Post)]    // derives Deserialize + Validate; fill struct for create!/update!
#[validate(anyone)]                // or authenticated | authorize(PostPolicy::update, route("post"))
pub struct StorePost {
    #[validate(required, max_length(255), unique(Post::title))]
    title: String,
    #[validate(date)]
    publish_on: Option<laravel::time::civil::Date>,
}
pub async fn store(Valid(form): Valid<StorePost>) -> laravel::Result<Redirect> { .. }
use laravel::validation::ValidRequest;
pub async fn store(input: ValidRequest<StorePost>) -> laravel::Result<Redirect> {
    let (form, request) = input.into_parts(); ..
}
```
```php
public function authorize() / rules()  // depending on user/route
```
```rust
use laravel::validation::{Rule, Rules, ValidatesRequest};
impl ValidatesRequest for UpdateTeam {
    async fn authorize(request: &Request) -> laravel::Result<bool> { Ok(request.authenticated().await?) }
    async fn rules(request: &Request, rules: Rules) -> laravel::Result<Rules> {
        let product: Product = request.model("product").await?;
        Ok(rules.field("quantity", [Rule::max_value(product.stock)]))   // adds, not replaces
    }
}
```
```php
$request->validate([...]); Validator::make(...)->fails(); 'sometimes'; 'bail'; 'nullable'
```
```rust
let form: StorePost = request.validate().await?;
match request.validate::<StorePost>().await {
    Err(ValidationError::Invalid(errors)) => { /* view(..).with_errors(errors).with_input(&request) */ }
    Err(ValidationError::Failed(error)) => return Err(error), Ok(f) => f }
let form: RenameTeam = request.validate_with(|rules| rules.field("name", [Rule::unique(Team::name).ignore(team)])).await?;
rules.field("name", (Rule::max_length(100), Rule::unique(Team::name).ignore(team)));  // tuple for builders
use laravel::validation::Sometimes;   // 'sometimes': Sometimes<T> / Sometimes<Option<T>>
#[validate(bail, required, max_length(255), unique(Post::title))]
```
```php
$validator->errors()->add('starts_on', '...'); throw ValidationException::withMessages([...]);
```
```rust
use laravel::validation::{invalid, InvalidInput};
invalid!(starts_on => "The room is already booked for some of those dates.");
invalid!(password => ["a", "b"], "items.0.quantity" => "Only 3 are left in stock.");
let mut errors = InvalidInput::new(); errors.add(format!("items.{index}.quantity"), msg);
if !errors.is_empty() { return Err(errors.into()); }
return Ok(redirect!(cart::show).with_errors(errors));
errors.for_form("register");
```
Error bags -> named forms: `#[validate(anyone, form = "login")]`; template `error("email", form="login")`, `form_errors.login.email`; hidden `_form` field; Inertia `errors.login.email`.

Rules (attribute form; `Rule::<same_name>` in code): `required filled present missing prohibited accepted declined`, `string min_length max_length one_of not_one_of confirmed same different alpha alpha_num alpha_dash ascii lowercase uppercase starts_with ends_with doesnt_start_with doesnt_end_with digits digits_between min_digits max_digits`, `min_value max_value between gt gte lt lte decimal multiple_of`, `date datetime date_format("%d/%m/%Y") timezone after after_or_equal before before_or_equal date_equals after_today today_or_after before_today today_or_before`, `email url url("https") uuid uuid(7) ulid ip ipv4 ipv6 mac_address hex_color json base64 regex(r"..") not_regex`, `unique(Post::slug, ignore = user | ignore = route("team"), filter = ..)`, `exists(Category::id)` / `exists("categories", "id")`, `password` / `password(min = 12, symbols)`, `current_password`, `file image mimes("pdf","video/*") extensions("csv") min_kilobytes max_kilobytes`, `required_if required_unless required_with required_with_all required_without required_without_all required_if_accepted required_if_declined prohibited_if prohibited_unless prohibited_if_accepted prohibited_if_declined prohibits accepted_if declined_if present_if present_unless present_with present_with_all missing_if missing_unless missing_with missing_with_all`, lists `min_items max_items distinct contains doesnt_contain list each(..)`, maps `allowed_keys required_keys`, `bail`, `label = ".."`, `invalid = ".."`, `.message("..")`.
```php
'email' => ['required', new Slug]; messages(); attributes();
```
```rust
use laravel::validation::{Field, RuleError, ValidationRule, Message};
pub struct Slug;
impl ValidationRule for Slug {
    async fn validate(&self, field: &Field<'_>) -> Result<(), RuleError> {
        match field.value.and_then(|v| v.as_str()) {
            Some(v) if v.chars().all(|c| c.is_ascii_lowercase() || c == '-') => Ok(()),
            _ => Err(field.reject("The :attribute field must be a slug.")),
        }
    }
}
#[validate(required.message("Please enter your :attribute."), email, label = "email address")]
#[validate(required, Slug.message("Choose a valid :attribute."))]
Rule::custom(Slug);  field.get("country"); field.input; field.name;
use laravel::validation::PasswordRule;   // Password::defaults()
app.instance(PasswordRule::min(8).letters().mixed_case().numbers());   // in with_services
```
- **Files:** input structs next to handlers in `src/http/handlers/*.rs`; `PasswordRule` in `src/app.rs`.
- **Gotchas:** every validated type MUST declare `anyone`/`authenticated`/`authorize(..)`/`ValidatesRequest` or it won't compile. Field types do type validation (`u32`, `Uuid`, `IpAddr`, `Date`, `Timestamp`, `Decimal`, `Password`). `gt/gte/lt/lte/after/before` name another field, never a literal. Conditional rules reference Rust field names (compile-checked); code-added rules use wire names. `exists` field type must match column type. Passwords use `laravel::hash::Password` (never flashed). Regex is Rust syntax, no lookaround. Use `Query<T>` (`#[laravel::query]`) for lenient GET filters. Failure: web -> redirect back + flash; JSON/api -> 422 `{message, errors}`; sessionless browser -> 422 page.
- **NOT FOUND:** `prepareForValidation`, `passedValidation`, `withValidator`/`after()` hooks, `$request->validated()`/`safe()` (the struct IS the validated data), `Rule::enum` (use enum type), `nullable` (use `Option`), `exclude_if`, `in_array`, `dimensions`, `active_url`, `size` — NOT FOUND in docs (grep of crates/http/src/validation/rules.rs: no such fns). Localized message files: NOT FOUND in docs.

## Responses, redirects, JSON, files, streams  (docs: responses.md)

```php
return 'Hello'; return response()->json($x); return $model; return response()->json($p, 201); response()->noContent();
```
```rust
route.get("/", async || "Hello World");
pub async fn health() -> Json<Health> { Json(Health { status: "ok", version: "1.0.0" }) }
Json(json!({ "status": "ok" }))                       // serde_json::json!
pub async fn index() -> laravel::Result<Json<Vec<User>>> { Ok(Json(User::all().await?)) }
use laravel::http::{Created, NoContent};
Ok(Created(post)); Ok(NoContent);
Ok(Created(post).with_header("location", route!(posts::show, &post)?))
(StatusCode::ACCEPTED, "Your export is being prepared.")
Response::new("Database unavailable").with_status(StatusCode::SERVICE_UNAVAILABLE)
view("feed", data! {}).with_header("content-type", "application/rss+xml").with_headers([..])
// mixed branches: return Response / laravel::Result<Response>, call .into_response()
use laravel::view::Html;  Html::raw(include_str!("../../../resources/terms.html"))
```
```php
redirect('/x'); back(); redirect()->route('posts.show', $post); ->with('status', ..); redirect()->intended(...); redirect()->away(...)
```
```rust
Redirect::to("/home/dashboard");      // path or full URL
Redirect::back();
redirect!(posts::show, &post).with_query([("tab", "comments")]).with_fragment("reply");
Redirect::route(handler, params);
Redirect::back().with("status", "Profile updated!");    // flash (web only)
Redirect::intended(dashboard::show, ());
Redirect::to("/login").status(303); Redirect::to("/new-home").permanent();
Redirect::back().with_input(&request); redirect!(cart::show).with_errors(errors);
```
```php
response()->download($path, 'name.pdf'); response()->file($path); response()->streamDownload(fn..., 'users.csv'); response()->stream(...); response()->eventStream(...)
```
```rust
use laravel::http::{File, Download, Streamed, JsonStream};
File::download("storage/reports/q3.pdf").name("Q3 Report.pdf");
File::new(format!("storage/invoices/{id}.pdf")).content_type("image/png");
File::download("storage/exports/tmp-users.csv").name("users.csv").delete_after_send();
Download::new("users.csv", csv);
Download::try_stream("users.csv", rows);   // Download::stream if infallible
Streamed::channel(async |sender| { sender.send(format!("{step}\n")).await?; Ok(()) }).content_type("text/markdown");
Streamed::new(stream);                      // laravel::stream::{StreamExt, stream!, try_stream!}
JsonStream::try_new(User::query().cursor()).key("users");   // JsonStream::new if infallible
use laravel::http::sse::{EventStream, Event};
EventStream::channel(async move |sender| { sender.send(Json(json!({..}))).await?; Ok(()) });
sender.send(Event::new("export-progress", Json(..))).await?;
EventStream::new(events).end_with(Event::new("done", "complete")); EventStream::new(events).without_end_event();
```
```php
class Accepted implements Responsable
```
```rust
pub struct Accepted<T>(pub T);
impl<T: Serialize> IntoResponse for Accepted<T> {
    fn into_response(self) -> Response { (StatusCode::ACCEPTED, Json(self.0)).into_response() }
}
```
- **Gotchas:** anything `IntoResponse`; Rust needs one return type per handler (`.into_response()`). `#[serde(skip)]` hides fields (replaces `$hidden`). Relative `File` paths resolve against base path; never build from user input. Session is saved before streaming starts: mutate session before returning `Streamed`. Inertia auto 302->303 after PUT/PATCH/DELETE. `with_header` on `Created` turns it into `Response`.
- **NOT FOUND:** API Resources (`JsonResource`, `ResourceCollection`, `whenLoaded`) — NOT FOUND in docs (grep `JsonResource|ResourceCollection`: 0 hits); use `#[derive(Serialize)]` structs / `Paginator::map`. `response()->macro`, JSONP, `redirect()->action()` (use `redirect!`) — NOT FOUND in docs.

## Views & templates (Blade -> MiniJinja)  (docs: views.md, templates.md)

```php
return view('admin.profile', ['name' => 'Taylor']); View::exists('x'); view('x')->render();
```
```rust
use laravel::view::View;
pub async fn show() -> View { view("greeting", data! { name => "James" }) }
view("about", ());                                // no data
view("users.index", UserList { title: "Users", users })   // any Serialize struct
laravel::view::exists("admin.profile");
let html = view("reports.summary", data! { month => "October" }).render()?; html.into_string();
view("posts.show", data! { post }).with_html("body", Html::raw(markdown::to_html(&post.body)));
view("users.index", data! { users }).fragment("results");          // render one block
view("users.index", data! { users }).fragment_if(partial, "results");
```
```php
View::share('k', $v);  // AppServiceProvider / View composer
```
```rust
// src/app.rs
.with_views(|views, config| { views.share("support_email", config.mail.from.email()); })
laravel::view::share("user", user);     // per-request, inside a #[middleware]
views.minijinja(|environment| {
    environment.add_filter("money", |cents: i64| format!("${}.{:02}", cents / 100, cents % 100));
    environment.add_function("year", || laravel::now().year());
});
app.views().namespace("billing", laravel::embed!("resources/views"));   // package views: billing::invoice
app.views().engine("md", Markdown);     // impl laravel::view::Engine
```
Blade -> Jinja directive map:
```php
{{ $x }}  {!! $html !!}  @{{ raw }}  {{-- c --}}  @if/@elseif/@else  @foreach/@forelse/@empty  $loop->index
@extends('layouts.app') @section('content') @yield('content') @parent  @include('partials.nav', [...])
<x-button type="submit">..</x-button>  $attributes->merge(['class'=>'btn'])  @json($points)  @verbatim
@csrf  @method('DELETE')  @error('email') {{ $message }} @enderror  old('email', $user->email)  session('status')  @vite('resources/css/app.css')
```
```html
{{ x }}  {{ html|safe }}  {% raw %}..{% endraw %}  {# c #}  {% if %}{% elif %}{% else %}{% endif %}
{% for user in users %}..{% else %}No users.{% endfor %}  loop.index / loop.index0 / loop.first / loop.last
{% extends "layouts.app" %} {% block content %}{% endblock %} {{ super() }}
{% with heading = "Users" %}{% include "partials.header" %}{% endwith %}  {% include "partials.promo" ignore missing %}
{% macro button(label, type="button") %}..{{ caller() }}..{% endmacro %}
{% import "components" as ui %} {{ ui.button("Save", type="submit") }} {% call ui.card("Orders") %}..{% endcall %}
{% from "components.button" import button %}
<button {{ attributes(attrs).merge(type="button", class=["btn", {"btn-primary": variant == "primary"}]) }}>
{{ points|js }}   (never tojson inside "..." attributes)
{{ csrf_field() }} {{ csrf_token() }} <input type="hidden" name="_method" value="DELETE">
{% if error("email") %}{{ error("email") }}{% endif %} {{ old("email", user.email) }} {{ errors.email }}
{{ session("status") }} {{ vite("resources/css/app.css") }} {{ vite_react_refresh() }} {{ head() }}
{{ url("/about") }} {{ route("posts::show", post) }} {{ vendor_asset("inspire", "inspire.css") }} {{ feature(..) }}
{% set total = orders|map(attribute="total")|sum %} {% set ns = namespace(paid=0) %}
{{ created_at|date("%b %-d, %H:%M") }} {{ created_at|for_humans }} {{ x|compact_for_humans }} {{ debug() }}
```
Globals: `app_name`, `app_url`, `errors`, `form_errors`. Error pages: `resources/views/errors/404.html`, `errors/4xx.html`, `errors/5xx.html` (receive `status`, `message`).
- **Files:** `resources/views/**.html` (dot names), layouts `resources/views/layouts/app.html`, package overrides `resources/views/vendor/<ns>/..`.
- **Gotchas:** undefined variable = render error (500), not empty string; use `is defined` / `|default(..)`. `{{ }}` always escapes; `|safe` or `with_html` for trusted HTML. No PHP in templates; no class components — use macros + `attributes()`. Views read from disk at runtime: ship `resources/views` with binary. Reload per render only in debug. `csrf_*`/`session()` only on web routes. Template route names are strings (rename breaks at runtime; test it).
- **NOT FOUND:** `@stack/@push/@prepend`, `@once`, `@auth/@guest`, `@can/@cannot` (Blade directives), class-based components / named slots (`<x-slot>`), View composers/creators, `@each`, `@php`, `@env`, `__()`/`@lang` in templates — NOT FOUND in docs (jinja.rs registers only: vite, vite_react_refresh, head, url, route, attributes, vendor_asset, csrf_field, csrf_token, error, old, filters date/for_humans/compact_for_humans/js/escape/e; plus `session`, `feature` per docs).

## Inertia  (docs: inertia.md, pagination.md)

```php
return Inertia::render('Posts/Show', ['post' => $post]);
```
```rust
use laravel::inertia::{self, Page, props};
pub async fn show(post: Post) -> Page { inertia::render("Posts/Show", props! { post }) }
inertia::render("Users/Show", props! { user, can_edit => true, "auth.permissions" => ["edit"],
    if user.is_admin { can_edit => true, } if let Some(team) = &user.team { team, } })
inertia::render("Users/Show", ShowProps { user, can_edit: true })   // any Serialize struct
inertia::render("Dashboard", props! {}).with_view_data("theme", "dark")
```
```php
class HandleInertiaRequests extends Middleware { share(); rootView; version(); }
```
```rust
// src/http/middleware/... ; registered: web.append(inertia::middleware(HandleInertiaRequests))
pub struct HandleInertiaRequests;
impl inertia::Middleware for HandleInertiaRequests {
    async fn share(&self, request: &Request) -> laravel::Result<Props> {
        let user: Option<User> = request.user().await?;
        let session = request.session()?.clone();
        Ok(props! { auth => json!({ "user": user }),
            cartCount => inertia::lazy(async move || session.get::<Vec<String>>("cart").unwrap_or_default().len()) })
    }
    fn error_page(&self) -> Option<&str> { Some("Error") }
    fn root_view(&self, page: &RootPage<'_>) -> laravel::Result<Html> { page.view("layouts.inertia").render() }
    fn version(&self) -> Option<String> { Some(env!("CARGO_PKG_VERSION").to_owned()) }
    fn configure(&self, config: inertia::Config) -> inertia::Config { config.encrypt_history(true) }
}
```
```php
Inertia::defer(fn..)->group('x'); Inertia::optional(); Inertia::always(); Inertia::merge(); Inertia::once(); Inertia::scroll()
```
```rust
posts => inertia::defer(async move || Post::query().filter(Post::user_id.eq(user_id)).get().await).group("posts").rescue(),
comments => inertia::optional(async move || ..),   // <WhenVisible>
inertia::lazy(async || ..); inertia::always(value); inertia::merge(value); inertia::once(..).until(7.days());
posts => inertia::scroll_with(async || Post::query().order_by(Post::id.desc()).cursor_paginate(15).await),
inertia::scroll(paginator);
order => inertia::lazy(async move || Order::find(order_id).await).live(inertia::on(&OrderUpdated { order_id })?),
.live(inertia::on_channel::<OrderUpdated>(Channel::private("orders")?)).throttle(5.seconds())
```
```php
Inertia::flash / session()->flash; Inertia::location($url); encryptHistory(); clearHistory()
```
```rust
inertia::flash("toast", "User created!")?;  Ok(Redirect::back())
inertia::render("Users/Index", props! { users }).flash("toast", "Welcome back!")
pub async fn update(inertia: Inertia) -> HttpResponse { inertia.flash("toast", "User updated!").back() }
inertia::location("https://billing.stripe.com/p/session/test_123")   // -> laravel::Result<HttpResponse>
inertia::render("Billing/Invoices", props! { invoices }).encrypt_history(true); inertia.clear_history();
request.inertia()?.render("Billing/CardDeclined", props! { code => &error.code })  // in error renderers
```
Root view `resources/views/app.html`: `{{ vite_react_refresh() }}`, `{{ vite("resources/js/app.tsx", "resources/js/pages/" ~ page.component ~ ".tsx") }}`, `{{ inertia_head }}`, `{{ inertia }}`. SSR: `INERTIA_SSR=true` in `.env`.
- **Files:** pages `resources/js/pages/**.tsx`, middleware `src/http/middleware` (`HandleInertiaRequests`), root `resources/views/app.html`.
- **Gotchas:** props callbacks run after handler returns: `async move` owned captures, no borrowing locals/request. Prop key casing is literal (write `canEdit => can_edit` for camelCase). False `if` in `props!` omits key (vs `None` = null). `inertia::render` outside web group = server error. Validation errors auto-populate `errors` prop; `invalid!` too. `Redirect::with` flash is NOT `page.flash` (use `inertia::flash`). 419 handling via `errors.respond(..)` with `X-Inertia` check + `.status(303)`. `merge` props can't be live. Root view/manifest cached outside debug (restart after asset rebuild).
- **NOT FOUND:** `Inertia::share()` outside middleware (only `share` trait method in docs) — NOT FOUND in docs. Source only: `deep_merge` (re-exported in crates/http/src/inertia/mod.rs), `without_ssr`, `preserve_fragment`, `preserve_big_integers` on page (crates/http/src/inertia/mod.rs).

## Session & flash  (docs: session.md)

```php
session('theme'); $request->session()->get('k', 'default'); session()->has(); exists(); pull(); all();
session(['k' => 'v']); session()->flash(); reflash(); keep(); now(); forget(); flush(); regenerate(); invalidate();
```
```rust
pub async fn show(session: Session) -> String { let theme: Option<String> = session.get("theme"); .. }
let locale: String = session.get("settings.locale").unwrap_or_else(|| "en".to_owned());
session.has("settings"); session.exists("settings");
let coupon: Option<String> = session.pull("coupon"); let data = session.all();
session.put("theme", "dark"); session.put("settings.theme", "dark");
session.flash("status", "Post published!"); session.reflash(); session.keep(["status", "error"]);
session.now("status", "Post published!");
session.forget("coupon"); session.flush();      // flush keeps CSRF token
session.regenerate()?; session.invalidate()?;
request.session()?;   // laravel::Result<&Session>, for routes that might not have one
```
```ini
SESSION_DRIVER=database   # database | redis | file | cookie (default if unset) | memory
SESSION_LIFETIME=120
SESSION_ENCRYPT=false
# SESSION_COOKIE SESSION_DOMAIN SESSION_SECURE_COOKIE SESSION_SAME_SITE SESSION_EXPIRE_ON_CLOSE SESSION_CONNECTION SESSION_TABLE
```
```rust
// database/migrations/2026_01_01_000000_create_sessions_table.rs
laravel::session::table!();
// src/config/session.rs
#[config::section]
fn session(env: &Env) -> Session { Session { lottery: Lottery::odds(1, 50), ..Session::from_env(env) } }
// custom driver: impl laravel::session::SessionStore { read, write(.., identity: &Identity, write: Write), destroy }
app.sessions().extend("memcached", |_app| async { Ok(MemcachedStore {}) });   // in with_services
```
- **Gotchas:** `Session` extractor only on routes running `StartSession` (web); on api it's a server error. `get` returns `None` on type mismatch. Session saved before streamed body. Cookie driver: 4 KB limit (fails in debug/tests). `redis` driver needs `redis` Cargo feature.
- **NOT FOUND:** `session()->increment/decrement`, `session()->push()`, `session()->missing()`, `session()->remember()`, global `session()` helper in Rust — NOT FOUND in docs. Source only: `session.regenerate_token()`, `session.token()`, `session.previous_url()`, `session.old()` (crates/http/src/session/mod.rs).

## Cookies  (docs: cookies.md)

```php
$request->cookie('theme'); response('Saved')->cookie('theme','dark',$minutes); Cookie::forget('tour'); withoutCookie()
```
```rust
let theme = request.cookie("theme").unwrap_or_else(|| "light".to_owned());
Response::new("Saved").with_cookie(("theme", "dark"));      // session-scoped
Redirect::to("/settings").with_cookie(("theme", "dark"));
use laravel::cookie::{Cookie, SameSite};
Cookie::new("theme", "dark").max_age(30.days());  Cookie::new("c", "accepted").forever();
Cookie::new("embed", "1").same_site(SameSite::None).secure(true).http_only(false).path("/").domain(..).expires(..);
Response::new("Dismissed").without_cookie("tour");
Response::new("Dismissed").without_cookie(Cookie::new("tour", "").path("/admin"));
// EncryptCookies $except
use laravel::cookie::EncryptCookies;
middleware.replace(EncryptCookies::except(["theme"]));
```
- **Gotchas:** encrypted only on web group; api/global middleware send plain cookies. Tampered cookie -> `None`. Defaults inherit session config, `HttpOnly` on. `forever()` = 400 days.
- **NOT FOUND:** `Cookie::queue()` (grep `Cookie::queue|queue_cookie`: 0 hits) — NOT FOUND in docs; attach to response instead.

## CSRF  (docs: csrf.md)

```php
@csrf  <meta name="csrf-token" content="{{ csrf_token() }}">  VerifyCsrfToken::$except / ->validateCsrfTokens(except: [...])
```
```rust
// template: {{ csrf_field() }}  {{ csrf_token() }}
use laravel::http::middleware::PreventRequestForgery;
middleware.replace(PreventRequestForgery::new().except(["stripe/*", "webhooks/*"]));
middleware.replace(PreventRequestForgery::new().allow_same_site());
route.post("/stripe/webhook", webhooks::stripe).without_middleware::<PreventRequestForgery>();
```
- **Gotchas:** passes on `Sec-Fetch-Site: same-origin` first, else token (`_token`, `X-CSRF-TOKEN`, `X-XSRF-TOKEN` via `XSRF-TOKEN` cookie). Fail = 419. Token rotates on login/logout. Prefer putting webhooks in `src/routes/api.rs`.
- **NOT FOUND:** none.

## Rate limiting  (docs: rate-limiting.md, middleware.md)

```php
->middleware('throttle:60,1'); RateLimiter::for('api', fn ($r) => Limit::perMinute(60)->by($r->user()?->id));
RateLimiter::attempt($key, 5, fn..); tooManyAttempts(); hit(); clear();
```
```rust
use laravel::http::middleware::Throttle;
route.post("/messages", messages::store).middleware(Throttle::per_minute(60));
Throttle::per(100, 5.minutes()); Throttle::new(limit);         // per_second/per_hour/per_day
Throttle::per_minute(60).bucket("uploads");
Throttle::per_minute(10).and(Limit::per_day(100));
Throttle::per_minute(1_000).bucket("signups").global();
middleware.api(|api| { api.append(Throttle::per_minute(60)); });
route.get("/status", status::show).without_middleware::<Throttle>();
// dynamic (RateLimiter::for equivalent) inside a #[middleware]:
Throttle::per_minute(team.api_requests_per_minute).by(format!("team:{}", team.id)).handle(request, next).await
use laravel::rate_limit::{self, Limit, TooManyAttempts};
rate_limit::attempt(&format!("messages:{}", user.id), Limit::per_minute(5)).await??;
rate_limit::check(&key, limit).await??; rate_limit::hit(&key, limit).await?; rate_limit::clear(&key).await?;
errors.render(|error: &TooManyAttempts, request, status| { let s = error.retry_after().as_secs(); .. });
```
- **Gotchas:** token-bucket, not fixed window. Same limit = shared counter unless `.bucket(..)`. Keyed by user id (session or request guard) else IP; put `Throttle` after `Authenticate::via::<ApiTokens>()`. Nested `Result` -> `??`. In queued jobs `??` releases the job (use `retry_for`). Uses default cache store (memory store not shared across processes).
- **NOT FOUND:** named limiters (`RateLimiter::for` + `throttle:name`; grep `RateLimiter`: 0 hits), `availableIn`/`remaining`/`retriesLeft` fns — NOT FOUND in docs (source has a `remaining()` on quota in crates/cache/src/rate_limit.rs).

## Errors / exception handler  (docs: errors.md)

```php
abort(404); abort(409, "msg"); abort_if($c, 403); abort_unless($c, 403); throw new ModelNotFoundException; report($e);
```
```rust
laravel::abort!(404); laravel::abort!(StatusCode::FORBIDDEN); laravel::abort!(409, "The name `{}` is taken.", user.name);
laravel::abort_if(post.user_id != user.id, 403)?; laravel::abort_unless(cond, 403)?;
let user = User::find(id).await?.or_abort(404)?;          // OrAbort trait (prelude)
return Err(laravel::abort(429).with_header("retry-after", "60"));
laravel::abort_with(503, "We're upgrading. Back in a minute.");   // message shown even when !debug
return Err(laravel::Error::msg("the import file has no header row"));
return Err(laravel::Error::new(409, BookingConflict));
laravel::report(error);                                     // log + reporters, continue
.context("the license can't be read")?; .with_context(|| format!(..))?;   // ErrorContext (prelude)
```
```php
class BookingConflict extends Exception { render(); report(); }  // + $dontReport, Handler::renderable
```
```rust
use laravel::errors::Status;
#[derive(Debug, thiserror::Error, Status)]
#[error("This time slot is already booked")]
#[status(409)]
pub struct BookingConflict;
// src/app.rs
.with_errors(|errors, config| {
    errors.status::<laravel::db::sqlx::Error>(503);
    errors.report(|error: &PaymentError| { .. });
    errors.report_all(|error| { .. });
    errors.dont_report::<client::Error>();
    errors.render(|error: &PaymentError, request, status| { if request.wants_json() { return Some((status, Json(body)).into_response()); } None });
    errors.respond(|response, _error, _request| response.with_header("cache-control", "no-store"));
    errors.dont_flash(["ssn", "card.number", "card.cvc"]);
})
error.status(); error.is::<PaymentError>(); error.downcast_ref::<PaymentError>(); error.chain(); error.location();
```
- **Files:** `src/app.rs` `with_errors`; error views `resources/views/errors/{404,4xx,5xx}.html`; Inertia `Error` page.
- **Gotchas:** no exceptions: `Result` + `?`; any `std::error::Error`/`anyhow::Error` converts to `laravel::Error` (default 500). 5xx = "failure" (logged, message hidden unless debug/`abort_with`); non-5xx = expected (not logged). Renderer must set status itself. Panics are caught -> 500. `APP_DEBUG=true` debug page. Context never shown to users. Package `app.errors()` runs before app `with_errors` (app wins).
- **NOT FOUND:** exception-class `report()`/`render()` methods (grep `Reportable|Renderable`: 0 hits; use `errors.report`/`render` closures), `throttle` reporting, `$exception->context()` — NOT FOUND in docs.

## Logging  (docs: logging.md)

```php
Log::info('Post published', ['post_id' => $post->id]); Log::channel('daily'); Log::withContext([...]);
```
```rust
tracing::info!(post.id = post.id, user.id = user.id, "Post published");
tracing::trace!/debug!/info!/warn!/error!(..);
tracing::warn!(%user.email, ?user.email_verified_at, "The welcome email bounced");   // % Display, ? Debug
laravel::context::add(..);  // per-request context on every log line (context.md); add_hidden for non-logged
use laravel::http::RequestId;  pub async fn show(id: RequestId) -> String { format!("Your request was {id}") }
```
```ini
LOG_CHANNEL=stderr,daily      # stderr | stdout | daily (storage/logs)
LOG_LEVEL=info,app=debug,sqlx=warn   # RUST_LOG overrides
LOG_FORMAT=json               # text | json
LOG_DAILY_LEVEL=warn  LOG_DAILY_DAYS=14
```
```rust
// src/config/logging.rs (declare `mod logging;` in src/config/mod.rs)
#[config::section]
fn logging(env: &Env) -> Logging {
    Logging { channels: vec![LogChannel::stderr(), LogChannel::daily().level("warn").format(LogFormat::Json)], ..Logging::from_env(env) }
}
// custom sink (Monolog handler equivalent)
.with_logging(|logging, _| { logging.layer(sentry::integrations::tracing::layer().with_filter(LevelFilter::ERROR)); })
```
- **Gotchas:** no `Log` facade; `tracing` macros, structured fields not interpolation. Every line auto-tagged with `request{id, method, path, route}` span (or `command`/`job`/`scheduled_task`). `X-Request-Id` echoed/preserved. Only 5xx logged by error handler. Framework targets `laravel::request` (info locally, debug otherwise), `laravel::cache`, `sqlx::query`, etc.
- **NOT FOUND:** `Log::channel('x')` per-call channel selection, `Log::stack`, custom Monolog channels/drivers (slack, syslog, papertrail) — NOT FOUND in docs (only stderr/stdout/daily + tracing layers).

## Tracing (OpenTelemetry)  (docs: tracing.md)

```toml
laravel-rust = { version = "0.1", features = ["database-postgres", "opentelemetry"] }
```
```ini
OTEL_SERVICE_NAME=storefront
OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318
OTEL_TRACES_SAMPLER=parentbased_traceidratio
OTEL_TRACES_SAMPLER_ARG=0.1
```
```rust
#[tracing::instrument(skip_all, fields(user.id = user.id))]
pub async fn popular_posts(user: &User) -> laravel::Result<Vec<Post>> { .. }
use tracing::Instrument;
load_posts(&user).instrument(tracing::info_span!("popular_posts", user.id = user.id)).await?;
.with_logging(|logging, _| { logging.tracer_provider(provider); })   // opentelemetry_sdk = "0.33"
```
- **Gotchas:** `task::spawn` inherits span; `tokio::spawn` doesn't. W3C `traceparent` propagated to HTTP client, queued jobs, scheduler, `exec`/`shell` via `TRACEPARENT`. gRPC exporters panic (provider installed pre-Tokio). SQL literals replaced with `?`.
- **NOT FOUND:** n/a (no PHP core equivalent; closest is Nightwatch/Telescope).

## Pagination  (docs: pagination.md)

```php
DB::table('subscribers')->orderBy('email')->paginate(15); Post::where(..)->simplePaginate(15); ->cursorPaginate(15);
->withQueryString(); ->appends([...]); ->withPath('/admin/users'); ->onEachSide(1); ->through(fn..); paginate(15, ['*'], 'users'); new LengthAwarePaginator(...)
```
```rust
use laravel::pagination::{self, Paginator};
let s = db::table("subscribers").order_by("email").paginate::<Subscriber>(15).await?;  // Json<Paginator<Subscriber>>
let posts = Post::query().filter(Post::published.eq(true)).order_by(Post::created_at.desc()).paginate(15).await?;
db::table("subscribers").order_by("id").simple_paginate::<Subscriber>(15).await?;   // SimplePaginator
Post::query().order_by(Post::created_at.desc()).order_by(Post::id.desc()).cursor_paginate(15).await?;  // CursorPaginator
.paginate(15).await?.map(|post| PostSummary { id: post.id, title: post.title });   // through()
.with_query_string(); .appends(&filters); .appends([("view", "grid")]); .with_path("/admin/users"); .on_each_side(1);
User::query().order_by(User::name).paginate(15).page_name("users").await?;   // cursor_name for cursor
User::query().order_by(User::id).paginate(15).page(search.page).await?;      // explicit page (Option)
let page = pagination::current_page(); Paginator::new(subscribers, total as u64, 15, page);
p.items(); p.into_items(); p.per_page(); p.has_more_pages(); p.previous_page_url(); p.next_page_url();
p.current_page(); p.url(2); p.total(); p.last_page(); c.previous_cursor(); c.next_cursor(); c.on_first_page();
```
```html
{% for link in users.links %}{% if link.url %}<a href="{{ link.url }}">{{ link.label | safe }}</a>{% else %}<span>{{ link.label | safe }}</span>{% endif %}{% endfor %}
```
- **Gotchas:** always `order_by` (cursor needs unique non-null ordered columns, selected in `db::table`). JSON shape matches Laravel (`data`, `links`, `current_page`, ...). Inertia infinite scroll via `inertia::scroll_with`. Builder options (`page_name`, `page`) go BEFORE `.await`; URL options AFTER.
- **NOT FOUND:** `$paginator->links()` rendered Blade view / `paginator::useBootstrap()` (write a macro), `firstItem()/lastItem()/hasPages()/onLastPage()/count()` methods (grep: 0 hits; `from`/`to` exist only in JSON), `fragment()` — NOT FOUND in docs.


---

# Part: Data

## Eloquent models: definition, naming, keys, field types  (docs: models.md)
```php
class Post extends Model { protected $table = 'posts'; }
```
```rust
// src/models/post.rs
use laravel::model::{BelongsTo, model};
use laravel::time::Timestamp;
use crate::models::User;

#[model]
pub struct Post {
    pub id: i64,
    pub user_id: i64,
    pub title: String,
    pub body: Option<String>,      // nullable column
    #[default]                     // has a DB default, may be omitted in create!
    pub votes: i64,
    pub published_at: Option<Timestamp>,
    pub created_at: Timestamp,
    pub updated_at: Timestamp,
    #[belongs_to]
    pub user: BelongsTo<User>,     // relationship field, not a column
}
```
```php
protected $table = 'people'; protected $connection = 'directory'; protected $primaryKey = 'uuid'; getRouteKeyName() => 'slug'
```
```rust
#[model(table = "people", connection = "directory", route_key = "slug")]
pub struct Person {
    #[key] pub uuid: Uuid,               // non-`id` primary key
    pub slug: String,
    #[column("is_admin")] pub admin: bool, // field name != column name
}
```
```php
use HasUuids; / use HasUlids; / $incrementing = false; $keyType = 'string';
```
```rust
pub id: Uuid   // create generates UUIDv7;  Ulid -> ULID;  i64/i32 -> DB autoincrement;  String -> must be supplied
```
- **Casts → field types:** `i8..i64`, `u8..u64`, `usize`, `f32/f64`, `Decimal` (`laravel::numeric::Decimal`), `bool`, `String`, `Vec<u8>`, `Timestamp` (`laravel::time::Timestamp`), `civil::Date/Time/DateTime` (`laravel::time::civil`), `Uuid`/`Ulid` (`laravel::str`), `IpAddr`, `Json<T>`/`serde_json::Value`/`#[derive(db::Json)]`, `#[derive(db::Enum)]`, `Vector` (`laravel::db::Vector`), `Encrypted<T>` (`laravel::crypt::Encrypted`, = `encrypted` cast), `PasswordHash` (`laravel::hash::PasswordHash`, = `hashed` cast), `RememberToken` (`laravel::auth::RememberToken`). Wrap in `Option<T>` for nullable.
```php
protected $casts = ['plan' => Plan::class];   // backed enum cast
```
```rust
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, db::Enum)]
#[serde(rename_all = "snake_case")]
pub enum Plan { Free, Pro }        // stored as its serde name ("pro")
#[model] pub struct Customer { pub id: i64, pub email: String, pub plan: Plan }
```
```php
protected $casts = ['preferences' => AsArrayObject::class]; $user->update(['preferences->theme' => 'dark']);
```
```rust
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, db::Json)]
pub struct Preferences { pub theme: String, pub notifications: bool }
// field: pub preferences: Preferences
user.update_values(values! { "preferences->theme": "dark" }).await?;   // use laravel::db::values;
User::query().filter(col("preferences->theme").eq("dark")).get().await?; // use laravel::db::col;
```
```php
// custom cast over several columns (Money: amount + currency)
```
```rust
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, db::Embed)]
pub struct Money { pub amount: i64, pub currency: String }
#[model] pub struct Order { pub id: i64, #[embed] pub total: Money, #[embed(prefix = "refunded")] pub refunded: Money }
// columns total_amount/total_currency; query Order::total.amount.gt(1000), Order::total.eq(&price)
```
- **Files:** `src/models/<name>.rs`, one model per file; re-exported from `src/models/mod.rs` (`pub use post::{Post, PostFactory};`).
- **Gotchas:** `#[model]` auto-derives `Clone`, `Debug`, `Serialize` (don't derive them). Table name = snake plural of struct (`BlogPost`→`blog_posts`, `Category`→`categories`). Fields cannot be named `query`, `find`, `create`, `update`, `delete` (use `#[column("query")]`). No `$fillable`/`$guarded` (see Mass assignment). No accessor/mutator methods; derived values are plain `impl` methods or hooks. Columns are compile-time checked typed constants (`Post::votes`), comparing to the wrong type fails to compile.
- **Timestamps:** `created_at`/`updated_at` fields (`Timestamp` or `Option<Timestamp>`) are auto-managed by `create!`/`update!`/`increment`/`decrement`; explicit values are preserved; truncated to connection time precision. Raw `db::table` / `db::query!` writes never set them. Docs conflict on model `insert` (Timestamps section says bulk `insert` doesn't; "Inserting many rows" says `insert` still sets timestamps; factory `insert()` sets them) — verify before relying on it. `$timestamps = false` = just omit the fields.
- **Attribute defaults:** `$attributes = [...]` → put the default in the migration (`.default(..)`) and mark the field `#[default]`.
- **NOT FOUND:** `$fillable`/`$guarded` (replaced by fill structs); accessors/mutators (`Attribute::make`, `getXAttribute`) NOT FOUND in docs (grep accessor/mutator in src: 0 model hits); `$appends` NOT FOUND (only pagination `appends`); `$hidden`/`$visible` arrays (use `#[serde(skip)]`); `morphMap` NOT FOUND (use `#[model(morph = "..")]`); `$touches` NOT FOUND; dirty tracking `isDirty`/`getOriginal`/`wasChanged` NOT FOUND (only `Changes` in hooks/events); `firstOrNew`/`findOrNew`/`make`/`forceFill` NOT FOUND.

## Retrieving models  (docs: models.md)
```php
Post::all(); Post::find(1); Post::findOrFail($id); Post::findMany([1,2,3]);
```
```rust
let posts = Post::all().await?;
let post: Option<Post> = Post::find(1).await?;
let post = Post::find_or_fail(id).await?;   // ModelNotFound -> 404 automatically
let posts = Post::find_many([1, 2, 3]).await?;
```
```php
Post::where('votes','>',100)->whereNotNull('published_at')->orderByDesc('published_at')->limit(10)->get();
```
```rust
Post::query()
    .filter(Post::votes.gt(100) & Post::published_at.is_not_null())
    .order_by(Post::published_at.desc())
    .limit(10)
    .get().await?;
```
```php
Post::firstWhere('title','Hello'); Post::where(...)->first(); ->firstOrFail(); ->sole();
```
```rust
Post::first_where(Post::title.eq("Hello")).await?;
Post::query().filter(Post::votes.gt(100)).first().await?;
Post::query().filter(Post::slug.eq(slug)).first_or_fail().await?;
// sole(): source only: crates/database/src/model/query.rs (pub fn sole)
```
```php
Post::pluck('title'); Post::where('id',1)->value('title'); $users->modelKeys();
```
```rust
Post::query().order_by(Post::title).pluck(Post::title).await?;   // Vec<String>
Post::query().filter(Post::id.eq(1)).value(Post::title).await?;   // Option<String>
Post::query().filter(Post::user_id.is_in(users.keys())).get().await?;
```
```php
Post::count(); ->exists(); ->sum('votes'); ->avg(); ->max();
```
```rust
Post::query().filter(Post::published_at.is_not_null()).count().await?;
Post::query().filter(Post::published_at.is_null()).exists().await?;
let total: Option<i64> = Post::query().sum(Post::votes).await?;
let avg: Option<f64> = Post::query().avg(Post::votes).await?;
```
```php
Post::whereIn('user_id', Comment::select('user_id')->...)->get();
```
```rust
let commented = Comment::query().join("posts", Post::id.eq(Comment::post_id))
    .filter(Post::featured.eq(true)).select_column(Comment::user_id);
Post::query().filter(Post::user_id.is_in(commented)).get().await?;
let average = Post::query().select_column(Post::votes.avg());
Post::query().filter(Post::votes.gt(average)).get().await?;
```
```php
->paginate(15); ->simplePaginate(); ->cursorPaginate(); ->latest(); ->oldest(); ->orderByRaw('FIELD(...)')
```
```rust
Post::query().order_by(Post::published_at.desc()).paginate(15).await?;   // simple_paginate, cursor_paginate
Post::query().latest(Post::created_at).limit(10).get().await?;
Ticket::query().in_order_of(Ticket::priority, [Priority::Urgent, Priority::High]).get().await?;
```
```php
$a->is($b); $a->isNot($b);
```
```rust
comment.user.is(&post.user)   // compares key + connection; is_not also exists
```
- **Typed column methods:** `eq ne lt le gt ge`, `is_in`/`is_not_in`, `between`, `is_null`/`is_not_null` (Option only), `like`, `like_case_sensitive`, `starts_with`/`ends_with`/`contains` (String), `is_past`/`is_future`/`is_today`/`is_before_today`/`is_after_today` (Timestamp), `asc`/`desc`. Combine with `&`, `|`, `!`. Raw: `Post::votes.gt(100) & db::raw!("extract(dow from created_at) = 1")`.
- **Gotchas:** model queries always `select *`; no `select`/`add_select` on models (use `with_count`/relationship aggregates, or `db::table` + `db::FromRow`). `orWhere` → `|` inside a single `filter`; each `filter` call is parenthesized. Everything is `async`, end with `.await?`.

### Chunking / cursors
```php
Post::where('votes',0)->chunkById(100, fn($posts) => ...); ->lazyById(); ->cursor();
```
```rust
use laravel::stream::TryStreamExt;
let mut pages = Post::query().filter(Post::votes.eq(0)).chunk_by_id(100);
while let Some(posts) = pages.try_next().await? { for post in posts { post.delete().await?; } }
// lazy_by_id, chunk (uses order_by), chunk_by_id_desc, lazy_by_id_desc, cursor (cannot eager-load)
```

## Scopes (local / global)  (docs: models.md, model-relationships.md)
```php
public function scopePopular($q) { $q->where('votes','>',100); }  Post::popular()->get();
```
```rust
use laravel::db::Condition;
impl Post {
    pub fn popular() -> Condition { Post::votes.gt(100) }
    pub fn by(user: &User) -> Condition { Post::user_id.eq(user.id) }   // parameterized scope
}
Post::query().filter(Post::popular() & Post::by(&user)).get().await?;
```
```php
// scope that orders/limits
```
```rust
use laravel::db::Builder;
impl Post { pub fn trending(query: Builder<Post>) -> Builder<Post> { query.filter(Post::votes.gt(10)).order_by(Post::votes.desc()).limit(10) } }
Post::query().scope(Post::trending).get().await?;
```
- **Gotchas:** scope names must not collide with field names (`is_published`, not `published_at`). Scopes are plain associated fns — no magic `scopeX` prefix.
- **NOT FOUND:** global scopes (`addGlobalScope`, `withoutGlobalScope`) NOT FOUND in docs or src (grep global_scope: 0). Closest: filtered relationships (`#[has_many(filter = ..)]`) and `Searchable::indexed`.

## Soft deletes  (docs: schema.md)
```php
use SoftDeletes; $table->softDeletes(); Post::withTrashed(); $post->restore(); $post->forceDelete();
```
```rust
table.soft_deletes();        // nullable deleted_at column only (schema.md)
table.drop_soft_deletes();
```
- **NOT FOUND:** model-level soft deletes (`SoftDeletes` trait, `withTrashed`, `onlyTrashed`, `restore`, `forceDelete`, `trashed()`, `assertSoftDeleted`) NOT FOUND in docs; src has only `Blueprint::soft_deletes` (crates/database/src/db/schema/blueprint.rs). Port: add `deleted_at: Option<Timestamp>` field + a `Condition` scope + `update!(post { deleted_at: laravel::now() })`.

## Mass assignment, create!/update! macros, builders  (docs: models.md)
```php
Post::create(['title' => 'My first post', 'user_id' => $user->id]);
```
```rust
use laravel::model::create;
let post = create!(Post { title: "My first post", user: &user }).await?;   // user: sets user_id
```
```php
protected $fillable = ['title','body']; Post::create($request->validated());
```
```rust
#[laravel::input(fills = Post)]
#[validate(authenticated)]
pub struct NewPost {
    #[validate(required, max_length(255))] pub title: String,
    #[validate(required)] pub body: String,
    #[fill(skip)] #[serde(default)] pub tag_ids: Vec<i64>,   // not written to model
    // #[fill(column = "nickname")] maps to another column
}
pub async fn store(Authenticated(user): Authenticated<User>, Valid(input): Valid<NewPost>) -> laravel::Result<Redirect> {
    let post = create!(Post { user: &user, ..&input }).await?;   // ..input moves, ..&input borrows
    post.tags().attach(&input.tag_ids).await?;
    Ok(redirect!(posts::show, &post))
}
```
```php
$post->update(['published_at' => now(), ...$validated]); $post->fill($data)->save();
```
```rust
use laravel::model::update;
update!(post { published_at: laravel::now(), ..input }).await?;   // only changed cols + updated_at; no-op if nothing changed
update!(post { user: &other }).await?;   // reassign belongs_to (associate)
update!(post { body: None }).await?;     // clear nullable
```
```php
// PATCH: only update sent fields
```
```rust
use laravel::validation::Sometimes;
#[laravel::input(fills = User)] #[validate(authenticated)]
pub struct EditProfile { pub name: Sometimes<String>, pub bio: Sometimes<Option<String>> }
update!(user { ..input }).await?;   // Missing skipped; Present(None) clears
```
```php
$post = new Post; if ($cond) $post->published_at = now(); $post->save();
```
```rust
let mut create = Post::create().user(&user).fill(input);
if user.email_verified_at.is_some() { create = create.published_at(laravel::now()); }
let post = create.await?;

let mut update = post.update().fill(&input);
if input.draft { update = update.published_at(None::<Timestamp>); }   // annotate None
update.await?;
```
```php
$post->increment('views'); $post->decrement('votes');
```
```rust
update!(post { views += 1 }).await?;      // atomic `views = views + 1`
post.increment(Post::views, 1).await?; post.decrement(Post::votes, 1).await?;
```
```php
User::firstOrCreate(['email'=>$e], [...]); User::updateOrCreate([...], [...]); $user->wasRecentlyCreated
```
```rust
let user = User::first_or_create(User::email.eq(email), create!(User { name, password, .. })).await?;
let user = User::update_or_create(User::email.eq("taylor@laravel.com"), create!(User { name: "Taylor Otwell", password: "secret", .. })).await?;
use laravel::model::FoundOrCreated;
let user = User::first_or_create(cond, create!(User { name, password, .. })).found_or_created().await?;
if let FoundOrCreated::Created(user) = &user { /* ... */ }
let user = user.into_model();
```
```php
User::insert([[...],[...]]); User::upsert($rows, ['email'], ['name']);
```
```rust
use laravel::model::row;
User::insert(row!([User { email: "a@x", name: "A", password: "secret" }, User { .. }])).await?;
User::insert(items.into_iter().map(|i| row!(User { email: i.email, name: i.name, password: i.password }))).await?;
User::upsert(rows, [User::email], [User::name]).await?;
User::upsert(users, [User::email], (User::name, User::email_verified_at)).await?;   // tuple for mixed types
```
```php
$billing = $shipping->replicate()->fill(['kind'=>'billing']); $billing->save();
```
```rust
let billing = create!(Address { kind: "billing", ..shipping.replicate() }).await?;
create!(Flight { ..flight.replicate().except((Flight::last_flown_at, Flight::last_pilot_id)) }).await?;
```
```php
Post::where('published_at', null)->update([...]); $user->posts()->whereNull(..)->update([...]);
```
```rust
update!(user.posts().filter(Post::published_at.is_null()) { published_at: laravel::now() }).await?;   // returns rows affected
Post::query().filter(Post::published_at.is_null()).update().published_at(laravel::now()).await?;
Post::query().filter(!Post::published_at.is_null()).increment(Post::views, 1).await?;
Post::query().filter(Post::votes.gt(100)).update_values(values! { "options->theme": "dark", score: col("votes") * 2 }).await?;
```
```php
$post->fresh(); $post->refresh(); $post->delete(); Post::destroy([1,2,3]); Post::where(...)->delete();
```
```rust
let latest: Option<Post> = post.fresh().await?;
post.refresh().await?;                 // reloads loaded relationships too
post.delete().await?;                  // consumes the model
let n = Post::destroy([1, 2, 3]).await?;   // loads each, runs hooks/events
Post::query().filter(Post::votes.eq(0)).delete().await?;
Post::query().oldest(Post::created_at).limit(1000).delete().await?;
```
- **Gotchas:** missing required (non-null, non-default, non-key, non-timestamp) columns in `create!` is a **compile error** (`can't create a \`Post\` without \`user\` (or \`user_id\`) and \`title\``); end with `..` to defer the check to runtime. Wrap struct literals for `db::Json`/`db::Embed` fields in parentheses in `create!` (`refunded: (Money { .. })`) or they parse as nested related models. `create!` accepts `&str` for `String`, `T` for `Option<T>`, `laravel::now()` for `Timestamp`, plaintext for `PasswordHash` (auto-hashed). `create!([..])` and nested creates run in one transaction. `update!` takes `mut post`. `post.tags().delete()` deletes Tag rows (use `detach`). No `save()` — there is no unsaved model state.
- **NOT FOUND:** `save()`/`push()`/`saveQuietly()`, `forceFill`, `$model->isDirty()` NOT FOUND in docs.

## Model hooks, events, observers  (docs: models.md)
```php
protected static function booted() { static::creating(fn($a) => $a->slug = Str::slug($a->title)); }
```
```rust
use laravel::model::{Changes, Draft, Hooks, model};
#[model(hooks)]
pub struct Article { pub id: i64, pub title: String, pub slug: String, pub locked: bool }
impl Hooks for Article {
    async fn creating(article: &mut Draft<Self>) -> laravel::Result<()> {
        if let Some(slug) = article.get(Article::title).map(|t| t.slug()) { article.set(Article::slug, slug); }
        Ok(())
    }
    async fn updating(&mut self, changes: &Changes<Self>) -> laravel::Result<()> {
        if changes.has(Article::title) { laravel::abort_if(self.locked, 409)?; self.slug = self.title.slug(); }
        Ok(())
    }
    async fn deleting(&self) -> laravel::Result<()> { laravel::abort_if(self.locked, 409) }
}
```
```php
class UserObserver { public function created(User $u) {...} }   // or Event::listen(...)
```
```rust
// src/listeners/send_welcome_email.rs
use laravel::event::{Event, listener};
use laravel::model::{Created, Updated};
#[listener]
async fn send_welcome_email(event: Event<Created<User>>) -> laravel::Result<()> { let user = &event.model; Ok(()) }
#[listener]
async fn verify_new_email(event: Event<Updated<User>>) -> laravel::Result<()> {
    if event.changes.has(User::email) { let previous: &str = event.changes.old(User::email); }
    Ok(())
}
// #[listener(queued)], #[listener(at_dispatch)]; changes.new(col), changes.columns()
```
```php
Post::withoutEvents(fn() => ...); $post->saveQuietly(); $post->deleteQuietly();
```
```rust
create!(Post { title: "Hello", user: &user }).quietly().await?;
update!(post { views += 1 }).quietly().await?;
post.delete_quietly().await?;
model::without_events(async { /* ... */ Ok::<_, laravel::Error>(()) }).await?;   // hooks still run
```
- **Gotchas:** only 3 hooks (`creating`, `updating`, `deleting`) and 3 events (`Created<M>`, `Updated<M>`, `Deleted<M>`). Hooks/events do NOT run for `insert`, `upsert`, `update_values`, or query-level `update!`/`update`/`delete`. Inside a transaction, listeners run after commit (skipped on rollback) unless `#[listener(at_dispatch)]`. Queued listeners can't subscribe to `Deleted`; queued `changes` has names only.
- **NOT FOUND:** observer classes (`#[ObservedBy]`, `Model::observe`) NOT FOUND (src "observer" hits are unrelated); `saving`/`saved`/`retrieved`/`restoring`/`replicating` events NOT FOUND.

## Serialization  (docs: models.md, model-relationships.md)
```php
protected $hidden = ['password']; return $post; // toArray/toJson
```
```rust
#[model]
pub struct User { pub id: i64, #[serde(skip)] pub password: PasswordHash, #[serde(skip)] pub remember_token: Option<RememberToken> }
// return Json(post), props! { post }, data! { post }
```
```php
$user->makeHidden(...)->toArray(); $user->withoutRelations(); JsonResource
```
```rust
Ok(Json(user.without_relations()))
#[derive(Serialize)] pub struct PublicProfile { pub id: i64, pub name: String }
impl From<User> for PublicProfile { fn from(u: User) -> Self { Self { id: u.id, name: u.name } } }
```
- **Gotchas:** `PasswordHash`, `RememberToken`, `Encrypted<T>` don't implement `Serialize`; `#[model]` rejects them unless `#[serde(skip)]`. Unloaded relationships are omitted; aggregates serialize as `posts_count`, `posts_sum_votes`, `posts_max_published_at`; join rows under `"join"`; `MorphKey` as `{type, id}`; `#[serde(rename_all = "camelCase")]` also renames relations/aggregates. Derive `Deserialize` only when needed (e.g. cache).
- **NOT FOUND:** `$appends`, `$visible`, `makeVisible`, API Resources (`JsonResource`) NOT FOUND in these docs.

## Route model binding  (docs: models.md)
```php
Route::get('/posts/{post}', ...); Route::get('/blog/{post:slug}', ...); ->scopeBindings();
```
```rust
// src/routes/web.rs
route.get("/posts/{post}", posts::show);
route.get("/blog/{post:slug}", blog::show);
route.get("/users/{user}/posts/{post}", posts::show).scope_bindings();
route.scope_bindings().group(|route| { /* ... */ });
route.get("/users/{user}/blog/{post:slug}", blog::show).without_scoped_bindings();
pub async fn show(post: Post) -> Page { inertia::render("Posts/Show", props! { post }) }
// second param of same type: request.model::<User>("friend").await?
redirect!(posts::show, &post); route!(blog::show, &post)?;
```

## Relationships: declaring  (docs: model-relationships.md)
```php
public function posts() { return $this->hasMany(Post::class); }  hasOne(Profile::class)
```
```rust
use laravel::model::{HasMany, HasOne, model};
#[has_many] pub posts: HasMany<Post>,
#[has_one]  pub profile: HasOne<Option<Profile>>,        // Option when it may not exist
#[has_many(foreign_key = "author_email", local_key = "email")] pub authored_posts: HasMany<Post>,
```
```php
public function user() { return $this->belongsTo(User::class); }
```
```rust
#[belongs_to] pub user: BelongsTo<User>,                  // reads user_id
#[belongs_to] pub editor: BelongsTo<Option<User>>,        // nullable FK
#[belongs_to(foreign_key = "author_email", owner_key = "email")] pub author: BelongsTo<User>,
```
```php
return $this->belongsToMany(Role::class, 'role_user', 'member_id', 'role_id')->withPivot('level')->withTimestamps();
```
```rust
#[belongs_to_many] pub tags: BelongsToMany<Tag>,          // table post_tag (alphabetical), post_id/tag_id
#[belongs_to_many(table = "role_user", foreign_join_key = "member_id", related_join_key = "role_id")]
pub roles: BelongsToMany<Role>,
// typed pivot (withPivot/using):
use laravel::model::join_row;
#[join_row(table = "role_user")]
pub struct Membership { pub level: String, pub expires_at: Option<Timestamp>, pub created_at: Timestamp, pub updated_at: Timestamp }
#[belongs_to_many] pub roles: BelongsToMany<Role, Membership>,   // on both sides
// role.join.expires_at  (items are model::Joined<Role, Membership>, deref to Role)
```
```php
public function latestOrder() { return $this->hasOne(Order::class)->latestOfMany(); } ->ofMany('price','max')
```
```rust
#[has_one(latest_of_many)] pub latest_order: HasOne<Option<Order>>,
#[has_one(latest_of_many = Order::placed_at)] pub latest_order: HasOne<Option<Order>>,
#[has_one(of_many(Order::price, max))] pub largest_order: HasOne<Option<Order>>,   // oldest_of_many, min
```
```php
hasManyThrough(Deployment::class, Environment::class); hasOneThrough(Owner::class, Car::class)
```
```rust
#[has_many_through(Project::environments, Environment::deployments)] pub deployments: HasManyThrough<Deployment>,
#[has_one_through(Mechanic::car, Car::owner)] pub car_owner: HasOneThrough<Option<Owner>>,
#[has_one_through(Project::environments, Environment::deployments, latest_of_many)] pub latest_deployment: HasOneThrough<Option<Deployment>>,
```
```php
public function publishedPosts() { return $this->hasMany(Post::class)->whereNotNull('published_at'); }
```
```rust
#[has_many(filter = !Post::published_at.is_null())] pub published_posts: HasMany<Post>,
#[belongs_to_many(filter = Membership::level.eq("admin"))] pub admin_roles: BelongsToMany<Role, Membership>,
```
- **Gotchas:** relationships are struct fields with an attribute + wrapper type, never methods. **No lazy loading**: reading an unloaded relation panics (`Post::comments isn't loaded; add \`.with(Post::comments)\``); use `is_loaded()` / `try_loaded()`. Through relationships take references to two existing relationships, no key args, and are read-only. Filtered relationships auto-populate `eq` filters on create/attach.

## Polymorphic relationships  (docs: model-relationships.md)
```php
public function commentable() { return $this->morphTo(); }  $table->morphs('commentable');
```
```rust
use laravel::model::{MorphTo, MorphType, model, morph};
#[morph] pub enum Commentable { Post(Post), Video(Video) }     // closed set of parents (replaces morphMap)
#[model]
pub struct Comment {
    pub id: i64, pub body: String,
    pub commentable_type: MorphType<Commentable>, pub commentable_id: i64,
    #[morph_to] pub commentable: MorphTo<Commentable>,      // MorphTo<Option<..>> if orphanable
}
#[model(morph = "clip")] pub struct Video { /* ... */ }      // custom stored type name
```
```php
public function comments() { return $this->morphMany(Comment::class, 'commentable'); } morphOne(Image::class,'imageable')
```
```rust
#[morph_many(Comment::commentable)] pub comments: MorphMany<Comment>,
#[morph_one(Image::imageable)] pub image: MorphOne<Option<Image>>,
#[morph_many(Comment::commentable, local_key = "uuid")] pub comments: MorphMany<Comment>,
#[morph_one(Image::imageable, latest_of_many)] pub latest_image: MorphOne<Option<Image>>,
```
```php
morphToMany(Tag::class,'taggable'); morphedByMany(Post::class,'taggable')
```
```rust
use laravel::model::{MorphKey, MorphToMany, MorphedByMany, join_row};
#[join_row(table = "taggables")]
pub struct Tagging { pub taggable: MorphKey<Taggable>, pub created_at: Timestamp, pub updated_at: Timestamp }
// Post: #[morph_to_many(Tagging::taggable)] pub tags: MorphToMany<Tag, Tagging>,
// Tag:  #[morphed_by_many(Tagging::taggable)] pub posts: MorphedByMany<Post>,
// tag.join.taggable.morph() / .key()
```
```php
$comments->load(['commentable' => fn(MorphTo $m) => $m->morphWith([Post::class => ['user']])]); whereHasMorph(...)
```
```rust
match &*comment.commentable { Commentable::Post(p) => .., Commentable::Video(v) => .. }
Comment::query().with(Comment::commentable.morph_with(Post::user).morph_with((Video::channel, Video::tags))).get().await?;
Comment::query().with(Comment::commentable.query::<Post>(|posts| posts.with(Post::user))).get().await?;
Comment::query().has_where(Comment::commentable.of::<Post>(), Post::title.contains("Rust")).get().await?;
Comment::query().filter(Comment::commentable.is(&post)).get().await?;
Comment::query().filter(Comment::commentable_type.eq(MorphType::of::<Video>())).get().await?;
comment.commentable().first().await?;            // Option<Commentable>
Imageable::find(input.imageable_type, input.imageable_id).await?.or_abort(404)?;
create!(Comment { body: "Great video!", commentable: &video }).await?;
```
- **Gotchas:** all morph parents must share key type; `with_count(Comment::commentable)` fails to compile (use `has`). `MorphType<E>` validates input names automatically.

## Eager loading, counts, existence filters  (docs: model-relationships.md)
```php
Post::with(['user','comments'])->get(); User::with('posts.comments')->get();
```
```rust
Post::query().with(Post::user).get().await?;
Post::query().with((Post::user, Post::comments)).get().await?;
User::query().with(User::posts.with((Post::comments, Post::tags))).get().await?;
```
```php
User::with(['posts' => fn($q) => $q->whereNotNull('published_at')->latest()->limit(3)])
```
```rust
User::query().with(User::posts.query(|posts| posts.filter(!Post::published_at.is_null()).order_by(Post::published_at.desc()).limit(3))).get().await?;
// limit/offset apply per parent
```
```php
$user->load('posts'); $users->load([...]); ->loadMissing(); ->loadCount('posts'); ->loadSum('posts','votes')
```
```rust
user.load(User::posts.with(Post::comments)).await?;
users.load((User::posts, User::profile)).await?;      // Vec<User>
posts.load_missing(Post::user).await?;
user.load_count(User::posts).await?; user.load_sum(User::posts, Post::votes).await?;  // load_exists/max/min/avg
```
```php
Post::withCount('comments')->get(); $post->comments_count; withSum('posts','votes'); withExists('posts')
```
```rust
let posts = Post::query().with_count(Post::comments).get().await?;   post.comments.count()
Post::query().with_count(Post::comments.query(|c| c.filter(Comment::approved.eq(true))));
User::query().with_sum(User::posts, Post::votes).with_max(User::posts, Post::published_at);
let votes: i64 = user.posts.sum(Post::votes);   let latest: Option<Timestamp> = user.posts.max(Post::published_at);
User::query().with_exists((User::posts, User::profile));   user.posts.exists()
```
```php
User::has('posts')->get(); whereHas('posts', fn($q)=>$q->where('votes','>',10)); doesntHave; whereDoesntHave; has('posts','>=',3)
```
```rust
User::query().has(User::posts).get().await?;
User::query().has_where(User::posts, Post::votes.gt(10)).get().await?;
User::query().doesnt_have(User::posts); User::query().doesnt_have_where(User::posts, Post::votes.gt(10));
User::query().filter(User::posts.exists() | User::email.ends_with("@laravel.com"));   // orWhereHas
User::query().filter(User::posts.exists_where(Post::votes.gt(10)) | ..);
User::query().filter(User::posts.count().ge(3));
User::query().filter(User::posts.count_where(Post::votes.gt(10)).ge(3));
User::query().order_by(User::posts.count().desc()).limit(10);
```
- **Gotchas:** `with` takes a tuple for multiple relations (no strings). `with_count` doesn't mark relation loaded. Reading an unrequested aggregate panics with the exact `.with_max(..)` to add.

## Related writes: create via relation, attach/detach/sync  (docs: model-relationships.md)
```php
$post->comments()->create([...]); $post->comments()->createMany([...]); $user->posts()->count();
```
```rust
create!(post.comments() { body: "First!", user: &user }).await?;
create!([post.comments() { body: "One", user: &user }, post.comments() { body: "Two", user: &user }]).await?;
post.comments().create().body("Nice post!").user(&user).await?;
post.tags().create_many([Tag::create().name("Rust"), Tag::create().name("Laravel")]).await?;
user.posts().filter(Post::published_at.is_null()).order_by(Post::created_at.desc()).get().await?;
user.posts().count().await?;
post.tags().query().order_by(Tag::name).get().await?;   // ManyToMany needs .query() to chain
```
```php
$post->user()->associate($user); $post->save();
```
```rust
update!(post { user: &user }).await?;   // also hydrates post.user
```
```php
$post->tags()->attach([1,2]); ->detach(); ->sync($ids); ->toggle(); ->updateExistingPivot($id, [...]); attach($id, ['pinned'=>true])
```
```rust
post.tags().attach(&rust).await?; post.tags().attach([&rust, &release]).await?; post.tags().attach([1, 2]).await?;
post.tags().detach([1, 2]).await?;                     // returns removed count
let changes = post.tags().sync(&input.tag_ids).await?; // model::SyncChanges { attached, detached, updated }
post.tags().toggle([&rust, &release]).await?;
post.tags().attach((&rust, db::values! { pinned: true })).await?;
post.tags().update_join_row(&rust, db::values! { pinned: true }).await?;
user.roles().attach((&role, joined!(Membership { level, expires_at: laravel::now().plus(30.days()) }))).await?;   // use laravel::model::joined;
user.roles().sync([(1, joined!(Membership { level: "owner", expires_at: None }))]).await?;
Membership::values().fill(input).expires_at(..)     // dynamic join-row builder
user.roles().joined().query(|r| r.order_by(Membership::created_at.desc())).paginate(15).await?;   // wherePivot/orderByPivot
```
- **NOT FOUND:** `dissociate`, `saveMany`, `touches`/`$touches`, `syncWithoutDetaching` NOT FOUND in docs (grep dissociate/save_many: 0).

## Database: connections, raw queries, transactions  (docs: database.md)
```php
DB_CONNECTION=pgsql  config/database.php
```
```ini
DB_CONNECTION=postgres
DATABASE_URL=postgres://postgres@127.0.0.1/laravel   # postgres:// mysql:// mariadb:// sqlite:
DB_MAX_CONNECTIONS=20  DB_TIME_PRECISION=0  DB_READ_HOSTS=replica-1.internal,replica-2.internal:5433  DB_WRITE_URL=...  DB_STICKY=true
```
```rust
// src/config/database.rs
use laravel::config::database::{ConnectionConfig, Database};
use laravel::config::{self, Env};
#[config::section]
fn database(env: &Env) -> Database {
    let mut database = Database::from_env(env);
    database.add_connection("reporting", ConnectionConfig::new(env.get("REPORTING_DATABASE_URL").unwrap_or_default()).max_connections(20));
    database
}
// ConnectionConfig::postgres(PgConnectOptions::new()...).initialize("SET search_path TO app, public")
// .read(Endpoint::hosts([...])).sticky(true), .acquire_timeout(5.seconds()), .time_precision(0)
```
```toml
laravel-rust = { version = "0.1", features = ["database-postgres", "database-sqlite"] }   # database-mysql
```
```php
DB::select('select * from users where id = ?', [$id]); DB::insert(...); DB::update(...); DB::statement('drop table users'); DB::unprepared(...)
```
```rust
use laravel::db;
let user = db::query!("SELECT id, name FROM users WHERE id = {id}").select_one().await?.or_abort(404)?;
let name: String = user.try_get("name")?;
db::query!("SELECT id, name FROM users WHERE active = {active}").select().await?;
db::query!("SELECT COUNT(*) FROM users").scalar::<i64>().await?.unwrap_or(0);
db::query!("INSERT INTO users (name, email) VALUES ({name}, {email})").insert().await?;
db::query!("UPDATE users SET votes = 100 WHERE name = {name}").update().await?;
db::query!("DELETE FROM users WHERE votes < 10").delete().await?;
db::query!("DROP TABLE users").statement().await?;
db::query!("...; ...;").unprepared().await?;
db::query!("SELECT * FROM users WHERE role IN ({...roles})").select().await?;   // spread list
db::query!("INSERT INTO users (name, email) VALUES {...users(name, email)}").insert().await?;
db::query!("INSERT ... RETURNING id").insert_returning_id().await?;   // insert_returning_as, update_returning_all_as, ...
db::query!("CALL account_summary({account_id})").select_result_sets().await?;
db::query!("SELECT email FROM subscribers").each(async |row| { Ok(()) }).await?;   // cursor(), cursor_as::<T>()
```
```rust
#[derive(Debug, db::FromRow)]
struct Subscriber { id: i64, #[db(rename = "email_address")] email: String, #[db(json)] roles: Vec<String> }
db::query!("SELECT ...").select_as::<Subscriber>().await?;   // select_one_as
#[derive(Debug, db::Newtype)] struct Email(String);
impl Decode for UserTimeZone { fn decode(row: &AnyRow, index: usize) -> laravel::Result<Self> { .. } }
```
```php
DB::transaction(fn() => ...); DB::transaction(fn()=>..., 3); DB::afterCommit(...); DB::beginTransaction(); DB::commit(); DB::rollBack();
```
```rust
db::transaction(async |tx| { db::query!(tx, "UPDATE accounts ...").update().await?; Ok(()) }).await?;
db::transaction_with_attempts(3, async |tx| { .. }).await?;    // closure must be Clone
db::after_commit(async move || { Ok(()) }).await
let mut transaction = db::begin().await?; let mut sp = transaction.begin().await?; sp.rollback().await?; transaction.commit().await?;
db::connection("reporting")?.transaction(async |tx| { .. })
db::default_connection()?.outside_transaction()   // survives rollback
```
```php
DB::connection('reporting')->select(...); DB::listen(fn($q) => ...);
```
```rust
let reporting = db::connection("reporting")?;
db::query!(reporting, "SELECT region, SUM(total) FROM sales WHERE month = {month} GROUP BY region").select().await?;
match connection.driver() { Driver::Postgres => .., Driver::MySql | Driver::MariaDb => .., Driver::Sqlite => .. }
db::using_connection("tenant_42", async { .. }).await?;     // scoped default (multi-tenant)
database.add_connection(shard, ConnectionConfig::new(url)); database.remove_connection(shard); database.connect(..)  // Inject<DatabaseManager>
.use_write_connection()   // force writer; connection.use_write_connection_when_reading(true)
db::listen(|query| { query.elapsed; query.sql; query.connection; query.location; query.bindings });   // in .booted(..)
web.append(PreventStaleDatabaseReads::default());   // laravel::http::middleware
db::is_unique_violation(&error) / is_foreign_key_violation / is_check_violation / is_lost_connection
db::default_connection_for::<Postgres>()?.query("... $1").bind(..).select().await?; connection.acquire().await?   // native SQLx
```
- **Files:** `src/config/database.rs`, `.env`, `Cargo.toml` features, `src/app.rs` (`booted`, middleware).
- **Gotchas:** `{var}` captures accept only names/fields (compute method calls into a variable first); empty `{...list}` errors. Raw SQL is not checked at compile time. Errors are `laravel::Error` (`?` → 500). Inside `db::transaction`, every query on that connection joins it (task-local), even without `tx`; `task::spawn` queries fail inside a transaction. Pools open lazily. Default pool 10, 30s acquire. Drop of an uncommitted `begin()` transaction rolls back.

## Query builder  (docs: queries.md)
```php
DB::table('users')->where('active',true)->where('votes','>',100)->orderByDesc('created_at')->limit(10)->get();
```
```rust
use laravel::db::{self, col};
let users: Vec<User> = db::table("users")
    .filter(col("active").eq(true) & col("votes").gt(100))
    .order_by(col("created_at").desc()).limit(10).get().await?;   // User: db::FromRow
```
```php
->find(42); ->value('email'); ->pluck('title'); ->sole(); ->exists(); ->first()
```
```rust
let user: Option<User> = db::table("users").find(42).await?;
let email: Option<String> = db::table("users").filter(col("name").eq("Taylor")).value("email").await?;
let titles: Vec<String> = db::table("posts").pluck("title").await?;
db::table("users").find(id).await?.or_abort(404)?;
db::table("roles").select(["name", "title"]).get::<(String, String)>().await?;   // tuples
```
```php
->select('id','name as author')->addSelect('email')->distinct(); ->selectRaw('sum(total) as t')
```
```rust
db::table("users").select(["id", "users.name as author"]).add_select(["email"]).distinct();
db::table("orders").select(("user_id", col("total").sum().alias("lifetime_total"))).group_by(["user_id"]);
```
```php
whereColumn('updated_at','>','created_at'); whereIn; whereNotIn; whereBetween; whereNull; orWhere; whereNot; whereRaw
```
```rust
col("updated_at").gt(col("created_at"))
col("id").is_in(&ids); col("status").is_not_in(["draft", "archived"]);
col("votes").between(1, 100); col("email_verified_at").is_not_null();
col("status").eq("featured") | (col("votes").ge(50) & col("created_at").gt(since))
col("team_id").is_distinct_from(team_id)
db::raw!("email ~* {pattern}")
.filter(search.role.as_deref().map(|r| col("role").eq(r)))   // None is skipped
db::any(terms) / db::all(terms)
```
```php
->when($cond, fn($q) => ...); whereIn('user_id', $sub); whereExists(...); whereJsonContains; whereDate; whereYear; whereFullText
```
```rust
.when(only_verified, |q| q.filter(..)).when_some(per_page, |q, n| q.limit(n))
col("user_id").is_in(db::table("follows").select(["followed_id"]).filter(..))
db::expr(plan).eq("Pro");  posts.alias("posts_count");  .order_by(last_login.desc())
db::exists(db::table("orders").filter(col("orders.user_id").eq(col("users.id"))))
col("options->language").eq("en"); col("options->languages").json_contains("en"); col("options->theme").json_has_key(); json_length()
col("created_at").date().eq(halloween); .year().eq(2026); col("due_at").is_past(); is_today()
db::search(["title", "body"], "query builder").websearch().language("english")   // .boolean(), .expanded(), .relevance(), .phrase()
.similar_to("embedding", &embedding, 0.4); col("embedding").cosine_distance(&embedding); db::vector(&embedding)
```
```php
->latest(); ->inRandomOrder(); ->reorder(); ->groupBy()->having(); ->forPage(3,15); ->skip()->take()
```
```rust
.latest("created_at"); .order_by(db::random()); .unordered(); .in_order_of("status", ["escalated", "open"])
.group_by([col("created_at").date()]).having(col("*").count().gt(100))
.for_page(3, 15); .limit(n).offset(n); .paginate(..)
```
```php
join; leftJoin; rightJoin; crossJoin; joinSub; union; unionAll
```
```rust
db::table("orders as o").join("users as u", col("u.id").eq(col("o.user_id"))).left_join("refunds as r", ..)
db::table("sizes").cross_join("colors");
.join(db::sub(latest, "latest"), col("latest.user_id").eq(col("users.id")))
db::union([q1, q2]).order_by("id"); db::union_all([largest, smallest]);
```
```php
DB::table('users')->insert([...]); insertGetId; insertOrIgnore; insertUsing; upsert; update; increment; updateOrInsert; delete; truncate
```
```rust
use laravel::db::values;
db::table("users").insert(values! { name: "Taylor", email: "taylor@example.com", votes: 0 }).await?;
db::table("users").insert([values! { .. }, values! { .. }]).await?;
db::table("users").insert_get_id(values! { name: "Taylor" }, "id").await?;
db::table("users").insert_or_ignore([..]).await?;
db::table("archived_users").insert_using(["user_id", "email"], inactive).await?;
db::table("flights").upsert([values! {..}], ["departure", "destination"], ["price"]).await?;
db::table("page_views").upsert(values! { path: "/", views: 1 }, ["path"], values! { views: col("page_views.views") + db::excluded("views") }).await?;
db::table("users").filter(col("id").eq(1)).update(values! { votes: col("votes") + 1, name: "Taylor" }).await?;
db::table("users").filter(col("id").eq(1)).increment("votes", 5).await?;   // decrement
db::table("users").update_or_insert(values! { email: ".." }, values! { name: "Taylor", votes: 2 }).await?;
db::table("users").filter(col("votes").lt(10)).delete().await?; db::table("sessions").truncate().await?;
```
```php
->lockForUpdate(); ->sharedLock(); ->skipLocked(); DB::connection('reporting')->table(..); ->toSql(); ->dd()
```
```rust
db::table("accounts").filter(col("id").eq(id)).lock_for_update().value("balance").await?   // inside db::transaction
.shared_lock(); .skip_locked(); .no_wait();
db::table("events").connection("reporting").filter(..).count().await?;
let sql = db::table("users").filter(col("votes").gt(100)).to_sql()?; sql.text();
db::raw!(AssertSqlSafe(format!("{function}(created_at)")))   // use laravel::db::sqlx::AssertSqlSafe;
fn published(query: db::Builder) -> db::Builder { query.filter(..) }   // reusable clause fns
```
- **Gotchas:** queries are values (clone/store); nothing runs until `.await`. `count` → `u64`; `avg` → `Option<f64>`; `sum/min/max` → `Option<T>`. `like` = `ilike` on Postgres. Table-level update/delete can't use joins/order/limit (model queries can). Raw `.desc()` instead of `DESC` in string. Parameter limits 65,535 (PG/MySQL) / 32,766 (SQLite) — chunk inserts.
- **NOT FOUND:** `dd()`/`dump()`/`toRawSql()` on builder NOT FOUND (only `to_sql`); `whereLike`-style named helpers beyond `like`; `chunkMap`/`eachById` NOT FOUND.

## Migrations & schema builder  (docs: migrations.md, schema.md)
```php
Schema::create('posts', function (Blueprint $table) { $table->id(); $table->foreignId('user_id')->constrained()->cascadeOnDelete(); ... });
```
```rust
// database/migrations/2026_10_27_143000_create_posts_table.rs
use laravel::db::AnyTransaction;
pub async fn migrate(tx: &mut AnyTransaction<'_>) -> laravel::Result<()> {
    tx.schema()
        .create("posts", |table| {
            table.id();
            table.foreign_id("user_id").constrained().cascade_on_delete();
            table.string("title");
            table.string("slug").unique();
            table.text("body").nullable();
            table.timestamp("published_at").nullable();
            table.timestamps();
            table.index(["user_id", "published_at"]);
        })
        .await
}
```
```php
public function down() { Schema::dropIfExists('posts'); }
```
```rust
// No down(). Forward-only: write a new migration
tx.schema().alter("posts", |table| { table.drop_column("published_at"); }).await
```
```php
Schema::table('users', fn($t) => $t->integer('votes')->default(0)); renameColumn; dropColumn; ->change(); Schema::rename; Schema::drop; dropIfExists
```
```rust
tx.schema().alter("users", |table| {
    table.integer("votes").default(0);
    table.rename_column("bio", "about");
    table.drop_column(["legacy_flags", "legacy_notes"]);
    table.string("name").length(100).nullable().change();   // must restate all modifiers
}).await?;
table.date("birthday").change().using(db::raw!("birthday::date"));
tx.schema().rename("posts", "articles").await?; tx.schema().drop("articles").await?; tx.schema().drop_if_exists("drafts").await?;
```
- **Column types:** `id()`, `increments`/`big_increments`/`medium_increments`/`small_increments`/`tiny_increments`, `integer`/`big_integer`/`medium_integer`/`small_integer`/`tiny_integer`, `float`, `double`, `decimal(name, total, places)`, `boolean`, `char`, `string` (`.length(n)`), `tiny_text`/`text`/`medium_text`/`long_text`, `enumeration(name, [..])` (= `enum`), `set`, `json`, `jsonb`, `date`, `time`, `time_tz`, `date_time`, `timestamp`, `timestamps()`, `soft_deletes()`, `year`, `binary`, `uuid`, `ulid`, `foreign_id`/`foreign_uuid`/`foreign_ulid`, `ip_address`, `mac_address`, `geometry`, `geography`, `vector(name, dims)`, `morphs`/`uuid_morphs`/`ulid_morphs` + `nullable_` forms, `remember_token()`.
- **Modifiers:** `.nullable()`, `.default(v | db::raw!(..))`, `.use_current()`, `.use_current_on_update()`, `.stored_as(expr)`/`.virtual_as(expr)` (`col("price") * col("quantity")`), `.unsigned()`, `.auto_increment()`, `.starting_value(1000)`, `.length(n)`, `.precision(n)`, `.comment(..)`, `.charset`/`.collation`, `.after(col)`/`.first()`, `table.after("password", |table| {..})`, `.invisible()`, `.instant()`, `.lock(Lock::None)` (`laravel::db::schema::Lock`), `.primary()`/`.unique()`/`.index()`/`.full_text()`/`.spatial_index()`, `.online()` (CONCURRENTLY).
- **Table options:** `table.temporary()`, `.engine("InnoDB")`, `.charset(..)`, `.collation(..)`, `.comment(..)`.
```php
$table->unique(['team_id','email'], 'name'); $table->index('attributes')->algorithm('gin'); dropUnique; dropIndex; renameIndex; fullText
```
```rust
table.unique(["team_id", "email"]).name("users_team_email_unique");
table.index("attributes").algorithm("gin");
table.full_text(["title", "body"]);   // .language("simple")
table.drop_unique(["email"]); table.drop_index("users_team_id_created_at_index"); table.rename_index("a", "b");
// drop_full_text, drop_spatial_index, drop_vector_index, drop_primary()
```
```php
$table->foreignId('author_id')->nullable()->constrained('users')->nullOnDelete(); $table->foreign('x')->references('number')->on('orders'); dropForeign; dropConstrainedForeignId
```
```rust
table.foreign_id("author_id").nullable().references("users").null_on_delete();   // modifiers BEFORE constrained/references
table.foreign_uuid("team_uuid").references("teams").column("uuid");
table.foreign(["order_number"]).references("orders", ["number"]).cascade_on_update();
table.drop_foreign("posts_user_id_foreign"); table.drop_foreign(["user_id"]); table.drop_constrained_foreign_id("author_id");
table.check("products_price_check", col("price").ge(0)); table.drop_check("products_price_check");
```
```php
Schema::withoutForeignKeyConstraints(fn() => ...); Schema::hasTable('flights'); Schema::hasColumn('users','email')
```
```rust
db::default_connection()?.schema().without_foreign_key_constraints(async |_| { db::table("posts").truncate().await?; db::table("users").truncate().await }).await?;
tx.schema().has_table("flights").await?; tx.schema().has_column("users", "email").await?;
// has_columns, has_index, has_unique, has_view, tables(), views(), types(), columns(t), indexes(t), foreign_keys(t)
tx.schema().ensure_vector_extension().await?; table.vector("embedding", 3).index(); table.vector_index("embedding");
```
```php
// $withinTransaction = false
```
```rust
use laravel::db::AnyConnection;
pub async fn migrate(db: &AnyConnection) -> laravel::Result<()> {   // non-transactional migration
    db.query("DROP INDEX CONCURRENTLY IF EXISTS posts_slug_index").statement().await?;
    db.schema().alter("posts", |table| { table.index("slug").online(); }).await?;
    Ok(())
}
match tx.driver() { Driver::Postgres | Driver::Sqlite => .., Driver::MySql | Driver::MariaDb => .. }
tx.query(sql).statement().await?;
```
```php
// cache/jobs/sessions table migrations (php artisan queue:table etc.)
```
```rust
// database/migrations/0001_01_01_000001_create_cache_table.rs
laravel::cache::tables!();   // also laravel::feature::table!(), laravel::queue::tables!(), laravel::session::table!(), laravel::workflow::tables!()
```
**How migrations compile into the binary:**
```rust
// src/app.rs
Application::configure()
    .with_migrations(laravel::db::migrations!("database/migrations"))   // embeds every .rs directly in dir (no subdirs)
    .with_schema(laravel::db::schema!("database/schema"))
// build.rs
fn main() { println!("cargo::rerun-if-changed=database/migrations"); println!("cargo::rerun-if-changed=database/schema"); }
// package: app.migrations().add(laravel::db::migrations!("database/migrations")); in ServiceProvider::register
```
- **Files:** `database/migrations/YYYY_MM_DD_HHMMSS_name.rs`, `database/schema/<connection>-schema.sql`, `src/app.rs`, `build.rs`.
- **Gotchas:** a single `pub async fn migrate`; no `down`, no `migrate:rollback`/`reset`/`refresh`. Tracked by filename (never rename/edit a run migration). Transactional by default when taking `&mut AnyTransaction<'_>` (MySQL DDL implicit-commits: one table change per file). Each schema op runs on `.await`; call `tx.schema()` again per statement; `to_sql()` to inspect. SQLite alterations auto-rebuild the table. `timestamps()` are nullable. Index names `{table}_{columns}_{kind}`, FK names `{table}_{columns}_foreign`.
- **NOT FOUND:** `down()`, `migrate:rollback`, `migrate:reset`, `migrate:refresh` NOT FOUND (docs: "forward-only: there is no down function or rollback command"). `make:model -m` NOT FOUND.

## Seeders  (docs: seeding.md)
```php
class DatabaseSeeder extends Seeder { use WithoutModelEvents; public function run() { User::factory(10)->create(); $this->call([RolesSeeder::class]); } }
```
```rust
// database/seeders/mod.rs
use laravel::db::seeder;
use laravel::model::create;
mod posts; mod roles;
pub use posts::posts; pub use roles::roles;

#[seeder(default, without_events)]
pub async fn database() -> laravel::Result<()> {
    roles().await?;          // $this->call(...); each seeder runs at most once per db:seed
    posts().await?;
    create!(User::factory() { name: "Test User", email: "test@example.com" }).await?;
    Ok(())
}
// database/seeders/roles.rs
#[seeder]
pub async fn roles() -> laravel::Result<()> {
    let roles = ["admin", "editor", "viewer"].map(|name| row!(Role { name }));
    Role::upsert(roles, [Role::name], [Role::name]).await?;   // idempotent
    Ok(())
}
// src/lib.rs
#[path = "../database/seeders/mod.rs"] pub mod seeders;
```
- **Gotchas:** seeders are functions, CLI name = function name; auto-discovered once the module is declared. Whole `db:seed` run is one transaction. `without_events` mutes model events for that seeder and callees (hooks still run). Resolve services with `laravel::resolve::<T>().await?`. Reusable parameterized helpers = plain `async fn`, not `#[seeder]`.
- **NOT FOUND:** `make:seeder` NOT FOUND in docs/src (only `make:migration` exists in src/db/commands.rs).

## Factories  (docs: factories.md)
```php
class UserFactory extends Factory { public function definition() { return ['name' => fake()->name(), 'email' => fake()->unique()->safeEmail()]; } }
```
```rust
// src/models/user.rs (below the model)
use laravel::model::{Faker, IntoCreate, create, factory, model};
#[factory(User)]
pub struct UserFactory;
impl UserFactory {
    fn definition(fake: &mut Faker) -> impl IntoCreate<User> {
        create!(User { name: fake.name(), email: fake.unique().email(), email_verified_at: laravel::now(), password: "password" })
    }
    pub fn unverified(self) -> Self { self.state(|user, _| user.email_verified_at(None::<Timestamp>)) }   // state
    pub fn titled(self, title: impl Into<String>) -> Self { let title = title.into(); self.state(move |p, _| p.title(&title)) }
    pub fn admin(self) -> Self { self.after_creating(|user| async move { user.roles().attach(&role).await?; Ok(()) }) }
}
```
```php
User::factory()->create(); User::factory()->count(3)->unverified()->create(); User::factory()->create(['name'=>'Taylor']); ->createQuietly()
```
```rust
let user = User::factory().create().await?;
let users = User::factory().unverified().count(3).create().await?;   // states BEFORE count
let taylor = create!(User::factory() { name: "Taylor", email: "taylor@laravel.com" }).await?;
User::factory().unverified().create().name("Abigail").await?;
create!([User::factory() { name: "Taylor" }, User::factory() { name: "Abigail" }]).await?;
User::factory().count(50).create().quietly().await?;
Post::factory().state(|post, _| post.title("Draft")).create().await?;
```
```php
->sequence(fn(Sequence $s) => [...]); ->has(Post::factory()->count(3)); ->for($user); ->hasAttached($tags, ['pinned'=>true]); ->recycle($user)
```
```rust
User::factory().count(10).sequence(|user, _, index| user.email_verified_at((index % 2 == 0).then(laravel::now))).create().await?;
User::factory().has(User::posts, Post::factory().published().count(3)).create().await?;
User::factory().has(User::profile, Profile::factory()).create().await?;
Post::factory().count(3).for_(Post::user, &user).create().await?;
Post::factory().count(3).for_(Post::user, User::factory().unverified()).create().await?;
Comment::factory().count(3).for_(Comment::commentable, &video).create().await?;
Post::factory().has(Post::tags, Tag::factory().count(3)).create().await?;
Post::factory().count(5).has(Post::tags, &tags).create().await?;
Post::factory().has(Post::tags, (Tag::factory().count(2), db::values! { pinned: true })).create().await?;
User::factory().has(User::roles, (Role::factory(), joined!(Membership { level: "owner" }))).create().await?;
Comment::factory().count(3).recycle(&user).create().await?;
Comment::factory().count(10_000).recycle(&users).recycle(&posts).insert().await?;   // bulk, no hooks/events
// definition parent: create!(Post { user: User::factory(), title: fake.sentence(), body: fake.paragraph() })
Faker::seed(42);
```
- **Files:** factory struct lives in the model file; export from `src/models/mod.rs`.
- **Faker methods:** `name first_name last_name user_name email word words(5) slug sentence paragraph paragraphs(3) number(1..=100) decimal(1..=999, 2) float(0.0..=5.0) boolean(25) pick(&[..]) past(30.days()) future(1.week()) between past_date future_date date_between company street_address city state postal_code country country_code phone_number url ipv4 ipv6 uuid ulid alphanumeric(10)`; `fake.unique()`.
- **Gotchas:** `for_` (trailing underscore; `for` is a keyword). After `count` you get `Many<User>` — custom state methods no longer available. `make()` (unsaved instances) doesn't exist. Factory `create()` runs in one transaction. Password hash cached per app in factories. `#[laravel::test]` seeds faker from the test name (repeatable). Typed join rows / `MorphToMany<Tag, Tagging>` need `load(..)` after factory create before reading.
- **NOT FOUND:** `Factory::make()`/`raw()`, `make:factory` NOT FOUND in docs/src.

## Scout search  (docs: search.md)
```php
use Searchable; public function toSearchableArray() {...} Post::search('rust')->where('published', true)->paginate(15);
```
```rust
use laravel::model::model;
use laravel::search::Searchable;
#[model(searchable)]                       // searchable(index = "articles"), searchable(embedding(dimensions = 1536))
pub struct Post {
    pub id: i64,
    #[search(weight = 3)] pub title: String,
    #[search(full_text)] pub body: String,  // database engine; also #[search(prefix)]
    #[search(filterable)] pub published: bool,
    #[search(filterable, sortable)] pub created_at: Timestamp,
    #[search(text, filterable)] pub category: String,
}
impl Searchable for Post {}
let posts = Post::search(terms).filter(Post::published.eq(true)).latest(Post::created_at).limit(15).get().await?;
Post::search("rust").first().await?; Post::search("rust").keys().await?;
Post::search(&q).with(Post::author).paginate(15).await?;   // simple_paginate
Post::search(terms).when_some(cat, |q, c| q.filter(Post::category.eq(c)));
Post::search(terms).options(json!({ "matchingStrategy": "all" })).raw().await?;
Post::search("pasta recipes").semantic().min_similarity(0.5).limit(10).get().await?;
Post::search(terms).hybrid().weights(1.0, 2.0).paginate(15).await?;
```
```php
public function shouldBeSearchable() { return $this->published; }  makeAllSearchable; Post::withoutSyncingToSearch(...); $posts->searchable();
```
```rust
impl Searchable for Post {
    fn indexed(query: Builder<Self>) -> Builder<Self> { query.filter(Post::published.eq(true)) }   // shouldBeSearchable + makeAllSearchableUsing
    fn embedding_input(&self) -> Option<String> { Some(self.title.clone()) }
    fn needs_reindex(&self, changes: &Changes<Self>) -> bool { changes.has(Post::title) }
}
use laravel::search;
search::sync(Post::query().filter(Post::author_id.eq(author.id))).await?;   // after bulk writes; also &post or list
search::without_syncing(async || { Ok(()) }).await?;
// src/app.rs: app.search().embed_with(|texts: Vec<String>| async move { Ok(Vec::<Vector>::new()) });
// custom engine: impl search::Engine (upsert, delete, search, flush, sync_index, delete_index); EngineConfig::custom("algolia"); app.search().extend("algolia", ..)
```
```ini
SEARCH_ENGINE=database   # meilisearch | typesense | turbopuffer | discard
SEARCH_QUEUE=true  SEARCH_PREFIX=staging_  MEILISEARCH_HOST/KEY  TYPESENSE_HOST/PORT/PROTOCOL/API_KEY  TURBOPUFFER_API_KEY/REGION
```
- **Files:** `Cargo.toml` feature `search`; `src/config/search.rs` (`laravel::config::search::Search { debounce_for, max_wait, ..Search::from_env(env) }`); `src/app.rs`; `src/testing.rs` pins `SEARCH_ENGINE=database`.
- **Gotchas:** default engine is `database` (no external service; LIKE / full-text). Only marked fields indexed. Search filters: one field per `filter`, only `eq ne lt le gt ge is_in is_not_in`; no `&`/`|`/`!`, no SQL-only conditions (put them in `indexed`). Syncs happen after commit; sync errors are reported, not returned. Bulk writes don't sync → call `search::sync`. Semantic + `order_by` errors.
- **NOT FOUND:** `toSearchableArray`, `searchableAs`, `unsearchable()`, `$model->searchable()` NOT FOUND (replaced by `#[search]` marks, `searchable(index = ..)`, `search::sync`). Algolia engine not shipped (custom engine example only).

## Testing  (docs: testing.md, + fakes from subsystem docs)
```php
class ExampleTest extends TestCase { use RefreshDatabase; public function test_x() { $this->get('/')->assertOk(); } }
```
```rust
// tests/posts.rs
use laravel::testing::prelude::*;
#[laravel::test]
async fn the_application_returns_a_successful_response(app: Application) { app.get("/").await.assert_ok(); }
#[laravel::test]
fn titles_become_slugs() { assert_eq!("Laravel Is Here!".slug(), "laravel-is-here"); }   // no app = unit test
```
```rust
// src/testing.rs  (phpunit.xml <env> + RefreshDatabase equivalent)
pub fn configure() -> ApplicationBuilder {
    crate::configure()
        .for_testing(env!("CARGO_MANIFEST_DIR"))
        .with_envs([("APP_ENV", "testing"), ("CACHE_STORE", "memory"), ("QUEUE_CONNECTION", "sync"), ("MAIL_MAILER", "log"), ("SESSION_DRIVER", "memory")])
        .refresh_database()
        .seed_once(crate::seeders::roles)
}
fn app_in_euros() -> Application { app::testing::configure().with_env("BILLING_CURRENCY", "eur").create() }
#[laravel::test(app = app_in_euros)] async fn prices_are_shown_in_euros(app: Application) { .. }
```
```php
$this->post('/sign-up', [...]); $this->postJson('/api/users', [...]); ->withHeaders; ->withToken; ->from('/sign-up'); ->followingRedirects(); ->actingAs($user); ->withSession; ->withCookie
```
```rust
app.post("/sign-up").form([("name", "Taylor"), ("email", "taylor@laravel.com")]).await.assert_redirect_to("/dashboard");
app.post("/api/users").json(json!({ "name": "Abigail" })).await.assert_created();
app.get("/users").header("accept", "application/json").await;   app.get("/api/me").token("my-api-token").await;
app.post("/login").with_ip([203, 0, 113, 7]).await;
app.post("/webhooks/stripe").header("content-type", "application/json").body(r#"{..}"#).await;
app.post("/avatar").attach("avatar", Attachment::fake_image("taylor.png", 640, 480)).await;   // laravel::http::client::Attachment; fake(name, kb), from_path, from_data
app.get("/dashboard").acting_as(&user).await.assert_ok();
app.post("/checkout").with_session(json!({ "coupon": "WELCOME10" })).await.assert_session_has("status", "Order placed!");
app.get("/").cookie("theme", "dark").await; app.get("/settings").with_cookies_from(&first).await;
app.post("/posts").form([("title", "Hello")]).follow_redirects().await.assert_ok();
app.post("/sign-up").from("/sign-up").form([..]).await.assert_redirect_back_with_errors(&["email"]).assert_session_has_input("email", "taylor");
```
- **Response assertions:** `assert_status assert_ok assert_created assert_accepted assert_no_content assert_successful assert_client_error assert_server_error assert_bad_request assert_unauthorized assert_forbidden assert_not_found assert_unprocessable assert_too_many_requests assert_internal_server_error assert_payment_required`; redirects `assert_redirect assert_found assert_moved_permanently assert_redirect_to assert_redirect_contains assert_redirect_to_route assert_redirect_to_signed_route assert_redirect_back assert_redirect_back_without_errors`; headers `assert_header assert_header_contains assert_header_present assert_header_missing assert_download`; content `assert_see assert_dont_see assert_see_in_order assert_see_html assert_dont_see_html`; validation `assert_invalid assert_valid assert_invalid_messages assert_invalid_in`; session/cookies `assert_session_has assert_session_missing assert_session_present assert_session_where assert_session_missing_input assert_cookie assert_cookie_expired assert_cookie_present assert_cookie_missing`; auth `assert_authenticated assert_authenticated_as(&user) assert_guest`; JSON `assert_json (partial) assert_exact_json assert_similar_json assert_json_path assert_json_path_where assert_json_missing_path assert_json_count assert_json_count_at assert_json_fragment assert_json_missing assert_json_structure assert_exact_json_structure assert_json_matches(|json| json.equals(..).missing(..).scope(..).etc())`; views `assert_view_is assert_view_has`; `assert_inertia().component(..).has(..)`; `assert_head().title(..)`; errors `assert_error::<E>() assert_error_where assert_reported::<E>() assert_not_reported assert_nothing_reported`. Inspect: `status() header() cookie() text() json()`.
```php
$this->assertDatabaseHas('imports', ['id'=>7]); assertDatabaseMissing; assertDatabaseCount; assertDatabaseEmpty; assertModelExists; assertModelMissing; $this->seed(PostSeeder::class)
```
```rust
app.assert_database_has("imports", json!({ "id": 7, "status": "failed" })).await;
app.assert_database_missing("imports", json!({ "id": 7, "failed_at": null })).await;
app.assert_database_count("audits", 1).connection("reporting").await;
app.assert_database_empty("import_chunks").await;
app.assert_model_exists(&post).await; app.assert_model_missing(&post).await;
app.seed(seeders::posts).await;            // inside test; builder: app::testing::configure().seed(app::seeders::posts)
```
```php
Mail::fake(); Mail::assertQueued(...); Queue::fake(); Event::fake(); Notification::fake(); Storage::fake('public'); Http::fake();
```
```rust
let mail = mail::fake();   mail.assert_queued_where::<OrderShipped>(|q| q.mailable().order.id == order.id && q.has_to("taylor@laravel.com"));   // assert_sent_where
let queue = queue::fake(); queue.assert_pushed_where::<ProcessPodcast>(|job| ..);   // assert_pushed, assert_pushed_times, assert_chained, assert_batched
let events = event::fake(); events.assert_dispatched::<OrderPlaced>(); events.assert_dispatched_where::<OrderPlaced>(|e| ..);
let notifications = notification::fake(); notifications.assert_sent_to_where::<InvoicePaid>(&user, |sent| ..);
let disk = storage::fake("public")?; disk.assert_exists(&path).await;
let http = client::fake();   // returns HttpFake; assert_sent, assert_not_sent, assert_nothing_sent, assert_sent_count
// also broadcast::fake, feature::fake, process::fake, sms::fake
```
```php
$this->mock(Stripe::class, fn($m) => $m->shouldReceive('charge')); $this->instance(...); $this->travel(25)->hours(); $this->freezeTime(); $this->artisan('x')->assertSuccessful()
```
```rust
let stripe = app.swap(Stripe::fake());   // hand-written fake; returns Arc<Stripe>
app.swap_as(Arc::clone(&geocoder) as Arc<dyn Geocoder>);   // trait contract
let cart = app.resolve::<Cart>().await;
app.travel(25.hours()); app.travel_to(ts); app.freeze_time(); app.freeze_second(); app.travel_back();
app.command("newsletter:send --queue=high").await.assert_successful().assert_error_output_contains("Sent.");   // assert_output_contains, expects_question, expects_confirmation
```
- **Files:** `tests/*.rs`, `src/testing.rs` (`create()` / `configure()`), `.env.testing`, fixtures under `tests/fixtures/`.
- **Gotchas:** every fake returns a guard — bind it (`let mail = mail::fake();`), never `let _ =`. Each test gets an isolated app/clock/services and a numbered DB copy (`laravel_test_1`) wrapped in a never-committed transaction; auto-increment IDs persist across tests (don't assert `1`); no `CREATE TABLE` in tests. Copies rebuild when app code changes (`touch src/app.rs && cargo test`). `seed`/`seed_once` require `refresh_database`. Use `laravel::now()` for time. Status messages go to stderr (`assert_error_output_contains`). MySQL full-text can't see uncommitted rows in tests.
- **NOT FOUND:** Mockery-style `mock`/`partialMock`/`spy`/`shouldReceive` NOT FOUND (use `app.swap` with a hand-written fake); `DatabaseMigrations`/`DatabaseTransactions` traits NOT FOUND as separate modes (only `refresh_database`); `withoutExceptionHandling`, `assertSoftDeleted`, `assertDeleted` NOT FOUND (grep: 0); `withoutMiddleware` not in testing.md.


---

# Part: Auth & I/O

## Authentication  (docs: authentication.md)

### User model + guard registration
```php
class User extends Authenticatable { protected $hidden = ['password','remember_token']; }
```
```rust
// src/models/user.rs
use laravel::auth::{Authenticatable, RememberToken};
use laravel::hash::PasswordHash;
use laravel::model::model;
use laravel::time::Timestamp;

#[model]
#[derive(Authenticatable)]
pub struct User {
    pub id: i64,
    pub email: String,
    pub email_verified_at: Option<Timestamp>,
    #[serde(skip)] pub password: PasswordHash,
    #[serde(skip)] pub remember_token: Option<RememberToken>,
    pub created_at: Timestamp, pub updated_at: Timestamp,
}
```
```php
// config/auth.php 'guards' => ['web' => ['driver' => 'session', 'provider' => 'users']]
```
```rust
// src/app.rs
use laravel::model;
Application::configure().with_auth(|auth, _| { auth.session::<model::Users<User>>(); })
```
- Login by username instead of email: mark the field `#[auth(username)]`.
- Migration: `table.remember_token();` (plus `table.string("password")`).

### Marking auth pages (replaces named routes `login`, `password.reset`, `verification.notice`, `verification.verify`, `RouteServiceProvider::HOME`)
```rust
#[laravel::auth::page(login)]
pub async fn show_login() -> Page { inertia::render("auth/Login", props! {}) }
```
- Variants: `login`, `home`, `reset_password`, `verification_notice`, `verify_email`.

### Login / remember me
```php
if (Auth::attempt($request->only('email','password'), $request->boolean('remember'))) { $request->session()->regenerate(); return redirect()->intended('dashboard'); }
```
```rust
use laravel::auth::Auth;
use laravel::hash::Password;
#[laravel::input]
#[validate(anyone)]
pub struct Login { #[validate(required, email)] email: String, #[validate(required)] password: Password, #[serde(default)] remember: bool }

pub async fn login(auth: Auth<User>, Valid(form): Valid<Login>) -> laravel::Result<Redirect> {
    auth.attempt(&form.email, &form.password).remember(form.remember).await?;
    Ok(Redirect::intended(dashboard::show, ()))
}
```
```php
Auth::login($user); Auth::login($user, true);
```
```rust
auth.login(&user).await?;           // .remember(true) also available
```
```php
if (! Auth::validate($creds)) { throw ValidationException::withMessages(['email' => '...']); }
```
```rust
use laravel::validation::invalid;
let Some(user) = auth.validate(&form.email, &form.password).await? else {
    invalid!(email => "These credentials do not match our records.");
};
auth.login(&user).remember(form.remember).await?;
```

### Current user
```php
$user = Auth::user(); $request->user(); Auth::check(); Auth::id();
```
```rust
use laravel::auth::{Auth, Authenticated};
pub async fn show(user: Authenticated<User>) -> Page { /* derefs to User */ }
pub async fn home(auth: Auth<User>) -> laravel::Result<Page> { let u: Option<User> = auth.user().await?; ... }
auth.check().await?;          // bool
auth.id().await?;             // Option<Id>
let user: Option<User> = request.user().await?;   // from &Request, needs type annotation
request.authenticated().await?;                    // bool, no type param
Authenticated(user): Authenticated<User>           // destructure
```

### Middleware
```php
Route::middleware('auth')->group(...); Route::middleware('guest')->group(...);
```
```rust
use laravel::auth::{Authenticate, RedirectIfAuthenticated};
route.middleware(Authenticate).group(|route| { route.get("/dashboard", dashboard::show); });
route.middleware(RedirectIfAuthenticated).group(|route| { route.get("/login", auth::show_login); });
```

### Logout / other devices / change password
```php
Auth::logout(); $request->session()->invalidate(); $request->session()->regenerateToken();
```
```rust
pub async fn logout(auth: Auth<User>, inertia: Inertia) -> laravel::Result<Redirect> {
    auth.logout().await?;          // clears session, regenerates ID + CSRF, kills remember cookies everywhere
    inertia.clear_history();
    Ok(Redirect::to("/"))
}
```
```php
Auth::logoutOtherDevices($request->password);
```
```rust
#[laravel::input] #[validate(authenticated)]
pub struct LogoutOtherDevices { #[validate(required, current_password)] password: Password }
auth.update_password(&form.password).await?;   // also used to change the password
```

### Stateless / token guard (no Sanctum)
```php
Auth::viaRequest('api-token', fn ($request) => User::where('api_token', hash('sha256', $request->bearerToken()))->first());
```
```rust
// src/http/guards.rs
use laravel::auth::RequestGuard;
use laravel::container::singleton;
#[singleton]
pub struct ApiTokens;
impl RequestGuard for ApiTokens {
    type User = User;
    async fn user(&self, request: &Request) -> laravel::Result<Option<User>> {
        let Some(token) = request.bearer_token() else { return Ok(None) };
        let hash = hex::encode(Sha256::digest(token));
        User::first_where(User::api_token.eq(hash)).await
    }
}
route.middleware(Authenticate::via::<ApiTokens>()).group(|route| { route.get("/me", users::me); });
```

### Testing
```php
$this->actingAs($user)->get('/dashboard')->assertOk(); $this->assertAuthenticatedAs($user); $this->assertGuest();
```
```rust
use laravel::testing::prelude::*;
#[laravel::test]
async fn t(app: Application) -> laravel::Result<()> {
    let user = User::factory().create().await?;
    app.get("/dashboard").acting_as(&user).await.assert_ok().assert_see("Hello");
    let r = app.post("/login").form([("email", user.email.as_str()), ("password", "password")]).await;
    r.assert_redirect_to("/dashboard").assert_authenticated_as(&user);   // also assert_authenticated, assert_guest
    app.get("/dashboard").with_cookies_from(&r).await.assert_ok();
    Ok(())
}
```
- **Files:** `src/models/user.rs`, `src/app.rs` (`with_auth`), `src/http/guards.rs` (request guards), route files `src/routes/web.rs`.
- **Gotchas:**
  - No `Auth` facade: `Auth<User>` / `Authenticated<User>` are extractors; `request.user()` needs an explicit type annotation.
  - `PasswordHash` and `RememberToken` don't implement `Serialize`: model fails to compile unless both are `#[serde(skip)]` (replaces `$hidden`).
  - Form password fields use `laravel::hash::Password`, not `String` (redacted Debug, 72-byte bcrypt limit as a validation error).
  - Failed `attempt` returns a validation error on `email` (or the `#[auth(username)]` field): redirect back for browsers, 422 for JSON.
  - `attempt` regenerates the session ID itself and auto-rehashes on `BCRYPT_ROUNDS` change.
  - One session guard per app, one user type; roles via policies. No `Auth::guard('admin')`.
  - Remember-me cookie lasts 400 days. Password change invalidates all other sessions via a signed password-hash fingerprint.
  - On `api`-group routes (no session) `login`/`attempt`/`logout`/`update_password` return a server error.
  - `acting_as` bypasses request guards.
  - Login throttling is not built into `attempt`; see rate-limiting docs.
- **NOT FOUND:** Sanctum / personal access tokens / `HasApiTokens` (NOT FOUND in docs; grep -ri sanctum, personal_access: 0 hits); `Auth::guard($name)` multiple guards (NOT FOUND in docs; docs say single session guard); `Auth::once` / `Auth::onceBasic` / `auth.basic` middleware (NOT FOUND in docs; `basic_auth` exists only in HTTP client); `password.confirm` middleware / `RequirePassword` (NOT FOUND in docs; grep 0 hits); `Auth::viaRemember()` (NOT FOUND); auth events (`Login`, `Logout`, `Failed`) (NOT FOUND in docs).

## Authorization  (docs: authorization.md)

### Policies
```php
class PostPolicy { public function update(User $user, Post $post): bool { return $user->id === $post->user_id; } }
```
```rust
// src/policies/post.rs (or alongside the model in src/models/post.rs)
use laravel::auth::policy;
pub struct PostPolicy;
#[policy]
impl PostPolicy {
    pub fn update(user: &User, post: &Post) -> bool { user.id == post.user_id }
    pub fn create(user: &User) -> bool { user.email_verified_at.is_some() }       // no record
    pub fn view(user: Option<&User>, post: &Post) -> bool { post.published || user.is_some_and(|u| u.id == post.user_id) } // guests
}
impl PostPolicy { fn owns(user: &User, post: &Post) -> bool { ... } } // helpers in a non-#[policy] impl
```
```php
return Response::deny('You do not own this post.'); Response::denyAsNotFound(); Response::denyWithStatus(401);
```
```rust
use laravel::auth::{Access, policy};
pub fn update(user: &User, post: &Post) -> Access { if user.id == post.user_id { Access::allow() } else { Access::deny("You do not own this post.") } }
Access::deny_as_not_found()   // 404
Access::deny_with_status(401)
```
```php
public function before(User $user, string $ability): ?bool { return $user->is_admin ? true : null; }
```
```rust
fn before(user: &User) -> Option<bool> { user.is_admin.then_some(true) }
fn before(user: &User, ability: &str) -> Option<bool> { if ability == "force_delete" { return None; } user.is_admin.then_some(true) }
```
```rust
// async policy hitting DB
pub async fn delete(user: &User, post: &Post) -> laravel::Result<Access> { ... Ok(Access::allow()) }
// multi-arg (up to 3 extra)
pub fn move_to(user: &User, post: &Post, category: &Category) -> bool { ... }
```

### Checking abilities
```php
$this->authorize('update', $post); Gate::authorize('update', $post); $user->can('delete', $post); Gate::allows('create', Post::class);
```
```rust
user.authorize(PostPolicy::update, &post).await?;        // Err -> 403/404/custom
let ok = user.can(PostPolicy::delete, &post).await?;     // bool
user.authorize(PostPolicy::create, ()).await?;           // no-record ability
user.authorize(PostPolicy::move_to, (&post, &category)).await?;
auth.authorize(PostPolicy::view, &post).await?;          // on Auth<User> (guests allowed)
request.authorize(PostPolicy::create, ()).await?;        // on Request; request.can(..) too
```
```php
// FormRequest::authorize(): return $this->user()->can('update', $this->route('post'));
```
```rust
#[laravel::input]
#[validate(authorize(PostPolicy::update, route("post")))]
pub struct UpdatePost { #[validate(required, max_length(255))] title: String }
// #[validate(authorize(PostPolicy::create))]
// #[validate(authorize(PostPolicy::move_to, route("post"), route("category")))]
```
```rust
// non-user subject
use laravel::auth::{Authorizable, policy};
impl Authorizable for Team {}
#[policy] impl ProjectPolicy { pub fn create(team: &Team) -> bool { team.projects_count < team.project_limit } }
team.authorize(ProjectPolicy::create, ()).await?;
```

### Frontend (@can)
```blade
@can('update', $post) <a>Edit</a> @endcan
```
```rust
let can = data! { update => user.can(PostPolicy::update, &post).await?, delete => user.can(PostPolicy::delete, &post).await? };
Ok(view("posts.show", data! { post, can }))
```
```html
{% if can.update %}<a href="/posts/{{ post.id }}/edit">Edit</a>{% endif %}
```
- Inertia: pass `json!({"update": user.can(..).await?})` as props, or share globally from `inertia::Middleware::share` with `request.can(PostPolicy::create, ()).await?`.
- Testing: `.acting_as(&other).json(..).await.assert_forbidden().assert_json_path("message", "You do not own this post.")`; unit test by calling `PostPolicy::update(&user, &post)` directly (`before` runs too).
- **Files:** `src/policies/post.rs` + `src/policies/mod.rs` (`pub use post::PostPolicy;`) + `pub mod policies;` in `src/lib.rs`; or in `src/models/post.rs` re-exported from `src/models/mod.rs`.
- **Gotchas:**
  - Abilities are passed as function paths (`PostPolicy::update`), not strings: typos/type mismatches fail at compile time. No policy registration/discovery mapping model->policy.
  - `Authorizable` (prelude) is auto-implemented for every `Authenticatable` model.
  - `&User` param auto-denies guests without running; use `Option<&User>` to evaluate guests. `before` is skipped for guests.
  - No-arg abilities need `()`; 2-3 args as a tuple.
  - Async policy `Err` -> 500, not a denial.
  - Every method in a policy takes the same subject type first.
- **NOT FOUND:** `Gate::define` closure gates (NOT FOUND in docs; grep "Gate": only unrelated hits); `Gate::allows/denies/inspect/forUser` (NOT FOUND); `can:` route middleware (`->can('update','post')`, `middleware('can:...')`) (NOT FOUND in docs; grep `Can::`: 0 hits); `authorizeResource` (NOT FOUND); `@can`/`@cannot` template directives (NOT FOUND, compute booleans in handler); `Gate::after` (NOT FOUND); policy auto-discovery (not applicable).

## Password reset  (docs: passwords.md)
```php
Password::sendResetLink($request->only('email'));
```
```rust
use laravel::auth::Passwords;
pub async fn send_reset_link(passwords: Passwords<User>, Valid(form): Valid<ForgotPassword>) -> laravel::Result<Redirect> {
    passwords.send_reset_link(&form.email).await?;
    Ok(Redirect::back().with("status", "If that email has an account, we've sent it a reset link."))
}
```
```php
Password::reset($request->only('email','password','password_confirmation','token'), fn ($user, $pw) => ...);
```
```rust
#[laravel::input] #[validate(anyone)]
pub struct ResetPassword { #[validate(required)] token: String, #[validate(required, email)] email: String, #[validate(required, password, confirmed)] password: Password }
#[laravel::query] pub struct ResetLink { #[default] email: String }

#[laravel::auth::page(reset_password)]
pub async fn show_reset_password(Params(token): Params<String>, Query(ResetLink { email }): Query<ResetLink>) -> Page { ... }

let user = passwords.reset(&form.email, &form.token, &form.password).await?;
auth.login(&user).await?;   // optional: reset doesn't log in
passwords.validate(&email, &token).await?   // Option<User>, doesn't consume token
```
```php
ResetPassword::createUrlUsing(...); // custom notification
```
```rust
passwords.send_reset_link_with(&form.email, async |user, token| {
    let url = route!(show_reset_password, token = &token, email = &form.email)?;
    mail::to(&user).queue(ResetYourPassword { name: user.name.clone(), url }).await
}).await?;
```
- Mail recipient: `impl From<&User> for laravel::mail::Address { fn from(u: &User) -> Self { Address::new(&u.email).with_name(&u.name) } }` in `src/models/user.rs`.
- Routes: `/forgot-password` (get/post), `/reset-password/{token}` (get), `/reset-password` (post) inside `RedirectIfAuthenticated`.
- Template override: copy `resources/views/auth/reset-password.html` to `resources/views/vendor/laravel/auth/reset-password.html` (vars `url`, `minutes`). Built-in mailable `laravel::auth::ResetPasswordEmail`.
- Testing: `let mail = mail::fake(); let emails = mail.queued::<ResetPasswordEmail>(); let token = &emails[0].mailable().token;`
- **Gotchas:** tokens stored in the default cache store (not a `password_reset_tokens` table) -> use shared `database`/`redis` store in multi-server; emails are queued (worker must run); 60s resend throttle; token single-use, 60 min; invalid token -> validation error on `email` "This password reset token is invalid."; reset logs out all devices; host trusted from `APP_URL` (+ trusted hosts).
- **NOT FOUND:** `password_reset_tokens` table / `Password::broker('admins')` multiple brokers (NOT FOUND in docs); `Password::RESET_LINK_SENT` status constants (NOT FOUND; returns `Result`).

## Email verification  (docs: verification.md)
```php
class User extends Authenticatable implements MustVerifyEmail
```
```rust
use laravel::auth::{Authenticatable, MustVerifyEmail};
#[model] #[derive(Authenticatable, MustVerifyEmail)] pub struct User { pub email: String, pub email_verified_at: Option<Timestamp>, /*...*/ }
```
```php
Route::get('/email/verify/{id}/{hash}', fn (EmailVerificationRequest $r) => $r->fulfill())->middleware(['auth','signed'])->name('verification.verify');
$request->user()->sendEmailVerificationNotification();
```
```rust
route.middleware(Authenticate).group(|route| {
    route.get("/verify-email", verification::notice);
    route.post("/verify-email", verification::resend).middleware(Throttle::per_minute(6).bucket("verification-resend"));
    route.get("/verify-email/{id}/{hash}", verification::verify).middleware(Throttle::per_minute(6).bucket("verification-verify"));
});
#[laravel::auth::page(verify_email)]
pub async fn verify(verification: EmailVerification<User>) -> laravel::Result<Redirect> {
    verification.verify().await?;
    Ok(Redirect::intended(dashboard::show, ()).with("status", "Your email is verified."))
}
verification.send_link(&user).await?;          // no-op if already verified
let url = verification.url(&user)?;            // for a custom mailable
user.has_verified_email()                       // MustVerifyEmail trait
```
```php
Route::middleware('verified')
```
```rust
use laravel::auth::{Authenticate, RequireVerifiedEmail};
route.middleware(Authenticate).middleware(RequireVerifiedEmail).group(|route| { route.get("/billing", billing::show); });
```
```rust
// handle bad links
use laravel::auth::InvalidVerificationLink; use laravel::url::InvalidSignature;
if let Err(error) = verification.verify().await { if error.is::<InvalidSignature>() || error.is::<InvalidVerificationLink>() { return Ok(redirect!(notice).with("status", "...")); } return Err(error); }
// change email
update!(user { email: &form.email, email_verified_at: None }).await?;
verification.send_link(&user).await?;
```
- Built-in mailable `laravel::auth::VerificationEmail`; template override `resources/views/vendor/laravel/auth/verify-email.html`.
- Testing: `mail.queued::<VerificationEmail>()`, `emails[0].mailable().url`; `User::factory().unverified()`.
- **Gotchas:** links valid 60 min, hashed against current email; tampered/expired -> 403 `InvalidSignature`; wrong user -> 403 `InvalidVerificationLink`; `RequireVerifiedEmail` lets everyone through if `User` doesn't derive `MustVerifyEmail`; JSON requests get 403; no `Verified` event in docs.
- **NOT FOUND:** `Registered` event / `SendEmailVerificationNotification` listener (NOT FOUND in docs: call `send_link` explicitly); `EmailVerificationRequest::fulfill` (use `verify`).

## Social login (Socialite)  (docs: social-login.md)
```php
return Socialite::driver('github')->redirect();
$u = Socialite::driver('github')->user();
```
```rust
// src/http/handlers/social.rs
use laravel::auth::social::{self, Provider};
pub async fn redirect(Params(provider): Params<Provider>) -> laravel::Result<Redirect> { social::redirect(provider) }
pub async fn callback(Params(provider): Params<Provider>, auth: Auth<User>) -> laravel::Result<Redirect> {
    let profile = social::user(provider).await?;          // social::User
    // look up by profile.provider + profile.id, then profile.verified_email()
    auth.login(&user).remember(true).await?;
    Ok(Redirect::intended(dashboard::show, ()))
}
```
```php
Socialite::driver('github')->scopes(['repo'])->with(['prompt' => 'select_account'])->redirect();
```
```rust
social::provider(Provider::GITHUB).scopes(["repo"]).redirect()
social::provider(Provider::GOOGLE).with([("prompt", "select_account")]).redirect()
```
```rust
match social::user(provider).await { Ok(p) => p, Err(social::Error::Denied) => return Ok(redirect!(login::show)), Err(e) => return Err(e.into()) }
```
- `social::User` fields: `provider: Provider`, `id: String`, `name/nickname/avatar: Option<String>`, `email: Option<Email>` (`address`, `verified`), `token: Token` (`access`, `refresh`, `expires_at`, `scopes`), `raw: serde_json::Value`; `profile.verified_email()`.
- `Provider::GOOGLE`, `Provider::GITHUB`, `Provider::MICROSOFT`; model field type `Option<Provider>`.
- Env: `GOOGLE_CLIENT_ID/SECRET`, `GITHUB_*`, `MICROSOFT_*`, `*_REDIRECT_URI`, `GITHUB_URL` (Enterprise), `MICROSOFT_TENANT`. Default callback `/auth/{provider}/callback`.
- Store token: `#[serde(skip)] pub github_token: Option<Encrypted<Token>>`.
- Custom provider (replaces `Socialite::extend`):
```rust
// src/social.rs
use laravel::auth::social::{self, Driver, Profile, Tokens};
impl Driver for GitLab {
    fn authorize_url(&self) -> String { format!("{}/oauth/authorize", self.url) }
    fn token_url(&self) -> String { format!("{}/oauth/token", self.url) }
    fn scopes(&self) -> &[&str] { &["openid", "profile", "email"] }
    async fn user(&self, tokens: &Tokens<'_>) -> Result<Profile, social::Error> { tokens.user_info(format!("{}/oauth/userinfo", self.url)).await }
}
// src/app.rs
.with_services(|app| { app.social().extend("gitlab", |config| GitLab { url: config.section::<GitLabConfig>().url.clone() }); })
```
  Also `tokens.access_token()`, `tokens.id_token()`.
- Testing: `let social = social::fake().with(Provider::GOOGLE, social::User::fake("google-123").name("Taylor Otwell").verified_email("taylor@laravel.com"));` `.raw(json!(..))`, `.unverified_email(..)`, `social::fake().denied(Provider::MICROSOFT)`, `social.assert_redirected(Provider::GOOGLE)`.
- **Gotchas:** routes must be in `web` group (state in session); unknown/unconfigured provider -> 404; errors `Error::Denied` (403), `Error::InvalidState` (403), `Error::Provider` (502); `with` panics on reserved params (`state`, `scope`, `redirect_uri`); PKCE handled; link accounts only via `verified_email()`; password becomes `Option<PasswordHash>`.
- **NOT FOUND:** `->stateless()` (NOT FOUND in docs/source); `userFromToken($token)` (NOT FOUND); OAuth1 providers (Twitter v1) (NOT FOUND); `->redirectUrl()` per-call (env `*_REDIRECT_URI` only).

## Hashing  (docs: hashing.md)
```php
Hash::make($pw); Hash::check($pw, $hash); Hash::needsRehash($hash);
```
```rust
use laravel::hash::{self, Password, PasswordHash};
let password = hash::make(&form.password).await?;          // -> PasswordHash
if hash::check(&form.password, &user.password).await { ... }  // bool, no Result
if hash::needs_rehash(&user.password) { ... }
```
- `BCRYPT_ROUNDS=12` default; tests via `for_testing` use fewer rounds.
- **Gotchas:** `create!`/`update!` auto-hash plain passwords assigned to `PasswordHash` columns (like the `hashed` cast); `make` is async; >72 bytes -> 422 (use `Password` field type to get a field error); `PasswordHash` not `Serialize` (needs `#[serde(skip)]`).
- **NOT FOUND:** Argon2/argon2id driver, `Hash::driver()` (NOT FOUND in docs; "argon" only appears in a test fixture `crates/core/src/hash/tests.rs`); `Hash::info` (NOT FOUND).

## Encryption  (docs: encryption.md)
```php
Crypt::encryptString($v); Crypt::decryptString($v); Crypt::encrypt($arr); Crypt::decrypt($v);
```
```rust
use laravel::crypt;
let enc = crypt::encrypt_string(&form.token)?;
let Ok(token) = crypt::decrypt_string(encrypted) else { ... };
let enc = crypt::encrypt(token)?;                          // any Serialize, as JSON
let token: social::Token = crypt::decrypt(encrypted)?;
```
```php
protected $casts = ['github_token' => 'encrypted', 'codes' => 'encrypted:array'];
```
```rust
use laravel::crypt::Encrypted;
#[serde(skip)] pub github_token: Option<Encrypted<String>>,
#[serde(skip)] pub recovery_codes: Option<Encrypted<Vec<String>>>,
#[serde(skip)] pub deploy_hook: Option<Encrypted<DeployHook>>,   // DeployHook derives db::Json
update!(user { github_token: &form.token }).await?;            // plain value in, encrypted on write
token.uses_previous_key(); token.into_inner();                  // re-encryption
```
- Env: `APP_KEY`, `APP_CIPHER` (`AES-256-CBC` default, `AES-128-CBC`, `AES-128-GCM`, `AES-256-GCM`), `APP_PREVIOUS_KEYS` (comma-separated).
- Column type `text`.
- **Gotchas:** `Encrypted<T>` not `Serialize`, Debug redacted -> must `#[serde(skip)]`; derefs to inner (`&str` for `Encrypted<String>`); `User::github_token.eq(..)` does not compile (only `is_null()`); undecryptable value on load fails the query naming the column; changing cipher breaks old ciphertext.
- **NOT FOUND:** `DecryptException` type (errors are `laravel::Result`); `Crypt::encrypt($v, serialize: false)` (n/a).

## Cache  (docs: cache.md)
```php
Cache::remember('users:count', 600, fn () => User::count());
```
```rust
use laravel::cache;
let users: u64 = cache::remember("users:count", 10.minutes(), async || { User::query().count().await }).await?;
let posts: u64 = cache::flexible("posts:count", 5.minutes(), 10.minutes(), async || { Post::query().count().await }).await?;
```
```php
Cache::get('k'); Cache::has('k'); Cache::pull('k'); Cache::many([...]);
Cache::put('k', $v, 600); Cache::add('k', true, 600); Cache::putMany([...], 600); Cache::touch('k', 1800);
Cache::increment('visits'); Cache::decrement('credits'); Cache::forget('k'); Cache::flush();
Cache::store('reports')->get('monthly'); Cache::memo()->get('k');
```
```rust
let name: Option<String> = cache::get("user:42:name").await?;
cache::has("user:42:name").await?;
let token: Option<String> = cache::pull("invite:42").await?;
let names: Vec<Option<String>> = cache::many(["user:1:name", "user:2:name"]).await?;
cache::put("user:42:name", "Taylor", 10.minutes()).await?;
cache::add("report:monthly:started", true, 10.minutes()).await?;          // bool
cache::put_many([("user:1:name", "Taylor")], 10.minutes()).await?;
cache::touch("report:monthly", 30.minutes()).await?;
let hits = cache::increment_or_add("hits:203.0.113.7", 1, 1.minute()).await?;
let visits: Option<i64> = cache::increment("visits", 1).await?;
let left: Option<i64> = cache::decrement("credits", 1).await?;
cache::forget("user:42:name").await?;
cache::flush().await?;
let r: Option<String> = cache::store("reports")?.get("monthly").await?;
let c = cache::memo()?;   // cache::store("reports")?.memo()
```

### Locks
```php
$lock = Cache::lock('reports', 10); if ($lock->get()) { ...; $lock->release(); }
Cache::lock('invoices', 120)->get(fn () => ...);
Cache::lock('reports', 10)->block(5, fn () => ...);
Cache::restoreLock('processing', $owner)->release(); $lock->owner(); $lock->forceRelease();
```
```rust
let lock = cache::lock("reports", 10.seconds())?;
if lock.acquire().await? { lock.release().await?; }
let sent: Option<()> = cache::lock("invoices", 2.minutes())?.get(async || { Ok(()) }).await?;
let report: String = cache::lock("reports", 10.seconds())?.block(5.seconds()).get(async || Ok(String::from("..."))).await?;
match lock.block(5.seconds()).await { Ok(()) => ..., Err(e) if e.is::<LockTimeout>() => ..., Err(e) => return Err(e) }
let owner = lock.owner().to_owned();
cache::restore_lock("processing", &self.owner)?.release().await?;
lock.force_release(); lock.refresh().await?; lock.refresh_for(1.minute());
```

### Config / stores
```ini
CACHE_STORE=database   # memory (default if unset) | database | redis | failover | discard
CACHE_PREFIX=          # DB_CACHE_CONNECTION, DB_CACHE_TABLE, DB_CACHE_LOCK_CONNECTION, DB_CACHE_LOCK_TABLE, REDIS_CACHE_CONNECTION, REDIS_CACHE_LOCK_CONNECTION
```
```rust
// database/migrations/0001_01_01_000001_create_cache_table.rs
laravel::cache::tables!();
// src/config/cache.rs
use laravel::config::cache::{Cache, DatabaseStore};
#[config::section]
fn cache(env: &Env) -> Cache { let mut cache = Cache::from_env(env); cache.add_store("reports", DatabaseStore::new().connection("reporting").table("report_cache")); cache }
cache.add_store("failover", StoreConfig::failover(["redis", "database"]));
cache.add_store("memcached", StoreConfig::custom("memcached"));   // .settings(..), definition.settings::<T>()
```
```rust
// custom driver (Cache::extend)
use laravel::cache::Store;
impl Store for MemcachedStore { async fn get(..); async fn put(..); async fn add(..); async fn increment(..); async fn forget(..); async fn flush(..); /* optional: acquire_lock, release_lock, force_release_lock, refresh_lock, lock_owner, compare_and_swap */ }
Application::configure().with_services(|app| { app.cache().extend("memcached", async |_app, _definition| Ok(MemcachedStore { server: "127.0.0.1:11211".into() })); })
```
- **Files:** `src/config/cache.rs` + `mod cache;` in `src/config/mod.rs`; `database/migrations/0001_01_01_000001_create_cache_table.rs`.
- **Gotchas:** every `put` requires a TTL (Duration helpers `10.minutes()` from prelude); values JSON-serialized, typed reads; `get` errors on type mismatch, `remember`/`flexible` treat mismatch as miss; `remember` closure returns `laravel::Result`; `flexible` closure may run after response (move/clone captures); use `laravel::task::spawn` not `tokio::spawn`; dropping a lock doesn't release it (only `get` auto-releases); `LockTimeout` renders 423; locks never fail over; flush ignores prefix; DB cache writes join open transactions; debug logs under `laravel::cache` target.
- Testing: memory store by default, per-test isolated; use time travel for expiry.
- **NOT FOUND:** `Cache::tags()` (NOT FOUND in docs; grep `fn tags|tagged` in cache crate: 0 hits); `Cache::forever` / `rememberForever` / `sear` (NOT FOUND; TTL mandatory); `Cache::lock()->isLocked()` docs (source only: `crates/cache/src/cache/lock.rs` `is_locked`, `is_owned`, `between_attempts`); memcached/dynamodb/file stores (NOT FOUND built-in); `cache()` helper (NOT FOUND).

## Redis  (docs: redis.md)
```toml
laravel-rust = { version = "0.1", features = ["redis"] }
```
```php
Redis::incr("post:$id:views"); Redis::set('name','Taylor'); Redis::get('name'); Redis::lrange('names', 5, 10);
```
```rust
use laravel::redis;
let views = redis::incr(format!("post:{id}:views"), 1).await?;   // isize
redis::set("name", "Taylor").await?;
let name = redis::get("name").await?;                            // Option<String>
let names = redis::lrange("names", 5, 10).await?;
redis::expire("name", 5.minutes()).await?;
```
```php
Redis::connection('reports')->hset(...); Redis::command('CLIENT', ['INFO']);
```
```rust
use laravel::redis::{self, Commands};
let mut reports = redis::connection("reports")?;
reports.hset("report:42", "status", "done").await?;
let mut r = redis::default_connection()?;
let names = r.mget(&["user:1:name", "user:2:name"]).await?;
let info: String = r.command("CLIENT").arg("INFO").await?;
let avatar: Option<Vec<u8>> = laravel::redis::client::AsyncCommands::get(&mut r, "avatar:42").await?;
```
```php
Redis::pipeline(fn ($pipe) => ...); Redis::transaction(fn ($tx) => ...); Redis::eval($lua, 2, 'k1', 'k2');
```
```rust
let () = redis::default_connection()?.pipeline(|pipe| { pipe.set("k", 0).ignore(); }).await?;
let (a, b): (i64, i64) = redis::default_connection()?.transaction(|tx| { tx.incr("user_visits", 1).incr("total_visits", 1); }).await?;
let n: i64 = redis::default_connection()?.eval(r#"..."#).key("first-counter").key("second-counter").await?;  // .arg(..) for ARGV
```
```php
Redis::publish('orders', json_encode([...])); Redis::subscribe(['orders'], fn ($msg) => ...); Redis::psubscribe(['users.*'], ...);
```
```rust
redis::default_connection()?.publish("orders", OrderShipped { id: 42 }).await?;
let mut messages = redis::default_connection()?.subscribe("orders").await?;   // &["a","b"]; psubscribe("users.*")
while let Some(message) = messages.next().await { let o: OrderShipped = message.json()?; }  // channel(), pattern(), body(), text()
let mut worker = redis::default_connection()?.dedicated().await?;
let upload: Option<[String; 2]> = worker.blpop("uploads", 5.0).await?;
```
```rust
// src/config/redis.rs
use laravel::config::redis::{ConnectionConfig, Redis};
#[config::section]
fn redis(env: &Env) -> Redis { let mut redis = Redis::from_env(env); redis.add_connection("reports", ConnectionConfig::new("redis://reports.internal:6379").database(2)); redis }
ConnectionConfig::cluster(["redis://10.0.0.1:6379", "redis://10.0.0.2:6379"])
// runtime: app.resolve::<RedisManager>().await?.add_connection(..); redis::manager().remove_connection(..)
```
- Env: `REDIS_URL` (`redis://`, `rediss://`, `redis+unix://`), `REDIS_DB` (0), `REDIS_CACHE_DB` (1). Connections `default`, `cache`.
- **Gotchas:** feature flag `redis` off by default; typed return values; structured values: serialize yourself (serde_json); no key prefix (share Redis across envs via separate DBs); blocking cmds/`WATCH` need `dedicated()`; pub/sub in a console command; cluster: no pub/sub or blocking, db 0 only; lazy connect; reads retried once on reconnect, writes not; default timeouts 1s connect / 5s response (`.response_timeout(10.seconds())`).
- **NOT FOUND:** `Redis::throttle` / `Redis::funnel` (NOT FOUND in docs; grep throttle/funnel in crates/redis: 0 hits); `Redis::` facade magic `__call` for arbitrary commands (use `command(..).arg(..)`); predis/phpredis client selection, `REDIS_PREFIX` option (NOT FOUND).

## Feature flags (Pennant)  (docs: feature-flags.md)
```php
Feature::define('new-api', fn (User $user) => $user->isStaff() || Lottery::odds(1, 100)->choose());
```
```rust
// src/features.rs
use laravel::feature::flag;
use laravel::lottery::Lottery;
#[flag]
pub fn new_api(user: &User) -> bool { user.is_staff || Lottery::odds(1, 100).draw() }
#[flag(name = "new_api")] pub fn new_servers_api(user: &User) -> bool { ... }      // stored name
#[flag] pub async fn new_editor(user: &User) -> laravel::Result<bool> { ... }      // may take Inject<T>, Section<T>
#[flag(name = "purchase-button")] pub fn purchase_button(user: &User) -> Option<ButtonColor> { Some(...) }  // rich value
#[flag] pub fn holiday_banner(user: Option<&User>) -> bool { ... }                  // guests
#[flag] pub fn maintenance_banner() -> bool { false }                               // app-wide
#[flag] pub fn billing_v2(team: &Team) -> bool { ... }                              // team scope
```
```php
Feature::active('new-api'); Feature::for($team)->active('billing-v2'); Feature::value('purchase-button');
```
```rust
use crate::features;
user.features().active(features::new_api).await?;
user.features().value(features::purchase_button).await?;   // Option<ButtonColor>
team.features().active(features::billing_v2).await?;
let user = auth.user().await?; user.features().active(features::holiday_banner).await?;  // Option<User>
feature::guest::<User>()
feature::active(features::maintenance_banner).await?;
```
```rust
use laravel::feature::{HasFeatures, ScopeKey};
impl HasFeatures for Team { fn feature_key(&self) -> ScopeKey { ScopeKey::new("Team", self.id) } }
```
```php
Feature::activate('new-api'); Feature::for($u)->activate('purchase-button', 'tart-orange'); Feature::deactivate(...); Feature::forget(...);
Feature::activateForEveryone('new-api'); Feature::load(['billing-v2']); Feature::all();
```
```rust
user.features().activate(features::new_api).await?;
user.features().activate_with(features::purchase_button, ButtonColor::TartOrange).await?;
user.features().deactivate(features::new_api).await?;
user.features().forget(features::purchase_button).await?;
feature::deactivate(features::maintenance_banner).await?;
feature::everyone().activate(features::new_api).await?;
feature::everyone().activate_with(features::purchase_button, ButtonColor::SeafoamGreen).await?;
feature::load(features::billing_v2, &teams).await?;
let all = user.features().all().await?;    // JSON keyed by stored name
let flag = feature::find(&input.name).or_abort(404)?;   // AnyFlag; feature::defined()
```
```php
Route::get(...)->middleware(EnsureFeaturesAreActive::using('new-api'));  @feature('new-api') ... @endfeature
```
```rust
use laravel::feature::{RequireFeature, ShareFeatures};
route.get("/api/servers", servers::index).middleware(RequireFeature::new(features::new_api));      // 400 if inactive
RequireFeature::new(features::new_api).otherwise(async || Redirect::to("/upgrade"))
.with_middleware(|middleware, _| { middleware.web(|web| { web.append(ShareFeatures::<User>::new()); }); })
```
```jinja
{% if feature("new_api") %}...{% endif %}  {% if feature("purchase-button") == "tart-orange" %}...{% endif %}
```
```rust
// migration database/migrations/2026_01_01_000000_create_features_table.rs
laravel::feature::table!();
// custom store: impl laravel::feature::FeatureStore { get_many, add, set, update_all, forget, purge, stored_names } (+ optional defined_for)
.with_services(|app| { app.features().extend("redis", |_app| async { Ok(RedisFeatureStore) }); })
// tests
feature::fake(features::new_api, true);
feature::fake(features::purchase_button, Some(ButtonColor::TartOrange));
feature::fake_using(features::new_api, |user| user.id == 1);
Lottery::always_win(); Lottery::always_lose();
```
- Env: `FEATURE_STORE` (`database` | `memory` | custom), `DB_FEATURE_CONNECTION`, `DB_FEATURE_TABLE` (`features`).
- **Gotchas:** `#[flag]` generates a unit struct named like the fn: `let new_api = ...active(new_api)` won't compile, reference `features::new_api`; flags auto-discovered (no `Feature::define` in a provider); typed per scope (team flag on User = compile error); rich values = `Option<T>` with `T: Serialize + Deserialize + Clone`, `None` = inactive; `features` table not created by default; `everyone()` only updates stored rows; `RequireFeature` returns 400 and supports user + app-wide only; undeserializable stored value re-runs the flag.
- **NOT FOUND:** `Feature::someAreActive` / `allAreActive` / `Feature::when` / `Feature::unless` (NOT FOUND in docs; grep 0 hits); class-based features with `resolve()` (n/a, use `#[flag]` fns); `Feature::for([$a,$b])` multi-scope arrays (only `feature::load`); `Feature::purge` programmatic (CLI `feature:purge`; store-level `purge`); `Feature::discover()` (automatic); events `FeatureResolved` etc. (NOT FOUND).

## File storage  (docs: filesystem.md)
```php
Storage::put('reports/monthly.csv', $csv); Storage::disk('s3')->put(...); Storage::get('x'); Storage::json('settings.json');
```
```rust
use laravel::storage;
storage::put("reports/monthly.csv", "name,total\nTaylor,42\n").await?;
storage::disk("s3")?.put("reports/monthly.csv", "...").await?;
let contents = storage::get("reports/monthly.csv").await?;              // Bytes, 8 MiB cap
let settings: Settings = storage::json("settings.json").await?;
let big = storage::get_with_limit("exports/orders.csv", 32 * 1024 * 1024).await?;
let mut file = storage::read_stream("exports/orders.csv").await?; while let Some(c) = file.stream.try_next().await? {}
storage::exists("p").await?; storage::missing("p").await?;
```
```php
return Storage::download('invoices/1.pdf', 'Invoice.pdf'); return Storage::response('x.pdf');
Storage::url('avatars/1.png'); Storage::temporaryUrl('invoices/1.pdf', now()->addMinutes(5)); Storage::temporaryUploadUrl(...);
Storage::size(); Storage::lastModified(); Storage::mimeType();
```
```rust
use laravel::storage::{self, Bytes, FileResponse, NotFound};
Ok(storage::download(&format!("invoices/{id}.pdf"))?.name("Invoice.pdf"))    // -> FileResponse; storage::response(..) inline
let url = storage::disk("public")?.url("avatars/1.png").await?;
let url = storage::temporary_url("invoices/1.pdf", 5.minutes()).await?;
let upload = storage::temporary_upload_url("incoming/video.mp4", 5.minutes()).await?;  // .url, .method, .headers
storage::size(p).await?; storage::last_modified(p).await?; storage::mime_type(p).await?; storage::metadata(p).await?; // .size .content_type .last_modified
match storage::get(&path).await { Err(e) if e.is::<NotFound>() => Err(laravel::abort(404)), c => c }
```
```php
Storage::copy($a,$b); Storage::move($a,$b); Storage::delete($p); Storage::files('reports'); Storage::allFiles(); Storage::directories(); Storage::makeDirectory(); Storage::deleteDirectory(); Storage::writeStream(...);
```
```rust
storage::copy("reports/annual.pdf", "archive/annual.pdf").await?;    // move_to
local.copy_to_disk(&s3, "reports/annual.pdf").await?;                // move_to_disk, copy_to_disk_as, move_to_disk_as
storage::delete("avatars/1.png").await?;
let reports: Vec<String> = storage::files("reports")?.try_collect().await?;   // all_files, directories, all_directories
storage::make_directory("reports/2026").await?; storage::delete_directory("reports/2025").await?;
storage::disk("s3")?.write_stream("exports/orders.csv", export.chunks()).await?;
let imports = storage::build(LocalDisk::new("/var/imports"))?;       // Storage::build
```
```php
$path = $request->file('avatar')->store('avatars', 'public'); ->storeAs('avatars', "{$id}.png", 'public');
```
```rust
use laravel::http::UploadedFile;
#[laravel::input] #[validate(authenticated)]
pub struct UpdateAvatar { #[validate(required, image, max_kilobytes(2048))] avatar: UploadedFile }
let path = form.avatar.store("avatars").disk("public").await?;
let ext = form.avatar.extension().unwrap_or("png");
form.avatar.store_as("avatars", format!("{}.{ext}", user.id)).disk("public").await?;
```
```rust
// src/config/filesystems.rs
use laravel::config::filesystems::{Filesystems, LocalDisk, S3Disk, LaravelCloudDisk, ReadThroughDisk};
#[config::section]
fn filesystems(env: &Env) -> Filesystems {
    let mut filesystems = Filesystems::from_env(env);
    filesystems.add_disk("images", LocalDisk::new("storage/app/images").mount("/images").public());
    filesystems.add_disk("documents", S3Disk::new("acme-documents", "eu-west-1").credentials(k, s).endpoint("..").path_style().public_url(".."));
    filesystems.add_disk("uploads", ReadThroughDisk::new("s3", "local"));   // .throw_on_promotion_failure(), .without_promotion()
    filesystems
}
// tests
let disk = storage::fake("public")?; disk.assert_exists(&path).await;  // assert_missing, assert_contents
app.post("/avatar").acting_as(&user).attach("avatar", Attachment::from_path("tests/fixtures/avatar.png")).await;
```
- Disks: `local` (`storage/app/private`, default), `public` (`storage/app/public`, served at `/storage`), `s3`. Env: `FILESYSTEM_DISK`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_DEFAULT_REGION`, `AWS_BUCKET`, `AWS_ENDPOINT`, `AWS_USE_PATH_STYLE_ENDPOINT`, `AWS_URL`. Cargo feature `s3`.
- **Gotchas:** no `storage:link` (public disk served directly at `/storage`); paths with leading `/` or `..` -> `storage::InvalidPath`; `NotFound` from handler = 500 unless mapped to 404; `extension()` inspects bytes, never `store_as` with `client_name`; `mime_type` not for security; uploads cleaned after request; Laravel Cloud buckets auto-registered by disk name; Laravel never touches ACLs.
- **NOT FOUND:** `Storage::append` / `prepend` (NOT FOUND in docs; no `fn append` in storage); per-file visibility `setVisibility`/`getVisibility`/`putFile(..,'public')` (NOT FOUND; visibility is per-disk/bucket); `Storage::putFile`/`putFileAs` (source only: `crates/http/src/storage.rs` `put_file`, `put_file_as`); `directoryExists` (source only: `crates/http/src/storage.rs` `directory_exists`); FTP/SFTP drivers, `Storage::extend` custom drivers (NOT FOUND in docs); `Storage::readStream` returning PHP resource (n/a).

## HTTP client  (docs: http-client.md)
```php
$r = Http::get('https://example.com/users'); $r->json(); $r->status(); $r->successful(); $r->header('x');
```
```rust
use laravel::http::client;
let response = client::get("https://example.com/users").await?;   // also post, put, patch, delete, head
let user: GitHubUser = client::get(url).await?.json()?;             // json/text sync; status(), successful(), failed(), client_error(), server_error(), redirect(), header(), headers(), url(), bytes()
```
```php
Http::post($u, ['name'=>'Steve']); Http::get($u, ['name'=>'Taylor']); Http::asForm()->post(...); Http::withBody($b,'text/plain')->put(...); Http::attach('report', $c, 'q3.pdf')->post(...);
```
```rust
client::post(u).json(json!({ "name": "Steve" })).await?;
client::get(u).query([("name", "Taylor"), ("role", "admin")]).await?;      // or json!/Serialize struct
client::post(u).form([("name", "Sara")]).await?;
client::put(u).body("Remember the milk.", "text/plain").await?;
client::put(u).body_file("storage/app/backup.zip", "application/zip").await?;
client::post(u).attach("report", Attachment::from_path("storage/app/reports/q3.pdf")).form([("quarter", "Q3")]).await?;
Attachment::from_data(bytes, "avatar.png"); Attachment::from_path(p).named("export.csv").mime("text/csv");
client::post(u).attach("photo", &form.photo).await?;   // forward UploadedFile
```
```php
Http::withHeaders([...])->withToken($t)->withBasicAuth($u,$p)->acceptJson()->accept('text/csv')->timeout(3)->connectTimeout(..)->withUrlParameters([...])->baseUrl(...)
```
```rust
client::post(u).headers([("x-tenant", "acme")]).header("idempotency-key", "user-1234").await?;
client::get(u).token("your-token").await?; client::get(u).basic_auth("taylor@laravel.com", "secret").await?;
client::get(u).accept_json().await?; client::get(u).accept("text/csv").await?;
client::get(u).timeout(3.seconds()).await?;
client::get("https://api.github.com/repos/{owner}/{repo}").url_parameters([("owner", "laravel"), ("repo", "framework")]).await?;   // {+name} unencoded
fn github(config: &GitHub) -> PendingRequest { client::base_url("https://api.github.com").token(&config.token).accept_json().ensure_successful() }
```
```php
Http::retry(3, 100)->post(...); Http::retry(3, 100, fn ($e) => $e instanceof ConnectionException); ->throw();
```
```rust
use laravel::http::client::{Backoff, Error};
client::post(u).retry(3, 100.milliseconds()).await?;
client::get(u).retry(5, Backoff::exponential(100.milliseconds())).await?;
client::get(u).timeout(2.seconds()).retry(5, Backoff::exponential(200.milliseconds())).total_timeout(5.seconds()).await?;
client::get(u).retry(3, 100.milliseconds()).retry_when(|error, _attempt| matches!(error, Error::Connection(_))).await?;
client::get(u).ensure_successful().await?;   // response.ensure_successful()?
match req.await { Err(Error::Connection(e)) if e.is_timeout() => .., Err(Error::Status(r)) if r.status() == 404 => .., .. }   // + Error::Decode, Error::Invalid
```
```php
Http::pool(fn (Pool $pool) => [$pool->get($a), $pool->get($b)]);
```
```rust
let (repo, release) = task::try_join!(client::get(a).send(), client::get(b).send())?;
let responses: Vec<_> = stream::iter(orgs).map(|org| client::get("https://api.github.com/orgs/{org}").url_parameters([("org", org)]).send()).buffered(5).collect().await;
```
```rust
// streaming / SSE (PHP: ->withOptions(['stream'=>true]))
let mut chunks = client::get(u).ensure_successful().stream().await?.chunks();   // StreamedResponse: chunks(), events(), into_response()
let mut events = client::post(u).json(..).stream().await?.events();              // event.data(), event.json()
```
```php
Http::globalOptions([...]); Http::globalRequestMiddleware(...); Http::withOptions(['verify' => ...]);
```
```rust
use laravel::http::client::{Client, reqwest};
.with_services(|app| { app.instance(Client::new().timeout(10.seconds()).connect_timeout(5.seconds()).user_agent("Acme/1.0")
    .before_sending(|request| request.header("x-tenant", "acme"))
    .after_response(|response| { tracing::debug!(status = %response.status(), "API response"); })); })
Client::new().configure_transport(|transport| transport.redirect(reqwest::redirect::Policy::none()))   // per-request too
// dedicated client: field `http: Client` in a service (src/services/reports.rs), app.instance(ReportsClient::new()), inject via Inject<ReportsClient>
```
```php
Http::fake(['github.com/*' => Http::response([...], 200), '*' => Http::response('Hello')]); Http::sequence()->push(...)->whenEmpty(...);
Http::assertSent(fn (Request $r) => ...); Http::assertNotSent(...); Http::assertSentCount(5); Http::assertNothingSent(); Http::preventStrayRequests(); Http::allowStrayRequests([...]); Http::failedConnection();
```
```rust
let http = client::fake()
    .with("api.github.com/users/*", json!({ "login": "taylorotwell" }))
    .with("api.stripe.com/*", client::response().status(402).json(json!({ "error": "card_declined" })))
    .with("example.com/health", 503)
    .with("api.github.com/*", client::failed_connection())
    .with("api.github.com/*", client::sequence().push(client::failed_connection()).push(503).when_empty(404))
    .with("api.example.com/*", |request: &Request| if request.has_header("authorization", "Bearer secret") { 200 } else { 401 })
    .prevent_stray_requests();                 // or .allow_stray_requests(["http://127.0.0.1:5000/*"])
http.assert_sent(|r| r.method() == Method::POST && r.url() == "https://example.com/users" && r.data()["name"] == "Taylor");
http.assert_not_sent(|r| r.url().contains("/posts")); http.assert_sent_count(5); http.assert_nothing_sent();
http.sent(); http.recorded();   // Request: method(), url(), header(), has_header(), headers(), body(), data(), json::<T>(), files(), has_file()
```
- **Files:** `src/config/services.rs` (`#[derive(Clone, Section)] pub struct GitHub { #[env("GITHUB_TOKEN", required)] pub token: String }`), `src/app.rs` (`app.instance(Client::new()...)`), `src/services/*.rs` for dedicated clients.
- **Gotchas:** 4xx/5xx are `Ok(response)` unless `ensure_successful` (like PHP without `throw()`); body buffered on await so `json()`/`text()` are sync; defaults 30s timeout / 10s connect / UA `Laravel-Rust/<version>`; `Retry-After` honoured within timeout budget; use `laravel::task::spawn` not `tokio::spawn`; fake handle must stay alive (drop = live network); unmatched fake = empty 200; exhausted sequence -> `Error::Invalid`; fakes intercept dedicated `Client`s but not third-party SDKs; `Authorization`/`Cookie` redacted; logs at `laravel::http::client` target; forward `UploadedFile` inside the handler (temp files cleaned).
- **NOT FOUND:** `Http::macro` (NOT FOUND in docs; grep `fn macro`: 0 hits; use a fn returning `PendingRequest` or a service); `Http::pool` as such (use `task::try_join!` / `.buffered`); `withDigestAuth` (NOT FOUND in client crate); `assertSentInOrder` (NOT FOUND); `Http::withCookies`, `->sink()`, `dd()/dump()` (NOT FOUND in docs); `Http::response()` facade-level events `ResponseReceived` (NOT FOUND; use `after_response`).


---

# Part: Async & messaging

## Queues: config & drivers  (docs: queues.md)
```php
// .env QUEUE_CONNECTION=redis ; config/queue.php connections
```
```rust
// .env: QUEUE_CONNECTION=database|redis|sqs|cloud|sync|discard (default database)
// Cargo.toml: laravel-rust = { version = "0.1", features = ["database-postgres", "redis"] }  // or "sqs"
// src/config/queue.rs
use laravel::config::queue::{DatabaseQueue, Queue};
use laravel::config::{self, Env};
#[config::section]
fn queue(env: &Env) -> Queue {
    let mut queue = Queue::from_env(env);
    queue.add_connection("reports", DatabaseQueue::new().connection("reporting").table("report_jobs").queue("reports"));
    queue
}
// Redis blocking pop:
queue.add_connection("redis", RedisQueue::from_env(env).block_for(5.seconds())); // laravel::config::queue::RedisQueue
// discard failed jobs:
queue.failed = FailedJobs::Discard; // laravel::config::queue::FailedJobs
```
```php
php artisan queue:table / queue:failed-table / queue:batches-table
```
```rust
// database/migrations/0001_01_01_000002_create_jobs_table.rs  (jobs, failed_jobs, job_batches, job_batch_jobs)
laravel::queue::tables!();
```
- **Files:** `src/config/queue.rs` + `mod queue;` in `src/config/mod.rs`; migration `database/migrations/0001_01_01_000002_create_jobs_table.rs`.
- **Env:** `DB_QUEUE_CONNECTION`, `DB_QUEUE_TABLE`, `DB_QUEUE`, `REDIS_QUEUE_CONNECTION`, `REDIS_QUEUE`, `DB_QUEUE_FAILED_CONNECTION`, `DB_QUEUE_FAILED_TABLE`; SQS: `AWS_DEFAULT_REGION`, `SQS_PREFIX`, `SQS_SUFFIX`, `SQS_QUEUE`, `AWS_ENDPOINT_URL_SQS`, `SQS_OVERFLOW_ENABLED`, `SQS_OVERFLOW_STORE`; Cloud: `CLOUD_QUEUE_OVERFLOW_ENABLED`, `CLOUD_QUEUE_OVERFLOW_STORE`.
- **Gotchas:** drivers are Cargo features (`redis`, `sqs`); `cloud` driver = Laravel Cloud managed queues (needs `sqs` feature), failed jobs live in Cloud dashboard not `failed_jobs`. No queue-key prefix on Redis: separate apps need separate Redis servers; keep queues on a different Redis DB than cache. SQS queues are not auto-created. Tests force `sync` connection.
- **Custom driver:** implement `laravel::queue::{Driver, ReservedJob}` (`push`, `reserve`, `clear`; `queue`, `payload`, `attempts`, `renew`, `delete`, `release` returning `Reservation::Held|Lost`), register `app.queue().extend("cloudflare", async |_app, definition| ...)` in `ServiceProvider::register`, connect via `ConnectionConfig::custom("cloudflare").queue(..).settings(..)`.

## Queues: defining & dispatching jobs  (docs: queues.md)
```php
class ProcessPodcast implements ShouldQueue { use Queueable; public function __construct(public Podcast $podcast) {} public function handle(AudioProcessor $p) {...} }
```
```rust
// src/jobs/process_podcast.rs
use laravel::container::Inject;
use laravel::queue::{Queueable, job};
#[derive(Queueable)]
pub struct ProcessPodcast { pub podcast: Podcast }   // model field: only PK serialized, reloaded on worker
#[job]
impl ProcessPodcast {
    async fn handle(self, processor: Inject<AudioProcessor>) -> laravel::Result<()> {
        processor.process(&self.podcast).await?;
        Ok(())
    }
}
```
```php
ProcessPodcast::dispatch($podcast)->onConnection('redis')->onQueue('podcasts')->delay(now()->addMinutes(10));
```
```rust
let job_id = ProcessPodcast { podcast }.dispatch().on_connection("redis").on_queue("podcasts").delay(10.minutes()).await?;
```
```php
ProcessPodcast::dispatchSync($podcast);
```
```rust
ProcessPodcast { podcast }.dispatch_sync().await?;
```
```php
Queue::bulk([new A, new B], queue: 'notifications');
```
```rust
queue::bulk(jobs).on_queue("notifications").await?; // use laravel::queue; returns Vec<JobId>
```
```php
public $queue = 'podcasts'; public $tries = 3; public $backoff = [10, 60]; public $timeout = 120; public function retryUntil() {...}; public $maxExceptions = 3;
```
```rust
#[job(queue = "podcasts", tries = 3, backoff = [10.seconds(), 1.minutes()], timeout = 2.minutes())]
#[job(retry_for = 1.hours(), max_errors = 3)]
#[job(name = "podcasts.process")]          // stable payload name (default = module path app::jobs::ProcessPodcast)
#[job(fail_when_missing_models)]           // vs. PHP $deleteWhenMissingModels (Rust default = delete)
```
```php
// SQS FIFO
ShipOrder::dispatch($id)->onQueue('orders.fifo')->onGroup("customer-{$id}");
```
```rust
ShipOrder { order_id }.dispatch().on_queue("orders.fifo").on_group(format!("customer-{}", order.customer_id)).deduplication_id(format!("ship-order-{order_id}")).await?;
```
- **Files:** any module, conventionally `src/jobs/`; auto-discovered (no registration).
- **Gotchas:** `handle(self, ...)` consumes self; args may be `Inject<T>`, `Section<T>`, `&Attempt` in any order. Default `tries = 1` (no retries), default timeout 60s. Timeout cancels at next `.await` only: put CPU/blocking work in `task::spawn_blocking`. Dispatch inside `db::transaction` defers push until commit (always "after commit", no opt-in); `dispatch_sync` runs immediately even inside tx. `delay` accepts span, `Timestamp`, `ZonedDateTime`. Relationships not serialized: `self.podcast.load(Podcast::episodes).await?`. Add new fields with `#[serde(default)]`, renames with `#[serde(alias = "...")]`; new model fields must be `Option`/`Vec`. Context values (tenant etc.) propagate to the job. Errors via `laravel::Result`, panics count as failures. SQS FIFO has no per-message delay.
- **Debounce (Rust-only):** `#[job(debounce_for = 30.seconds(), max_wait = 2.minutes())]` + `fn debounce_id(&self) -> i64` (needs shared cache).

## Queues: inside a job, failures, middleware  (docs: queues.md)
```php
$this->attempts(); $this->job->getJobId(); $this->release(30); $this->delete(); $this->fail($e);
```
```rust
use laravel::queue::{Attempt, job};
async fn handle(self, attempt: &Attempt) -> laravel::Result<()> {
    attempt.number(); attempt.id(); attempt.name(); attempt.connection(); attempt.queue();
    attempt.release(30.seconds()); return Ok(());   // also attempt.delete(); attempt.fail(error);
}
```
```php
public function failed(?Throwable $e) {...}
```
```rust
async fn failed(self, error: &laravel::Error) -> laravel::Result<()> { /* fresh deserialized instance */ Ok(()) }
```
```php
public function middleware() { return [new RateLimited('mail'), new WithoutOverlapping($id)]; }
```
```rust
use laravel::queue::{Attempt, IntoMiddleware, MiddlewareGroup, Next, middleware};
use laravel::rate_limit::{self, Limit};
#[middleware]
pub async fn mail_rate_limit(next: Next) -> laravel::Result<()> {
    rate_limit::attempt("mail", Limit::per_second(14)).await??;
    next.run().await
}
#[middleware]
pub async fn skip_unverified_users(attempt: &Attempt, next: Next, user_id: i64) -> laravel::Result<()> { /* params after next = caller args */ next.run().await }
// in #[job] impl:
fn middleware(&self) -> impl IntoMiddleware { (skip_unverified_users(self.user_id), mail_rate_limit, self.retry_errors.then_some(release_on_error)) }
pub fn mail() -> MiddlewareGroup { MiddlewareGroup::new().with(mail_rate_limit).with(release_on_error) }
```
- **Gotchas:** lifecycle calls (`release`/`delete`/`fail`) apply only when `handle` returns `Ok(())`; returning `Err` fails the attempt. Returning `TooManyAttempts` (rate limit) auto-releases. Releases count toward `tries`, so pair `retry_for` + `max_errors`. Overlap prevention = build your own middleware around a cache lock (no built-in `WithoutOverlapping` job middleware). Middleware runs on `sync` and in test attempts; `timeout` covers middleware + handle.

## Queues: chains & batches  (docs: queues.md)
```php
Bus::chain([new A, new B, new C])->onConnection('redis')->onQueue('podcasts')->catch(fn($e) => ...)->dispatch();
```
```rust
use laravel::queue;
queue::chain((ProcessPodcast { podcast: podcast.clone() }, OptimizePodcast { podcast_id: podcast.id }))
    .on_connection("redis").on_queue("podcasts")
    .catch(PodcastFailed { podcast_id: podcast.id })
    .await?;
let mut chain = queue::chain(ProcessPodcast { podcast: podcast.clone() });
chain = chain.then(TranscribePodcast { podcast_id: podcast.id });
// from inside a job:
attempt.prepend_to_chain(TranscribePodcast { .. }); attempt.append_to_chain((NotifyHosts { .. }, UpdatePodcastFeed { .. }));
```
```rust
// callback = Queueable struct + #[callback] impl (closures not serializable)
use laravel::queue::{Queueable, callback};
#[derive(Queueable)] pub struct PodcastFailed { pub podcast_id: i64 }
#[callback]
impl PodcastFailed { async fn catch(self, error: &laravel::Error) -> laravel::Result<()> { Ok(()) } }
```
```php
Bus::batch([...])->name('Import CSV')->then(...)->catch(...)->finally(...)->allowFailures()->dispatch();
Bus::findBatch($id); $batch->progress(); $this->batch()->add([...]); $batch->cancel();
```
```rust
let batch_id = queue::batch([ImportCsv { import_id, rows: 1..=100 }, ImportCsv { import_id, rows: 101..=200 }])
    .name("Import CSV").then(ImportFinished { import_id }).catch(ImportFinished { import_id }).allow_failures().await?;
#[callback] async fn log_import(import_id: i64, batch: &Batch) { /* fn-style callback */ }
queue::batch(jobs).finally(log_import(import_id)).await?;
let batch = queue::find_batch(batch_id).await?.or_abort(404)?;   // Batch: Serialize; progress, total_jobs, pending_jobs, failed_jobs, is_finished, is_cancelled
attempt.add_to_batch(jobs); attempt.cancel_batch(); queue::cancel_batch(batch_id).await?;
queue::batch((queue::chain(A).then(B), queue::chain(C).then(D))).then(ReleaseFinished).await?; // chains in batch
queue::chain(FlushPodcastCache).then(queue::batch([..])).await?;                            // batch in chain
```
- **Gotchas:** callbacks are `#[callback]` structs/fns (methods `then`, `catch`, `finally`, optional `&Batch`, `&laravel::Error`), run inline, not retried. Batch records always on default DB connection. A job deleted for missing models ends chain without `catch`. Make chain jobs idempotent. `queue:retry-batch` only for `allow_failures` batches.

## Queues: workers & failed jobs  (docs: queues.md)
```php
php artisan queue:work redis --queue=high,default --sleep=3 --max-jobs=1000 --max-time=3600 --stop-when-empty
```
```rust
// laravel queue:work redis --queue=high,default --concurrency=8 --sleep=3 --max-jobs=1000 --max-time=3600 --stop-when-empty
if let Some(sizes) = queue::manager().sizes("database", "emails").await? { sizes.pending; sizes.reserved; sizes.delayed; sizes.total(); }
```
```rust
// listen to worker events (laravel::queue::events)
use laravel::queue::events::{JobProcessed, JobFailed};
#[listener]
pub async fn warn_about_slow_jobs(event: Event<JobProcessed>) -> laravel::Result<()> { event.duration; event.outcome; event.job.name; Ok(()) }
// event.error.is::<JobTimedOut>() / is::<MissingModels>() / downcast_ref::<E>()
```
- **Gotchas:** worker = compiled binary (`/srv/app/app queue:work --concurrency=4` under systemd/Supervisor); restart on every deploy (`queue:restart`). `--concurrency` is in-process async concurrency. SIGTERM drains in-flight jobs; stop timeout > 2x longest `timeout`. Crashed worker's jobs reclaimed ~1 min later. `npm run dev` / `laravel dev` runs server+worker+Vite with auto-rebuild. Workers also run ticks. Restart/pause/debounce/max_errors state needs shared cache (`database`/`redis`). Outcomes: `Succeeded`, `Released`, `Deleted`, `Debounced`, `MissingModels`, `Retrying`, `Failed`. `sync`/`dispatch_sync` fire no events.

## Queues: testing  (docs: queues.md)
```php
Queue::fake(); Queue::assertPushed(ProcessPodcast::class, fn($job) => ...); Bus::assertChained([...]); Bus::assertBatched(fn($b) => ...);
```
```rust
let queue = queue::fake();                 // .only::<T>() / .except::<T>()
queue.assert_pushed::<ProcessPodcast>(); queue.assert_pushed_times::<ProcessPodcast>(1);
queue.assert_pushed_where::<ProcessPodcast>(|job| job.queue() == "default" && job.delay() == 10.minutes());
queue.assert_not_pushed::<T>(); queue.assert_nothing_pushed();
queue.assert_chained::<(ShipOrder, RecordShipment, UpdateInventory)>();
queue.assert_batched(|batch| batch.name() == Some("Import CSV") && batch.jobs().len() == 3); queue.assert_nothing_batched();
app.job(ProcessPodcast { podcast }).await.assert_released_after(30.seconds());   // .attempt(n), assert_succeeded/released/deleted/failed/failed_with::<E>()
app.job(ImportCsv { rows: 1..=100 }).in_batch().await.added_to_batch();         // assert_batch_cancelled()
app.callback(ImportFinished { import_id: 7 }).total_jobs(3).then().await?;
```

## Workflows (Rust-only durable functions)  (docs: workflows.md)
```php
// no PHP Laravel equivalent (closest: chained delayed jobs + status columns, or Laravel Workflow package)
```
```rust
// src/workflows/onboard_user.rs
use laravel::queue::Queueable;
use laravel::time::ToSpan;
use laravel::workflow::{Run, workflow};
#[derive(Queueable)]
pub struct OnboardUser { pub user_id: i64 }
#[workflow(name = "users.onboard", queue = "workflows")]
impl OnboardUser {
    async fn handle(self, run: &Run) -> laravel::Result<()> {
        run.step("send welcome email", self.send_welcome_email()).await?;
        run.sleep(3.days()).await?;
        if run.step("count projects", self.count_projects()).await? == 0 {
            run.step("send tips", self.send_tips()).await?;
        }
        Ok(())
    }
    async fn failed(self, error: &laravel::Error, slack: Inject<Slack>) { /* once on permanent failure */ }
}
// start (like dispatch):
let run_id = OnboardUser { user_id: user.id }.start().on_connection("redis").on_queue("workflows").delay(1.hours())
    .attribute("tenant", "acme").claim("orders.42.charged").purge_when_finished().await?;
let started = ApproveExpense { expense_id }.start().unique(format!("expenses.{expense_id}")).await?; // Started::New|Existing|Pending, started.id()
// steps:
run.step("charge card", self.charge_card()).tries(5).backoff([10.seconds(), 1.minutes()]).timeout(30.seconds()).await?;
Err(workflow::retry_after(seconds.seconds(), CrmBusy)); self.gateway.charge(id).await.map_err(workflow::fatal);
let step = workflow::current_step(); step.key(); step.attempt();   // idempotency key
let (a, b) = task::try_join!(run.step("count projects", ..), run.step("count teammates", ..))?;
run.sleep(1.hours()).named("trial grace period").await?; run.sleep_until(self.trial_ends_at).await?;
run.set_attribute("phase", "shipping"); run.id(); run.started_at();
// waits / resumes:
let d = run.wait_for::<Decision>(format!("expenses.{}.decision", self.expense_id)).timeout(3.days()).await?; // Option<T> with timeout
workflow::resume(token, Decision::Approved).await?;      // Resumed::Delivered|NotFound|Pending
workflow::waiting_for(token).await?;                       // Option<RunInfo>
pub fn decision(id: i64) -> Token<Decision> { Token::new(format!("expenses.{id}.decision")) } // typed tokens
workflow::resume_url(&token, Decision::Approved)?.expires(3.days()).respond(expenses::decided, 42)?; // handler takes Resume<Decision>
workflow::webhook_url(&token)?.to_string();
let mut votes = run.inbox_for::<Vote>(token); while let Some(v) = votes.next().timeout(5.days()).await? { .. }
// inspect / cancel:
workflow::find(run_id).await?.or_abort(404)?;  // RunInfo: status(), steps(), output::<T>(), error(), attributes(), waiting_for(), purged()
workflow::cancel(run_id).reason("...").await?;
```
- **Files:** `src/workflows/`; migration `database/migrations/2026_01_01_000000_create_workflow_tables.rs` with `laravel::workflow::tables!();` (tables `workflow_runs`, `workflow_steps`, `workflow_waits`, `workflow_resumes`, `workflow_attributes`); optional `src/config/workflow.rs` (`Workflow::from_env`, `add_store("database", DatabaseStore::new().connection("workflows"))`).
- **Env:** `WORKFLOW_STORE` (`database` default, `memory` in tests), `DB_WORKFLOW_CONNECTION`.
- **Gotchas:** `handle` replays from top each advance: all I/O inside `run.step`; branch only on inputs/recorded results; unique step names/tokens; no `task::select!`/spawn around steps. Step default: 3 tries, backoff 10s,1m. Needs delay-capable queue (not SQS FIFO). Renaming a step re-runs it; changing output type needs serde compat. `RunId` binds as `uuid` column. Events `laravel::workflow::events::{RunCompleted, RunFailed, RunCancelled}`. Custom store: implement `laravel::workflow::store::Store`, register `app.workflow().extend("dynamodb", ..)`, `StoreConfig::custom("dynamodb")`.
- **Testing:** `workflow::fake()` (`assert_started`, `assert_started_where`, `assert_started_times`, `assert_nothing_started`); `app.workflow(X{..}).with_step("charge card", Receipt{..}).claim(..).await` → `run.assert_sleeping()`, `app.travel(3.days())`, `run.advance().await`, `assert_completed`, `assert_completed_with`, `assert_failed`, `assert_failed_with`, `assert_retrying`, `assert_step_ran`, `assert_step_not_ran`, `assert_step_tries`, `assert_waiting_for(token)`, `run.resume(token, value)`.

## Events & listeners  (docs: events.md)
```php
class OrderPlaced { use Dispatchable; public function __construct(public int $orderId, public string $email) {} }
```
```rust
// src/events/
use laravel::event::Event;
#[derive(Event)]
pub struct OrderPlaced { pub order_id: i64, pub email: String, pub total: i64 }  // owned values only
```
```php
class SendReceipt { public function handle(OrderPlaced $event) {...} }  // + auto discovery
```
```rust
// src/listeners/
use laravel::event::{Event, listener};
#[listener]
pub async fn send_receipt(event: Event<OrderPlaced>) -> laravel::Result<()> {   // + Inject<T>, Section<T>
    mail::to(&event.email).send(OrderReceipt { order_id: event.order_id }).await?;
    Ok(())
}
```
```php
Event::listen(OrderPlaced::class, fn($e) => ...);
```
```rust
// src/app.rs
Application::configure().with_events(|events, _config| {
    events.listen(async |event: Event<OrderPlaced>| { tracing::info!(order_id = event.order_id, "Order placed"); });
    events.listen_at_dispatch(reserve_stock);
    events.discover(env!("CARGO_CRATE_NAME"));   // only if lib crate not named `app`
})
// package provider: app.events().discover(env!("CARGO_CRATE_NAME")); app.events().listen(..)
```
```php
OrderPlaced::dispatch($order->id, $user->email); event(new OrderPlaced(...));
```
```rust
OrderPlaced { order_id: order.id, email: user.email.clone(), total }.dispatch().await?;
OrderPlaced { .. }.dispatch_background()?;     // in-process task, no await, errors auto-reported, not durable
if let Err(error) = event.dispatch().await { laravel::report(error); }
```
```php
class SendReceipt implements ShouldQueue { public $connection='redis'; public $queue='emails'; public $delay=600; public $tries=3; public function shouldQueue(OrderPlaced $e) {...} public function failed(...) {...} }
```
```rust
#[derive(Event, Queueable)] pub struct OrderPlaced { .. }   // event must be Queueable
#[listener(queued, connection = "redis", queue = "emails", delay = 10.minutes(), tries = 3, backoff = 1.minutes(), name = "app::listeners::send_receipt")]
pub async fn send_receipt(event: Event<OrderPlaced>) -> laravel::Result<()> { .. }
pub struct RewardGiftCard;
#[listener(queued, queue = "rewards", tries = 3)]
impl RewardGiftCard {
    fn should_queue(event: &OrderPlaced) -> bool { event.total >= 5000 }
    async fn handle(event: Event<OrderPlaced>) -> laravel::Result<()> { Ok(()) }
    async fn failed(event: Event<OrderPlaced>, error: &laravel::Error) { }
    // also: fn middleware(&T), fn debounce_id(&T)
}
#[listener(queued, debounce_for = 1.minutes(), max_wait = 5.minutes())]  // debounced listener
```
```php
// ShouldHandleEventsAfterCommit
```
```rust
// default: inside db::transaction listeners run after commit (errors -> AfterCommitError from db::transaction)
#[listener(at_dispatch)] pub async fn reserve_stock(event: Event<OrderPlaced>) -> laravel::Result<()> { .. } // runs in-tx
#[event(at_dispatch)]  // on the event struct: all listeners at dispatch
```
```php
Event::fake([OrderPlaced::class]); Event::assertDispatched(OrderPlaced::class, fn($e) => ...);
```
```rust
let events = event::fake();           // .only::<T>() / .except::<T>()
events.assert_dispatched::<OrderPlaced>(); events.assert_dispatched_where::<OrderPlaced>(|e| e.total == 2500);
events.assert_dispatched_times::<OrderPlaced>(1); events.assert_not_dispatched::<T>(); events.assert_nothing_dispatched(); events.dispatched::<OrderPlaced>();
app.listener(send_receipt, OrderPlaced { .. }).await?;
queue.assert_pushed_where::<Queued<send_receipt>>(|job| job.queue() == "emails");   // use laravel::event::Queued
app.job(Queued::<send_receipt>::new(OrderPlaced { .. })).await.assert_succeeded();
```
- **Files:** `src/events/`, `src/listeners/` (module must be declared in `src/lib.rs`, `pub mod listeners`), manual registration in `src/app.rs` `with_events`.
- **Gotchas:** listeners are free async fns (or unit-struct impls for queued hooks), discovered at boot from crate `app` via `#[listener]`. Do NOT also pass a `#[listener]` fn to `events.listen` (runs twice). `dispatch` runs listeners sequentially; first error stops the rest and is returned. Queued listener job name = module path. Model events: `laravel::model::Updated<User>` (`event.model`). `event::fake()` and `queue::fake()` together = nothing queued.

## Broadcasting  (docs: broadcasting.md)
```php
class OrderShipped implements ShouldBroadcast { public function broadcastOn() { return [new PrivateChannel("orders.{$this->order->id}")]; } public function broadcastAs() { return 'order.shipped'; } }
```
```rust
use laravel::event::Event;
#[derive(Event)]
#[event(broadcast(name = "order.shipped", private = "orders.{order}", private = "users.{user_id}", public = "shipping"))]
pub struct OrderShipped {
    pub order: Order,                       // model formats as route key
    pub user_id: i64,
    #[event(rename = "trackingNumber")] pub tracking_number: String,
    #[event(skip)] pub warehouse: String,
    pub(crate) internal_note: String,       // non-pub fields omitted from payload
}
OrderShipped { .. }.dispatch().await?;      // listeners still run
```
```php
public function broadcastWith() {...} public function broadcastWhen() {...}
```
```rust
use laravel::broadcast::{Broadcast, Channel};
#[derive(Event)] #[event(broadcast)]
pub struct OrderUpdated { pub order_id: i64, pub status: String, notify: bool }
impl Broadcast for OrderUpdated {
    fn broadcast_on(&self) -> laravel::Result<Vec<Channel>> { Ok(vec![Channel::private(format!("orders.{}", self.order_id))?]) }
    fn broadcast_with(&self) -> laravel::Result<Value> { Ok(json!({ "id": self.order_id })) }   // must be JSON object
    fn broadcast_when(&self) -> bool { self.notify }
    // also broadcast_as, broadcast_props (Inertia live props)
}
```
```php
class OrderShipped implements ShouldBroadcastNow
```
```rust
#[event(broadcast(public = "orders", immediately))]
```
```php
broadcast(new OrderShipped($o))->toOthers();
```
```rust
use laravel::broadcast;
broadcast::event(OrderShipped { .. }).to_others().await?;   // .except_socket("123.456"), .via(name), .on_connection(name), .on_queue(name)
broadcast::private(format!("exports.{export_id}")).send("export.progress", json!({ "percent": 75 })).await?;  // send_now; public/presence
```
```php
// routes/channels.php
Broadcast::channel('orders.{order}', fn(User $user, Order $order) => $user->id === $order->user_id);
Broadcast::channel('teams.{team}', fn(User $user, $team) => $user->team_id == $team ? ['id'=>$user->id,'name'=>$user->name] : null);
```
```rust
// src/routes/channels.rs  (served at POST /broadcasting/auth via routing.channels in src/app.rs)
use laravel::broadcast::{Channels, Member};
pub fn routes(channel: &mut Channels) {
    channel.private("orders.{order}", order);
    channel.presence("teams.{team}", team);
}
async fn order(order: Order, user: Authenticated<User>) -> bool { order.user_id == user.id }
async fn team(Params(team): Params<i64>, user: Authenticated<User>) -> laravel::Result<Option<Member>> {
    Ok(Some(Member::new(user.id.to_string(), json!({ "id": user.id, "name": user.name }))?))
}
```
```js
// resources/js/app.tsx — Echo (React)
import { configureEcho, echo } from '@laravel/echo-react';
configureEcho({ broadcaster: 'reverb', namespace: false });
socketId.resolveUsing(() => echo().socketId());   // from '@inertiajs/react'
useEcho(`orders.${order.id}`, 'OrderShipped', (e) => {...}); useEchoPublic('deploys', 'DeployFinished', cb);
const { channel } = useEchoPresence(`teams.${team.id}`); channel()?.here(..).joining(..).leaving(..); channel()?.whisper('typing', {..}); listenForWhisper
useConnectionStatus(); useSocketId
```
```php
Event::fake(); Broadcast::fake()?  // assertions
```
```rust
let broadcasts = broadcast::fake();
broadcasts.assert_broadcasted_where::<OrderShipped>(|e| e.channels == ["private-orders.42"] && e.payload["tracking_number"] == "TRACK-123");
broadcasts.assert_broadcasted::<T>(); assert_broadcasted_times; assert_not_broadcasted; assert_nothing_broadcasted; broadcasts.broadcast_named("export.progress");
```
- **Files:** `src/routes/channels.rs`, `resources/js/app.tsx`, `.env` (`BROADCAST_CONNECTION=reverb|log|discard`, `REVERB_APP_ID/KEY/SECRET/HOST/PORT/SCHEME`, `VITE_REVERB_*`, `BROADCAST_QUEUE_CONNECTION`, `BROADCAST_QUEUE`).
- **Gotchas:** broadcast is an attribute on `#[derive(Event)]`, not a separate interface. Payload = `pub` fields only (must `Serialize`). Channel patterns omit `private-`/`presence-`; unregistered channels can't be subscribed. `Authenticated<User>` → 403 for guests (no login redirect). Echo needs `namespace: false` (no `App.Events` prefix); dotted names need leading dot `'.order.shipped'`. Broadcasts go through the queue by default and wait for tx commit. Driver set is only reverb/log/discard (no pusher/ably drivers). Install: `npm install @laravel/echo-react laravel-echo pusher-js`.

## WebSockets / Reverb  (docs: websockets.md)
```php
php artisan reverb:start --host=127.0.0.1 --port=9000 --debug
```
```rust
// Cargo.toml: features = [..., "reverb"]  (local dev only; registers reverb:start)
// src/config/reverb.rs  (multiple apps)
use laravel::config::reverb::{App, ClientEvents, Reverb};
#[config::section]
fn reverb(env: &Env) -> Reverb {
    let mut reverb = Reverb::from_env(env);
    let mut admin = App::new(env.require::<String>("ADMIN_REVERB_APP_ID"), env.require::<String>("ADMIN_REVERB_APP_KEY"), env.require::<String>("ADMIN_REVERB_APP_SECRET"));
    admin.allowed_origins = vec!["admin.myapp.test".into()];
    admin.client_events = ClientEvents::None;
    reverb.apps.push(admin);
    reverb
}
```
- **Env:** `REVERB_SERVER_HOST`, `REVERB_SERVER_PORT` (bind; default 0.0.0.0:8080) vs `REVERB_HOST`/`REVERB_PORT` (connect); `REVERB_SERVER_PATH`, `REVERB_MAX_REQUEST_SIZE`, `REVERB_SERVER_TLS_CERT`, `REVERB_SERVER_TLS_KEY`, `REVERB_APP_ALLOWED_ORIGINS`, `REVERB_APP_PING_INTERVAL`, `REVERB_APP_ACTIVITY_TIMEOUT`, `REVERB_APP_MAX_MESSAGE_SIZE`, `REVERB_APP_MAX_CONNECTIONS`, `REVERB_APP_MAX_CHANNELS_PER_CONNECTION`, `REVERB_APP_ACCEPT_CLIENT_EVENTS_FROM=members|all|none`, `REVERB_APP_RATE_LIMITING_ENABLED`, `REVERB_APP_RATE_LIMIT_MAX_ATTEMPTS`, `REVERB_APP_RATE_LIMIT_DECAY_SECONDS`, `REVERB_APP_RATE_LIMIT_TERMINATE`.
- **Gotchas:** built-in Reverb is local-dev only (single process, in-memory, no horizontal scaling); production = Laravel Cloud managed Reverb (just change env). Pusher protocol incl. cache channels (`cache-*`, `private-cache-*`, `presence-cache-*`). No `reverb:restart`, no Redis scaling. Run queue worker alongside (broadcasts are queued).

## Notifications  (docs: notifications.md, sms.md, slack.md)
```php
class InvoicePaid extends Notification implements ShouldQueue { public function via($n) { return ['mail','vonage','slack']; } public function toMail($n) {...} public function toVonage($n) {...} public function toSlack($n) {...} }
```
```rust
// src/notifications.rs
use laravel::mail::Mailable;
use laravel::notification;
pub struct InvoicePaid { pub invoice: Invoice }   // owns its data
#[notification]
impl InvoicePaid {
    fn mail(&self, user: &User) -> impl Mailable { InvoicePaidEmail { name: user.name.clone(), invoice_id: self.invoice.id } }
    fn sms(&self, _user: &User) -> String { format!("Invoice #{} is paid. Thanks!", self.invoice.id) }   // or sms::Message::new(..).from(..)
    #[via(Discord)] fn discord(&self, _user: &User) -> DiscordMessage { .. }                          // package channel
    fn channels(&self, user: &User, channels: &mut Selected<Self, User>) {                              // = via()
        channels.add(Mail); if user.sms_alerts { channels.add(Sms); }
    }
}
#[notification]
impl InvoicePaid { fn slack(&self, _team: &Team) -> laravel::Result<laravel::slack::Message> { .. } }   // second impl per notifiable type
```
```php
// Notifiable trait + routeNotificationForMail / routeNotificationForVonage / routeNotificationForSlack
```
```rust
use laravel::notification::{ReceivesMail, ReceivesSlack, ReceivesSms, Receives};
impl ReceivesMail for User { fn mail_address(&self) -> Option<Address> { Some(Address::new(&self.email).with_name(&self.name)) } }
impl ReceivesSms for User { fn sms_number(&self) -> Option<PhoneNumber> { self.phone.as_deref().map(PhoneNumber::new) } }
impl ReceivesSlack for Team { fn slack_route(&self) -> Option<Route> { self.slack_channel_id.as_deref().map(Route::channel) } }
impl Receives<Discord> for User { fn route(&self) -> Option<String> { self.discord_webhook_url.clone() } }
```
```php
$user->notify(new InvoicePaid($invoice)); Notification::send($users, new InvoicePaid($i)); ->delay(now()->addMinutes(5))->onQueue('notifications')
```
```rust
notification::to(&invoice.user).queue(InvoicePaid { invoice: invoice.clone() }).delay(5.minutes()).on_queue("notifications").await?;
notification::to(&teams).send(WeeklySummary { report }).await?;
notification::to(teams.as_slice()).send(InvoicePaid { invoice }).await?;   // when multiple notifiable impls
```
```rust
// custom channel (package)
#[derive(Clone, Copy)] pub struct Discord;
#[notification::channel(name = "discord")]
impl Discord {
    async fn send(webhook_url: String, message: DiscordMessage) -> laravel::Result<()> { client::post(webhook_url).json(&message).ensure_successful().await?; Ok(()) }
    fn check(message: &DiscordMessage) -> laravel::Result<()> { Ok(()) }   // optional validation at build time
}
```
```php
Notification::fake(); Notification::assertSentTo($user, InvoicePaid::class, fn($n, $channels) => ...);
```
```rust
let notifications = notification::fake();
notifications.assert_sent_to_where::<InvoicePaid>(&user, |sent| sent.notification().invoice.id == id && sent.sms().is_none() && sent.queued());
// sent.mail(), sent.mailable::<M>(), sent.sms(), sent.message::<Slack>() / ::<Discord>()
// assert_sent, assert_sent_to, assert_not_sent_to, assert_sent_where, assert_sent_times, assert_not_sent, assert_nothing_sent, sent::<T>()
```
- **Files:** `src/notifications.rs` (or `src/notifications/`).
- **Gotchas:** channels = methods named `mail`/`sms`/`slack` (+ `#[via(C)]`); channel methods are sync (load data before sending), may return `laravel::Result`. Missing `Receives*` impl = compile error; `None` route = channel silently skipped. `channels` can't await or fail. `queue` = one job per notifiable x channel; mail jobs use `MAIL_QUEUE_*`, sms `SMS_QUEUE_*`, slack/package default queue; waits for tx commit. Notification fake blocks mail/sms fakes.

## Mail  (docs: mail.md)
```php
class OrderShipped extends Mailable { public function envelope() { return new Envelope(subject: 'Your order has shipped'); } public function content() { return new Content(view: 'mail.shipped'); } }
```
```rust
// src/mail.rs
use laravel::mail::{Attachment, Mailable};
#[derive(Mailable)]
#[mail(subject = "Order #{order_id} has shipped", view = "mail.shipped", text = "mail.shipped-text")]
pub struct OrderShipped { pub order_id: i64, pub url: String }        // default view: resources/views/mail/order-shipped.html
#[derive(Mailable)]
pub struct InvoicePaid { #[mail(to)] pub user: User, pub total: String, #[mail(attach)] pub pdf: Attachment }  // also cc, bcc, reply_to
impl OrderShipped { pub fn new(order: Order) -> laravel::Result<Self> { let url = route!(orders::show, &order)?; Ok(Self { .. }) } }
```
```rust
// manual build (tags/headers)
impl Mailable for OrderShipped {
    fn build(&self) -> laravel::Result<Message> {
        Ok(Message::new().subject(..).view(view("mail.order-shipped", data! { order => self.order, url })).tag("category", "shipping"))
        // .from .reply_to .to .cc .bcc .html .text .attach .embed("logo", Attachment::from_path(..)) .header .with(resend::Template::new("welcome"))
    }
}
mail::to("ops@example.com").send(Message::new().subject("Import finished").text("...")).await?;   // one-off
```
```php
Mail::to($user)->cc(..)->bcc(..)->send(new OrderShipped($o)); Mail::to($u)->queue(..); ->later(now()->addMinutes(10), ..); Mail::mailer('ses')->to(..)
```
```rust
mail::to(&order.user).queue(OrderShipped::new(order)?).delay(10.minutes()).on_connection("redis").on_queue("mail").await?;
mail::to(&user).cc("sales@example.com").bcc("audit@example.com").send(m).await?;
mail::to(&order.user).send_background(OrderShipped::new(order)?)?;    // sync call, in-process, no retry
mail::queue(InvoicePaid { user, total, pdf }).await?;                  // when #[mail(to)] set
mail::mailer("ses").to(&customer).send(OrderShipped::new(order)?).await?;
impl From<&User> for Address { fn from(u: &User) -> Self { Address::new(&u.email).with_name(&u.name) } }
```
```php
// Markdown mail: @component('mail::message') ... @component('mail::button', ['url'=>..])
```
```html
<!-- resources/views/mail/order-shipped.html -->
{% extends "laravel::mail.message" %}
{% import "laravel::mail.components" as mail %}
{% block content %} {% call mail.panel() %}..{% endcall %} {{ mail.button("Track your order", url) }} {% endblock %}
<!-- components: mail.button(label,url,color,align), mail.panel, mail.table, mail.subcopy, mail.header, mail.footer; blocks: content, subcopy, header, footer, head; vars app_name, app_url, mail_logo, mail_text -->
```
```php
Attachment::fromPath(..)->as('x.pdf')->withMime(..); fromStorageDisk('s3', $p); fromData(fn()=>$pdf, 'x.pdf')
```
```rust
Attachment::from_path("resources/terms.pdf"); Attachment::from_url(url).name("Onboarding.pdf").content_type("application/pdf");
Attachment::from_bytes(pdf, format!("Invoice-{number}.pdf")); Attachment::from_upload(&form.receipt).await?;
Attachment::from_storage(path); Attachment::from_storage_disk("s3", path).name("Contract.pdf");
```
```php
Route::get('/mailable', fn() => new OrderShipped($order));  // preview
```
```rust
pub async fn preview(order: Order) -> laravel::Result<OrderShipped> { OrderShipped::new(order) }   // derived Mailable: IntoResponse
pub async fn preview(order: Order) -> laravel::Result<Email> { mail::render(OrderShipped::new(order)?) }
```
```php
Mail::fake(); Mail::assertQueued(OrderShipped::class, fn($m) => $m->hasTo('x'));
```
```rust
let mail = mail::fake();
mail.assert_queued_where::<OrderShipped>(|q| q.mailable().order.id == order.id && q.has_to("taylor@laravel.com") && q.queue() == "mail" && q.delay() == 10.minutes());
// assert_sent, assert_queued, assert_sent_where, assert_sent_times, assert_queued_times, assert_not_sent, assert_nothing_sent, sent::<T>(), queued::<T>(); subject(), html(), text(), has_cc, has_bcc
```
- **Files:** `src/mail.rs`, `resources/views/mail/*.html`, overrides `resources/views/vendor/laravel/mail/{components,message,layout}.html`, `src/config/mail.rs` (`Mail::from_env`, `mail.add_mailer("marketing", Resend::new(..))`, `MailerConfig::failover(["ses","resend"])`).
- **Env:** `MAIL_MAILER` (`log` default; `resend`, `ses` [feature `ses`], `failover`), `MAIL_FROM_ADDRESS`, `MAIL_FROM_NAME`, `MAIL_QUEUE_CONNECTION`, `MAIL_QUEUE`, `MAIL_LOGO_URL`, `RESEND_API_KEY`, `SES_CONFIGURATION_SET`.
- **Gotchas:** NO SMTP transport bundled (write a `Transport`). Templates are Jinja-style (`{% extends %}`, macros), not Blade/Markdown; plain-text auto-generated from HTML. Mail views have no session/shared data. Rendering happens at queue time (content frozen, encrypted in payload); `send_background` not durable. Sending takes ownership (clone if needed). `build(&self)` borrows. Attachments max 25 MiB. Custom transport: `impl laravel::mail::Transport { async fn send(&self, email: &Email) -> laravel::Result<SentMessage> }`, register `app.mail().extend("postmark", ..)` + `MailerConfig::custom("postmark")`; provider options via `TransportOption` + `email.option::<T>()`.

## SMS  (docs: sms.md)
```php
// Vonage notification channel: (new VonageMessage)->content('...')->from('15554443333')
```
```rust
use laravel::sms::{self, Message};
sms::to(phone).send(format!("Order #{} has shipped.", order.id)).await?;
sms::to("+15555550123").send(Message::new("Your order shipped.").from("+15555550199")).await?;
sms::to("+15555550123").queue("Your order shipped.").delay(5.minutes()).on_queue("sms").await?;
sms::to("+15555550123").sender("alerts").send("The deploy finished.").await?;
// src/app.rs
.with_config(|config, env| { config.sms.add_sender("alerts", Telnyx::new(key).messaging_profile_id("..").from("+15555550150")); })  // laravel::config::sms::Telnyx
let sms = sms::fake(); sms.assert_sent_where(|m| m.to() == "+15555550123" && m.text().contains("has shipped")); // assert_queued_where, assert_sent_times, assert_queued_times, assert_nothing_sent, sent(), queued()
```
- **Env:** `SMS_SENDER` (`log` default, `telnyx`), `SMS_FROM`, `SMS_QUEUE_CONNECTION`, `SMS_QUEUE`, `TELNYX_KEY`, `TELNYX_MESSAGING_PROFILE_ID`; `LOG_LEVEL=info,laravel::sms=debug`.
- **Gotchas:** only Telnyx provider (no Vonage). Numbers must be E.164 (formatting chars stripped; no country code = validation error). Queued SMS encrypted + idempotency key per retry.

## Slack  (docs: slack.md)
```php
public function toSlack($n) { return (new SlackMessage)->text('...')->headerBlock('...')->sectionBlock(fn($b) => $b->text('...')->field('...')); }
public function routeNotificationForSlack() { return '#ops'; }
```
```rust
use laravel::slack::{self, Button, Image, Message, Section, Route};
Message::new("Invoice #42 was paid")                         // fallback text
    .header("Invoice paid")
    .section(Section::new("Taylor paid *#42*.").field("Amount", "$1,200").accessory(Image::new(url, "Taylor")))
    .divider().image(url, "Revenue").context(["Sent by Example"])
    .actions([Button::link("View invoice", url).primary(), Button::action("Refund", Refund { invoice_id: 42 }).danger().confirm("Refund $1,200?")])
    .thread(&ts).reply_broadcast().unfurl_links(false).unfurl_media(false).username("Deploy bot").icon_emoji(":rocket:").icon_url(url);
slack::markdown!("Deployed `{}` to *{}*.", commit, site); slack::mention("U0123"); slack::link(url, label); slack::date(laravel::now()); Markdown::raw("<!here>");
Route::channel("C0123ABCDEF"); Route::channel(id).token(bot_token); Route::webhook(url);
// interactive actions
route.post("/slack/interactions", slack::interactions);   // in routes::api
#[derive(Serialize, Deserialize)] pub struct Refund { pub invoice_id: i64 }
#[slack::action(name = "refund", queue = "slack", tries = 3)]
impl Refund { async fn handle(self, interaction: &Interaction) -> laravel::Result<()> { interaction.reply("..").await?; interaction.update(msg).await } }  // also delete(), user_id(), selected_user(), selected_conversation()
Select::new("Set priority").option("Low", SetPriority { .. }); Overflow::new().option(..); UsersSelect::new(..); ConversationsSelect::new(..);
message.builder_url();
```
- **Env:** `SLACK_BOT_TOKEN`, `SLACK_SIGNING_SECRET`, (OAuth, your own Section) `SLACK_CLIENT_ID`, `SLACK_CLIENT_SECRET`.
- **Gotchas:** text auto-escaped (`&<>`), use `slack::markdown!`/`Markdown::raw` for mentions/links. Limits validated before send (50 blocks, 3000 chars section, 75 chars button label). Actions are queued jobs (accept `#[job]` options), auto-discovered; always authorize the clicker in `handle`. OAuth install flow is hand-written (no Socialite-style helper). Test via `notifications.assert_sent_to_where::<Deployed>(&team, |s| s.message::<Slack>()...)`.

## Task scheduling  (docs: scheduling.md)
```php
// routes/console.php
Schedule::call(fn() => DB::table('recent_users')->delete())->daily();
```
```rust
// src/console/mod.rs
use laravel::schedule::{self, Schedule};
#[schedule::tasks]
fn schedule(schedule: &mut Schedule) {               // may take (schedule: &mut Schedule, config: &Config)
    schedule.call(prune_recent_users).daily();
}
pub async fn prune_recent_users() -> laravel::Result<()> { db::table("recent_users").delete().await?; Ok(()) }  // may take Inject<T>, Section<T>
```
```php
Schedule::command('emails:send Taylor --force')->dailyAt('08:00'); Schedule::exec('node /home/forge/script.js')->daily(); Schedule::job(new SendWeeklyDigest, 'emails', 'redis')->weeklyOn(1, '8:00');
```
```rust
schedule.command("emails:send Taylor --force").daily_at("08:00");
schedule.command("backup:run --disk").args([&config.filesystems.default]).daily();
schedule.exec("node").args(["scripts/report.js"]).hourly();
schedule.shell("node scripts/report.js | gzip > storage/report.gz").daily();
schedule.job(SendWeeklyDigest).on_connection("redis").on_queue("emails").weekly_on(Weekday::Monday, "08:00");
```
```php
->everyFiveMinutes()->hourlyAt(17)->twiceDaily(1,13)->weekdays()->mondays()->at('13:00')->between('8:00','17:00')->environments(['production'])->when(fn()=>..)->skip(fn()=>..)->timezone('America/Chicago')
```
```rust
schedule.command("reports:generate").weekly().mondays().at("13:00");
// cron("*/5 8-17 * * MON-FRI"), every_second(), every_five_seconds(), every_thirty_seconds(), every_minute(), every_two_minutes(), every_five_minutes(),
// every_fifteen_minutes(), hourly(), hourly_at(17), every_two_hours(), every_six_hours(), daily(), daily_at("13:00"), twice_daily(1, 13),
// twice_daily_at(1, 13, 15), weekly(), weekly_on(Weekday::Monday, "08:00"), monthly(), monthly_on(4, "15:00"), days_of_month([1, 10, 20]),
// twice_monthly(1, 16, "13:00"), last_day_of_month("15:00"), quarterly(), quarterly_on(4, "14:00"), yearly(), yearly_on(6, 1, "17:00")
// weekdays(), weekends(), mondays()..sundays(), days([Weekday::Sunday, Weekday::Wednesday]), at("13:00")
schedule.command("emails:send").hourly().between("08:00", "17:00");     // unless_between
schedule.command("emails:send").daily().environments(["staging", "production"]);
schedule.command("emails:send").daily().skip(async || { let t = laravel::now(); t.month() == 12 && t.day() == 25 });   // when(async || ..)
schedule.command("reports:send").twice_daily(13, 14).when(async || -> laravel::Result<bool> { Ok(laravel::now().in_tz("America/Chicago")?.hour() == 8) });
```
```php
->withoutOverlapping(10)->onOneServer()->name('x')->runInBackground()
```
```rust
schedule.use_cache("database");
schedule.command("emails:send").every_minute().without_overlapping();
schedule.call(prune_recent_users).name("prune-recent-users").every_minute().without_overlapping_for(10.minutes());
schedule.command("reports:generate").fridays().at("17:00").on_one_runner();
schedule.command("accounts:reconcile").hourly().blocking();   // later tasks wait for it
```
```php
->sendOutputTo($f)->appendOutputTo($f)->before(fn()=>..)->after(..)->onSuccess(..)->onFailure(..)
```
```rust
schedule.command("emails:send").daily().send_output_to("storage/logs/emails.log");   // append_output_to
    .before(async || tracing::info!("Sending emails"))
    .on_success(async |result: Event<TaskResult>| { result.duration; })               // laravel::schedule::TaskResult; error, exit_code, output (TaskOutput: text(), bytes(), stream(), path())
    .on_failure(async |result: Event<TaskResult>| { });                                // after(..) + result.succeeded()
// events: laravel::schedule::events::{ScheduledTaskStarting, ScheduledTaskFinished, ScheduledTaskSkipped, ScheduledTaskFailed}
// package: app.schedule().command("reports:generate").daily_at("06:00");  (ServiceProvider::register)
```
- **Files:** `src/console/mod.rs` (`#[schedule::tasks]`, auto-discovered; `pub mod console;` in `src/lib.rs` to test callbacks).
- **Cron:** `* * * * * cd /path/to/your-app && ./your-app schedule:run >> /dev/null 2>&1`.
- **Gotchas:** all times UTC, NO `timezone()` (use `when` + `in_tz`). Due tasks run concurrently (opposite of PHP sequential default) — `run_in_background` unnecessary; use `.blocking()` to serialize. `on_one_runner` (= onOneServer) only dedupes per minute; callbacks with `without_overlapping`/`on_one_runner` need `.name(..)`. Overlap lock default 24h; shared cache required (default `memory` store doesn't coordinate). `command`/`exec` split args shell-style without a shell; `shell` uses a shell. No backfill of missed minutes. Ticks (`tasks.md`) for per-process recurring work. Test the task directly (`app.command(..).await.assert_successful()`, `app.job(..)`), not the scheduler.


---

## Not available / no direct equivalent

Ecosystem packages, verified by grep of `docs/`, `src/`, `crates/`, `macros/` (hits = files):
- Livewire, Volt, Folio, Dusk, Octane, Pulse, Cashier, Sanctum, Socialite-as-package, Pennant-as-package, Nova: 0 hits in docs and source. (Social login, feature flags, search are built in; see their sections.)
- Horizon: 0 doc hits; no dashboard/supervisors. Telescope: 0 doc hits; appears only as a doc-comment example in `src/container/registrar.rs`.
- Blade components / class components / named slots: 0 hits (templates are MiniJinja; see Views & templates).
- Polymorphic relations DO exist (`#[morph]` enum + `#[model(morph = "..")]`, `morph_to` in docs) — but `morphMap` does not.
- Soft deletes: only `Blueprint::soft_deletes()` column helper; no `SoftDeletes` model behavior (`withTrashed` 0 hits).
- Collections: no `collect()`/`Collection` helper class; use `Vec` + iterators.
- Generators: only `make:migration` is documented; `make:user` existed in 0.1.0 source only (`grep '"make:'`).


### Core
- `env()` helper in app code: grep `laravel::env(` 0 hits — use `Env` in config files / `#[env]` fields.
- Facades (`Config::`, `App::`, `Context::`, `Artisan::`): replaced by `laravel::config()`, `laravel::resolve`, `laravel::context::*`; no `Artisan::call` at runtime — grep `call("` 0 hits in src/crates (tests use `app.command`).
- Contextual binding (`when()->needs()->give()`), tagging, `extend`, `scoped`: grep `contextual` 0, container `fn tag`/`fn extend`/`scoped` 0 relevant hits.
- Reflection autowiring / auto-resolved constructors: by design (explicit factories).
- `vendor:publish` / `publishes()`: grep `vendor:publish` 0 hits.
- `config:cache`, `route:cache`, `optimize`, `tinker`, `storage:link`: 0 hits each.
- `php artisan down`/`up` maintenance mode: no built-in command (only a doc-comment example middleware using a user `Maintenance` service, crates/http/src/http/mod.rs).
- `make:*` generators: only `make:migration` exists (src/db/commands.rs); no `make:model`, `make:controller`, `make:command`, etc.
- `Collection` / `collect()` / `Arr::` / `Str::of()` fluent `Stringable`: 0 public types/hits — use iterators and `Str` trait.
- `Number::` helpers, `Benchmark`, `Pipeline` (as Laravel pipeline), `Timebox`, `Sleep` facade fake: 0 relevant hits (`Number` hits are `PhoneNumber`; `Pipeline` is Redis).
- `Process::pool`/`Process::concurrently`: 0 hits — use `task::try_join!`.
- `Lottery::winner/loser/choose`: not in crates/core/src/lottery.rs.
- `asset()` helper for `public/` files: no fn (`fn asset` 0) — use `url::to("/path")` or `vite(..)`/`vendor_asset`.
- Route names (`->name()`, `route('name')`): URLs are by handler path.
- `url()->previous()` global: only `session.previous_url()`.
- App-wide timezone (`config/app.php timezone`): explicitly none; always UTC.
- `database_path()`, `app_path()`, `base_path()` helpers: 0 public hits (only `storage_path`, `public_path`, `resource_path` on `config().app`, plus `app.base_path` field).
- `rescue()`, `tap()`, `throw_if()`, `logger()` global helpers: 0 hits (`abort_if`/`abort_unless` exist).


### HTTP
- Named routes `->name('x')` / `route('x.y')`: replaced by handler identity (`route!(module::fn)`); grep `pub fn name(` in routing only hits `ResourceRoutes::name` (URI naming).
- Terminable middleware: grep `fn terminate` -> 0 middleware hits (only reverb).
- Middleware aliases/priority: grep `fn priority|middleware_priority` -> 0.
- API Resources (`JsonResource`): grep `JsonResource|ApiResource|ResourceCollection` -> 0; use Serialize structs.
- FormRequest hooks `prepareForValidation`/`passedValidation`/`withValidator`: grep -> 0.
- `Route::pattern` / `Route::bind`: grep `pub fn pattern(` only in redis; `pub fn bind(` only a container macro.
- Dynamic request input (`$request->input/all/only/has/boolean`): no Request methods (grep `pub fn input(` -> macros/schedule only).
- `RateLimiter::for` named limiters: grep `RateLimiter` -> 0.
- Exception `report()`/`render()` methods on the class: grep `Reportable|Renderable` -> 0.
- Blade `@stack/@push`, `@auth`, `@can`, class components, view composers: jinja.rs registers none of these.
- `Cookie::queue`: grep -> 0.
- Session `increment/push/remember`: not in crates/http/src/session/mod.rs pub fns.
- Rule `nullable`/`enum`/`exclude_if`/`in_array`/`dimensions`/`active_url`/`size`: not in crates/http/src/validation/rules.rs.
- `Log::channel`/`Log::stack`/Monolog drivers: only stderr/stdout/daily channels + tracing layers.


### Data
- Soft deletes on models (`SoftDeletes`, `withTrashed`, `onlyTrashed`, `restore`, `forceDelete`): grep -r with_trashed/only_trashed src crates macros docs: 0 hits; only `Blueprint::soft_deletes()` column.
- Global scopes: grep global_scope: 0.
- Accessors/mutators, `$appends`, `$casts` array, `$fillable`/`$guarded`: grep mutator: 0; replaced by field types, plain methods, fill structs.
- Observers (`#[ObservedBy]`): grep observer in model code: 0 (use `Hooks` + `#[listener]`).
- `$touches` / `touch()` on models: model `fn touch` 0 (only cache/reverb).
- `associate`/`dissociate`/`saveMany`/`save`/`push`: grep dissociate/save_many: 0.
- Dirty tracking `isDirty`/`getOriginal`/`wasChanged`: grep: 0 (only `Changes` in hooks/events).
- `firstOrNew`/`findOrNew`/`make()`/`Factory::make()`: grep first_or_new/find_or_new: 0.
- `morphMap`: grep morph_map: 0 (closed `#[morph]` enum + `#[model(morph = "..")]`).
- Lazy loading / `preventLazyLoading`: lazy loading doesn't exist at all (panic on unloaded).
- Migration `down()` / `migrate:rollback` / `reset` / `refresh`: docs say forward-only.
- `make:model`, `make:factory`, `make:seeder`: grep `"make:` in src: only `make:migration`.
- Mockery (`mock`, `spy`, `shouldReceive`): grep "fn mock"/"fn spy": 0.
- `DatabaseMigrations`/`DatabaseTransactions` traits, `assertSoftDeleted`, `withoutExceptionHandling`: grep: 0.
- Scout `toSearchableArray`/`searchableAs`/`unsearchable`: grep to_searchable_array/unsearchable: 0.


### Auth & I/O
- Sanctum / API tokens (`HasApiTokens`, `personal_access_tokens`): grep -ri "sanctum\|personal_access" src crates macros: 0 hits. Hand-roll a `RequestGuard`.
- Gates (`Gate::define`, `Gate::allows`, `Gate::inspect`): grep `Gate` -> only unrelated (telemetry/task). Use `#[policy]` unit structs (e.g. `AdminPolicy`).
- `can:` route middleware / `authorizeResource`: grep `Can::`: 0 hits.
- Blade `@can`, `@auth`, `@guest`, `@feature`: no directives; pass booleans / use `feature("name")` template fn.
- Multiple auth guards (`Auth::guard('admin')`): docs: single session guard per app.
- `password.confirm` middleware: grep `RequirePassword|ConfirmPassword`: 0 hits.
- Cache tags, `Cache::forever`, `rememberForever`: grep `fn tags|tagged|remember_forever` in crates/cache: 0 hits.
- `Redis::throttle` / `Redis::funnel`: grep in crates/redis: 0 hits.
- Pennant `someAreActive`/`allAreActive`/`when`: grep 0 hits.
- `Storage::append/prepend`, per-file visibility: not in storage fn list.
- `Http::macro`, `withDigestAuth`, `assertSentInOrder`: 0 hits in crates/client.
- Argon2 hashing driver: bcrypt only ("argon" only in a test fixture).
- Socialite `stateless()` / `userFromToken`: 0 hits.
- `storage:link` artisan: not needed (public disk mounted at `/storage`).


### Async & messaging
- Unique jobs (`ShouldBeUnique`, `uniqueFor`, `ShouldBeUniqueUntilProcessing`): NOT FOUND in docs (grep -ri "unique_for\|ShouldBeUnique" docs src crates: 0 hits). Closest: `debounce_for`/`debounce_id`, SQS FIFO `deduplication_id`, workflow `.unique(..)`.
- Built-in job middleware `WithoutOverlapping`, `ThrottlesExceptions`, `RateLimited`, `Skip`: NOT FOUND (docs say build your own over cache lock / `rate_limit::attempt`).
- Horizon (dashboard, supervisors, balancing, tags, metrics): NOT FOUND (grep -ri horizon: only an unrelated JS bundle hit). Use `queue::manager().sizes`, `JobProcessed`/`JobFailed` events, Laravel Cloud dashboard.
- `queue:listen`, `queue:monitor`, `queue:prune-failed`: NOT FOUND (commands list from source has none).
- `dispatchIf`/`dispatchUnless`/`dispatchAfterResponse`, `Bus::dispatchChain`: NOT FOUND (closest `dispatch_background` for events/mail).
- Event subscribers (`subscribe(Dispatcher $events)`), `event:list`, wildcard listeners: NOT FOUND in docs/source.
- `ShouldDispatchAfterCommit`/`afterCommit()` opt-ins: n/a — always after-commit; opposite opt-out is `#[listener(at_dispatch)]` / `#[event(at_dispatch)]`.
- Model broadcasting (`BroadcastsEvents` trait): NOT FOUND (grep: 0 hits).
- Pusher/Ably broadcast drivers, `Broadcast::routes()` customization: NOT FOUND (only reverb/log/discard).
- Notifications `database` channel (`notifications` table, `toDatabase`, `markAsRead`, `unreadNotifications`): NOT FOUND (grep "ReceivesDatabase\|read_at\|mark_as_read": 0 hits).
- Notifications `broadcast` channel (`toBroadcast`): NOT FOUND.
- On-demand notifications (`Notification::route('mail', ..)`, `AnonymousNotifiable`): NOT FOUND (grep "notification::route\|AnonymousNotifiable": 0). Use `mail::to("x")` / `sms::to("+1..")` directly.
- `shouldSend`, `viaQueues`, notification `locale()`, mail `locale()`/`Mail::alwaysTo`: NOT FOUND.
- `MailMessage` fluent builder (`->line()->action()`): NOT FOUND; notification `mail` returns a `Mailable`/`Message`.
- SMTP / sendmail / Mailgun / Postmark / Mailtrap transports: NOT FOUND built-in (only `resend`, `ses`, `log`, `failover`; Postmark shown as a custom `Transport` example).
- Vonage SMS: NOT FOUND (Telnyx only).
- Scheduler `timezone()`, `runInBackground()`, `evenInMaintenanceMode()`, `pingBefore/thenPing`, `emailOutputTo`: NOT FOUND (grep "run_in_background\|even_in_maintenance\|ping_before\|email_output": 0).
- `make:job`, `make:event`, `make:listener`, `make:mail`, `make:notification`, `make:channel` generators: NOT FOUND (source `make:` commands are only `make:migration`, `make:user`).


---

## Rust-only features


### Core
- Typed `Section` config structs with compile-time-checked fields and boot-time env validation listing all errors.
- Startup validation: conflicting routes / schedule referencing missing command refuse to start.
- `#[laravel::once]` keyed per-request memoization; `laravel::once` / `laravel::once_for`.
- `laravel::task` (`try_join!`, `join!`, `select!`, `timeout`, `sleep`, `background`, `spawn`, `spawn_blocking`) and **ticks** (`with_ticks`, `Host`, `run_on_shutdown`, `#[command(.., with_ticks)]`).
- `#[command(.., long_running)]`; `console.trap_shutdown()`; `progress_each`, `spin`, `progress_group`; Tailwind-color `markup`.
- Single static binary with embedded migrations/schema (`migrations!`, `schema!`) and embedded package views/assets (`laravel::embed!`).
- `Inject<dyn Trait>` contracts via `singleton_as`/`bind_as`/`instance_as`/`#[singleton(as = dyn T)]`.
- `laravel::head` server-side head/OG/JSON-LD builder with layered merge and `assert_head()`.
- Built-in graceful shutdown (`SERVER_SHUTDOWN_TIMEOUT`) and connection limiting (`SERVER_MAX_CONNECTIONS`).
- `str::uuid7()` typed `Uuid`/`Ulid`; `RouteParam` trait.
- Shared Cargo build cache + bundled version-matched docs for agents.


### HTTP
- `#[debug_handler]` compile-time extractor diagnostics; compile-checked `route!`/`redirect!` links.
- Route params typed by `Params<T>` (tuple/struct/enum) — type is the constraint.
- `Query<T>` + `#[laravel::query]` lenient filters (bad optional params dropped, `#[default = 1]`).
- `Sometimes<T>` for PATCH missing-vs-null; `ValidRequest<T>`; compile-time checked conditional-rule field paths; `exists(Category::id)` column-type checking; `invalid = ".."` type-mismatch messages; required authorization attribute on every input type.
- `fills = Model` input structs = mass-assignment allowlist.
- `LimitBody` / `LimitUploads` / `Timeout` / `CacheHeaders` (with `etag`) middleware; Tower `layer(..)` interop; `SecurityHeaders` default.
- `request.prefetch()`, `request.resembles()`, sniffed `UploadedFile::content_type/extension`.
- `JsonStream`, `EventStream` (SSE with `</stream>` end event), `Streamed::channel`, `Download::try_stream`, `File::delete_after_send`.
- View `fragment`/`fragment_if` (htmx partials), `with_html`, `attributes(..).merge(..)` for macro components, `js` filter, `for_humans`/`compact_for_humans` filters, custom `view::Engine`.
- Inertia: `props!` with `if`/`if let`, live props (`inertia::on`, `on_channel`, `throttle`, `broadcast_props`), `once(..).until(..)`, `.rescue()` on deferred, `scroll_with`.
- Error `Status` derive, `.context()` chains with caller `location()`, `abort_with` (message survives non-debug), `errors.respond(..)`, `laravel::report` skipping 4xx.
- Rate-limit `bucket`/`by`/`global`/`and`, token bucket, `??` releasing queued jobs.
- Automatic request spans, `X-Request-Id`, `RequestId` extractor, JSON logs with `trace_id`; built-in OpenTelemetry export with redaction.
- `session.flush()` preserves CSRF token; custom `SessionStore` with `Write::Existing`; `session::table!()` migration macro.
- `PreventRequestForgery` `Sec-Fetch-Site` origin check + `allow_same_site()`.


### Data
- Compile-time typed columns (`Post::votes.gt(100)`), compile-time required-column check in `create!`/`row!`, compile-time relationship/morph target checks.
- `create!`/`update!`/`row!`/`joined!`/`db::values!`/`db::query!`/`db::raw!` macros; `update!(post { views += 1 })` atomic increments; `update!` on queries/relations for bulk updates.
- `Sometimes<T>` for PATCH semantics; fill structs via `#[laravel::input(fills = Model)]` with `#[fill(skip)]`/`#[fill(column = ..)]`.
- `#[derive(db::Embed)]` multi-column value objects; `db::Newtype`; `db::Decode`.
- `FoundOrCreated` (race-safe `first_or_create` via unique index); `.except(..)` on `replicate()`.
- Typed pivots (`#[join_row]`, `Joined<T, J>`, `.join`); `MorphKey`, `MorphType<E>` validated input; `#[has_one(of_many(col, max))]` on morph/through; filtered relationships that auto-populate on create.
- Relationship count/aggregate as composable `Condition`s (`User::posts.count_where(..).ge(3)`, `exists_where`), `order_by(User::posts.count().desc())`.
- `db::using_connection` (task-local tenant default), `db::after_commit`, `outside_transaction()`, `transaction_with_attempts`, runtime `DatabaseManager::add_connection/connect`, `PreventStaleDatabaseReads`, `db::is_unique_violation` helpers, native SQLx escape hatch.
- Query builder: `is_distinct_from`, `db::search` full-text, `similar_to`/`cosine_distance` vector search, `in_order_of`, `skip_locked`/`no_wait`, `insert_using`, `db::excluded`.
- Schema: `.online()`, `.instant()`, `.lock(Lock::None)`, `vector_index`, `ensure_vector_extension`, `check` constraints, `using(..)` casts on change; framework-table macros (`laravel::queue::tables!()`).
- Migrations embedded in binary (`migrations!`, `schema!`), non-transactional migrations by signature (`&AnyConnection`), `migrate:status` showing "pending, out of order"/"ran, not registered".
- Seeders run at most once per run (dependency-safe), whole run in one transaction.
- Factories: `recycle`, `insert()` bulk, `after_creating`, deterministic faker seeded per test name, cached password hashing.
- Search: database/discard engines, `semantic()`, `hybrid().weights(..)`, embeddings via `embed_with`, debounced queued syncs with row locks.
- Testing: per-test isolated DB copies in parallel, `seed_once`, `freeze_second`, `assert_json_matches` (fails on unchecked keys), `assert_error::<E>()`, `assert_reported`, `app.swap`/`swap_as`.


### Auth & I/O
- Compile-time-checked abilities/flags: `PostPolicy::update` fn paths and `#[flag]` unit structs (typos and scope mismatches are compile errors).
- `#[laravel::auth::page(..)]` page markers replacing magic route names.
- `PasswordHash`, `RememberToken`, `Encrypted<T>`, `Password` types that refuse `Serialize` and redact `Debug`.
- `Access::deny_as_not_found()` 404 denial; `before(user, ability: &str)` with typed fallthrough via `Option<bool>`.
- `cache::flexible` stale-while-revalidate via managed background tasks; `cache::memo()` per-request memo; built-in `failover` store; `increment_or_add`.
- `ReadThroughDisk` migration disk with auto-promotion; `LaravelCloudDisk`; on-demand `storage::build`; `temporary_upload_url` on local disks too; `get` 8 MiB guard (`TooLarge`).
- HTTP client: `total_timeout`, `Retry-After` budget awareness, `url_parameters` path-segment encoding with `{+name}`, SSE `events()`, per-attempt tracing spans, `configure_transport` (reqwest builder).
- Social: built-in PKCE, `tokens.user_info(..)` OIDC mapping, `verified_email()` for safe linking, `social::fake()`.
- Feature flags: `feature::find` -> `AnyFlag` by name, `ShareFeatures` middleware, `feature::fake_using`, `FeatureStore::defined_for`.
- Redis: typed helpers, auto-reconnect with read retry, `dedicated()` connections, runtime `RedisManager::add_connection/remove_connection`.


### Async & messaging
- Workflows (`laravel::workflow`): durable replayed async functions with `run.step`, `run.sleep`, `run.wait_for`, `run.inbox_for`, typed `Token<T>`, signed `resume_url`/`webhook_url`, attributes, `purge_when_finished`, `workflow:*` commands.
- Debounced jobs/listeners: `debounce_for`, `max_wait`, `debounce_id`.
- `retry_for` + `max_errors` combo; `fail_when_missing_models` (default deletes); `queue::bulk`; `--concurrency` in-process worker concurrency; `queue:pause`/`queue:continue`.
- Typed `#[callback]` structs/fns for chain/batch callbacks; `attempt.prepend_to_chain`/`append_to_chain`/`add_to_batch`; batches nested in chains.
- Automatic after-commit deferral for jobs, events, broadcasts, mail, SMS, notifications, workflow starts/resumes; `#[listener(at_dispatch)]`.
- `dispatch_background()` (events) and `send_background()` (mail): in-process fire-and-forget.
- Broadcast payload from `pub` fields with `#[event(rename/skip)]`; one-off `broadcast::private(..).send(..)`; Reverb cache channels; built-in local Reverb via `reverb` feature.
- Compile-time-checked notification channels (`Receives*` traits, `#[via(C)]`, `Selected<Self, User>`); channel `check` validation at build time.
- Mail: `Mailable` derive with `{field}` subject interpolation, auto text body from HTML, Resend templates/topics (`resend::Template`, `resend::Topic`), failover mailer default, `TransportOption`.
- Slack interactive actions (`#[slack::action]`, `slack::interactions`, `Select`, `Overflow`, `UsersSelect`, `ConversationsSelect`), limit validation, `builder_url()`.
- Scheduler: `.blocking()`, `schedule:interrupt`, `use_cache`, `without_overlapping_for`, sub-minute tasks, ticks.


---

## Commands


### Core
- `curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh` — install Rust (rustup); `rustup update` — update Rust.
- `curl -fsSL https://laravel.com/install.sh | sh` — install Laravel CLI (macOS/Linux).
- `powershell -ExecutionPolicy Bypass -c "irm https://laravel.com/install.ps1 | iex"` — install Laravel CLI (Windows).
- `laravel --version` — check it's the Laravel CLI (not Herd's).
- `laravel new example-app` (add `--rust` to skip language prompt) — create app; generates `APP_KEY`, installs npm deps, compiles.
- `laravel migrate` — run migrations (offers to create DB).
- `laravel dev` — server + queue worker + Vite with rebuild/HMR.
- `laravel serve` — serve the app only.
- `npm run dev:server` / `npm run dev:queue` / `npm run dev:vite` — individual dev processes.
- `laravel route:list` — list routes; `cargo run -- route:list` — same without Laravel CLI.
- `laravel list` — list commands; `laravel help route:list` — command help; `laravel posts:publish --help`.
- `laravel posts:publish 42 --force`; `laravel posts:publish 3 7 12 -f --min-votes=10` — run custom command.
- `laravel users:import -v` / `-vvv` / `--quiet` — verbosity flags.
- `laravel user:create --quiet --no-interaction` — unattended run.
- `laravel inspire` — example command.
- `laravel reverb:start` — local WebSocket server (needs `reverb` feature).
- `laravel schema:dump` / `laravel schema:dump --prune` — squash migrations; `laravel migrate:fresh --schema-path=database/schema/archive-schema.sql`.
- `cargo test` / `cargo test posts` / `cargo test invitations` / `cargo nextest run` — tests.
- `cargo fmt`; `cargo clippy --all-targets` — format / lint.
- `npm run types:check`; `npm run check`; `npm run check:fix` — frontend checks.
- `npm run build` / `npm run build:ssr`; `node bootstrap/ssr/app.js` — frontend build / SSR server.
- `cargo run --release` — run locally in release mode.
- `cargo build --release` — production build (binary in `target/release/<name>`).
- `./example-app` — run server in prod; `./example-app migrate --force`; `./example-app queue:work`; `./example-app schedule:run` (cron `* * * * * cd /path/to/example-app && ./example-app schedule:run >> /dev/null 2>&1`); `./example-app schedule:interrupt`; `./example-app key:generate --show` (also `./app migrate --force`).
- Laravel Cloud build: `cargo build --release` + `npm ci && npm run build`; deploy: `example-app migrate --force`.
- `cargo clean --dry-run` / `cargo clean --workspace` / `cargo clean --release` / `cargo clean` — artifact cleanup.
- `rustup toolchain list` / `rustup toolchain remove <name>` — toolchain cleanup.
- `.agents/skills/writing-laravel-rust-apps/scripts/docs-path.sh` — print installed docs path.
- Packages: `cargo new --lib`; `cargo add laravel-rust --no-default-features`; `cargo add example-package`; `cargo add --path ../example-package`; `cargo add example-package --features pdf`; `cargo add --dev laravel-rust --no-default-features --features minijinja`; `npx vite build`; `cargo package --list`; `cargo publish`.
- Source-only built-in command names (src/, crates/): `serve`, `list`, `help`, `key:generate`, `make:migration`, `migrate`, `migrate:fresh`, `migrate:status`, `db:seed`, `schema:dump`, `route:list`, `cache:clear`, `cache:prune`, `queue:work`/`clear`/`failed`/`flush`/`forget`/`pause`/`continue`/`restart`/`retry`/`retry-batch`/`prune-batches`, `schedule:run`/`work`/`list`/`interrupt`/`clear-cache`, `reverb:start`, `feature:purge`, `search:import`/`index`/`flush`/`delete-index`, `workflow:list`/`show`/`cancel`/`retry`/`recover`/`prune`. (`key:generate` doc-comment in crates/core says `cargo run -- key:generate`.)


### HTTP
- `laravel route:list` — list routes; options `-v` (middleware), `--json`, `--path=admin`, `--handler=users`.
- `npm run dev` — Vite dev server (hot reload; also reloads browser on Rust restart in debug).
- `npm run build` — production Vite build used by `vite(..)`.
- `npm run build:ssr` — build Inertia SSR bundle.
- `node bootstrap/ssr/app.js` — run Inertia SSR server in production.
- `npm install @laravel/stream-react` — frontend hooks `useStream`/`useJsonStream`/`useEventStream`.
- `laravel reverb:start` — local WebSocket server for Inertia live props.
- `docker run --rm -p 4318:4318 -p 16686:16686 jaegertracing/jaeger` — local OTLP collector + UI for tracing.


### Data
- `laravel make:migration create_posts_table` — generate migration (infers create/alter; `--create=posts`, `--table=posts`).
- `laravel migrate` — run pending migrations (`--force` creates missing DB / skips prod prompt; `--database reporting`; `--seed`, `--seeder=posts`).
- `laravel migrate:fresh` — drop all tables/views and re-run (`--seed`, `--seeder=posts`, `--schema-path=..`, `--schema-only`).
- `laravel migrate:fresh --seed` — rebuild and seed.
- `laravel migrate --database reporting` — migrate a named connection.
- `./app migrate --force` — run compiled binary migrations in production.
- `laravel migrate:status` — list migrations, batches, status.
- `laravel schema:dump` / `laravel schema:dump --prune` — squash into `database/schema/<conn>-schema.sql` (`--path`, `--without-migration-data`, `--database=testing`).
- `laravel migrate:fresh --schema-path=database/schema/archive-schema.sql` — load a specific schema dump.
- `laravel db:seed` / `laravel db:seed posts` — run default or named seeder (`--database=reporting`).
- `./app db:seed roles --force` — seed in production without prompt.
- `laravel migrate:fresh --seeder=posts` — rebuild and run one seeder.
- `laravel search:index` / `laravel search:index Post` — create indexes and push settings.
- `laravel search:delete-index Post` / `laravel search:delete-index old_posts` — delete an index.
- `laravel search:import Post` (`--fresh`) — upsert all `indexed` rows (and embeddings).
- `laravel search:flush Post` — remove all documents from an index.
- `cargo test` / `cargo test invitations` — run tests (filter by name); `cargo nextest run` also works.
- `cargo test -- --nocapture` — show output of passing tests.
- `cargo test -- --ignored` / `cargo test --test search_engines -- --ignored` — run ignored (engine) tests.
- `touch src/app.rs && cargo test` — force rebuild of cached test DB copies.


### Auth & I/O
- `laravel key:generate` — create `.env` from `.env.example` and write `APP_KEY`.
- `laravel key:generate --force` — replace an existing key (rotation; move old one to `APP_PREVIOUS_KEYS` first).
- `laravel migrate` — run migrations (needed for database cache / features tables).
- `laravel cache:prune` / `laravel cache:prune reports` — prune expired rows from database cache store (optionally named store).
- `laravel cache:clear` / `laravel cache:clear reports` — flush default or named cache store (can't clear a running server's `memory` store).
- `laravel feature:purge new_api purchase-button` — delete stored rows for named flags.
- `laravel feature:purge` — purge all stored features; `--except <names>` keeps some; `laravel feature:purge --except-defined` purges only flags no longer defined.
- `cargo add sha2 hex` — deps for hashing API tokens in a request guard.
- `#[command("users:reencrypt-tokens")]` — example custom console command (doc sample) for re-encrypting `Encrypted` columns after key rotation.


### Async & messaging
- `laravel migrate` — create jobs/batches (and workflow) tables.
- `laravel queue:work [connection] --queue=high,default --concurrency=8 --sleep=3 --max-jobs=1000 --max-time=3600 --stop-when-empty` — run worker.
- `npm run dev` / `laravel dev` — web server + queue worker + Vite with auto-rebuild.
- `laravel queue:restart` — gracefully restart workers after deploy.
- `laravel queue:pause database:emails` / `laravel queue:pause emails` / `--all` — stop claiming from a queue.
- `laravel queue:continue database:emails` — resume paused queue.
- `laravel queue:failed` — list failed jobs.
- `laravel queue:retry <id>` / `laravel queue:retry all` — retry failed jobs.
- `laravel queue:forget <id>` — delete one failed job.
- `laravel queue:flush --hours=48` — delete failed jobs.
- `laravel queue:clear redis --queue=emails` — delete pending jobs.
- `laravel queue:retry-batch <batch-id>` — retry failed jobs in an `allow_failures` batch.
- `laravel queue:prune-batches --hours=48 [--unfinished=N] [--cancelled=N]` — prune batch records.
- `/srv/app/app queue:work --concurrency=4` — production worker (systemd ExecStart).
- `laravel workflow:list [--status=failed] [--name=users.onboard] [--attribute tenant=acme] [--json]` — list runs.
- `laravel workflow:show {id} [--json]` — show a run.
- `laravel workflow:retry {id}` — resume failed run from failing step.
- `laravel workflow:cancel {id} [--reason="..."]` / `laravel workflow:cancel --attribute tenant=acme --reason="..." [--limit] [--force]` — cancel runs.
- `laravel workflow:recover` — requeue stranded runs (schedule every five minutes).
- `laravel workflow:prune [--hours=72]` — delete finished runs.
- `laravel reverb:start [--host=127.0.0.1] [--port=9000] [--path=/reverb] [--debug]` — local WebSocket server (needs `reverb` feature).
- `npm install @laravel/echo-react laravel-echo pusher-js` — install Echo client.
- `npm run build` — rebuild assets after Echo config.
- `mkcert -install` / `mkcert localhost` — local TLS certs for Reverb.
- `./your-app schedule:run` (cron every minute) — run due tasks.
- `laravel schedule:work` — run scheduler locally every minute.
- `laravel schedule:list [-v] [--json]` — list tasks and next run (UTC).
- `laravel schedule:clear-cache` — clear stale overlap locks.
- `./your-app schedule:interrupt` — stop in-progress sub-minute repeats after deploy.
