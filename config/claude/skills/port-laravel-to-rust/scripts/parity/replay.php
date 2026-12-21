<?php
// Replay requests in-process against the PHP app (no server, no port binding).
// Usage: php -d display_errors=stderr replay.php <php-app-dir> <requests.json> [tokens.json] > php.json
//
// requests.json: [{"m":"GET","u":"/api/x","as":"1","h":{"X-Foo":"bar"},"b":{...}}, ...]
//   m = method, u = URI, as = key into tokens.json for the auth header, h = extra headers,
//   b = JSON body. "{token:KEY}" anywhere in u/h/b is replaced with tokens[KEY].
// Env:
//   PARITY_AUTH_SCHEME  prefix for the Authorization header (default "Bearer"; RealWorld uses "Token")
//   PARITY_ENV          comma-separated KEY=VALUE pairs applied before boot, e.g.
//                       "DB_CONNECTION=sqlite,DB_DATABASE=/abs/php.sqlite,CACHE_STORE=array"
// Point the PHP app at a COPY of the fixture database; the Rust replay gets its own copy.

[$_, $appDir, $requestsFile] = $argv;
$tokensFile = $argv[3] ?? null;

foreach (array_filter(explode(',', getenv('PARITY_ENV') ?: '')) as $pair) {
    putenv($pair);
}
foreach (['APP_DEBUG=false', 'LOG_CHANNEL=stderr', 'SESSION_DRIVER=array'] as $default) {
    [$k] = explode('=', $default, 2);
    if (getenv($k) === false) putenv($default);
}

require "$appDir/vendor/autoload.php";
// Newer PHP deprecations inside the first session start can kill a request; load it early.
@class_exists(Illuminate\Session\ArraySessionHandler::class);
error_reporting(E_ALL & ~E_DEPRECATED);

$scheme = getenv('PARITY_AUTH_SCHEME') ?: 'Bearer';
$tokens = $tokensFile ? json_decode(file_get_contents($tokensFile), true) : [];
$sub = fn (string $s) => preg_replace_callback('/\{token:([^}]+)\}/', fn ($m) => $tokens[$m[1]], $s);

$out = [];
foreach (json_decode(file_get_contents($requestsFile), true) as $r) {
    // A fresh application per request, like PHP-FPM, so no state leaks between requests.
    $app = require "$appDir/bootstrap/app.php";
    $kernel = $app->make(Illuminate\Contracts\Http\Kernel::class);
    $server = ['HTTP_ACCEPT' => 'application/json', 'CONTENT_TYPE' => 'application/json'];
    if (isset($r['as'])) $server['HTTP_AUTHORIZATION'] = "$scheme " . $tokens[(string) $r['as']];
    foreach ($r['h'] ?? [] as $k => $v) $server['HTTP_' . strtoupper(str_replace('-', '_', $k))] = $sub($v);
    $content = array_key_exists('b', $r) ? $sub(json_encode($r['b'])) : null;
    $request = Illuminate\Http\Request::create($sub($r['u']), $r['m'], [], [], [], $server, $content);
    $response = $kernel->handle($request);
    $out[] = [
        'req' => $r['m'] . ' ' . $r['u'] . (isset($r['as']) ? ' as ' . $r['as'] : ''),
        'status' => $response->getStatusCode(),
        'content_type' => $response->headers->get('Content-Type'),
        'body' => $response->getContent(),
    ];
    $kernel->terminate($request, $response);
}
echo json_encode($out, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE), "\n";
