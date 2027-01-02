;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain 11 Policy Contracts, Typed Records & Evolution Oracle for
;;; `reasoning/evolution/prefix-directory.ss` (Vyzo 26.02 split).

(declare (block) (standard-bindings) (extended-bindings))

(export %list-has-str?
        %union-strs
        %non-empty-str?
        %util-pct
        PrefixDirectoryPolicySpec
        PrefixDirectoryPolicy.
        EvolvablePrefixDirectoryPolicy.
        prefix-directory-sealed?
        PrefixDirectoryEntry
        PrefixLookupResult
        HotspotStageReport
        DirectoryEvolutionSummary
        %make-dir-entry-record
        %make-lookup-result
        %make-stage-report
        evolution-evolve-prefix-directory-policy!)

(import (only-in :clan/poo/object .def .o .@ force-object)
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/declarative-engine)

;; ============================================================================
;; 1. Helpers
;; ============================================================================

(def (%list-has-str? xs target)
  (let lp ((cur xs))
    (cond ((null? cur) #f) ((string=? (car cur) target) #t) (else (lp (cdr cur))))))

(def (%union-strs a b)
  (cond
    ((null? b) a)
    ((null? (cdr b))
     (if (%list-has-str? a (car b)) a (cons (car b) a)))
    (else
     (let ((seen (make-hash-table)))
       (for-each (lambda (s) (hash-put! seen s #t)) a)
       (let lp ((xs b) (acc a))
         (cond
           ((null? xs) acc)
           ((hash-key? seen (car xs)) (lp (cdr xs) acc))
           (else (hash-put! seen (car xs) #t)
                 (lp (cdr xs) (cons (car xs) acc)))))))))

(def (%non-empty-str? x) (and (string? x) (fx> (string-length x) 0)))
(def (%util-pct load cap) (min 100 (quotient (* (max 0 load) 100) (max 1 cap))))

;; ============================================================================
;; 2. Domain 11: `EvolvablePrefixDirectoryPolicy.` (POO + `json-proto`)
;; ============================================================================

(def PrefixDirectoryPolicySpec
  (Record
    policy_name:                      [String]
    directory_fanout_limit:           [Integer]
    hotspot_replica_threshold:        [Integer]
    speculative_route_bonus:          [Integer]
    prefix_ttl_ms:                    [Integer]
    stale_evict_batch:                [Integer]
    require_mtls_directory:           [Bool]
    require_ucan_directory_write:     [Bool]
    require_prefix_digest:            [Bool]
    forbid_quarantined_advertisement: [Bool]
    forbid_defederated_export:        [Bool]
    forbid_cross_tenant_index_leak:   [Bool]
    max_staging_loss_slabs:           [Integer]
    require_parity_pct:               [Integer]
    max_drift_ppm:                    [Integer]
    max_phys_mb:                      [Integer]))

(.def (PrefixDirectoryPolicy. self)
  policy_name:                      "prefix-directory-base"
  directory_fanout_limit:           1
  hotspot_replica_threshold:        4
  speculative_route_bonus:          20
  prefix_ttl_ms:                    2000
  stale_evict_batch:                4
  require_mtls_directory:           #t
  require_ucan_directory_write:     #t
  require_prefix_digest:            #t
  forbid_quarantined_advertisement: #t
  forbid_defederated_export:        #t
  forbid_cross_tenant_index_leak:   #t
  max_staging_loss_slabs:           0
  require_parity_pct:               100
  max_drift_ppm:                    0
  max_phys_mb:                      512)

(def EvolvablePrefixDirectoryPolicy.
  (.o (:: @ [PrefixDirectoryPolicy. Evolvable.])
      evolvable_domain:    "prefix-directory-policy"
      evolvable_contract:  PrefixDirectoryPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene "directory_fanout_limit"    1   8     1)
            (evolution-int-gene "hotspot_replica_threshold" 2   16    2)
            (evolution-int-gene "speculative_route_bonus"   10  80    10)
            (evolution-int-gene "prefix_ttl_ms"             500 15000 500)
            (evolution-int-gene "stale_evict_batch"         2   32    2))
      frozen_slots:
      '("require_mtls_directory"
        "require_ucan_directory_write"
        "require_prefix_digest"
        "forbid_quarantined_advertisement"
        "forbid_defederated_export"
        "forbid_cross_tenant_index_leak"
        "max_staging_loss_slabs"
        "require_parity_pct"
        "max_drift_ppm"
        "max_phys_mb")))

(def %prefix-directory-sealed-ok?
  (and (force-object PrefixDirectoryPolicy.)
       (force-object EvolvablePrefixDirectoryPolicy.)
       #t))

(def (prefix-directory-sealed?) => :boolean %prefix-directory-sealed-ok?)

;; ============================================================================
;; 3. Typed `json-proto` Contracts
;; ============================================================================

(def PrefixDirectoryEntry
  (Record
    prefix_key:     [String]
    content_digest: [String]
    tenant_id:      [String]
    owner_did:      [String]
    subcluster_id:  [String]
    hit_count:      [Integer]
    updated_ms:     [Integer]
    stale:          [Bool]))

(def PrefixLookupResult
  (Record
    found:             [Bool]
    prefix_key:        [String]
    tenant_id:         [String]
    target_did:        [String]
    target_subcluster: [String]
    cross_bridge:      [Bool]
    candidate_count:   [Integer]
    fanout_probed:     [Integer]
    hotspot_detected:  [Bool]
    rollback_bytes:    [Integer]
    reason:            [String]))

(def HotspotStageReport
  (Record
    ok:                 [Bool]
    prefix_key:         [String]
    tenant_id:          [String]
    source_did:         [String]
    replica_did:        [String]
    replica_subcluster: [String]
    cross_bridge:       [Bool]
    slabs_staged:       [Integer]
    slabs_skipped:      [Integer]
    bytes_sent:         [Integer]
    bytes_saved:        [Integer]
    zero_slab_loss:     [Bool]
    rollback_bytes:     [Integer]
    reason:             [String]))

(def DirectoryEvolutionSummary
  (Record
    ok:                      [Bool]
    directory_policy_name:   [String]
    directory_speedup_milli: [Integer]
    sealed_rejects:          [Integer]
    rollback_bytes:          [Integer]
    wire_sync_promoted:      [Integer]
    reason:                  [String]))

(def (%make-dir-entry-record p-key p-dig p-tid p-owner p-subc p-hits p-upd p-stale)
  (validate PrefixDirectoryEntry
            (.o prefix_key: p-key content_digest: p-dig tenant_id: p-tid
                owner_did: p-owner subcluster_id: p-subc
                hit_count: p-hits updated_ms: p-upd stale: p-stale)))

(def (%make-lookup-result p-found p-key p-tid p-dst p-subc p-br p-cands
                          p-probed p-hot p-rb p-reason)
  (validate PrefixLookupResult
            (.o found: p-found prefix_key: p-key tenant_id: p-tid
                target_did: p-dst target_subcluster: p-subc cross_bridge: p-br
                candidate_count: p-cands fanout_probed: p-probed
                hotspot_detected: p-hot rollback_bytes: p-rb reason: p-reason)))

(def (%make-stage-report p-ok p-key p-tid p-src p-rep p-subc p-br p-staged
                         p-skip p-sent p-saved p-zloss p-rb p-reason)
  (validate HotspotStageReport
            (.o ok: p-ok prefix_key: p-key tenant_id: p-tid source_did: p-src
                replica_did: p-rep replica_subcluster: p-subc cross_bridge: p-br
                slabs_staged: p-staged slabs_skipped: p-skip bytes_sent: p-sent
                bytes_saved: p-saved zero_slab_loss: p-zloss
                rollback_bytes: p-rb reason: p-reason)))

;; ============================================================================
;; 4. Domain 11 Evolution Oracle (`evolution-evolve-prefix-directory-policy!`)
;; ============================================================================

(def (%make-directory-oracle tele-hits tele-evicts tele-staged tele-saved)
  (lambda (cand)
    (let* ((fanout     (.@ cand directory_fanout_limit))
           (hot-th     (.@ cand hotspot_replica_threshold))
           (spec-bon   (.@ cand speculative_route_bonus))
           (ttl-ms     (.@ cand prefix_ttl_ms))
           (evict-b    (.@ cand stale_evict_batch))
           (mtls?      (.@ cand require_mtls_directory))
           (ucan?      (.@ cand require_ucan_directory_write))
           (dig?       (.@ cand require_prefix_digest))
           (no-q?      (.@ cand forbid_quarantined_advertisement))
           (no-df?     (.@ cand forbid_defederated_export))
           (no-xt?     (.@ cand forbid_cross_tenant_index_leak))
           (max-loss   (.@ cand max_staging_loss_slabs))
           (par-pct    (.@ cand require_parity_pct))
           (drift      (.@ cand max_drift_ppm))
           (phys-mb    (.@ cand max_phys_mb))
           (safe?      (and mtls? ucan? dig? no-q? no-df? no-xt?
                            (= max-loss 0)
                            (= par-pct 100)
                            (= drift 0)
                            (<= phys-mb 512)
                            (>= fanout 1)
                            (>= hot-th 2)
                            (>= ttl-ms 500)))
           (fan-gain   (* (- (min 5 fanout) 1) 115))
           (bon-gain   (* (quotient (- (min 60 spec-bon) 20) 10) 70))
           (ttl-gain   (* (quotient (- (min 6000 ttl-ms) 2000) 500) 25))
           (ev-gain    (* (quotient (- (min 16 evict-b) 4) 2) 30))
           (hot-gain   (if (<= hot-th 6) (* (- hot-th 2) 15) 0))
           (fan-pen    (if (> fanout 6) (* (- fanout 6) 80) 0))
           (tele-bonus (+ (* (min 10 tele-hits) 12)
                          (* (min 6 tele-evicts) 15)
                          (* (min 8 tele-staged) 18)
                          (if (> tele-saved 0) 25 0)))
           (speedup    (if safe?
                         (max 1100 (+ 1600 fan-gain bon-gain ttl-gain ev-gain
                                      hot-gain tele-bonus (- fan-pen)))
                         0))
           (accept-pct (if safe?
                         (min 99 (+ 87 (* (min 4 (- fanout 1)) 2)
                                    (quotient (- (min 60 spec-bon) 20) 20)))
                         0)))
      (.o score_milli:   (if safe? (+ speedup (* accept-pct 4)) 0)
          speedup_milli: speedup
          accept_pct:    accept-pct
          parity_pct:    (if safe? 100 0)
          drift_ppm:     (if safe? 0 999999)
          peak_phys_mb:  (if safe? (min phys-mb 320) 1024)
          peak_mtl_mb:   0
          nan_inf:       0
          extra_ok:      safe?
          extra_reason:  (if safe? "ok" "sealed-directory-invariant-violated")))))

(def (evolution-evolve-prefix-directory-policy!
       snapshot-path: (snap-path (runtime-scratch-path "prefix_directory_policy.json"))
       lookup-hits:   (hits 0)
       stale-evicts:  (evicts 0)
       slabs-staged:  (staged 0)
       bytes-saved:   (saved 0))
  (run-evolution-engine!
    EvolvablePrefixDirectoryPolicy.
    (%make-directory-oracle hits evicts staged saved)
    tag-prefix:    "prefix-dir-pol"
    snapshot-path: snap-path))
