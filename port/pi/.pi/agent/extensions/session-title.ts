/**
 * session-title — give every session a short, useful name, and keep it current.
 *
 * Replaces @nicknisi/pi-session-name with the parts that pay for themselves:
 *
 * - Auto-name the first real prompt with a small LLM title call, falling back
 *   to the prompt's first line when the model is unavailable.
 * - Mirror the name into the terminal title: `fix login bug — dotfiles`.
 * - Re-title when the work drifts to a different task, judged by a classifier
 *   every RENAME_EVERY user prompts.
 *
 * Deliberately omitted versus the package: a JSON config file (edit the
 * constants below), the `/sn` and `/sessions` commands, token-usage recording,
 * rebranded-app titles, and multi-provider classifier fallback.
 *
 * The `sessionId` passed to `modelRegistry.complete()` matters: opencode-go
 * rejects side requests without it (`400 MissingSessionID`) because it routes
 * on the `x-opencode-session` header.
 */

import type { Message } from '@earendil-works/pi-ai';
import type { ExtensionAPI, ExtensionContext, SessionEntry } from '@earendil-works/pi-coding-agent';
import { basename } from 'node:path';

/** Cheap chat model for titles; undefined auth falls back to the session model. */
const TITLE_MODEL = 'opencode-go/deepseek-v4.1-flash';
/** Classifier that decides whether the task changed. */
const CLASSIFIER = 'opencode-go/jev-1.14';
/** Hard cap for a session name. */
const MAX_CHARS = 40;
/** Words requested from the title model. */
const MAX_WORDS = 6;
/** User prompts between drift checks. */
const RENAME_EVERY = 3;
/** Classifier probability needed to re-title (0-1). */
const RENAME_THRESHOLD = 0.85;
/** Prompts shorter than this ("ok", "thanks") carry no task to name. */
const MIN_TASK_WORDS = 3;
/** Custom entry marking a name this extension set; only those may be replaced. */
const AUTO_ENTRY = 'session-title-auto';

// ── Text helpers ──────────────────────────────────────────────────────────

function truncate(text: string, max: number): string {
  return text.length > max ? `${text.slice(0, max - 1)}…` : text;
}

/** Plain text of a message whose content is either a string or content blocks. */
function contentToText(content: unknown): string {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return '';
  return content
    .filter((c): c is { type: 'text'; text: string } => (c as { type?: string } | null)?.type === 'text')
    .map((c) => c.text)
    .join(' ');
}

function hasTask(text: string): boolean {
  return text.split(/\s+/).filter((w) => /[\p{L}\p{N}]/u.test(w)).length >= MIN_TASK_WORDS;
}

/** The task part of a prompt: skill-expanded prompts carry their args after the block. */
function taskText(text: string): string | undefined {
  const skill = text.match(/^<skill name="([^"]+)"[^>]*>[\s\S]*?<\/skill>\s*(.*)$/);
  if (skill) {
    const args = skill[2]!.trim();
    return args && hasTask(args) ? args : skill[1]!;
  }
  return hasTask(text) ? text : undefined;
}

/** First task-stating user message in the branch, so resumed sessions name from their start. */
function firstTaskText(branch: SessionEntry[]): string | undefined {
  for (const entry of branch) {
    if (entry.type === 'message' && entry.message.role === 'user') {
      const text = taskText(contentToText(entry.message.content));
      if (text) return text;
    }
  }
  return undefined;
}

/** Recent task-stating prompts (oldest first) plus the last assistant reply, for the drift check. */
function recentWork(branch: SessionEntry[], count: number): { prompts: string[]; reply: string } {
  const prompts: string[] = [];
  let reply = '';
  for (let i = branch.length - 1; i >= 0 && prompts.length < count; i--) {
    const entry = branch[i]!;
    if (entry.type !== 'message') continue;
    if (entry.message.role === 'user') {
      const text = taskText(contentToText(entry.message.content));
      if (text) prompts.unshift(truncate(text, 500));
    } else if (entry.message.role === 'assistant' && !reply) {
      reply = truncate(contentToText(entry.message.content).trim(), 1000);
    }
  }
  return { prompts, reply };
}

/** Strip control characters so a name cannot break the terminal-title escape sequence. */
function cleanName(text: string): string {
  return text
    .replace(/[\p{Cc}\p{Bidi_Control}]/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

/** Last name this extension recorded, so a manual `/name` makes the session ineligible. */
function lastAutoName(entries: SessionEntry[]): string | undefined {
  for (let i = entries.length - 1; i >= 0; i--) {
    const entry = entries[i]!;
    if (entry.type === 'custom' && entry.customType === AUTO_ENTRY) {
      const name = (entry.data as { name?: unknown } | undefined)?.name;
      return typeof name === 'string' ? name : undefined;
    }
  }
  return undefined;
}

function heuristicName(text: string): string | null {
  const firstLine = text
    .split('\n')
    .map((l) => l.trim())
    .find((l) => l.length > 0);
  const name = cleanName((firstLine ?? text).replace(/\s+/g, ' '));
  return name ? truncate(name, MAX_CHARS) : null;
}

// ── Extension ─────────────────────────────────────────────────────────────

export default function sessionTitle(pi: ExtensionAPI): void {
  let autoNamed = false;
  let shutDown = false;
  /** User prompts seen since the last drift check. */
  let promptsSinceCheck = 0;
  let titleAbort: AbortController | null = null;
  let renameAbort: AbortController | null = null;

  pi.on('session_start', (_event, ctx) => {
    promptsSinceCheck = 0;
    if (!ctx.hasUI) return;
    // Defer past pi's built-in terminal-title update on startup.
    setTimeout(() => {
      if (!shutDown) setTitle(ctx, pi.getSessionName());
    }, 0);
  });

  pi.on('session_info_changed', (event, ctx) => {
    if (ctx.hasUI) setTitle(ctx, event.name);
  });

  pi.on('session_shutdown', () => {
    shutDown = true;
    titleAbort?.abort();
    titleAbort = null;
    renameAbort?.abort();
    renameAbort = null;
  });

  function setTitle(ctx: ExtensionContext, name: string | undefined): void {
    const dir = basename(ctx.cwd) || ctx.cwd;
    try {
      ctx.ui.setTitle(cleanName(name ? `${name} — ${dir}` : `π — ${dir}`));
    } catch {
      // Titles are cosmetic; a terminal that rejects them must not break the run.
    }
  }

  // ── Auto-naming on the first prompt ────────────────────────────────────

  pi.on('before_agent_start', (event, ctx) => {
    if ('messageType' in event && event.messageType !== 'user') return;
    if (pi.getSessionName()) {
      promptsSinceCheck++;
      autoNamed = true;
      return;
    }
    if (autoNamed) return;

    // A resumed unnamed session is named from its first prompt, not this one.
    const text = firstTaskText(ctx.sessionManager.getBranch()) ?? taskText(event.prompt);
    if (!text) return;

    autoNamed = true;
    // Not awaited: naming must never delay the agent run.
    autoName(ctx, text).catch(() => {});
  });

  async function autoName(ctx: ExtensionContext, text: string): Promise<void> {
    const name = cleanName((await llmTitle(ctx, text)) ?? heuristicName(text) ?? '');
    // The name may have been set, or the session replaced, while the title was in flight.
    if (!name || shutDown || pi.getSessionName()) return;
    pi.setSessionName(name);
    pi.appendEntry(AUTO_ENTRY, { name });
    if (ctx.hasUI) ctx.ui.notify(`Session named: ${name}`, 'info');
  }

  /** Ask the title model for a short title; null on any failure. */
  async function llmTitle(
    ctx: ExtensionContext,
    text: string,
    label = "User's first prompt",
  ): Promise<string | null> {
    const controller = new AbortController();
    titleAbort = controller;
    try {
      const model = await resolveTitleModel(ctx, controller.signal);
      if (!model || controller.signal.aborted) return null;

      const message: Message = {
        role: 'user',
        content: [{ type: 'text', text: `${label}:\n${truncate(text, 1000)}` }],
        timestamp: Date.now(),
      };
      const response = await ctx.modelRegistry.complete(
        model,
        {
          systemPrompt: `You name coding-agent sessions. Reply with ONLY a title of at most ${MAX_WORDS} words. No quotes, no trailing punctuation, no explanation.`,
          messages: [message],
        },
        // Without sessionId, opencode-go answers 400 MissingSessionID.
        { signal: controller.signal, sessionId: ctx.sessionManager.getSessionId() },
      );
      if (controller.signal.aborted || response.stopReason !== 'stop') return null;

      const raw = response.content
        .filter((c): c is { type: 'text'; text: string } => c.type === 'text')
        .map((c) => c.text)
        .join(' ')
        .trim();
      const title = cleanName(
        (raw.split('\n')[0] ?? '')
          .replace(/^#+\s*/, '')
          .replace(/(^|\W)(\*\*|__)(?=\S)(.+?)(?<=\S)\2(?=\W|$)/g, '$1$3')
          .replace(/^["'`]+|["'`]+$/g, '')
          .replace(/[.!?]+$/, ''),
      );
      return title ? truncate(title, MAX_CHARS) : null;
    } catch {
      return null;
    } finally {
      if (titleAbort === controller) titleAbort = null;
    }
  }

  /** The configured title model when it has credentials, else the session model. */
  async function resolveTitleModel(ctx: ExtensionContext, signal: AbortSignal) {
    const slash = TITLE_MODEL.indexOf('/');
    const provider = TITLE_MODEL.slice(0, slash);
    const id = TITLE_MODEL.slice(slash + 1);
    try {
      const available = await ctx.modelRegistry.getAvailableOfType('chat', provider, { signal });
      const model = available.find((m) => m.id === id);
      if (model) return model;
    } catch {
      // Credential lookups can fail; the session model is still a valid title model.
    }
    return signal.aborted ? undefined : ctx.model;
  }

  // ── Re-title when the work moves on ───────────────────────────────────

  pi.on('agent_settled', (event, ctx) => {
    if (event.aborted || shutDown || promptsSinceCheck < RENAME_EVERY) return;
    const name = pi.getSessionName();
    // Only names this extension set are eligible; `/name` wins forever.
    if (!name || name !== lastAutoName(ctx.sessionManager.getEntries())) return;
    // Not awaited: nothing should wait on the rename.
    maybeRename(ctx, name).catch(() => {});
  });

  async function maybeRename(ctx: ExtensionContext, name: string): Promise<void> {
    renameAbort?.abort();
    const controller = new AbortController();
    renameAbort = controller;
    try {
      const classifier = await findClassifier(ctx);
      if (!classifier || controller.signal.aborted) return;

      const { prompts, reply } = recentWork(ctx.sessionManager.getBranch(), 3);
      if (prompts.length === 0) return;

      const result = await ctx.modelRegistry.classify(
        classifier,
        {
          state: { sessionName: name, recentUserPrompts: prompts, lastAssistantReply: reply },
          questions: {
            q: {
              type: 'bool',
              instructions:
                'A coding-agent session is named after the task it started with. Judge whether the recent work has moved on to a different task than the one the session name describes.',
              criteria: {
                true: 'The recent prompts are about a different task than the session name describes.',
                false:
                  'The recent prompts continue the named task, including related subtasks, follow-ups, fixes, refinements or reviews of the same work.',
              },
            },
          },
        },
        { signal: controller.signal },
      );
      const answer = result.stopReason === 'stop' ? result.answers.q : undefined;
      if (answer?.type !== 'bool') return; // no verdict: keep the count and retry next settle
      promptsSinceCheck = 0;
      if (answer.probability < RENAME_THRESHOLD || controller.signal.aborted) return;

      // Name the new task from the prompt that started it: titling the last few
      // prompts together yields titles that mention the old task as well.
      const latest = prompts.at(-1)!;
      const next = cleanName((await llmTitle(ctx, latest, 'Latest user prompt')) ?? heuristicName(latest) ?? '');
      // A manual rename, `/sn clear`, or a session switch may have happened meanwhile.
      if (!next || next.toLowerCase() === name.toLowerCase() || shutDown || controller.signal.aborted) return;
      if (pi.getSessionName() !== name) return;

      pi.setSessionName(next);
      pi.appendEntry(AUTO_ENTRY, { name: next });
      if (ctx.hasUI) ctx.ui.notify(`Session renamed: ${next}`, 'info');
    } catch {
      // Renaming is best-effort; classifier outages must not surface.
    } finally {
      if (renameAbort === controller) renameAbort = null;
    }
  }

  /** The configured classifier, when it has credentials. */
  async function findClassifier(ctx: ExtensionContext) {
    try {
      const available = await ctx.modelRegistry.getAvailableOfType('classifier');
      return available.find((m) => `${m.provider}/${m.id}` === CLASSIFIER);
    } catch {
      return undefined;
    }
  }
}
