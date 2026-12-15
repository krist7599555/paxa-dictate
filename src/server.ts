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


const page = (token: string) => `<!doctype html>
<html lang="th"><head><meta charset="utf-8"><title>Paxa Dictate (Unofficial)</title></head>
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
