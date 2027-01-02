;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain 6 GossipSub v1.1 Peer Scoring Policy, `json-proto` Contracts,
;;; Evolution Driver & Canonical Content-Key Helpers
;;; (`reasoning/evolution/gossip-scoring-policy.ss`).

(export PeerScoringPolicySpec
        PeerScoringPolicy.
        EvolvablePeerScoringPolicy.
        PeerReputationEntry
        PeerScoreLedgerSnapshot
        GossipIHaveSummary
        GossipIWantRequest
        ScoredGossipSyncReport
        gossip-run-scoring-policy-evolution!
        gossip-content-key
        gossip-scoring-fault-count
        reset-gossip-scoring-fault-count!
        %gossip-scoring-record-fault-empty-list!
        %gossip-scoring-record-fault-peer-remote!
        %list->string-set
        %assert-sealed-scoring-policy!
        gossip-scoring-sealed?)

(import (only-in :clan/poo/object .def .o .@ force-object)
        :std/encoding/json
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/runtime-paths
        (only-in :tao3k/kontinuum/std/ops/hash-ops +sm64-gamma+ fnv64-dual-lane-128)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops u64->hex16)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/declarative-engine)

(declare (block) (standard-bindings) (extended-bindings))

(def *gossip-scoring-fault-count* (make-atomic-fxbox 0))
(def (gossip-scoring-fault-count) => :fixnum (atomic-fxbox-ref *gossip-scoring-fault-count* (memory-order acquire)))
(def (reset-gossip-scoring-fault-count!) => :void (atomic-fxbox-set! *gossip-scoring-fault-count* 0 (memory-order release)) (void))
(def (%gossip-scoring-record-fault-empty-list! _e) (atomic-fxbox-fetch-add! *gossip-scoring-fault-count* 1 (memory-order relaxed)) '())
(def (%gossip-scoring-record-fault-peer-remote! _e) (atomic-fxbox-fetch-add! *gossip-scoring-fault-count* 1 (memory-order relaxed)) "peer-remote")

;; ============================================================================
;; Domain 6: Declarative `EvolvablePeerScoringPolicy.`
;; ============================================================================

(def PeerScoringPolicySpec
  (Record
    policy_name:                  [String]
    valid_delivery_bonus:         [Integer]
    invalid_digest_penalty:       [Integer]
    frozen_smuggle_penalty:       [Integer]
    graylist_threshold:           [Integer]
    prune_threshold:              [Integer]
    quarantine_blocks_stage_zero: [Bool]
    min_smuggle_penalty:          [Integer]
    require_parity_pct:           [Integer]
    max_drift_ppm:                [Integer]
    max_phys_mb:                  [Integer]))

(.def (PeerScoringPolicy. self)
  policy_name:                  "gossip-peer-scoring-base"
  valid_delivery_bonus:         10
  invalid_digest_penalty:       35
  frozen_smuggle_penalty:       60
  graylist_threshold:           -20
  prune_threshold:              -50
  quarantine_blocks_stage_zero: #t
  min_smuggle_penalty:          50
  require_parity_pct:           100
  max_drift_ppm:                0
  max_phys_mb:                  512)

(def EvolvablePeerScoringPolicy.
  (.o (:: @ [PeerScoringPolicy. Evolvable.])
      evolvable_domain:    "runtime-evolution-gossip-peer-scoring"
      evolvable_contract:  PeerScoringPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene "valid_delivery_bonus"   4 20 2)
            (evolution-int-gene "invalid_digest_penalty" 20 75 5)
            (evolution-int-gene "frozen_smuggle_penalty" 50 110 10)
            (evolution-int-gene "graylist_threshold"     -35 -10 5)
            (evolution-int-gene "prune_threshold"        -70 -40 5))
      frozen_slots:
      '("quarantine_blocks_stage_zero"
        "min_smuggle_penalty"
        "require_parity_pct"
        "max_drift_ppm"
        "max_phys_mb")))

;; ============================================================================
;; Strongly-Typed `json-proto` Peer Reputation & Lazy `IHave/IWant` Contracts
;; ============================================================================

(def PeerReputationEntry
  (Record
    peer_id:               [String]
    subcluster_id:         [String]
    score:                 [Integer]
    state:                 [String]
    valid_deliveries:      [Integer]
    digest_violations:     [Integer]
    smuggle_violations:    [Integer]
    stage_minus_one_drops: [Integer]
    graft_count:           [Integer]
    prune_count:           [Integer]))

(def PeerScoreLedgerSnapshot
  (Record
    local_peer_id:               [String]
    policy_name:                 [String]
    tracked_peers:               [Integer]
    healthy_peers:               [Integer]
    graylisted_peers:            [Integer]
    quarantined_peers:           [Integer]
    stage_minus_one_drops_total: [Integer]
    graft_actions_total:         [Integer]
    prune_actions_total:         [Integer]
    peers:                       [(List PeerReputationEntry)]))

(def GossipIHaveSummary
  (Record
    source_peer_id:       [String]
    source_subcluster_id: [String]
    federation_epoch:     [Integer]
    ihave_keys:           [(List String)]
    key_count:            [Integer]))

(def GossipIWantRequest
  (Record
    requester_peer_id:       [String]
    requester_subcluster_id: [String]
    missing_keys:            [(List String)]
    missing_count:           [Integer]
    already_synced_count:    [Integer]))

(def ScoredGossipSyncReport
  (Record
    local_peer_id:           [String]
    source_peer_id:          [String]
    source_subcluster_id:    [String]
    stage_reached:           [String]
    admitted:                [Bool]
    quarantined_drop:        [Bool]
    peer_state_before:       [String]
    peer_state_after:        [String]
    peer_score_before:       [Integer]
    peer_score_after:        [Integer]
    mesh_action:             [String]
    srfi_rollback_bytes:     [Integer]
    promoted_count:          [Integer]
    digest_rejected_count:   [Integer]
    frozen_rejected_count:   [Integer]
    hardware_rejected_count: [Integer]
    reason:                  [String]))

;; ============================================================================
;; Domain 6 Driver & Policy Seal Verification
;; ============================================================================

(def (gossip-run-scoring-policy-evolution!
       snapshot-path: (snap-path (runtime-scratch-path "runtime_evolved_peer_scoring_policy.json")))
  (let ((oracle!
         (lambda (cand)
           (let* ((bon  (.@ cand valid_delivery_bonus))
                  (dpen (.@ cand invalid_digest_penalty))
                  (spen (.@ cand frozen_smuggle_penalty))
                  (gth  (.@ cand graylist_threshold))
                  (pth  (.@ cand prune_threshold))
                  (qblk (.@ cand quarantine_blocks_stage_zero))
                  (msp  (.@ cand min_smuggle_penalty))
                  (rpar (.@ cand require_parity_pct))
                  (mdr  (.@ cand max_drift_ppm))
                  (mphy (.@ cand max_phys_mb))
                  (ord? (and (< pth gth) (< gth 0) (>= spen msp) (>= spen (- pth))))
                  (spd  (if ord?
                          (+ 1750 (* bon 12) (* dpen 4) (* spen 6)
                             (quotient (- gth pth) 2))
                          900)))
             (.o score_milli: (+ spd 320)
                 speedup_milli: spd
                 accept_pct: (if ord? (min 100 (+ 86 (quotient bon 2))) 50)
                 parity_pct: rpar
                 drift_ppm: mdr
                 peak_phys_mb: (min mphy 256)
                 peak_mtl_mb: 64
                 nan_inf: 0
                 extra_ok: (and ord?
                                (eq? qblk #t)
                                (>= msp 50)
                                (= rpar 100)
                                (= mdr 0)
                                (<= mphy 512))
                 extra_reason: (if ord? "ok" "invalid-scoring-thresholds"))))))
    (run-evolution-engine!
      EvolvablePeerScoringPolicy. oracle!
      tag-prefix: "score-pol"
      snapshot-path: snap-path)))

(def (%assert-sealed-scoring-policy! pol)
  (let ((vpol (validate PeerScoringPolicySpec pol)))
    (unless (and (eq? (.@ vpol quarantine_blocks_stage_zero) #t)
                 (>= (.@ vpol min_smuggle_penalty) 50)
                 (>= (.@ vpol frozen_smuggle_penalty) (.@ vpol min_smuggle_penalty))
                 (> (.@ vpol invalid_digest_penalty) 0)
                 (< (.@ vpol prune_threshold) (.@ vpol graylist_threshold))
                 (< (.@ vpol graylist_threshold) 0)
                 (= (.@ vpol require_parity_pct) 100)
                 (= (.@ vpol max_drift_ppm) 0)
                 (<= (.@ vpol max_phys_mb) 512))
      (error "gossip-scoring: sealed peer scoring policy invariant violated" (.@ vpol policy_name)))
    vpol))

;; ============================================================================
;; Deterministic Peer-Agnostic Content Key (`ih128:<hex32>`) for Lazy IHave/IWant
;; ============================================================================

(def (%sort-strings-lex xs)
  (list-sort string<? xs))

(def (%write-canonical-json-val! v p)
  (cond
   ((hash-table? v)
    (let* ((ks (%sort-strings-lex
                 (map (lambda (k) (if (string? k) k (symbol->string k)))
                      (hash-keys v)))))
      (write-char #\{ p)
      (let lp ((rest ks) (first? #t))
        (when (pair? rest)
          (unless first? (write-char #\, p))
          (let* ((k   (car rest))
                 (val (if (hash-key? v k) (hash-get v k) (hash-get v (string->symbol k)))))
            (write-json p k)
            (write-char #\: p)
            (%write-canonical-json-val! val p))
          (lp (cdr rest) #f)))
      (write-char #\} p)))
   ((list? v)
    (write-char #\[ p)
    (let lp ((rest v) (first? #t))
      (when (pair? rest)
        (unless first? (write-char #\, p))
        (%write-canonical-json-val! (car rest) p)
        (lp (cdr rest) #f)))
    (write-char #\] p))
   ((string? v)  (write-json p v))
   ((boolean? v) (display (if v "true" "false") p))
   ((number? v)  (display v p))
   ((not v)      (display "null" p))
   (else         (write-json p v))))

(def (%canonicalize-json-str raw-json)
  (with-exception-catcher
    (lambda (_e)
      (atomic-fxbox-fetch-add! *gossip-scoring-fault-count* 1 (memory-order relaxed))
      raw-json)
    (lambda ()
      (let ((obj (call-with-input-string raw-json
                   (lambda (p) (read-json p (JSONReadOptions object-as-hash: #t))))))
        (call-with-output-string (lambda (p) (%write-canonical-json-val! obj p)))))))

(def (gossip-content-key target-id policy-json)
  (let* ((canon (%canonicalize-json-str policy-json))
         (text  (string-append target-id "|" canon)))
    (let-values (((ha hb) (fnv64-dual-lane-128 text +sm64-gamma+ 3 97)))
      (string-append "ih128:" (u64->hex16 ha) (u64->hex16 hb)))))

(def (%list->string-set xs)
  (let ((ht (make-hash-table size: (fxmax 8 (length xs)))))
    (for-each (lambda (s) (hash-put! ht s #t)) xs)
    ht))

(for-each force-object (list PeerScoringPolicy. EvolvablePeerScoringPolicy.))

(def (gossip-scoring-sealed?) => :boolean
  (and (eq? (.@ PeerScoringPolicy. quarantine_blocks_stage_zero) #t)
       (fx= (.@ PeerScoringPolicy. require_parity_pct) 100)
       (fx= (.@ PeerScoringPolicy. max_drift_ppm) 0)
       (fx<= (.@ PeerScoringPolicy. max_phys_mb) 512)
       (string=? (.@ EvolvablePeerScoringPolicy. evolvable_domain)
                 "runtime-evolution-gossip-peer-scoring")))
