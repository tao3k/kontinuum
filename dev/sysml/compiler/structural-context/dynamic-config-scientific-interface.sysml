// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Runtime.Config
// Feature:   DynamicConfigScientificInterface
//
// Structural SysML v2 contract for Kontinuum's Scientific User-Facing POO
// Dynamic Configuration Interface: single-source schema reflection, five-layer
// provenance attribution (`explain`), side-effect-free transactional dry-run
// (`plan`), bounded generation history inspection (`history`), and canonical
// lock-ordered all-or-nothing multi-domain bundle commits (`apply-bundle!`).

package DynamicConfigScientificInterface {
    private import ScalarValues::*;

    requirement <'REQ-DCSI-1'> SingleSourceSchemaReflection {
        doc /* Every registered ConfigDomain reflects its machine-readable field schema
               (types, defaults, allowed enums, cold-slot mutability, aliases, and retired
               tombstones) directly from its live POO prototype and ProtoRecord contract,
               verified universally in Lean 4 via LeanPoo.Prototype.RecordDescription. */
    }

    requirement <'REQ-DCSI-2'> FiveLayerProvenanceExplain {
        doc /* Every slot in a domain exposes its effective value, exact winning POO layer
               (user-case > user-scheme > evolution > domain-json > base-profile), computed
               closure flag, and hot-vs-cold mutability class, verified via LeanPoo.Prototype.SlotSpec
               and LeanPoo.Prototype.C3. */
    }

    requirement <'REQ-DCSI-3'> StrictlyReadOnlyDryRunPlan {
        doc /* Single-domain JSON/Scheme plan and multi-domain bundle plan compute exact
               field-level before->after diffs (including reactive $computed cascades),
               alias migration notes, and contract/cold-slot/tombstone diagnostics without
               mutating live active generation or history ring state. */
    }

    requirement <'REQ-DCSI-4'> AtomicMultiDomainBundleCommit {
        doc /* Multi-domain bundle apply validates every target domain (contract, cold-slot
               immutability via LeanPoo.Proof.Patch.frame, tombstones, and ModelProfileCatalog
               membership) before publishing any generation via ComponentPublication semantics;
               if any single domain fails, zero domains advance generation. */
    }

    requirement <'REQ-DCSI-5'> DeadlockFreeCanonicalMultiLock {
        doc /* Concurrent multi-domain bundle commits acquire per-domain native
               :std/sync/mutex-guard locks strictly in canonical sorted domain-id order,
               eliminating AB-BA deadlock inversions across all bounded multi-actor
               interleavings explored in Quint. */
    }

    requirement <'REQ-DCSI-6'> UnifiedCliHttpGatewayIntrospection {
        doc /* CLI (`kontinuum config domains|schema|explain|plan|history`), HTTP Admin
               Dispatch (`/v1/admin/config/<domain>/{schema,explain,history,plan,plan-scheme}`
               and `/v1/admin/config/bundle/{plan,apply}`), and `mesh-gateway` expose one
               uniform introspective interface with automatic post-bundle catalog sync. */
    }

    part def DynamicConfigIntrospectUnit {
        attribute schemaSingleSource : Boolean = true;
        attribute fiveLayerProvenance : Boolean = true;
        attribute dryRunReadOnly : Boolean = true;
        attribute atomicAllOrNothingBundle : Boolean = true;
        attribute canonicalSortedLockOrder : Boolean = true;
        attribute zeroRawMutexLocks : Boolean = true;
    }

    part def DynamicConfigControlPlaneSurface {
        attribute cliIntrospectionEnabled : Boolean = true;
        attribute httpAdminIntrospectionEnabled : Boolean = true;
        attribute gatewayAutoCatalogSyncOnBundle : Boolean = true;
    }

    part introspectUnit : DynamicConfigIntrospectUnit;
    part controlPlaneSurface : DynamicConfigControlPlaneSurface;

    satisfy SingleSourceSchemaReflection by introspectUnit;
    satisfy FiveLayerProvenanceExplain by introspectUnit;
    satisfy StrictlyReadOnlyDryRunPlan by introspectUnit;
    satisfy AtomicMultiDomainBundleCommit by introspectUnit;
    satisfy DeadlockFreeCanonicalMultiLock by introspectUnit;
    satisfy UnifiedCliHttpGatewayIntrospection by controlPlaneSurface;
}
