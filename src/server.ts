// The window's page: the Effect UI app (dist/ui/app.js) and the daemon's State over server-sent events,
// on 127.0.0.1 with a random port and a random token every request must carry, so no web page can reach it.
import { NodeHttpServer } from "@effect/platform-node"
import { Effect, FileSystem, Layer, Stream, SubscriptionRef } from "effect"
import { HttpRouter, HttpServer, HttpServerRequest, HttpServerResponse } from "effect/http"
import { createServer } from "node:http"
import type { State } from "./protocol.ts"

export interface UiOptions {
  readonly state: SubscriptionRef.SubscriptionRef<State>
  /** Path of the bundled UI script. */
  readonly appJs: string
  readonly start: (target: "window") => Effect.Effect<void>
  readonly stop: () => Effect.Effect<void>
  readonly saveWords: (text: string) => Effect.Effect<void>
  /** To the clipboard by the helper: WebKit's clipboard API needs a user gesture, lost by the time a Command runs. */
  readonly copy: (text: string) => Effect.Effect<void>
}

const CSS = `
  :root { color-scheme: light dark; --bg:#f6f6f3; --card:#fff; --line:#e4e4df; --muted:#86867f; --ink:#141413; --btn:#141413; --btnInk:#fff;
    --ok:#2f9e5b; --wait:#c98a12; --live:#e5484d; }
  @media (prefers-color-scheme: dark) { :root { --bg:#1c1c1e; --card:#262628; --line:#3a3a3c; --muted:#9a9a9f; --ink:#f2f2f2; --btn:#f2f2f2; --btnInk:#141413;
    --ok:#4cc38a; --wait:#f1b23f; --live:#ff6369; } }
  * { box-sizing: border-box; }
  html, body { margin:0; height:100%; background:var(--bg); color:var(--ink); font: 14px/1.5 -apple-system, "Sukhumvit Set", system-ui, sans-serif; -webkit-user-select:none; }
  /* The title bar row: the traffic lights sit in its first 80px. */
  header { height:44px; padding:0 20px 0 84px; display:flex; align-items:center; gap:12px; }
  h1 { margin:0; font-size:14px; font-weight:600; }
  .logo { width:20px; height:20px; margin-right:-4px; }
  .pill { margin-left:auto; display:inline-flex; align-items:center; gap:7px; font-size:12px; color:var(--muted); border:1px solid var(--line); border-radius:999px; padding:3px 10px 3px 9px; white-space:nowrap; }
  .pill::before { content:""; width:7px; height:7px; border-radius:50%; background:currentColor; }
  .pill.ok::before { background:var(--ok); } .pill.wait::before { background:var(--wait); animation: pulse 1.2s infinite; }
  .pill.live { color:var(--live); border-color:currentColor; } .pill.live::before { animation: pulse 1s infinite; }
  @keyframes pulse { 50% { opacity:.3; } }
  @media (prefers-reduced-motion: reduce) { .pill::before { animation:none !important; } }
  main { padding: 4px 20px 20px; display:flex; flex-direction:column; gap:18px; }
  .lead { margin:0; color:var(--muted); }
  .card { background:var(--card); border:1px solid var(--line); border-radius:16px; overflow:hidden; }
  .card.live { border-color:var(--live); }
  .card label { display:block; padding:14px 16px 0; font-size:12px; color:var(--muted); }
  textarea { display:block; width:100%; height:180px; font:inherit; font-size:16px; line-height:1.6; color:inherit; background:transparent; border:0; outline:none; resize:none; padding:6px 16px 14px; -webkit-user-select:text; }
  .foot { border-top:1px solid var(--line); padding:10px 12px 10px 16px; display:flex; align-items:center; gap:8px; }
  .hint { margin-right:auto; font-size:12px; color:var(--muted); }
  kbd { font: 11px ui-monospace, Menlo, monospace; border:1px solid var(--line); border-bottom-width:2px; border-radius:5px; padding:0 5px; }
  /* Fixed widths: a label that changes never moves its neighbours. */
  button { font:inherit; border:0; border-radius:999px; height:34px; cursor:pointer; display:inline-flex; gap:7px; align-items:center; justify-content:center; white-space:nowrap; }
  button:focus-visible, input:focus-visible { outline:2px solid var(--muted); outline-offset:2px; }
  button:disabled { opacity:.4; cursor:default; }
  .ghost { width:96px; background:transparent; color:var(--ink); border:1px solid var(--line); }
  .primary { width:116px; background:var(--btn); color:var(--btnInk); font-weight:600; }
  .primary::before { content:""; width:9px; height:9px; border-radius:50%; background:var(--live); }
  .primary.live { background:var(--live); color:#fff; } .primary.live::before { border-radius:2px; background:#fff; }
  .tag { margin-left:6px; padding:1px 7px; border:1px solid var(--line); border-radius:999px; font-size:11px; font-weight:500; color:var(--muted); vertical-align:middle; }
  section h2 { margin:0 0 4px; font-size:13px; font-weight:600; display:flex; }
  .saved { margin-left:auto; font-weight:400; font-size:12px; color:var(--ok); }
  .help { margin:0 0 10px; font-size:12px; color:var(--muted); }
  input { width:100%; height:38px; font:inherit; color:inherit; background:var(--card); border:1px solid var(--line); border-radius:10px; padding:0 12px; -webkit-user-select:text; }
  input:focus { outline:none; border-color:var(--muted); }
  ::placeholder { color:var(--muted); }
  dl { margin:0; display:grid; grid-template-columns: 1fr 1fr; gap:1px; background:var(--line); border:1px solid var(--line); border-radius:12px; overflow:hidden; font-size:12px; }
  dl div { background:var(--card); padding:8px 12px; }
  dt { color:var(--muted); } dd { margin:0; }
  code { font: 12px ui-monospace, Menlo, monospace; }
`

const page = (token: string) => `<!doctype html>
<html lang="th"><head><meta charset="utf-8"><title>Paxa Dictate (Unofficial)</title><style>${CSS}</style></head>
<body><div id="app"></div><script type="module" src="/app.js?t=${token}"></script></body></html>`

/** Serves the window's page and API; returns the URL to open, token included. */
export const serveUi = Effect.fn("serveUi")(function*(options: UiOptions) {
  const fs = yield* FileSystem.FileSystem
  const token = crypto.randomUUID()
  const forbidden = HttpServerResponse.text("forbidden", { status: 403 })
  const guarded = <E, R>(handler: (request: HttpServerRequest.HttpServerRequest) => Effect.Effect<HttpServerResponse.HttpServerResponse, E, R>) =>
    (request: HttpServerRequest.HttpServerRequest) =>
      new URL(request.url, "http://localhost").searchParams.get("t") === token ? handler(request) : Effect.succeed(forbidden)
  const done = Effect.succeed(HttpServerResponse.empty({ status: 204 }))

  const routes = Layer.mergeAll(
    HttpRouter.add("GET", "/", guarded(() => Effect.succeed(HttpServerResponse.html(page(token))))),
    HttpRouter.add("GET", "/app.js", guarded(() => fs.readFileString(options.appJs).pipe(
      Effect.map((js) => HttpServerResponse.text(js, { contentType: "text/javascript; charset=utf-8" }))
    ))),
    HttpRouter.add("GET", "/events", guarded(() => Effect.succeed(HttpServerResponse.stream(
      SubscriptionRef.changes(options.state).pipe(
        Stream.map((s) => `data: ${JSON.stringify(s)}\n\n`),
        Stream.encodeText
      ),
      { contentType: "text/event-stream", headers: { "cache-control": "no-store" } }
    )))),
    HttpRouter.add("POST", "/start", guarded(() => Effect.andThen(options.start("window"), done))),
    HttpRouter.add("POST", "/stop", guarded(() => Effect.andThen(options.stop(), done))),
    HttpRouter.add("POST", "/copy", guarded((request) => request.text.pipe(Effect.flatMap(options.copy), Effect.andThen(done)))),
    HttpRouter.add("PUT", "/words", guarded((request) => request.text.pipe(Effect.flatMap(options.saveWords), Effect.andThen(done))))
  )
  const server = yield* Layer.build(
    HttpRouter.serve(routes, { disableLogger: true, disableListenLog: true }).pipe(
      Layer.provideMerge(NodeHttpServer.layer(createServer, { port: 0, host: "127.0.0.1" }))
    )
  )
  const address = HttpServer.formatAddress(server.mapUnsafe.get(HttpServer.HttpServer.key)?.address ?? (yield* Effect.die("no server address")))
  return `${address}/?t=${token}`
})
