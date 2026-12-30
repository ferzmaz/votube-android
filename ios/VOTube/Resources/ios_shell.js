/*
 * iPhone side of app_shell.js: provides the YttShell object the shared script talks to,
 * reports playback, keeps sound going in the background and adds the picture-in-picture button.
 */
(function () {
  "use strict";

  const handler = globalThis.webkit?.messageHandlers?.votNative;
  if (!handler || globalThis.__yttIos) return;
  globalThis.__yttIos = true;
  const isPlayer = "__YTT_ROLE__" === "player";

  function post(method, args) {
    try { handler.postMessage({type: "shell", method, args})?.catch?.(() => {}); } catch (_e) { /* Page is closing. */ }
  }
  const shell = {};
  for (const method of ["openVideo", "browse", "openExternal", "minimize", "onOverlayChanged", "onVideoRect", "onProgress"]) {
    shell[method] = (_token, ...args) => post(method, args);
  }
  globalThis.YttShell = shell;

  // ---------------------------------------------------------------- playback

  const mainVideo = () => document.querySelector(isPlayer ? "#movie_player video" : "ytm-shorts video, #shorts-player video, #movie_player video");
  let playing = false;
  let pausedAt = -1e9;

  function report() {
    const video = mainVideo();
    const now = Boolean(video && !video.paused && !video.ended && (isPlayer || location.pathname.startsWith("/shorts/")));
    if (now === playing) return;
    playing = now;
    post("onPlayback", [now]);
  }
  for (const type of ["playing", "pause", "ended", "emptied"]) document.addEventListener(type, event => {
    if (type === "pause" && event.target === mainVideo()) pausedAt = performance.now();
    report();
  }, true);

  // ---------------------------------------------------------------- background sound

  // iOS pauses the video just before the page learns that it is hidden. Playback is resumed right away
  // if it was running, and YouTube is not told, because it would pause the video again.
  const hiddenGetter = Object.getOwnPropertyDescriptor(Document.prototype, "hidden")?.get;
  const reallyHidden = () => Boolean(hiddenGetter?.call(document));
  let background = true;
  globalThis.__yttSetBackground = value => { background = Boolean(value); };

  if (isPlayer) {
    document.addEventListener("visibilitychange", event => {
      if (!background) return;
      event.stopImmediatePropagation();
      if (!reallyHidden() || performance.now() - pausedAt > 1500 && !playing) return;
      const video = mainVideo();
      if (!video) return;
      for (const delay of [0, 250, 900]) setTimeout(() => {
        if (reallyHidden() && video.paused && !video.ended) video.play().catch(() => {});
      }, delay);
    }, true);
    Object.defineProperty(document, "hidden", {configurable: true, get: () => !background && reallyHidden()});
    Object.defineProperty(document, "visibilityState", {configurable: true,
      get: () => !background && reallyHidden() ? "hidden" : "visible"});
  }

  // ---------------------------------------------------------------- picture in picture

  // YouTube listens for this event to push the video back into the page.
  document.addEventListener("webkitpresentationmodechanged", event => {
    event.stopImmediatePropagation();
    post("onPip", [event.target.webkitPresentationMode === "picture-in-picture"]);
  }, true);

  function togglePip() {
    const video = mainVideo();
    if (!video?.webkitSupportsPresentationMode?.("picture-in-picture")) return post("onPipUnavailable", []);
    video.disablePictureInPicture = false;
    video.webkitSetPresentationMode(video.webkitPresentationMode === "picture-in-picture" ? "inline" : "picture-in-picture");
  }

  function ensurePipButton() {
    const host = document.querySelector("#player-control-overlay .player-controls-top");
    if (!host || host.querySelector(".ytt-pip")) return;
    const ns = "http://www.w3.org/2000/svg";
    const button = document.createElement("button");
    button.className = "ytt-pip";
    button.setAttribute("aria-label", "Картинка в картинке");
    button.style.cssText = "width:40px;height:48px;padding:12px 8px;border:0;background:none;color:#fff";
    const svg = document.createElementNS(ns, "svg");
    svg.setAttribute("viewBox", "0 0 24 24");
    for (const [name, attrs] of [
      ["rect", {x: 2, y: 4, width: 20, height: 16, rx: 2, fill: "none", stroke: "currentColor", "stroke-width": 2}],
      ["rect", {x: 12, y: 11, width: 8, height: 6, rx: 1, fill: "currentColor"}]]) {
      const shape = document.createElementNS(ns, name);
      for (const [key, value] of Object.entries(attrs)) shape.setAttribute(key, value);
      svg.appendChild(shape);
    }
    button.appendChild(svg);
    button.addEventListener("click", event => {
      event.preventDefault();
      event.stopPropagation();
      togglePip();
    });
    host.prepend(button);
  }

  // ---------------------------------------------------------------- color behind the clock

  const canvas = document.createElement("canvas");
  canvas.width = 8;
  canvas.height = 2;
  let lastColor = "";
  function reportColor() {
    const video = mainVideo();
    if (!playing || !video?.videoWidth || document.fullscreenElement) return;
    try {
      const context = canvas.getContext("2d", {willReadFrequently: true});
      context.drawImage(video, 0, 0, video.videoWidth, video.videoHeight / 6, 0, 0, 8, 2);
      const data = context.getImageData(0, 0, 8, 2).data;
      const sum = [0, 0, 0];
      for (let i = 0; i < data.length; i += 4) for (let c = 0; c < 3; c++) sum[c] += data[i + c];
      // Dark enough for the white clock and battery icons.
      const color = sum.map(value => Math.round(value / (data.length / 4) * 0.45));
      if (color.join() === lastColor) return;
      lastColor = color.join();
      post("onColor", color);
    } catch (_e) { /* The stream does not allow reading its frames. */ }
  }

  if (isPlayer) {
    setInterval(ensurePipButton, 600);
    setInterval(reportColor, 1000);
  }
  setInterval(report, 1000);
})();
