// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Server.HttpPlane
// Feature:   ServeBootConfigPlan
//
// Structural SysML v2 requirements for Kontinuum's unified POO production
// server boot configuration planner (`--preset`, `--config-dir`, `--dry-run-boot`),
// fail-closed cross-domain `doctor` preflight, live `/v1/models` catalog union,
// tear-free `/health` dynamic-config summary, and `kontinuum-serve.ss`
// post-bandwidth modularization.

package ServeBootConfigPlan {
  private import ScalarValues::*;

  requirement def BootPrecedenceReq {
    doc /* REQ-SBCP-1: Production server boot parameters MUST compose four
           POO layers in strict C3 precedence (`cli-env > config-dir >
           workload-preset > base-defaults`) with per-parameter provenance
           attribution and cold-slot frame invariance (`LeanPoo`). */
  }

  requirement def BootDoctorPreflightReq {
    doc /* REQ-SBCP-2: Production `kontinuum serve` MUST execute the
           cross-domain coupled `doctor` obligations and compute the
           deterministic SHA-256 `bundle_digest` BEFORE allocating any GPU
           engine or EMMU arena; any failed obligation MUST fail closed. */
  }

  requirement def DryRunBootZeroGpuReq {
    doc /* REQ-SBCP-3: `kontinuum serve --dry-run-boot` MUST resolve presets,
           `<config-dir>/interface.ss`, CLI overrides, provenance, coupled
           `doctor` status, and SHA-256 `bundle_digest` in milliseconds with
           zero GPU/checkpoint loads and zero mutation of live snapshots. */
  }

  requirement def LiveModelsCatalogUnionReq {
    doc /* REQ-SBCP-4: `GET /v1/models` MUST unite the active loaded model ID
           with all active `Runtime.config` `ModelProfile.` catalog entries
           without duplicate IDs while preserving OpenAI list schema parity. */
  }

  requirement def HealthDynamicConfigSnapshotReq {
    doc /* REQ-SBCP-5: `GET /health` MUST surface a tear-free, wait-free
           `dynamic_config` snapshot (`mounted`, `preset`, `bundle_digest`,
           `doctor_ok`, `active_gens`, `active_model_profiles`) backed solely
           by `:std/sync/atomic` acquire loads. */
  }

  requirement def ServeModularizationZeroRawMutexReq {
    doc /* REQ-SBCP-6: `server/http-plane/kontinuum-serve.ss` MUST be
           modularized below 700 LOC by extracting `serve-boot-config.ss`,
           preserving the sealed canonical 5-route surface, and replacing
           the remaining raw mutex lock in `metrics-routes.ss` with native
           `:std/sync/mutex-guard` (`with-owned-mutex-wait`). */
  }

  part def ServeBootConfigPlanner {
    attribute namespace : String = "Server.HttpPlane";
    attribute feature   : String = "ServeBootConfigPlan";
    attribute leanSpec  : String = "dev/proofs/lean/ServeBootConfigPlanSafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/serve_boot_config_plan_spec.qnt";
    attribute implFile  : String = "server/http-plane/serve-boot-config.ss";
  }

  part serveBootPlanner : ServeBootConfigPlanner;

  requirement reqSbcpBootPrecedence        : BootPrecedenceReq;
  requirement reqSbcpBootDoctorPreflight   : BootDoctorPreflightReq;
  requirement reqSbcpDryRunBootZeroGpu     : DryRunBootZeroGpuReq;
  requirement reqSbcpLiveModelsCatalog     : LiveModelsCatalogUnionReq;
  requirement reqSbcpHealthDynamicConfig   : HealthDynamicConfigSnapshotReq;
  requirement reqSbcpServeModularization   : ServeModularizationZeroRawMutexReq;

  satisfy reqSbcpBootPrecedence        by serveBootPlanner;
  satisfy reqSbcpBootDoctorPreflight   by serveBootPlanner;
  satisfy reqSbcpDryRunBootZeroGpu     by serveBootPlanner;
  satisfy reqSbcpLiveModelsCatalog     by serveBootPlanner;
  satisfy reqSbcpHealthDynamicConfig   by serveBootPlanner;
  satisfy reqSbcpServeModularization   by serveBootPlanner;
}
