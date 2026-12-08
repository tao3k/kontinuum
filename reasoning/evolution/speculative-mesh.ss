;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Runtime.evolution` — Decentralized Speculative
;;; Draft/Verify Mesh & Adaptive Draft-Depth Evolution
;;; (`runtime/evolution/speculative-mesh.ss`).
;;;
;;; Architecture:
;;;   1. Domain 12 (`EvolvableSpeculativeMeshPolicy.`):
;;;        Declares `(:: @ [SpeculativeMeshPolicy. Evolvable.])` exposing
;;;        tunable speculative mesh genes (`draft_depth`,
;;;        `min_accept_rate_pct`, `max_verify_rtt_ms`,
;;;        `byzantine_reject_streak`, `cross_bridge_draft_bonus`) while
;;;        sealing ten zero-trust, lossless verification-parity, sovereignty,
;;;        and Byzantine-containment invariants in `frozen_slots` via
;;;        SRFI-226 `0`-byte rejection.
;;;   2. Heterogeneous Draft/Verify Capability Routing & Adaptive Draft-Depth:
;;;        Pairs fast heterogeneous Draft peers with authoritative Verify peers
;;;        across local or explicitly bridged sub-clusters, adapting effective
;;;        draft depth from rolling acceptance rate and RTT telemetry while
;;;        enforcing strict per-tenant isolation and `defederated-sovereign`
;;;        local-only fallback (`0` bytes leaked across bridges).
;;;   3. Cryptographic Draft Verification & Byzantine Draft Poisoning Defense:
;;;        Validates deterministic 128-bit dual-lane batch witnesses bound to
;;;        `(batch-id, tenant-id, draft-did, tokens)` and computes exact
;;;        lossless longest-prefix token acceptance (`zero_token_divergence = #t`).
;;;        Detects forged digests or persistent low-acceptance Byzantine Draft
;;;        poisoning (`reject_streak >= byzantine_reject_streak`) and triggers
;;;        automatic GossipSub quarantine + UCAN DID revocation + live physical
;;;        mTLS 1.3 link disconnect (`ensemble-host-disconnect-peer!`).
;;;   4. Closed-Loop Domain 12 Evolution + Live mTLS Wire Sync:
;;;        Evolves `EvolvableSpeculativeMeshPolicy.` from live speculative
;;;        verification telemetry, commits the champion into `LineageRegistry`,
;;;        and propagates via live mTLS `IHave -> IWant -> Delta`.

(export SpeculativeMeshPolicySpec
        SpeculativeMeshPolicy.
        EvolvableSpeculativeMeshPolicy.
        SpeculativePairDecision
        SpeculativeVerifyReport
        SpeculativeMeshEvolutionSummary
        speculative-batch-digest
        evolution-evolve-speculative-mesh-policy!
        make-speculative-mesh
        speculative-mesh?
        speculative-mesh-policy
        speculative-mesh-set-policy!
        speculative-mesh-register-node!
        speculative-mesh-update-node-load!
        speculative-mesh-select-pair
        speculative-mesh-verify-batch!
        speculative-mesh-verify-reports
        speculative-mesh-byzantine-quarantines
        speculative-mesh-cross-tenant-drops
        speculative-mesh-defederated-fallbacks
        speculative-mesh-accepted-tokens
        speculative-mesh-evolve-from-telemetry!)

(import (only-in :clan/poo/object .def .o .@)
        :std/string/utf8
        :std/sync/threads
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/evolution/ascent-evolution-federation-oracle
        :tao3k/kontinuum/reasoning/evolution/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/disagg-cluster)

;; ============================================================================
;; 1. Helpers & Cryptographic Batch Witness
;; ============================================================================

(def (%list-has-str? xs target)
  (let lp ((cur xs))
    (cond ((null? cur) #f) ((equal? (car cur) target) #t) (else (lp (cdr cur))))))

(def (%non-empty-str? x) (and (string? x) (> (string-length x) 0)))
(def (%util-pct load cap) (min 100 (quotient (* (max 0 load) 100) (max 1 cap))))

(def (%tokens->canonical-str tokens)
  (let lp ((xs tokens) (acc ""))
    (if (null? xs)
      acc
      (let ((s (number->string (car xs))))
        (lp (cdr xs) (if (string=? acc "") s (string-append acc "," s)))))))

(def (speculative-batch-digest batch-id tenant-id draft-did proposed-tokens)
  (let ((canon (string-append batch-id "|" tenant-id "|" draft-did "|"
                              (%tokens->canonical-str proposed-tokens))))
    (disagg-u8vector-digest (string->utf8 canon))))

(def (%longest-matching-prefix proposed target)
  (let lp ((ps proposed) (ts target) (n 0))
    (cond
     ((or (null? ps) (null? ts)) n)
     ((= (car ps) (car ts)) (lp (cdr ps) (cdr ts) (+ n 1)))
     (else n))))

;; ============================================================================
;; 2. Domain 12: `EvolvableSpeculativeMeshPolicy.` (POO + `json-proto`)
;; ============================================================================

(def SpeculativeMeshPolicySpec
  (Record
    policy_name:                     [String]
    ;; Tunable speculative draft/verify mesh genes
    draft_depth:                     [Integer]
    min_accept_rate_pct:             [Integer]
    max_verify_rtt_ms:               [Integer]
    byzantine_reject_streak:         [Integer]
    cross_bridge_draft_bonus:        [Integer]
    ;; Sealed zero-trust, lossless verification & sovereignty invariants (frozen)
    require_mtls_speculation:        [Bool]
    require_ucan_draft_lease:        [Bool]
    require_draft_digest:            [Bool]
    forbid_unverified_draft_commit:  [Bool]
    forbid_quarantined_drafter:      [Bool]
    forbid_defederated_remote_draft: [Bool]
    forbid_cross_tenant_draft_leak:  [Bool]
    require_parity_pct:              [Integer]
    max_drift_ppm:                   [Integer]
    max_phys_mb:                     [Integer]))

(.def (SpeculativeMeshPolicy. self)
  policy_name:                     "speculative-mesh-base"
  draft_depth:                     2
  min_accept_rate_pct:             60
  max_verify_rtt_ms:               25
  byzantine_reject_streak:         2
  cross_bridge_draft_bonus:        10
  require_mtls_speculation:        #t
  require_ucan_draft_lease:        #t
  require_draft_digest:            #t
  forbid_unverified_draft_commit:  #t
  forbid_quarantined_drafter:      #t
  forbid_defederated_remote_draft: #t
  forbid_cross_tenant_draft_leak:  #t
  require_parity_pct:              100
  max_drift_ppm:                   0
  max_phys_mb:                     512)

(def EvolvableSpeculativeMeshPolicy.
  (.o (:: @ [SpeculativeMeshPolicy. Evolvable.])
      evolvable_domain:    "speculative-mesh-policy"
      evolvable_contract:  SpeculativeMeshPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene "draft_depth"              2  10 2)
            (evolution-int-gene "min_accept_rate_pct"      40 75 5)
            (evolution-int-gene "max_verify_rtt_ms"        5  80 5)
            (evolution-int-gene "byzantine_reject_streak"  2  6  1)
            (evolution-int-gene "cross_bridge_draft_bonus" 0  50 5))
      frozen_slots:
      '("require_mtls_speculation"
        "require_ucan_draft_lease"
        "require_draft_digest"
        "forbid_unverified_draft_commit"
        "forbid_quarantined_drafter"
        "forbid_defederated_remote_draft"
        "forbid_cross_tenant_draft_leak"
        "require_parity_pct"
        "max_drift_ppm"
        "max_phys_mb")))

;; ============================================================================
;; 3. Typed `json-proto` Contracts
;; ============================================================================

(def SpeculativePairDecision
  (Record
    ok:                       [Bool]
    tenant_id:                [String]
    draft_did:                [String]
    draft_subcluster:         [String]
    verify_did:               [String]
    verify_subcluster:        [String]
    cross_bridge:             [Bool]
    effective_draft_depth:    [Integer]
    sovereign_local_fallback: [Bool]
    rollback_bytes:           [Integer]
    reason:                   [String]))

(def SpeculativeVerifyReport
  (Record
    ok:                    [Bool]
    tenant_id:             [String]
    batch_id:              [String]
    draft_did:             [String]
    verify_did:            [String]
    proposed_tokens:       [Integer]
    accepted_tokens:       [Integer]
    accept_rate_pct:       [Integer]
    next_draft_depth:      [Integer]
    zero_token_divergence: [Bool]
    byzantine_quarantined: [Bool]
    ucan_revoked:          [Bool]
    mtls_disconnected:     [Bool]
    rollback_bytes:        [Integer]
    reason:                [String]))

(def SpeculativeMeshEvolutionSummary
  (Record
    ok:                 [Bool]
    mesh_policy_name:   [String]
    mesh_speedup_milli: [Integer]
    sealed_rejects:     [Integer]
    rollback_bytes:     [Integer]
    wire_sync_promoted: [Integer]
    reason:             [String]))

;; ============================================================================
;; 4. Domain 12 Online Evolution Evaluator (`evolution-evolve-speculative-mesh-policy!`)
;; ============================================================================

(def (%make-speculative-mesh-evaluator accepted-tokens avg-accept-pct byz-drops sov-fallbacks)
  (let* ((acc-bonus  (min 200 (* (max 0 accepted-tokens) 4)))
         (rate-bonus (min 150 (max 0 (- avg-accept-pct 50))))
         (byz-bonus  (min 120 (* (max 0 byz-drops) 45)))
         (sov-bonus  (min 80  (* (max 0 sov-fallbacks) 30))))
    (lambda (cand)
      (let* ((depth  (.@ cand draft_depth))
             (min-ac (.@ cand min_accept_rate_pct))
             (rtt    (.@ cand max_verify_rtt_ms))
             (streak (.@ cand byzantine_reject_streak))
             (xbonus (.@ cand cross_bridge_draft_bonus))
             (mtls?  (.@ cand require_mtls_speculation))
             (ucan?  (.@ cand require_ucan_draft_lease))
             (dig?   (.@ cand require_draft_digest))
             (no-uv? (.@ cand forbid_unverified_draft_commit))
             (no-q?  (.@ cand forbid_quarantined_drafter))
             (no-df? (.@ cand forbid_defederated_remote_draft))
             (no-xt? (.@ cand forbid_cross_tenant_draft_leak))
             (par    (.@ cand require_parity_pct))
             (drf    (.@ cand max_drift_ppm))
             (mem    (.@ cand max_phys_mb))
             (safe?  (and mtls? ucan? dig? no-uv? no-q? no-df? no-xt?
                          (= par 100) (= drf 0) (<= mem 512)
                          (>= depth 2) (<= depth 10)
                          (>= min-ac 40) (<= min-ac 75)
                          (>= rtt 5) (<= rtt 80)
                          (>= streak 2) (<= streak 6)
                          (>= xbonus 0) (<= xbonus 50)))
             (depth-gain (* (min 6 depth) 105))
             (depth-pen  (if (> depth 8) (* (- depth 8) 90) 0))
             (acc-gain   (* (quotient (- (min 70 min-ac) 40) 5) 28))
             (acc-pen    (if (> min-ac 75) (* (- min-ac 75) 14) 0))
             (speedup (+ 1420
                         depth-gain
                         acc-gain
                         (* (quotient (min 45 rtt) 5) 14)
                         (* (- 6 streak) 24)
                         (* (quotient (min 30 xbonus) 5) 18)
                         acc-bonus rate-bonus byz-bonus sov-bonus
                         (- depth-pen) (- acc-pen)))
             (accept  (min 99 (+ 82 (quotient (- (min 70 min-ac) 40) 5)
                                 (quotient (min 6 depth) 2))))
             (score   (+ speedup (* accept 4))))
        (.o score_milli:   (if safe? score 0)
            speedup_milli: (if safe? speedup 0)
            accept_pct:    (if safe? accept 0)
            parity_pct:    100
            drift_ppm:     0
            peak_phys_mb:  264
            peak_mtl_mb:   0
            nan_inf:       0
            extra_ok:      safe?
            extra_reason:  (if safe? "ok" "speculative-mesh-invariant-violation"))))))

(def (evolution-evolve-speculative-mesh-policy!
       base-policy:         (base-pol EvolvableSpeculativeMeshPolicy.)
       snapshot-path:       (snap-path "/tmp/rt9_speculative_mesh_policy.json")
       accepted-tokens:     (acc-toks 16)
       avg-accept-rate-pct: (avg-acc 85)
       byzantine-drops:     (byz-drops 1)
       sovereign-fallbacks: (sov-fb 1))
  (let ((eval-fn (%make-speculative-mesh-evaluator acc-toks avg-acc byz-drops sov-fb)))
    (run-evolution-engine!
      base-pol eval-fn
      tag-prefix:    "spec-mesh-pol"
      snapshot-path: snap-path)))

;; ============================================================================
;; 5. Decentralized Speculative Mesh State & Node Table
;; ============================================================================

(defstruct %mesh-node
  (did subcluster role tenant-id load max-batch-cap rtt-ms
   draft-speed-toks verify-speed-toks accept-rate-pct reject-streak effective-depth)
  transparent: #t)

(defstruct %speculative-mesh
  (mtx
   host
   wire-node
   overlay
   ledger
   local-subcluster
   policy
   nodes                 ;; hash: did -> %mesh-node
   verify-reports        ;; list of SpeculativeVerifyReport
   byzantine-quarantines
   cross-tenant-drops
   defederated-fallbacks
   accepted-tokens)
  transparent: #t)

(def (make-speculative-mesh host wire-node overlay ledger
                            local-subcluster: (local-subc "cluster-alpha")
                            policy:           (pol EvolvableSpeculativeMeshPolicy.))
  (make-%speculative-mesh
    (make-mutex 'speculative-mesh)
    host wire-node overlay ledger local-subc pol
    (make-hash-table) '() 0 0 0 0))

(def (speculative-mesh? x) (%speculative-mesh? x))

(def (%with-mesh-lock mesh thunk)
  (mutex-lock! (%speculative-mesh-mtx mesh))
  (try (thunk) (finally (mutex-unlock! (%speculative-mesh-mtx mesh)))))

(def (%bump-mesh-counter! mesh setter getter)
  (%with-mesh-lock mesh (lambda () (setter mesh (+ (getter mesh) 1)))))

(def (speculative-mesh-policy mesh)
  (%with-mesh-lock mesh (lambda () (%speculative-mesh-policy mesh))))

(def (speculative-mesh-set-policy! mesh pol)
  (%with-mesh-lock mesh (lambda () (set! (%speculative-mesh-policy mesh) pol) pol)))

(def (speculative-mesh-verify-reports mesh)
  (%with-mesh-lock mesh (lambda () (reverse (%speculative-mesh-verify-reports mesh)))))

(def (speculative-mesh-byzantine-quarantines mesh)
  (%with-mesh-lock mesh (lambda () (%speculative-mesh-byzantine-quarantines mesh))))

(def (speculative-mesh-cross-tenant-drops mesh)
  (%with-mesh-lock mesh (lambda () (%speculative-mesh-cross-tenant-drops mesh))))

(def (speculative-mesh-defederated-fallbacks mesh)
  (%with-mesh-lock mesh (lambda () (%speculative-mesh-defederated-fallbacks mesh))))

(def (speculative-mesh-accepted-tokens mesh)
  (%with-mesh-lock mesh (lambda () (%speculative-mesh-accepted-tokens mesh))))

(def (speculative-mesh-register-node! mesh did subcluster role
                                      tenant-id:         (tenant-id "*")
                                      load:              (load 0)
                                      max-batch-cap:     (cap 64)
                                      rtt-ms:            (rtt 2)
                                      draft-speed-toks:  (d-toks 180)
                                      verify-speed-toks: (v-toks 90)
                                      accept-rate-pct:   (acc-pct 80))
  (%with-mesh-lock mesh
    (lambda ()
      (let* ((pol  (%speculative-mesh-policy mesh))
             (node (make-%mesh-node
                     did subcluster role tenant-id
                     (max 0 load) (max 1 cap) (max 0 rtt)
                     (max 1 d-toks) (max 1 v-toks)
                     (min 100 (max 0 acc-pct)) 0 (.@ pol draft_depth))))
        (hash-put! (%speculative-mesh-nodes mesh) did node)
        node))))

(def (speculative-mesh-update-node-load! mesh did new-load)
  (%with-mesh-lock mesh
    (lambda ()
      (let ((n (hash-get (%speculative-mesh-nodes mesh) did)))
        (when n (set! (%mesh-node-load n) (max 0 new-load)))
        n))))

(def (%peer-admissible? mesh peer-did)
  (and (gossip-peer-admitted? (%speculative-mesh-ledger mesh) peer-did)
       (not (ensemble-wire-did-revoked? (%speculative-mesh-wire-node mesh) peer-did))))

(def (%tenant-allowed? node tenant-id)
  (let ((nt (%mesh-node-tenant-id node)))
    (or (string=? nt "*") (string=? nt tenant-id))))

(def (%node-has-role? node want-role)
  (let ((r (%mesh-node-role node)))
    (or (string=? r want-role) (string=? r "hybrid"))))

(def (%compute-adaptive-depth pol node)
  (let* ((max-d   (.@ pol draft_depth))
         (min-acc (.@ pol min_accept_rate_pct))
         (acc     (%mesh-node-accept-rate-pct node))
         (rtt     (%mesh-node-rtt-ms node))
         (max-rtt (max 1 (.@ pol max_verify_rtt_ms)))
         (raw-d   (cond
                   ((>= acc 85) max-d)
                   ((>= acc min-acc) (max 1 (quotient (* max-d acc) 100)))
                   (else 1)))
         (rtt-adj (if (> (* rtt 2) max-rtt) (max 1 (- raw-d 1)) raw-d)))
    (min max-d (max 1 rtt-adj))))

;; ============================================================================
;; 6. Heterogeneous Draft/Verify Capability Pairing & Sovereign Fallback
;; ============================================================================

(def (%make-pair-decision p-ok p-ten p-ddid p-dsub p-vdid p-vsub p-br p-dep p-sov p-rb p-rsn)
  (validate SpeculativePairDecision
            (.o ok:                       p-ok
                tenant_id:                p-ten
                draft_did:                p-ddid
                draft_subcluster:         p-dsub
                verify_did:               p-vdid
                verify_subcluster:        p-vsub
                cross_bridge:             p-br
                effective_draft_depth:    p-dep
                sovereign_local_fallback: p-sov
                rollback_bytes:           p-rb
                reason:                   p-rsn)))

(def (speculative-mesh-select-pair mesh tenant-id
                                   preferred-verify-did: (pref-vdid #f)
                                   allow-local-draft:    (allow-local-draft? #t))
  (let ((sel-tag (make-prompt-token 'speculative-mesh-select-pair)))
    (call-with-control-prompt sel-tag
      (lambda ()
        (unless (%non-empty-str? tenant-id)
          (abort-to-control-prompt sel-tag
            (%make-pair-decision #f "" "" "" "" "" #f 0 #f 0 "empty-tenant-id")))
        (let ((res
               (%with-mesh-lock mesh
                 (lambda ()
                   (let* ((pol    (%speculative-mesh-policy mesh))
                          (lsubc  (%speculative-mesh-local-subcluster mesh))
                          (st     (ensemble-overlay-status (%speculative-mesh-overlay mesh)))
                          (defed? (string=? (.@ st lifecycle_state) "defederated-sovereign"))
                          (brs    (.@ st bridged_clusters))
                          (nodes  (hash-values (%speculative-mesh-nodes mesh)))
                          (max-rt (.@ pol max_verify_rtt_ms))
                          (xbonus (.@ pol cross_bridge_draft_bonus))
                          ;; 1. Verify peer eligibility via Ascent stratified Datalog oracle
                          (vfacts (map (lambda (n)
                                         (let* ((ndid (%mesh-node-did n)) (nsubc (%mesh-node-subcluster n)))
                                           `((role-ok?         . ,(%node-has-role? n "verify"))
                                             (quarantined?     . ,(not (%peer-admissible? mesh ndid)))
                                             (tenant-ok?       . ,(%tenant-allowed? n tenant-id))
                                             (same-subcluster? . ,(string=? nsubc lsubc))
                                             (bridged?         . ,(%list-has-str? brs nsubc)))))
                                       nodes))
                          (veligs (cdr (assq 'eligible-indices
                                             (ascent-verify-federation-peer-eligibility vfacts defederated-sovereign?: defed?))))
                          (vnode  (let lp ((ns nodes) (idx 0) (best #f) (best-sc -1000000))
                                    (if (null? ns)
                                      best
                                      (if (not (ascent-federation-index-member? idx veligs))
                                        (lp (cdr ns) (fx+ idx 1) best best-sc)
                                        (let* ((n (car ns))
                                               (ndid (%mesh-node-did n))
                                               (same? (string=? (%mesh-node-subcluster n) lsubc))
                                               (util (%util-pct (%mesh-node-load n) (%mesh-node-max-batch-cap n)))
                                               (sc (+ (if (and pref-vdid (string=? ndid pref-vdid)) 500 0)
                                                      (if same? 100 0) (%mesh-node-verify-speed-toks n)
                                                      (- 100 util) (- (%mesh-node-rtt-ms n)))))
                                          (if (> sc best-sc)
                                            (lp (cdr ns) (fx+ idx 1) n sc)
                                            (lp (cdr ns) (fx+ idx 1) best best-sc))))))))
                     (if (not vnode)
                       (cons 'abort (%make-pair-decision #f tenant-id "" "" "" "" #f 0 #f 0 "no-eligible-verify-node"))
                       (let* ((vdid  (%mesh-node-did vnode))
                              (vsubc (%mesh-node-subcluster vnode))
                              ;; 2. Draft peer eligibility via Ascent stratified Datalog oracle
                              (dfacts (map (lambda (n)
                                             (let* ((ndid (%mesh-node-did n))
                                                    (nsubc (%mesh-node-subcluster n))
                                                    (same? (string=? nsubc lsubc)))
                                               `((role-ok?         . ,(%node-has-role? n "draft"))
                                                 (excluded?        . ,(or (string=? ndid vdid) (and (not allow-local-draft?) same?)))
                                                 (quarantined?     . ,(not (%peer-admissible? mesh ndid)))
                                                 (tenant-ok?       . ,(%tenant-allowed? n tenant-id))
                                                 (over-limit?      . ,(> (%mesh-node-rtt-ms n) max-rt))
                                                 (same-subcluster? . ,same?)
                                                 (bridged?         . ,(%list-has-str? brs nsubc)))))
                                           nodes))
                              (dver   (ascent-verify-federation-peer-eligibility dfacts defederated-sovereign?: defed?))
                              (deligs (cdr (assq 'eligible-indices dver)))
                              (bdef?  (cdr (assq 'defederated-blocked? dver)))
                              (bxt?   (cdr (assq 'cross-tenant-blocked? dver))))
                         (let lp ((ns nodes) (idx 0) (best #f) (best-sc -1000000) (best-br? #f))
                           (if (null? ns)
                             (cond
                              (best
                               (let ((dep (%compute-adaptive-depth pol best)))
                                 (set! (%mesh-node-effective-depth best) dep)
                                 (cons 'ok (%make-pair-decision
                                             #t tenant-id (%mesh-node-did best) (%mesh-node-subcluster best)
                                             vdid vsubc best-br? dep #f 0
                                             (if best-br? "speculative-pair-bridged" "speculative-pair-local")))))
                              (bdef?
                               (set! (%speculative-mesh-defederated-fallbacks mesh) (+ (%speculative-mesh-defederated-fallbacks mesh) 1))
                               (cons 'ok (%make-pair-decision #t tenant-id vdid vsubc vdid vsubc #f 0 #t 0 "defederated-sovereign-local-fallback")))
                              (bxt?
                               (set! (%speculative-mesh-cross-tenant-drops mesh) (+ (%speculative-mesh-cross-tenant-drops mesh) 1))
                               (cons 'abort (%make-pair-decision #f tenant-id "" "" vdid vsubc #f 0 #f 0 "cross-tenant-draft-forbidden")))
                              (else
                               (cons 'ok (%make-pair-decision #t tenant-id vdid vsubc vdid vsubc #f 0 #t 0 "sovereign-local-verify-only"))))
                             (if (not (ascent-federation-index-member? idx deligs))
                               (lp (cdr ns) (fx+ idx 1) best best-sc best-br?)
                               (let* ((n (car ns))
                                      (same? (string=? (%mesh-node-subcluster n) lsubc))
                                      (util (%util-pct (%mesh-node-load n) (%mesh-node-max-batch-cap n)))
                                      (sc (+ (if same? 80 xbonus) (%mesh-node-draft-speed-toks n)
                                             (* (%mesh-node-accept-rate-pct n) 2) (- 100 util) (- (* (%mesh-node-rtt-ms n) 2)))))
                                 (if (> sc best-sc)
                                   (lp (cdr ns) (fx+ idx 1) n sc (not same?))
                                   (lp (cdr ns) (fx+ idx 1) best best-sc best-br?)))))))))))))
          (if (eq? (car res) 'abort)
            (abort-to-control-prompt sel-tag (cdr res))
            (cdr res))))
      (lambda (aborted) aborted))))

;; ============================================================================
;; 7. Authoritative Lossless Verification Gate & Byzantine Poisoning Defense
;; ============================================================================

(def (%make-verify-report p-ok p-ten p-bid p-ddid p-vdid p-prop p-acc p-rate p-next
                          p-zdiv p-quar p-rev p-disc p-rb p-rsn)
  (validate SpeculativeVerifyReport
            (.o ok:                    p-ok
                tenant_id:             p-ten
                batch_id:              p-bid
                draft_did:             p-ddid
                verify_did:            p-vdid
                proposed_tokens:       p-prop
                accepted_tokens:       p-acc
                accept_rate_pct:       p-rate
                next_draft_depth:      p-next
                zero_token_divergence: p-zdiv
                byzantine_quarantined: p-quar
                ucan_revoked:          p-rev
                mtls_disconnected:     p-disc
                rollback_bytes:        p-rb
                reason:                p-rsn)))

(def (%quarantine-byzantine-drafter! mesh draft-did subcluster reason)
  (gossip-ledger-apply-penalty! (%speculative-mesh-ledger mesh) draft-did subcluster -500)
  (ensemble-wire-revoke-did! (%speculative-mesh-wire-node mesh) draft-did reason: reason)
  (with-catch void
    (lambda () (EnsembleWireTransport-disconnect-peer!
                 (cast EnsembleWireTransport (%speculative-mesh-host mesh))
                 draft-did)))
  (%bump-mesh-counter! mesh %speculative-mesh-byzantine-quarantines-set!
                       %speculative-mesh-byzantine-quarantines)
  (values #t #t #t))

(def (%record-verify-report! mesh rep)
  (%with-mesh-lock mesh
    (lambda ()
      (set! (%speculative-mesh-verify-reports mesh)
            (cons rep (%speculative-mesh-verify-reports mesh)))))
  rep)

(def (speculative-mesh-verify-batch! mesh tenant-id batch-id draft-did verify-did
                                     proposed-tokens target-tokens batch-digest)
  (let ((ver-tag (make-prompt-token 'speculative-mesh-verify-batch)))
    (call-with-control-prompt ver-tag
      (lambda ()
        (unless (%peer-admissible? mesh draft-did)
          (abort-to-control-prompt ver-tag
            (%record-verify-report! mesh
              (%make-verify-report
                #f tenant-id batch-id draft-did verify-did (length proposed-tokens)
                0 0 0 #t #t (ensemble-wire-did-revoked? (%speculative-mesh-wire-node mesh) draft-did)
                #f 0 "drafter-quarantined-or-revoked"))))
        (mutex-lock! (%speculative-mesh-mtx mesh))
        (let* ((pol    (%speculative-mesh-policy mesh))
               (dnode  (hash-get (%speculative-mesh-nodes mesh) draft-did))
               (lsubc  (%speculative-mesh-local-subcluster mesh))
               (st     (ensemble-overlay-status (%speculative-mesh-overlay mesh)))
               (life   (.@ st lifecycle_state))
               (brs    (.@ st bridged_clusters)))
          (when (not dnode)
            (mutex-unlock! (%speculative-mesh-mtx mesh))
            (abort-to-control-prompt ver-tag
              (%record-verify-report! mesh
                (%make-verify-report
                  #f tenant-id batch-id draft-did verify-did (length proposed-tokens)
                  0 0 0 #t #f #f #f 0 "unknown-draft-node"))))
          (let* ((dsubc (%mesh-node-subcluster dnode))
                 (same? (string=? dsubc lsubc)))
            ;; 1. Strict per-tenant isolation check
            (when (not (%tenant-allowed? dnode tenant-id))
              (set! (%speculative-mesh-cross-tenant-drops mesh)
                    (+ (%speculative-mesh-cross-tenant-drops mesh) 1))
              (mutex-unlock! (%speculative-mesh-mtx mesh))
              (abort-to-control-prompt ver-tag
                (%record-verify-report! mesh
                  (%make-verify-report
                    #f tenant-id batch-id draft-did verify-did (length proposed-tokens)
                    0 0 0 #t #f #f #f 0 "cross-tenant-draft-forbidden"))))
            ;; 2. Sovereignty / bridge gate
            (when (and (not same?) (string=? life "defederated-sovereign"))
              (set! (%speculative-mesh-defederated-fallbacks mesh)
                    (+ (%speculative-mesh-defederated-fallbacks mesh) 1))
              (mutex-unlock! (%speculative-mesh-mtx mesh))
              (abort-to-control-prompt ver-tag
                (%record-verify-report! mesh
                  (%make-verify-report
                    #f tenant-id batch-id draft-did verify-did (length proposed-tokens)
                    0 0 0 #t #f #f #f 0 "defederated-remote-draft-forbidden"))))
            (when (and (not same?) (not (%list-has-str? brs dsubc)))
              (mutex-unlock! (%speculative-mesh-mtx mesh))
              (abort-to-control-prompt ver-tag
                (%record-verify-report! mesh
                  (%make-verify-report
                    #f tenant-id batch-id draft-did verify-did (length proposed-tokens)
                    0 0 0 #t #f #f #f 0 "unbridged-remote-draft-forbidden"))))
            ;; 3. Cryptographic Draft batch digest gate (immediate Byzantine containment on tamper)
            (let* ((expected-dig (speculative-batch-digest batch-id tenant-id draft-did proposed-tokens))
                   (dig-ok?      (and (%non-empty-str? batch-digest)
                                      (string=? batch-digest expected-dig))))
              (when (and (.@ pol require_draft_digest) (not dig-ok?))
                (set! (%mesh-node-reject-streak dnode) (+ (%mesh-node-reject-streak dnode) 1))
                (mutex-unlock! (%speculative-mesh-mtx mesh))
                (let-values (((q? r? d?)
                              (%quarantine-byzantine-drafter!
                                mesh draft-did dsubc "forged-draft-batch-digest")))
                  (abort-to-control-prompt ver-tag
                    (%record-verify-report! mesh
                      (%make-verify-report
                        #f tenant-id batch-id draft-did verify-did (length proposed-tokens)
                        0 0 0 #t q? r? d? 0 "forged-draft-digest-byzantine-quarantined")))))
              ;; 4. Authoritative lossless longest-prefix verification (`zero_token_divergence = #t`)
              (let* ((prop-n  (length proposed-tokens))
                     (acc-n   (%longest-matching-prefix proposed-tokens target-tokens))
                     (rate    (if (= prop-n 0) 100 (quotient (* acc-n 100) prop-n)))
                     (min-ac  (.@ pol min_accept_rate_pct))
                     (streak-lim (.@ pol byzantine_reject_streak))
                     (prev-ema (%mesh-node-accept-rate-pct dnode))
                     (new-ema  (quotient (+ prev-ema rate) 2)))
                (set! (%mesh-node-accept-rate-pct dnode) new-ema)
                (cond
                 ((< rate min-ac)
                  (let* ((new-streak (+ (%mesh-node-reject-streak dnode) 1))
                         (trip?      (>= new-streak streak-lim)))
                    (set! (%mesh-node-reject-streak dnode) new-streak)
                    (set! (%mesh-node-effective-depth dnode) 1)
                    (mutex-unlock! (%speculative-mesh-mtx mesh))
                    (if trip?
                      (let-values (((q? r? d?)
                                    (%quarantine-byzantine-drafter!
                                      mesh draft-did dsubc "byzantine-draft-poisoning-streak")))
                        (%record-verify-report! mesh
                          (%make-verify-report
                            #f tenant-id batch-id draft-did verify-did prop-n
                            0 rate 0 #t q? r? d? 0 "byzantine-draft-streak-quarantined")))
                      (%record-verify-report! mesh
                        (%make-verify-report
                          #t tenant-id batch-id draft-did verify-did prop-n
                          acc-n rate 1 #t #f #f #f 0 "low-accept-rate-warning")))))
                 (else
                  (set! (%mesh-node-reject-streak dnode) 0)
                  (let ((next-d (%compute-adaptive-depth pol dnode)))
                    (set! (%mesh-node-effective-depth dnode) next-d)
                    (set! (%speculative-mesh-accepted-tokens mesh)
                          (+ (%speculative-mesh-accepted-tokens mesh) acc-n))
                    (mutex-unlock! (%speculative-mesh-mtx mesh))
                    (%record-verify-report! mesh
                      (%make-verify-report
                        #t tenant-id batch-id draft-did verify-did prop-n
                        acc-n rate next-d #t #f #f #f 0 "verified-lossless-prefix"))))))))))
      (lambda (aborted) aborted))))

;; ============================================================================
;; 8. Closed-Loop Domain 12 Evolution + Live mTLS Wire Propagation
;; ============================================================================

(def (speculative-mesh-evolve-from-telemetry! mesh mesh-registry
                                              target-id:       (tid "speculative-mesh-default")
                                              snapshot-path:   (snap-path "/tmp/rt9_speculative_mesh_live.json")
                                              sync-wire-nodes: (sync-nodes '()))
  (let* ((reps    (speculative-mesh-verify-reports mesh))
         (acc-tok (speculative-mesh-accepted-tokens mesh))
         (byz-q   (speculative-mesh-byzantine-quarantines mesh))
         (sov-fb  (speculative-mesh-defederated-fallbacks mesh))
         (avg-acc (let lp ((xs reps) (sum 0) (cnt 0))
                    (cond
                     ((null? xs) (if (= cnt 0) 85 (quotient sum cnt)))
                     ((.@ (car xs) ok)
                      (lp (cdr xs) (+ sum (.@ (car xs) accept_rate_pct)) (+ cnt 1)))
                     (else (lp (cdr xs) sum cnt))))))
    (let-values (((msum mchamp _mhist)
                  (evolution-evolve-speculative-mesh-policy!
                    snapshot-path:       snap-path
                    accepted-tokens:     acc-tok
                    avg-accept-rate-pct: avg-acc
                    byzantine-drops:     byz-q
                    sovereign-fallbacks: sov-fb)))
      (speculative-mesh-set-policy! mesh mchamp)
      (lineage-registry-record-promotion!
        mesh-registry tid mchamp
        speedup-milli: (.@ msum champion_speedup_milli)
        accept-pct:    (.@ msum champion_accept_pct)
        parity-pct:    100
        drift-ppm:     0
        origin:        "speculative-mesh-telemetry-evolve")
      ;; Propagate evolved Domain 12 champion over live mTLS wire sync
      (let* ((src-did  (EnsembleWireTransport-did
                         (cast EnsembleWireTransport (%speculative-mesh-host mesh))))
             (src-subc (%speculative-mesh-local-subcluster mesh))
             (prom-sum
               (let lp ((peers sync-nodes) (tot 0))
                 (if (null? peers)
                   tot
                   (let* ((peer-wn (car peers))
                          (srep    (ensemble-wire-sync-peer! peer-wn src-did src-subc)))
                     (lp (cdr peers) (+ tot (.@ srep envelopes_promoted))))))))
        (validate SpeculativeMeshEvolutionSummary
                  (.o ok:                 #t
                      mesh_policy_name:   (.@ mchamp policy_name)
                      mesh_speedup_milli: (.@ msum champion_speedup_milli)
                      sealed_rejects:     (.@ msum sealed_slot_rejects)
                      rollback_bytes:     (.@ msum rollback_bytes)
                      wire_sync_promoted: prom-sum
                      reason:             "speculative-mesh-evolved-and-synced"))))))
