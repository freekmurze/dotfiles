#!/usr/bin/env bash
# Inventory a Laravel PHP app for a port to Laravel for Rust.
# Usage: inventory.sh [path-to-php-app]   (prints Markdown to stdout)
set -uo pipefail

ROOT="${1:-.}"
cd "$ROOT" || { echo "no such directory: $ROOT" >&2; exit 1; }
[ -f artisan ] || { echo "not a Laravel app (no artisan): $ROOT" >&2; exit 1; }

section() { printf '\n## %s\n\n' "$1"; }

# list_files <title> <dir...>: PHP files under the given dirs, relative paths
list_files() {
  local title="$1"; shift
  local found
  found=$(find "$@" -type f -name '*.php' 2>/dev/null | sort)
  section "$title ($(printf '%s' "$found" | grep -c . ))"
  [ -n "$found" ] && printf '%s\n' "$found" | sed 's/^/- /' || echo "_none_"
}

echo "# Port inventory: $(basename "$(pwd)")"
echo
echo "Generated $(date -u +%Y-%m-%dT%H:%MZ)."

section "Versions"
if [ -f composer.json ]; then
  php_req=$(grep -E '"php"\s*:' composer.json | head -1 | sed 's/^ *//')
  fw_req=$(grep -E '"laravel/framework"\s*:' composer.json | head -1 | sed 's/^ *//')
  echo "- ${php_req:-php: unknown}"
  echo "- ${fw_req:-laravel/framework: unknown}"
fi
[ -f composer.lock ] && grep -A1 '"name": "laravel/framework"' composer.lock | grep version | sed 's/^ */- locked: /'

section "Database"
if [ -f .env.example ]; then
  grep -E '^(DB_|REDIS_|QUEUE_CONNECTION|CACHE_STORE|CACHE_DRIVER|SESSION_DRIVER|BROADCAST_|MAIL_MAILER|FILESYSTEM_DISK)' .env.example | sed 's/^/- /'
else
  echo "_no .env.example_"
fi

section "Composer packages (require)"
if command -v php >/dev/null 2>&1 && [ -f composer.json ]; then
  php -r '$j=json_decode(file_get_contents("composer.json"),true);
    foreach(["require","require-dev"] as $k){ foreach(($j[$k]??[]) as $n=>$v){ echo "- $n $v".($k==="require-dev"?" (dev)":"")."\n"; } }'
elif [ -f composer.json ]; then
  sed -n '/"require"/,/}/p;/"require-dev"/,/}/p' composer.json | grep -E '^\s*"[^"]+/' | sed 's/^ */- /'
fi

section "Frontend"
if [ -f package.json ]; then
  for p in @inertiajs/react @inertiajs/vue3 @inertiajs/svelte livewire react vue svelte alpinejs tailwindcss vite; do
    grep -q "\"$p\"" package.json && echo "- $p"
  done
fi
grep -rqs "livewire/livewire" composer.json && echo "- Livewire (composer) — no Rust equivalent; plan a rewrite"

section "Routes"
echo "Route files (read every one; packages such as laravel/mcp register routes outside web.php):"
find routes -type f -name '*.php' 2>/dev/null | sort | sed 's/^/- /'
echo
routes_json=""
routes_err=""
# Keep artisan from writing into the source repo (logs, compiled views).
ro_env="LOG_CHANNEL=stderr VIEW_COMPILED_PATH=${TMPDIR:-/tmp}"
if command -v php >/dev/null 2>&1; then
  routes_json=$(env $ro_env php -d display_errors=stderr artisan route:list --json 2>/dev/null) || routes_err=$(env $ro_env php -d display_errors=stderr artisan route:list --json 2>&1 >/dev/null | tail -3)
fi
if [ -n "$routes_json" ] && [ "${routes_json#[}" != "$routes_json" ]; then
  printf '%s' "$routes_json" | php -r '$r=json_decode(stream_get_contents(STDIN),true);
    echo "| Method | URI | Name | Action | Middleware | Defined in |\n|---|---|---|---|---|---|\n";
    foreach($r as $x){ $m=is_array($x["middleware"]??null)?implode(", ",$x["middleware"]):($x["middleware"]??"");
      $src=$x["path"]??""; if(str_contains($src,"vendor/")) $src="vendor (package)";
      printf("| %s | %s | %s | %s | %s | %s |\n",$x["method"],$x["uri"],$x["name"]??"",str_replace("App\\Http\\Controllers\\","",$x["action"]),$m,$src); }
    echo "\nTotal: ".count($r)." (includes package routes; decide per route whether it belongs to the app)\n";'
else
  echo "_php artisan route:list failed${routes_err:+: }${routes_err}_"
  echo "_Fix the cause (missing .env, vendor/, DB, writable storage) or read the route files above._"
  echo
  echo "Route declarations: $(grep -rhoE "Route::(get|post|put|patch|delete|any|match|resource|apiResource|view|redirect)" routes 2>/dev/null | wc -l | tr -d ' ')"
fi

list_files "Controllers"          app/Http/Controllers
list_files "Form requests"        app/Http/Requests
list_files "Middleware"           app/Http/Middleware
list_files "API resources"        app/Http/Resources
list_files "Models"               app/Models
list_files "Policies"             app/Policies
list_files "Jobs"                 app/Jobs
list_files "Events"               app/Events
list_files "Listeners"            app/Listeners
list_files "Observers"            app/Observers
list_files "Mail"                 app/Mail
list_files "Notifications"        app/Notifications
list_files "Console commands"     app/Console/Commands
list_files "Service providers"    app/Providers
list_files "Broadcast channels"   routes/channels.php
list_files "Rules (validation)"   app/Rules
list_files "Casts"                app/Casts
list_files "Enums"                app/Enums
list_files "Actions / services"   app/Actions app/Services app/Support app/Domain
list_files "Livewire components"  app/Livewire app/Http/Livewire
list_files "MCP servers/tools"    app/Mcp
list_files "Migrations"           database/migrations
list_files "Factories"            database/factories
list_files "Seeders"              database/seeders
list_files "Config"               config
list_files "Tests"                tests

section "Schedule"
sched=$(grep -rnE "Schedule::|->(command|job|call|exec)\(" routes/console.php app/Console/Kernel.php bootstrap/app.php 2>/dev/null)
[ -n "$sched" ] && printf '%s\n' "$sched" | sed 's/^/- /' || echo "_none_"

section "Closure commands (routes/console.php)"
cl=$(grep -nE "Artisan::command\(" routes/console.php 2>/dev/null)
[ -n "$cl" ] && printf '%s\n' "$cl" | sed 's/^/- /' || echo "_none_"

section "Service provider boot calls (each needs a mapping decision)"
bootc=$(grep -rnE "(Model|Date|DB|Password|Gate|Event|RateLimiter|URL|Vite|JsonResource|Paginator|Relation|Schema)::[a-zA-Z]+\(" app/Providers bootstrap/app.php 2>/dev/null)
[ -n "$bootc" ] && printf '%s\n' "$bootc" | sed 's/^ *//; s/^/- /' || echo "_none_"

section "Views"
blade=$(find resources/views -name '*.blade.php' 2>/dev/null | wc -l | tr -d ' ')
pages=$(find resources/js -type f -ipath '*/pages/*' 2>/dev/null | sort -fu | wc -l | tr -d ' ')
echo "- Blade templates: $blade"
echo "- Inertia pages: $pages"

section "Other app/ directories (not covered above)"
known="Http Models Policies Jobs Events Listeners Observers Mail Notifications Console Providers Rules Casts Enums Actions Services Support Domain Livewire Mcp"
for d in app/*/; do
  n=$(basename "$d"); case " $known " in *" $n "*) ;; *) echo "- app/$n ($(find "$d" -name '*.php' | wc -l | tr -d ' ') files)";; esac
done

section "Custom guards and token formats (the biggest auth decision)"
cg=$(grep -rnE "Auth::(extend|viaRequest|provider)\\(" app bootstrap 2>/dev/null)
[ -n "$cg" ] && printf '%s\n' "$cg" | sed 's/^ *//; s/^/- /'
tf=$(grep -rlE "Jwt|JWT|HasApiTokens|personal_access_tokens|Passport" app config 2>/dev/null | sort)
[ -n "$tf" ] && { echo "Files that handle tokens (read them; port the format byte for byte):"; printf '%s\n' "$tf" | sed 's/^/- /'; }
[ -z "$cg$tf" ] && echo "_none: session guard only_"

section "Error rendering and messages (shape API error bodies)"
eh=$(grep -nE "renderable|render\(|reportable|shouldRenderJsonWhen|->render\(" app/Exceptions/Handler.php bootstrap/app.php 2>/dev/null)
[ -n "$eh" ] && printf '%s\n' "$eh" | sed 's/^ *//; s/^/- /' || echo "_no custom exception rendering found_"
langs=$(find lang resources/lang -type f 2>/dev/null | sort)
[ -n "$langs" ] && { echo; echo "Translation overrides (validation messages may differ from the framework's):"; printf '%s\n' "$langs" | sed 's/^/- /'; }
fw=$(grep -A1 '"name": "laravel/framework"' composer.lock 2>/dev/null | grep -oE 'v[0-9]+' | head -1)
case "$fw" in v[0-9]) echo; echo "- Laravel ${fw}: validation message wording predates 10.x; plan for message parity.";; esac

section "Things that usually need a decision"
for pat in "DB::raw" "DB::statement" "morphTo" "morphMany" "morphToMany" "SoftDeletes" "Bus::batch" "Bus::chain" \
           "ShouldBroadcast" "Gate::define" "Cache::lock" "Storage::disk" "Http::" "Process::" "Pennant" "Scout" \
           "Cashier" "laravel/mcp" "laravel/ai" "Sanctum" "Passport" "Socialite" "Horizon" "Telescope" "Nova" "Filament" "spatie/"; do
  n=$(grep -rlF "$pat" app routes config database composer.json 2>/dev/null | wc -l | tr -d ' ')
  [ "$n" != "0" ] && echo "- \`$pat\` in $n file(s)"
done
echo
echo "_Check each against references/concept-map.md (\"Not available\" list) before planning._"
