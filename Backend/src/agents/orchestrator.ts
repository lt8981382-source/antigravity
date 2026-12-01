/** Multi-role agent orchestrator with persisted plans, steps, events and cancel. */
import type { Db } from "../db.ts";
import { newId, now } from "../db.ts";
import { HttpError } from "../http/respond.ts";
import { chatStream } from "../providers/manager.ts";
import type { ChatMessage } from "../providers/types.ts";
import { estimateTokens } from "../providers/types.ts";
import { getSetting } from "../settings.ts";

export const AGENT_ROLES = [
  "coordinator",
  "planner",
  "coder",
  "debugger",
  "reviewer",
  "tester",
  "researcher",
  "documenter",
  "browser",
] as const;
export type AgentRole = (typeof AGENT_ROLES)[number];

export const ROLE_INFO: Record<AgentRole, { title: string; description: string; system: string }> = {
  coordinator: {
    title: "Coordinator",
    description: "Chia mục tiêu thành các bước và điều phối subagent",
    system: "You are the coordinator. Break the goal into concrete, ordered steps, assign each to a role, and flag risks that need human approval. Be concise.",
  },
  planner: {
    title: "Planner",
    description: "Lập kế hoạch kỹ thuật nhiều bước",
    system: "You are a senior planner. Produce a numbered implementation plan with files, risks and verification steps. Do not invent APIs that do not exist.",
  },
  coder: {
    title: "Coder",
    description: "Sinh mã nguồn và bản vá",
    system: "You are a senior engineer. Write correct, minimal code. State assumptions explicitly. Never invent secrets or credentials.",
  },
  debugger: {
    title: "Debugger",
    description: "Phân tích log/lỗi và tìm nguyên nhân gốc",
    system: "You are a debugging expert. Start from evidence, list hypotheses, identify the root cause, then propose the smallest fix.",
  },
  reviewer: {
    title: "Reviewer",
    description: "Review code, bảo mật và chất lượng",
    system: "You are a strict code reviewer. Prioritise correctness, security, data loss risks and missing tests. Cite line-level evidence when provided.",
  },
  tester: {
    title: "Tester",
    description: "Thiết kế và viết test",
    system: "You are a test engineer. Derive edge cases, write deterministic tests, and state how to run them.",
  },
  researcher: {
    title: "Researcher",
    description: "Thu thập và tổng hợp thông tin công khai",
    system: "You are a researcher. Only use public, lawful sources. Separate facts from inference and list citations.",
  },
  documenter: {
    title: "Documenter",
    description: "Viết tài liệu kỹ thuật",
    system: "You are a technical writer. Produce accurate documentation with runnable examples.",
  },
  browser: {
    title: "Browser Agent",
    description: "Đọc website công khai và lưu ghi chú",
    system: "You analyse public web page text supplied to you. Do not request credentials or bypass access controls.",
  },
};

export interface AgentTask {
  id: string;
  goal: string;
  status: string;
  role: string;
  projectId: string | null;
  needsApproval: boolean;
  result: string | null;
  error: string | null;
  createdAt: number;
  updatedAt: number;
}

export interface AgentStep {
  id: string;
  idx: number;
  role: string;
  title: string;
  status: string;
  output: string | null;
}

const PLANS: Record<AgentRole, Array<{ role: AgentRole; title: string }>> = {
  coordinator: [
    { role: "planner", title: "Decompose the goal" },
    { role: "coder", title: "Implement the core change" },
    { role: "reviewer", title: "Review risks and quality" },
    { role: "coordinator", title: "Synthesise the result" },
  ],
  planner: [
    { role: "planner", title: "Scope and constraints" },
    { role: "planner", title: "Step-by-step plan" },
    { role: "planner", title: "Risks and verification" },
  ],
  coder: [
    { role: "coder", title: "Inspect context" },
    { role: "coder", title: "Write implementation" },
    { role: "reviewer", title: "Self-review" },
  ],
  debugger: [
    { role: "debugger", title: "Reproduce and gather evidence" },
    { role: "debugger", title: "Root-cause analysis" },
    { role: "coder", title: "Propose the fix" },
  ],
  reviewer: [
    { role: "reviewer", title: "Read the change" },
    { role: "reviewer", title: "Correctness and security review" },
    { role: "reviewer", title: "Actionable summary" },
  ],
  tester: [
    { role: "tester", title: "Identify cases" },
    { role: "tester", title: "Write tests" },
    { role: "tester", title: "Run instructions" },
  ],
  researcher: [
    { role: "researcher", title: "Collect public sources" },
    { role: "researcher", title: "Synthesise findings" },
  ],
  documenter: [
    { role: "documenter", title: "Outline" },
    { role: "documenter", title: "Write documentation" },
  ],
  browser: [
    { role: "browser", title: "Read supplied page" },
    { role: "browser", title: "Extract findings" },
  ],
};

export function isAgentRole(value: string): value is AgentRole {
  return (AGENT_ROLES as readonly string[]).includes(value);
}

export function planFor(role: AgentRole): Array<{ role: AgentRole; title: string }> {
  return PLANS[role];
}

export function needsApprovalFor(goal: string): boolean {
  return /\b(delete|drop|truncate|reset|force|production|prod|migrate|rollback|rm -rf)\b/i.test(goal);
}

export function createTask(
  db: Db,
  userId: string,
  input: { goal: string; projectId?: string | null; role?: AgentRole; autoRun?: boolean },
): AgentTask {
  const role: AgentRole = input.role ?? "coordinator";
  const goal = input.goal.trim();
  if (!goal) throw new HttpError(400, "validation_error", "Goal is required");
  if (goal.length > 8000) throw new HttpError(400, "validation_error", "Goal is too long");
  const id = newId();
  const approval = needsApprovalFor(goal);
  const status = approval ? "awaiting_approval" : "queued";
  const plan = planFor(role);
  const createdAt = now();
  db.prepare(
    `INSERT INTO agent_tasks (id, user_id, project_id, goal, status, plan_json, needs_approval, created_at, updated_at)
     VALUES (?,?,?,?,?,?,?,?,?)`,
  ).run(id, userId, input.projectId ?? null, goal, status, JSON.stringify(plan), approval ? 1 : 0, createdAt, createdAt);

  const insertStep = db.prepare(
    "INSERT INTO agent_steps (id, task_id, idx, role, title, status, created_at) VALUES (?,?,?,?,?,?,?)",
  );
  plan.forEach((step, idx) => {
    insertStep.run(newId(), id, idx, step.role, step.title, "pending", createdAt);
  });
  emit(db, id, "created", { role, goal, approvalRequired: approval });

  const task: AgentTask = {
    id,
    goal,
    status,
    role,
    projectId: input.projectId ?? null,
    needsApproval: approval,
    result: null,
    error: null,
    createdAt,
    updatedAt: createdAt,
  };
  if (input.autoRun !== false && !approval) {
    void runTask(db, userId, id).catch((err) => {
      markFailed(db, id, err instanceof Error ? err.message : String(err));
    });
  }
  return task;
}

export function emit(db: Db, taskId: string, type: string, payload: unknown): void {
  const row = db.prepare("SELECT COALESCE(MAX(seq), 0) AS s FROM agent_events WHERE task_id = ?").get(taskId) as {
    s: number;
  };
  db.prepare("INSERT INTO agent_events (id, task_id, seq, type, payload, created_at) VALUES (?,?,?,?,?,?)").run(
    newId(),
    taskId,
    row.s + 1,
    type,
    JSON.stringify(payload).slice(0, 8000),
    now(),
  );
}

export function getTask(db: Db, userId: string, taskId: string): AgentTask & { steps: AgentStep[]; events: unknown[] } {
  const row = db
    .prepare("SELECT * FROM agent_tasks WHERE id = ? AND user_id = ?")
    .get(taskId, userId) as Record<string, unknown> | undefined;
  if (!row) throw new HttpError(404, "task_not_found", "Agent task not found");
  const steps = db
    .prepare("SELECT * FROM agent_steps WHERE task_id = ? ORDER BY idx")
    .all(taskId) as Array<Record<string, unknown>>;
  const events = db
    .prepare("SELECT * FROM agent_events WHERE task_id = ? ORDER BY seq")
    .all(taskId) as Array<Record<string, unknown>>;
  return {
    id: String(row.id),
    goal: String(row.goal),
    status: String(row.status),
    role: String(row.role ?? ""),
    projectId: (row.project_id as string | null) ?? null,
    needsApproval: Number(row.needs_approval) === 1,
    result: (row.result as string | null) ?? null,
    error: (row.error as string | null) ?? null,
    createdAt: Number(row.created_at),
    updatedAt: Number(row.updated_at),
    steps: steps.map((s) => ({
      id: String(s.id),
      idx: Number(s.idx),
      role: String(s.role),
      title: String(s.title),
      status: String(s.status),
      output: (s.output as string | null) ?? null,
    })),
    events: events.map((e) => ({ seq: Number(e.seq), type: String(e.type), payload: safeJson(e.payload), at: Number(e.created_at) })),
  };
}

export function listTasks(db: Db, userId: string, limit = 50): Array<Record<string, unknown>> {
  return db
    .prepare(
      `SELECT id, goal, status, needs_approval AS needsApproval, project_id AS projectId,
              created_at AS createdAt, updated_at AS updatedAt
       FROM agent_tasks WHERE user_id = ? ORDER BY created_at DESC LIMIT ?`,
    )
    .all(userId, limit) as Array<Record<string, unknown>>;
}

function safeJson(value: unknown): unknown {
  try {
    return typeof value === "string" ? JSON.parse(value) : value;
  } catch {
    return value;
  }
}

function setStatus(db: Db, taskId: string, status: string, patch: { result?: string; error?: string } = {}): void {
  db.prepare(
    "UPDATE agent_tasks SET status = ?, result = COALESCE(?, result), error = COALESCE(?, error), updated_at = ? WHERE id = ?",
  ).run(status, patch.result ?? null, patch.error ?? null, now(), taskId);
}

function markFailed(db: Db, taskId: string, error: string): void {
  setStatus(db, taskId, "failed", { error });
  emit(db, taskId, "failed", { error });
}

const running = new Map<string, AbortController>();

export function cancelTask(db: Db, userId: string, taskId: string): boolean {
  const row = db.prepare("SELECT status FROM agent_tasks WHERE id = ? AND user_id = ?").get(taskId, userId);
  if (!row) throw new HttpError(404, "task_not_found", "Agent task not found");
  const controller = running.get(taskId);
  controller?.abort();
  running.delete(taskId);
  setStatus(db, taskId, "cancelled");
  db.prepare("UPDATE agent_steps SET status = 'cancelled' WHERE task_id = ? AND status IN ('pending','running')").run(taskId);
  emit(db, taskId, "cancelled", {});
  return true;
}

export async function approveTask(db: Db, userId: string, taskId: string): Promise<AgentTask> {
  const row = db.prepare("SELECT * FROM agent_tasks WHERE id = ? AND user_id = ?").get(taskId, userId) as
    | Record<string, unknown>
    | undefined;
  if (!row) throw new HttpError(404, "task_not_found", "Agent task not found");
  if (String(row.status) !== "awaiting_approval") {
    throw new HttpError(409, "invalid_state", `Task is ${row.status}, not awaiting approval`);
  }
  db.prepare("UPDATE agent_tasks SET needs_approval = 0, status = 'queued', updated_at = ? WHERE id = ?").run(now(), taskId);
  emit(db, taskId, "approved", {});
  void runTask(db, userId, taskId).catch((err) => markFailed(db, taskId, String(err)));
  return getTask(db, userId, taskId) as AgentTask;
}

export type CompleteFn = (messages: ChatMessage[], signal?: AbortSignal) => Promise<{ text: string }>;

async function defaultComplete(db: Db, userId: string): Promise<CompleteFn> {
  return async (messages, signal) => {
    let text = "";
    let tokensIn = 0;
    let tokensOut = 0;
    let provider = "unknown";
    let model = "unknown";
    for await (const event of chatStream(db, userId, {
      messages,
      allowFallback: true,
      signal,
      temperature: getSetting<number>(db, userId, "temperature", 0.5),
      maxTokens: getSetting<number>(db, userId, "max_tokens", 1500),
    })) {
      provider = event.provider;
      model = event.model;
      if (event.chunk.type === "text") text += event.chunk.text;
      if (event.chunk.type === "usage") {
        tokensIn = Math.max(tokensIn, event.chunk.tokensIn);
        tokensOut = Math.max(tokensOut, event.chunk.tokensOut);
      }
    }
    db.prepare(
      "INSERT INTO usage_events (id, user_id, provider, model, tokens_in, tokens_out, created_at) VALUES (?,?,?,?,?,?,?)",
    ).run(newId(), userId, provider, model, tokensIn || estimateTokens(JSON.stringify(messages)), tokensOut || estimateTokens(text), now());
    return { text };
  };
}

export async function runTask(
  db: Db,
  userId: string,
  taskId: string,
  opts: { complete?: CompleteFn } = {},
): Promise<AgentTask> {
  const row = db.prepare("SELECT * FROM agent_tasks WHERE id = ? AND user_id = ?").get(taskId, userId) as
    | Record<string, unknown>
    | undefined;
  if (!row) throw new HttpError(404, "task_not_found", "Agent task not found");
  if (String(row.status) === "awaiting_approval") {
    throw new HttpError(409, "approval_required", "Task requires explicit approval first");
  }
  if (running.has(taskId)) throw new HttpError(409, "already_running", "Task is already running");

  const controller = new AbortController();
  running.set(taskId, controller);
  setStatus(db, taskId, "running");
  emit(db, taskId, "started", {});

  const steps = db
    .prepare("SELECT * FROM agent_steps WHERE task_id = ? ORDER BY idx")
    .all(taskId) as Array<Record<string, unknown>>;

  const transcript: string[] = [];
  try {
    const complete = opts.complete ?? (await defaultComplete(db, userId));
    for (const step of steps) {
      if (controller.signal.aborted) throw new HttpError(499, "cancelled", "Task cancelled");
      const idx = Number(step.idx);
      const role = String(step.role);
      const title = String(step.title);
      db.prepare("UPDATE agent_steps SET status = 'running' WHERE id = ?").run(step.id);
      emit(db, taskId, "step_started", { idx, role, title });

      const rolePrompt = isAgentRole(role) ? ROLE_INFO[role].system : "You are a helpful assistant.";
      const messages: ChatMessage[] = [
        { role: "system", content: `${rolePrompt}\n\nRespond in the language of the goal. Be concise.` },
        {
          role: "user",
          content: [
            `Goal: ${String(row.goal)}`,
            `Step ${idx + 1}/${steps.length}: ${title}`,
            transcript.length ? `Previous results:\n${transcript.join("\n---\n").slice(-6000)}` : "",
          ]
            .filter(Boolean)
            .join("\n\n"),
        },
      ];
      const { text } = await complete(messages, controller.signal);
      const output = text.trim();
      transcript.push(`[${role}] ${title}\n${output}`);
      db.prepare("UPDATE agent_steps SET status = 'completed', output = ?, finished_at = ? WHERE id = ?").run(
        output.slice(0, 20_000),
        now(),
        step.id,
      );
      emit(db, taskId, "step_completed", { idx, role, chars: output.length });
    }

    const summary = transcript.slice(-1)[0] ?? "Task completed";
    setStatus(db, taskId, "completed", { result: summary.slice(-8000) });
    emit(db, taskId, "completed", {});
  } catch (err) {
    if (controller.signal.aborted) {
      setStatus(db, taskId, "cancelled");
      emit(db, taskId, "cancelled", {});
    } else {
      const message = err instanceof Error ? err.message : String(err);
      db.prepare("UPDATE agent_steps SET status = 'failed' WHERE task_id = ? AND status = 'running'").run(taskId);
      markFailed(db, taskId, message);
      if (/no ai provider|no_provider/i.test(message)) {
        // A blocked task is not a crash: surface a clear, actionable state.
        setStatus(db, taskId, "blocked", { error: "No AI provider configured. Add a key in Settings → Providers." });
        emit(db, taskId, "blocked", { reason: "no_provider" });
      }
    }
  } finally {
    running.delete(taskId);
  }
  return getTask(db, userId, taskId) as AgentTask;
}

export function cancelAll(db: Db, userId: string): number {
  const rows = db
    .prepare("SELECT id FROM agent_tasks WHERE user_id = ? AND status IN ('queued','running','awaiting_approval')")
    .all(userId) as Array<{ id: string }>;
  for (const row of rows) {
    try {
      cancelTask(db, userId, row.id);
    } catch {
      /* ignore races */
    }
  }
  return rows.length;
}
