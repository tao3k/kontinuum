// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Zero-dependency TypeScript / Node 18+ client SDK for Kontinuum's sealed
// 5-route HTTP API (Wedge A C4 Shield & KV-Cartridge, Route 1 Continuation
// Program VM, and Wedge B 0-ULP RLVR/GRPO Group Rollouts).

export interface ChatMessage {
  role: "system" | "user" | "assistant" | "tool";
  content: string;
}

export interface ProgramBudget {
  max_tokens: number;
  max_branches: number;
  max_rewinds: number;
  max_wall_ms: number;
}

export interface AgentShieldOptions {
  enabled?: boolean;
  relocate_volatile?: boolean;
  sort_tools?: boolean;
  preserve_compaction?: boolean;
}

export interface KvCartridgeOptions {
  id: string;
  pin?: boolean;
  ttl_ms?: number;
}

export interface InferenceProgramRequest {
  messages: ChatMessage[];
  strategy?: "race_verified" | "verify_and_rewind";
  branches?: number;
  max_branch_tokens?: number;
  base_seed?: number;
  temperature?: number;
  clause_delimiters?: string[];
  budget?: Partial<ProgramBudget>;
  verifier?: Record<string, unknown>;
}

export interface RlvrRolloutRequest {
  messages: ChatMessage[];
  group_size: number;
  base_seed?: number;
  turns?: number;
  max_tokens?: number;
  temperature?: number;
  verify_0ulp?: boolean;
  return_token_ids?: boolean;
  return_logprobs?: boolean;
  verifier?: Record<string, unknown>;
}

export class KontinuumHttpError extends Error {
  readonly status: number;
  readonly body: unknown;

  constructor(status: number, body: unknown) {
    super(`Kontinuum HTTP ${status}: ${JSON.stringify(body)}`);
    this.name = "KontinuumHttpError";
    this.status = status;
    this.body = body;
  }
}

export class KontinuumClient {
  private readonly baseUrl: string;
  private readonly headers: Record<string, string>;

  constructor(baseUrl = "http://127.0.0.1:8080", extraHeaders: Record<string, string> = {}) {
    this.baseUrl = baseUrl.replace(/\/+$/, "");
    this.headers = { Accept: "application/json", ...extraHeaders };
  }

  private async request<T = Record<string, unknown>>(
    method: "GET" | "POST",
    path: string,
    body?: unknown,
  ): Promise<T> {
    const headers: Record<string, string> = { ...this.headers };
    if (body !== undefined) {
      headers["Content-Type"] = "application/json";
    }
    const resp = await fetch(`${this.baseUrl}${path}`, {
      method,
      headers,
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
    const text = await resp.text();
    let parsed: unknown = text;
    try {
      parsed = text ? JSON.parse(text) : {};
    } catch {
      // Keep raw error string
    }
    if (!resp.ok) {
      throw new KontinuumHttpError(resp.status, parsed);
    }
    return parsed as T;
  }

  health(): Promise<Record<string, unknown>> {
    return this.request("GET", "/health");
  }

  metrics(): Promise<Record<string, unknown>> {
    return this.request("GET", "/metrics");
  }

  models(): Promise<Record<string, unknown>> {
    return this.request("GET", "/v1/models");
  }

  chatWithC4Shield(opts: {
    messages: ChatMessage[];
    max_tokens?: number;
    temperature?: number;
    agent_shield?: AgentShieldOptions;
    kv_cartridge?: KvCartridgeOptions;
    tools?: Record<string, unknown>[];
    kv_scope?: Record<string, string>;
  }): Promise<Record<string, unknown>> {
    return this.request("POST", "/v1/chat/completions", {
      messages: opts.messages,
      max_tokens: opts.max_tokens ?? 64,
      temperature: opts.temperature ?? 0.0,
      stream: false,
      c4_shield: true,
      agent_shield: {
        enabled: true,
        relocate_volatile: true,
        sort_tools: true,
        preserve_compaction: true,
        ...opts.agent_shield,
      },
      ...(opts.kv_cartridge ? { kv_cartridge: opts.kv_cartridge } : {}),
      ...(opts.tools ? { tools: opts.tools } : {}),
      ...(opts.kv_scope ? { kv_scope: opts.kv_scope } : {}),
    });
  }

  runInferenceProgram(req: InferenceProgramRequest): Promise<Record<string, unknown>> {
    const branches = req.branches ?? 4;
    return this.request("POST", "/v1/chat/completions", {
      messages: req.messages,
      temperature: req.temperature ?? 0.6,
      stream: false,
      inference_program: {
        strategy: req.strategy ?? "race_verified",
        branches,
        max_branch_tokens: req.max_branch_tokens ?? 32,
        base_seed: req.base_seed ?? 42,
        ...(req.clause_delimiters ? { clause_delimiters: req.clause_delimiters } : {}),
        budget: {
          max_tokens: req.budget?.max_tokens ?? 256,
          max_branches: req.budget?.max_branches ?? branches,
          max_rewinds: req.budget?.max_rewinds ?? 2,
          max_wall_ms: req.budget?.max_wall_ms ?? 20000,
        },
        ...(req.verifier ? { verifier: req.verifier } : {}),
      },
    });
  }

  runRlvrRollout(req: RlvrRolloutRequest): Promise<Record<string, unknown>> {
    return this.request("POST", "/v1/chat/completions", {
      messages: req.messages,
      temperature: req.temperature ?? 0.7,
      stream: false,
      rlvr_rollout: {
        group_size: req.group_size,
        base_seed: req.base_seed ?? 20260401,
        turns: req.turns ?? 1,
        max_tokens: req.max_tokens ?? 32,
        return_token_ids: req.return_token_ids ?? true,
        return_logprobs: req.return_logprobs ?? true,
        verify_0ulp: req.verify_0ulp ?? true,
        ...(req.verifier ? { verifier: req.verifier } : {}),
      },
    });
  }
}
