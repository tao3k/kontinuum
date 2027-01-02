// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Runtime.Config
// Feature:   DynamicConfigModelCatalog
//
// Structural SysML v2 contract for Kontinuum's unified POO Dynamic Configuration
// interface (`Profiles.Config` + `Runtime.config` + `Server.IdwrMesh` gateway
// model catalog projection) converged onto native Gerbil `:std/sync/atomic` and
// `:std/sync/mutex-guard`.

package DynamicConfigModelCatalogContext {
  private import ScalarValues::*;

  requirement <'REQ-DCMC-1'> UnifiedModelCatalogDomain {
    doc /* Model profile loading MUST be a first-class declarative POO ConfigDomain (`models`)
           in `Profiles.Config` (`DefaultConfigInterface.`), sharing the exact same
           `DynamicConfigInterfaceBase.` protocol as `serving`, `headroom`, and `concurrency`. */
  }

  requirement <'REQ-DCMC-2'> ColdSlotImmutability {
    doc /* Live hot-reloads MUST reject mutations to cold weight/arena/KV-layout slots
           (`pinned-weight-dtype`, `weight-arena-mode`, `kv-page-layout`) fail-closed,
           guaranteeing `weightReloads == 0`. */
  }

  requirement <'REQ-DCMC-3'> CatalogFailClosedValidation {
    doc /* Every active profile ID and fallback profile ID in the `models` domain MUST
           resolve in `ModelProfileCatalog`, and `1 <= length(active-profile-ids) <= max-active-models`
           MUST hold fail-closed (`brokenActivations == 0`). */
  }

  requirement <'REQ-DCMC-4'> DeclarativeMigrationAndTombstones {
    doc /* vLLM/SGLang terminology aliases (`served-model-name`, `served-models`, `model-catalog`)
           MUST migrate declaratively through `ConfigDomainBase.` while retired tombstones
           (`hardcoded-qwen-pair`, `hardcoded-model-table`) fail closed with diagnostics. */
  }

  requirement <'REQ-DCMC-5'> NativeSyncAtomicReadAndGuardedWrite {
    doc /* `Runtime.config` MUST use zero raw mutex locking: active snapshot reads and
           pinned-actor tracking MUST be lock-free via `:std/sync/atomic`, and serialized
           mutations MUST use `:std/sync/mutex-guard` (`with-owned-mutex-wait`) so exceptions
           never abandon domain locks (`tornReads == 0`). */
  }

  requirement <'REQ-DCMC-6'> ShadowCasPromotionAndBoundedRollback {
    doc /* Evolution shadow promotion MUST compare-and-swap against `expected-base-gen`,
           and `O(1)` rollback MUST monotonically increment generation while keeping
           `historyLen <= maxHistory`. */
  }

  requirement <'REQ-DCMC-7'> GatewayLiveCatalogSyncAndAdminMount {
    doc /* `Server.IdwrMesh` `mesh-gateway` MUST open and hot-sync its active `/v1/models`
           and `/health` catalog directly from `Runtime.config` `models` domain and mount
           admin-gated `/v1/admin/config/*` routes. */
  }

  part def ProfilesConfigDomainDef {
    attribute domainName : String = "models";
    attribute hotSlots : String = "default-model-id,active-profile-ids,fallback-profile-id,max-active-models,allow-dynamic-profile-load,routing-policy";
    attribute coldSlots : String = "pinned-weight-dtype,weight-arena-mode,kv-page-layout";
    attribute aliases : String = "served-model-name->default-model-id,served-models->active-profile-ids,model-catalog->models";
    attribute tombstones : String = "hardcoded-qwen-pair,static-cli-model-flag,hardcoded-model-table";
  }

  part def DynamicConfigCodecMod {
    attribute role : String = "Declarative normalization, POO $computed compiler, interface.ss parser";
  }

  part def DynamicConfigStateMod {
    attribute readSync : String = "std/sync/atomic (atomic-box + atomic-fxbox, zero-lock hot reads)";
    attribute writeSync : String = "std/sync/mutex-guard (with-owned-mutex-wait, exception-safe)";
  }

  part def DynamicConfigIoMod {
    attribute role : String = "Free-layout interface.ss sync/load/watch/poll and /v1/admin/config/* HTTP dispatch";
  }

  part def GatewayCatalogBridgeMod {
    attribute role : String = "Generation-fenced atomic projection from Runtime.config models domain into /v1/models and /health";
  }

  part def DynamicConfigUnifiedPlane {
    part configDomain : ProfilesConfigDomainDef;
    part codecMod : DynamicConfigCodecMod;
    part stateMod : DynamicConfigStateMod;
    part ioMod : DynamicConfigIoMod;
    part gatewayBridge : GatewayCatalogBridgeMod;

    satisfy UnifiedModelCatalogDomain by configDomain;
    satisfy ColdSlotImmutability by codecMod;
    satisfy CatalogFailClosedValidation by configDomain;
    satisfy DeclarativeMigrationAndTombstones by codecMod;
    satisfy NativeSyncAtomicReadAndGuardedWrite by stateMod;
    satisfy ShadowCasPromotionAndBoundedRollback by stateMod;
    satisfy GatewayLiveCatalogSyncAndAdminMount by gatewayBridge;
  }
}
