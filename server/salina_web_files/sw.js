"use strict";
// Only UI files may be cached, never the existing Garmin/transport API.
const CACHE_PREFIX = "salinalive-web-pwa-";
const CACHE = CACHE_PREFIX + "1.1.0";
const SHELL = "/";
const NAVIGATION = new Set(["/", "/web", "/web/"]);
const ASSETS = [
  "/salina-web/style.css?v=1.1.0",
  "/salina-web/app.js?v=1.1.0",
  "/salina-web/pwa.js?v=1.1.0",
  "/salina-web/logo.png",
  "/salina-web/icon-192.png",
  "/salina-web/icon-512.png",
  "/salina-web/icon-maskable-512.png",
  "/salina-web/apple-touch-icon.png",
  "/manifest.webmanifest"
];
const ASSET_SET = new Set(ASSETS);
self.addEventListener("install", event => {
  // A new shell is activated only after every required resource was downloaded.
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE);
    await cache.addAll([SHELL, ...ASSETS].map(url => new Request(url, {cache: "reload"})));
    await self.skipWaiting();
  })());
});
self.addEventListener("activate", event => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys.filter(k => k.startsWith(CACHE_PREFIX) && k !== CACHE).map(k => caches.delete(k)));
    await self.clients.claim();
  })());
});
self.addEventListener("fetch", event => {
  const request = event.request;
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  // Do not handle /health, /search, /nearby, /lines, /departures, or other APIs.
  if (request.mode === "navigate" && NAVIGATION.has(url.pathname)) {
    event.respondWith((async () => {
      try {
        const response = await fetch(request, {cache: "no-cache"});
        if (response.ok && (response.headers.get("content-type") || "").includes("text/html")) return response;
      } catch (_) {}
      const cache = await caches.open(CACHE);
      return (await cache.match(SHELL)) || Response.error();
    })());
    return;
  }
  const key = url.pathname + url.search;
  if (!ASSET_SET.has(key)) return;
  event.respondWith((async () => {
    const cache = await caches.open(CACHE);
    return (await cache.match(key)) || fetch(request);
  })());
});
