/**
 * Pi notify-done extension
 *
 * Sends a Linux desktop notification when Pi's agent has fully finished a
 * task and is waiting for input. Uses `agent_settled` (not `agent_end`)
 * because agent_end fires while Pi may still auto-retry, auto-compact, or
 * process queued follow-up messages — agent_settled is the true "task done"
 * moment.
 *
 * Also notifies when a blocking prompt opens (question tool, permission gate).
 * Herdr deliberately suppresses its own popups for the active tab, so without
 * this a prompt in the tab you are looking at raises no alert. Those
 * extensions announce the prompt through the shared `herdr:blocked` event.
 *
 * Click-to-raise + focus: the notification carries a `desktop-entry` hint but
 * NO actions. That is deliberate — with no `default` action GNOME activates the
 * application itself on a body click, which raises the *existing* terminal
 * window (gnome-shell calls meta_window_activate; it does not spawn a process).
 * It then destroys the notification, emitting NotificationClosed(id, 2) to us,
 * and on that signal we focus this Pi's pane in herdr (`herdr agent focus`).
 * So one click raises the window and lands on the right pane; nothing is
 * switched at notify time.
 *
 * Caveats:
 *   - Do NOT add a `default` action to "get the click": GNOME then stops
 *     activating the app and only emits ActionInvoked, and raising the window by
 *     hand via org.freedesktop.Application.Activate makes Ghostty open a *new*
 *     window instead of raising the existing one.
 *   - Dismissing with the "X" also reports reason 2, so closing a Pi
 *     notification focuses its pane too. Expiry (reason 1) is ignored.
 *   - The hint makes the notification belong to the terminal's app source, and
 *     GNOME destroys such a source when its sender disconnects
 *     (FdoNotificationDaemonSource._onNameVanished) — hence the persistent
 *     sender below. The same reason rules out a one-shot `gdbus` for hinted
 *     notifications, and only the original sender receives the click signal.
 *
 * Config (environment variables, all optional):
 *   PI_NOTIFY_MIN_SECONDS    minimum task duration in seconds to notify (default 10)
 *   PI_NOTIFY_URGENCY        low | normal | critical (default normal)
 *   PI_NOTIFY_ICON           icon name (default utilities-terminal)
 *   PI_NOTIFY_DESKTOP_ENTRY  desktop-entry hint → identifies the terminal app
 *                            (default: com.mitchellh.ghostty when GHOSTTY_* env
 *                             is present, else empty; "" disables the hint and
 *                             with it click handling)
 *
 * Fallbacks: gjs missing → gdbus without the hint (no click handling); gdbus
 * failing → notify-send; no desktop session at all → OSC 777. Nothing here ever
 * throws — a failure can never break Pi.
 */

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { execFile, spawn, type ChildProcessWithoutNullStreams } from "node:child_process";
import { appendFileSync, existsSync, mkdirSync, renameSync, statSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { homedir, tmpdir } from "node:os";

// ── Debug log (append-only, rotated when it grows past ~1 MiB) ──────────
const LOG_FILE = join(homedir(), ".pi", "notify-done.log");
const LOG_MAX_BYTES = 1_048_576;
try {
  if (statSync(LOG_FILE).size > LOG_MAX_BYTES)
    renameSync(LOG_FILE, `${LOG_FILE}.1`);
} catch {
  // no log yet, or a rotation race with another session — never fatal
}
function log(...parts: unknown[]): void {
  try {
    appendFileSync(LOG_FILE, `${new Date().toISOString()} ${parts.join(" ")}\n`);
  } catch {
    // logging must never break the extension
  }
}

// ── Config ─────────────────────────────────────────────────────────────
const parsedMin = parseFloat(process.env.PI_NOTIFY_MIN_SECONDS ?? "10");
const MIN_SECONDS = Number.isFinite(parsedMin) && parsedMin >= 0 ? parsedMin : 10;
const URGENCY = process.env.PI_NOTIFY_URGENCY ?? "normal";
const ICON = process.env.PI_NOTIFY_ICON ?? "utilities-terminal";
// Hint for click-to-raise. Ghostty is detected rather than assumed, and an
// explicitly empty PI_NOTIFY_DESKTOP_ENTRY disables the hint.
const DESKTOP_ENTRY =
  process.env.PI_NOTIFY_DESKTOP_ENTRY !== undefined
    ? process.env.PI_NOTIFY_DESKTOP_ENTRY
    : process.env.GHOSTTY_RESOURCES_DIR || process.env.TERM_PROGRAM === "ghostty"
      ? "com.mitchellh.ghostty"
      : "";
const DEBOUNCE_MS = 5_000; // ignore agent_settled re-fires within this window
const INPUT_DEBOUNCE_MS = 5_000; // collapse rapid successive input prompts

// ── State (reset on session shutdown) ──────────────────────────────────
let turnStartTime: number | null = null;
let lastNotifiedAt = 0;
let lastInputNotifiedAt = 0;

// ── Helpers ─────────────────────────────────────────────────────────────

function formatDuration(ms: number): string {
  const s = Math.round(ms / 1000);
  if (s < 60) return `${s}s`;
  const m = Math.floor(s / 60);
  if (m < 60) return `${m}m ${s % 60}s`;
  const h = Math.floor(m / 60);
  return `${h}h ${m % 60}m`;
}

function hasDesktopSession(): boolean {
  return Boolean(
    process.env.DISPLAY || process.env.WAYLAND_DISPLAY || process.env.DBUS_SESSION_BUS_ADDRESS,
  );
}

/** Escape a string for use as a GVariant single-quoted literal. */
function gvariantString(s: string): string {
  return s.replace(/\\/g, "\\\\").replace(/'/g, "\\'").replace(/[\x00-\x1f\x7f]/g, " ");
}

function urgencyByte(): number {
  switch (URGENCY) {
    case "low": return 0;
    case "critical": return 2;
    default: return 1;
  }
}

/** Fallback: terminal OSC 777 notification (Ghostty, iTerm2, WezTerm, rxvt-unicode). */
function notifyTerminal(title: string, body: string): void {
  const safe = (s: string) => s.replace(/[\x07\x1b;]/g, " ").replace(/\s+/g, " ").trim();
  process.stdout.write(`\x1b]777;notify;${safe(title)};${safe(body)}\x07`);
}

/** Simple notification, no click-to-raise (no hints support). */
function notifyViaNotifySend(title: string, body: string): void {
  execFile("/usr/bin/notify-send", ["-a", "pi", "-i", ICON, "-u", URGENCY, title, body], { timeout: 5_000 }, (err) => {
    if (err) {
      log("notify-send failed:", (err as NodeJS.ErrnoException).code ?? err.message);
      notifyTerminal(title, body); // missing binary / no daemon → OSC
    } else {
      log("notify-send ok:", title, body);
    }
  });
}

/**
 * The sender helper. A tiny gjs program that owns one D-Bus connection and
 * notifies on demand, so the notification's sender outlives the call and can
 * receive the click. Embedded here (rather than shipped as a sibling file) to
 * keep the extension self-contained; written to XDG_RUNTIME_DIR on first use.
 *
 * Protocol: one JSON object per stdin line, one JSON reply per line on stdout.
 *   in : {title, body, icon, urgency, desktopEntry}
 *   out: {ok: true, id} | {ok: false, error}
 * Exits on stdin EOF, i.e. when Pi exits.
 */
const SENDER_SOURCE = String.raw`// generated by pi notify-done extension — do not edit
imports.gi.versions.Gio = '2.0';
imports.gi.versions.GioUnix = '2.0';
const {Gio, GioUnix, GLib} = imports.gi;

const URGENCY = {low: 0, normal: 1, critical: 2};

const conn = Gio.bus_get_sync(Gio.BusType.SESSION, null);
const stdin = new Gio.DataInputStream({
    base_stream: GioUnix.InputStream.new(0, false),
    close_base_stream: false,
});
const stdout = GioUnix.OutputStream.new(1, false);

function reply(obj) {
    stdout.write_all(JSON.stringify(obj) + '\n', null);
}

// No actions are declared on purpose: GNOME then activates the application
// itself on a body click (which raises the existing window), and destroys the
// notification right after, emitting NotificationClosed. That signal is our
// click notification.
conn.signal_subscribe(null, 'org.freedesktop.Notifications', null,
    '/org/freedesktop/Notifications', null, Gio.DBusSignalFlags.NONE,
    (c, sender, path, iface, signal, params) => {
        if (signal !== 'NotificationClosed')
            return;
        const [id, reason] = params.deepUnpack();
        reply({event: 'closed', id: id, reason: reason});
    });

function notify(msg) {
    const hints = {
        urgency: new GLib.Variant('y', URGENCY[msg.urgency] ?? 1),
    };
    if (msg.desktopEntry)
        hints['desktop-entry'] = new GLib.Variant('s', msg.desktopEntry);

    const params = new GLib.Variant('(susssasa{sv}i)', [
        'pi',
        0,
        msg.icon || 'utilities-terminal',
        msg.title || 'Pi',
        msg.body || '',
        [],
        hints,
        8000,
    ]);

    try {
        const ret = conn.call_sync(
            'org.freedesktop.Notifications',
            '/org/freedesktop/Notifications',
            'org.freedesktop.Notifications',
            'Notify',
            params,
            null,
            Gio.DBusCallFlags.NONE,
            -1,
            null);
        reply({ok: true, id: ret.deepUnpack()[0]});
    } catch (e) {
        reply({ok: false, error: e.message});
    }
}

const loop = GLib.MainLoop.new(null, false);

// Reads must be asynchronous: a blocking read would never return to the main
// context, and then D-Bus signals (ActionInvoked / ActivationToken) would never
// be dispatched.
function readNext() {
    stdin.read_line_async(GLib.PRIORITY_DEFAULT, null, (src, res) => {
        let data = null;
        try {
            [data] = src.read_line_finish_utf8(res);
        } catch (e) {
            reply({ok: false, error: 'read failed: ' + e.message});
            loop.quit();
            return;
        }
        if (data === null) {          // stdin EOF: Pi exited
            loop.quit();
            return;
        }
        if (data.trim()) {
            try {
                notify(JSON.parse(data));
            } catch (e) {
                reply({ok: false, error: 'bad request: ' + e.message});
            }
        }
        readNext();
    });
}

readNext();
loop.run();
`;

const SENDER_DIR =
  process.env.XDG_RUNTIME_DIR ?? join(tmpdir(), `pi-notify-${process.getuid?.() ?? "user"}`);
const SENDER_PATH = join(SENDER_DIR, "pi-notify-sender.js");
// Prefer the absolute path: Pi may run with a PATH that lacks /usr/bin.
const GJS_BIN = existsSync("/usr/bin/gjs") ? "/usr/bin/gjs" : "gjs";
let sender: ChildProcessWithoutNullStreams | null = null;
let senderRetryAfter = 0;
let senderStdout = "";
// Ids we sent, so NotificationClosed signals from other apps are ignored.
const ourNotificationIds = new Set<number>();
// Debounce for focusHerdr(): one click can close several notifications.
let lastFocusAt = 0;
// Notifications written but not yet acknowledged by the helper.
let pendingSends = 0;
let replyWatchdog: ReturnType<typeof setTimeout> | null = null;

/** Start (or reuse) the persistent sender helper. */
function ensureSender(): ChildProcessWithoutNullStreams | null {
  if (sender && sender.exitCode === null && !sender.killed) return sender;
  if (Date.now() < senderRetryAfter) return null;
  try {
    mkdirSync(SENDER_DIR, { recursive: true, mode: 0o700 });
    writeFileSync(SENDER_PATH, SENDER_SOURCE, { mode: 0o600 });
    const child = spawn(GJS_BIN, [SENDER_PATH]); // defaults to piped stdio
    const startedAt = Date.now();
    child.on("error", (e) => {
      log("sender spawn error:", e.message);
      if (sender === child) sender = null;
      senderRetryAfter = Date.now() + 60_000; // don't retry in a tight loop
    });
    child.on("exit", (code, signal) => {
      log("sender exited:", code ?? signal);
      senderStdout = "";
      if (sender !== child) return; // intentional stop, see stopSender()
      sender = null;
      // Notification ids restart when the daemon does; never match stale ones.
      ourNotificationIds.clear();
      // Died right after starting: back off instead of respawning per notification.
      if (Date.now() - startedAt < 5_000) senderRetryAfter = Date.now() + 30_000;
    });
    child.stdout.on("data", (d: Buffer) => {
      senderStdout += String(d);
      let nl = senderStdout.indexOf("\n");
      while (nl >= 0) {
        const line = senderStdout.slice(0, nl).trim();
        senderStdout = senderStdout.slice(nl + 1);
        if (line) handleSenderLine(line);
        nl = senderStdout.indexOf("\n");
      }
    });
    child.stderr.on("data", (d: Buffer) => log("sender stderr:", String(d).trim()));
    child.unref(); // never keep Pi alive just for the helper
    sender = child;
    log("sender started, pid", child.pid);
    return child;
  } catch (e) {
    log("sender start failed:", (e as Error).message);
    senderRetryAfter = Date.now() + 60_000;
    return null;
  }
}

/** Send over the persistent connection. False means "fall back". */
function notifyViaSender(title: string, body: string): boolean {
  const child = ensureSender();
  if (!child?.stdin?.writable) return false;
  try {
    child.stdin.write(
      JSON.stringify({ title, body, icon: ICON, urgency: URGENCY, desktopEntry: DESKTOP_ENTRY }) + "\n",
    );
    pendingSends++;
    armReplyWatchdog();
    log("sender wrote:", title, DESKTOP_ENTRY ? `hint=${DESKTOP_ENTRY}` : "(no hint)");
    return true;
  } catch (e) {
    log("sender write failed:", (e as Error).message);
    return false;
  }
}

function stopSender(): void {
  const child = sender;
  sender = null;
  senderStdout = "";
  ourNotificationIds.clear();
  pendingSends = 0;
  if (replyWatchdog) {
    clearTimeout(replyWatchdog);
    replyWatchdog = null;
  }
  if (!child) return;
  try {
    child.kill();
  } catch {
    // ignore
  }
}

/**
 * The helper answers every request. If it goes silent (hung gjs, wedged bus),
 * restart it rather than losing notifications silently.
 */
function armReplyWatchdog(): void {
  if (replyWatchdog) clearTimeout(replyWatchdog);
  replyWatchdog = setTimeout(() => {
    replyWatchdog = null;
    if (pendingSends <= 0) return;
    log("sender unresponsive with", pendingSends, "pending notification(s); restarting");
    stopSender();
  }, 3_000);
  replyWatchdog.unref?.();
}

type SenderEvent = {
  event?: string;
  ok?: boolean;
  id?: number;
  reason?: number;
  error?: string;
};

/**
 * Focus the pane this Pi runs in. `herdr agent focus <pane>` targets the exact
 * pane (multi-pane tabs included); fall back to the tab when that fails.
 * Debounced because a body click destroys every notification of the source, so
 * a single click can deliver several close events.
 */
function focusHerdr(): void {
  const pane = process.env.HERDR_PANE_ID;
  const tab = process.env.HERDR_TAB_ID;
  if (!pane && !tab) {
    log("not in herdr -> skip focus");
    return;
  }
  if (Date.now() - lastFocusAt < 1_000) {
    log("focus debounce, skip");
    return;
  }

  const bin = process.env.HERDR_BIN_PATH ?? "herdr";

  const focusTab = () => {
    if (!tab) return;
    execFile(bin, ["tab", "focus", tab], { timeout: 5_000 }, (err, _out, stderr) => {
      log(err
        ? `herdr tab focus failed: ${(err as NodeJS.ErrnoException).code ?? err.message} ${String(stderr).trim()}`
        : `herdr tab focus ok: ${tab}`);
    });
  };

  lastFocusAt = Date.now();

  if (!pane) {
    focusTab();
    return;
  }
  execFile(bin, ["agent", "focus", pane], { timeout: 5_000 }, (err, _out, stderr) => {
    if (!err) {
      log(`herdr agent focus ok: ${pane}`);
      return;
    }
    log(`herdr agent focus failed: ${(err as NodeJS.ErrnoException).code ?? err.message} ${String(stderr).trim()} -> trying tab`);
    focusTab();
  });
}

/** Handle one JSON line from the sender helper. */
function handleSenderLine(line: string): void {
  log("sender:", line);
  let msg: SenderEvent;
  try {
    msg = JSON.parse(line) as SenderEvent;
  } catch {
    return;
  }

  // Notify reply ({ok:true,id} or {ok:false,error}).
  if (msg.ok !== undefined) {
    if (pendingSends > 0) pendingSends--;
    if (pendingSends === 0 && replyWatchdog) {
      clearTimeout(replyWatchdog);
      replyWatchdog = null;
    }
    if (!msg.ok) {
      log("sender rejected notification:", msg.error ?? "unknown error");
      return;
    }
    if (typeof msg.id === "number") {
      // Remember the id so we can tell our notifications apart.
      ourNotificationIds.add(msg.id);
      if (ourNotificationIds.size > 50) {
        const oldest = ourNotificationIds.values().next().value;
        if (oldest !== undefined) ourNotificationIds.delete(oldest);
      }
    }
    return;
  }

  if (msg.event === "closed" && typeof msg.id === "number") {
    if (!ourNotificationIds.delete(msg.id)) return; // not ours
    // reason 2 = dismissed. A body click activates the app (GNOME raises the
    // window) and then destroys the notification, so this is our click signal.
    // Dismissing with the "X" reports the same reason; both focus the pane,
    // which is acceptable. reason 1 = expired, ignore.
    if (msg.reason !== 2) {
      log("notification closed without click (reason", msg.reason + "), skip focus");
      return;
    }
    log("notification clicked -> focusing herdr pane");
    focusHerdr();
  }
}

/**
 * Fallback: one-shot gdbus. Deliberately WITHOUT the desktop-entry hint — GNOME
 * destroys an app-identified notification as soon as its sender disconnects,
 * which gdbus does immediately, so the hint would make it vanish.
 */
function notifyViaGdbus(title: string, body: string): void {
  execFile("gdbus", [
    "call", "--session",
    "--dest", "org.freedesktop.Notifications",
    "--object-path", "/org/freedesktop/Notifications",
    "--method", "org.freedesktop.Notifications.Notify",
    "pi",                       // app_name
    "0",                        // replaces_id
    ICON,                       // app_icon
    gvariantString(title),      // summary
    gvariantString(body),       // body
    "[]",                       // actions
    `{'urgency': <byte ${urgencyByte()}>}`, // hints
    "5000",                     // expire_timeout (ms)
  ], { timeout: 5_000 }, (err) => {
    if (err) {
      log("gdbus failed:", (err as NodeJS.ErrnoException).code ?? err.message);
      notifyViaNotifySend(title, body);
    } else {
      log("gdbus ok:", title, body);
    }
  });
}

/**
 * Primary path: persistent sender (keeps the notification alive and lets us
 * receive the click), then gdbus, then notify-send, then the OSC fallback.
 */
function notifySystem(title: string, body: string): void {
  if (!hasDesktopSession()) {
    log("no desktop session -> OSC");
    notifyTerminal(title, body);
    return;
  }

  if (notifyViaSender(title, body)) return;

  log("sender unavailable -> gdbus (no hint)");
  notifyViaGdbus(title, body);
}

// ── Extension ──────────────────────────────────────────────────────────
export default function (pi: ExtensionAPI) {
  // Remember when a run started.
  pi.on("agent_start", () => {
    turnStartTime = Date.now();
    log("agent_start, turnStartTime =", turnStartTime);
  });

  // The real "done" moment: no retry/compaction/follow-up left.
  pi.on("agent_settled", async (_event, ctx) => {
    try {
      if (!ctx.isIdle()) { log("agent_settled: not idle, skip"); return; }
      if (turnStartTime === null) { log("agent_settled: no turnStartTime, skip"); return; }

      const elapsed = Date.now() - turnStartTime;
      log("agent_settled: elapsed =", elapsed, "ms");

      // Debounce: skip quick tasks and rapid re-fires.
      if (elapsed < MIN_SECONDS * 1000) { log("agent_settled: below MIN_SECONDS, skip"); return; }
      if (Date.now() - lastNotifiedAt < DEBOUNCE_MS) { log("agent_settled: debounce, skip"); return; }
      lastNotifiedAt = Date.now();

      log("notifying:", `Task finished in ${formatDuration(elapsed)}`);
      notifySystem("Pi — done", `Task finished in ${formatDuration(elapsed)}`);
    } catch (e) {
      log("agent_settled error:", (e as Error).message);
    }
  });

  // Blocking prompts announce themselves through `herdr:blocked`. Notify right
  // away: unlike a finished task, a prompt is useless if you learn about it late.
  pi.events.on("herdr:blocked", (data) => {
    try {
      const payload = data as { active?: boolean; label?: string } | undefined;
      if (!payload?.active) return;
      if (Date.now() - lastInputNotifiedAt < INPUT_DEBOUNCE_MS) {
        log("herdr:blocked: debounce, skip");
        return;
      }
      lastInputNotifiedAt = Date.now();
      const body = payload.label?.trim() || "Waiting for your input";
      log("notifying input:", body);
      notifySystem("Pi — needs input", body);
    } catch (e) {
      log("herdr:blocked error:", (e as Error).message);
    }
  });

  // Reset per-session state.
  pi.on("session_shutdown", () => {
    turnStartTime = null;
    lastNotifiedAt = 0;
    lastInputNotifiedAt = 0;
    stopSender();
    log("session_shutdown: state reset");
  });
}
