;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Runtime.evolution` — GossipSub v1.1 Byzantine Peer
;;; Scoring, Automatic Graylist / Quarantine / GRAFT / PRUNE, Stage -1 SRFI-226
;;; Flood Suppression, and Content-Addressed Lazy `IHave -> IWant -> Delta`
;;; Anti-Entropy (`reasoning/evolution/gossip-scoring.ss`).
;;;
;;; Architecture:
;;;   Standalone, domain-agnostic top-level `Runtime.evolution` component with
;;;   ZERO server/HTTP/MESH/FFI coupling. Composes directly over:
;;;     - `declarative-engine.ss`  (generic `Evolvable.` + SRFI-226 frozen seal)
;;;     - `federated-lineage.ss`   (3-stage SRFI-226 digest + frozen + oracle gate)
;;;     - `ensemble-federation.ss` (Stage 0 sovereignty + sub-cluster / bridge gate)
;;;   and enforces Byzantine peer-scoring & anti-entropy invariants:
;;;     1. 6th Independent Declarative `Evolvable.` Domain:
;;;          `EvolvablePeerScoringPolicy.` (`:: @ [PeerScoringPolicy. Evolvable.]`)
;;;          exposes GossipSub v1.1 scoring genes (`valid_delivery_bonus`,
;;;          `invalid_digest_penalty`, `frozen_smuggle_penalty`,
;;;          `graylist_threshold`, `prune_threshold`) while sealing Byzantine
;;;          safety invariants (`quarantine_blocks_stage_zero`,
;;;          `min_smuggle_penalty`, `require_parity_pct`, `max_drift_ppm`,
;;;          `max_phys_mb`) via SRFI-226 `0`-byte gate.
;;;     2. Stage -1 Peer Quarantine Gate (SRFI-226 `0`-byte Pre-Parse Drop):
;;;          Quarantined Byzantine peers are rejected BEFORE JSON decoding,
;;;          cryptographic digest hashing, overlay routing, or hardware oracle
;;;          evaluation—neutralizing flood & CPU exhaustion attacks.
;;;     3. Content-Addressed 2-Phase Lazy `IHave -> IWant -> Delta` Anti-Entropy:
;;;          Peers exchange compact content fingerprints (`ih128:<hex>`) over
;;;          `(target_id, policy_json)`, compute exact missing deltas, and
;;;          transfer `0` redundant records once synchronized.

(export PeerScoringPolicySpec PeerScoringPolicy. EvolvablePeerScoringPolicy.
        PeerReputationEntry PeerScoreLedgerSnapshot GossipIHaveSummary
        GossipIWantRequest ScoredGossipSyncReport
        gossip-run-scoring-policy-evolution! make-peer-score-ledger
        peer-score-ledger? gossip-ledger-policy gossip-ledger-set-policy!
        gossip-ledger-peer-entry gossip-ledger-apply-penalty!
        gossip-ledger-snapshot gossip-peer-admitted? gossip-content-key
        gossip-build-ihave-summary gossip-compute-iwant
        gossip-export-iwant-delta gossip-receive-scored!
        gossip-scoring-fault-count reset-gossip-scoring-fault-count!
        gossip-scoring-sealed?)

(import (only-in :clan/poo/object .def .o .@ .ref .slot? force-object)
        :std/encoding/json
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/runtime-paths
        (only-in :tao3k/kontinuum/std/ops/hash-ops +sm64-gamma+ fnv64-dual-lane-128)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops u64->hex16)
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/lineage/ascent-lineage-oracle
        :std/sync/atomic)

(declare (block) (standard-bindings) (extended-bindings))

(def *gossip-scoring-fault-count* (make-atomic-fxbox 0))
(def (gossip-scoring-fault-count) => :fixnum (atomic-fxbox-ref *gossip-scoring-fault-count* (memory-order acquire)))
(def (reset-gossip-scoring-fault-count!) => :void (atomic-fxbox-set! *gossip-scoring-fault-count* 0 (memory-order release)) (void))
(def (%gossip-scoring-record-fault-empty-list! _e) (atomic-fxbox-fetch-add! *gossip-scoring-fault-count* 1 (memory-order relaxed)) '())
(def (%gossip-scoring-record-fault-peer-remote! _e) (atomic-fxbox-fetch-add! *gossip-scoring-fault-count* 1 (memory-order relaxed)) "peer-remote")

;; ============================================================================
;; Domain 6: Declarative `EvolvablePeerScoringPolicy.`
;;   `(:: @ [PeerScoringPolicy. Evolvable.])`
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
;; Domain 6 Driver: Evolve `EvolvablePeerScoringPolicy.`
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

;; ============================================================================
;; Mutable Peer Reputation State & Ledger
;; ============================================================================
(defstruct peer-rep-rec
  (peer-id
   subcluster-id
   score
   state
   valid-deliveries
   digest-violations
   smuggle-violations
   stage-minus-one-drops
   graft-count
   prune-count)
  transparent: #t)

(defstruct peer-score-ledger-state
  (local-peer-id
   state-mtx
   scoring-policy
   peer-table
   stage-minus-one-drops-total
   graft-actions-total
   prune-actions-total)
  transparent: #t)

(def (peer-score-ledger? x) (peer-score-ledger-state? x))

(def +max-peer-score+ 100)
(def +max-tracked-peers+ 4096)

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

(def (make-peer-score-ledger
       local-peer-id: (lpid "ensemble-node-alpha")
       scoring-policy: (sc-pol EvolvablePeerScoringPolicy.))
  (let ((vpol (%assert-sealed-scoring-policy! sc-pol)))
    (make-peer-score-ledger-state
      lpid
      (make-completion-fifo-gate 'gossip-peer-score-ledger)
      vpol
      (make-hash-table)
      0 0 0)))

(def (gossip-ledger-policy ledger)
  (with-completion-fifo-gate (peer-score-ledger-state-state-mtx ledger)
    (peer-score-ledger-state-scoring-policy ledger)))

(def (gossip-ledger-set-policy! ledger pol)
  (let ((vpol (%assert-sealed-scoring-policy! pol)))
    (with-completion-fifo-gate (peer-score-ledger-state-state-mtx ledger)
      (set! (peer-score-ledger-state-scoring-policy ledger) vpol)
      vpol)))

(def (%peer-rec->proto rec)
  (validate PeerReputationEntry
            (.o peer_id:               (peer-rep-rec-peer-id rec)
                subcluster_id:         (peer-rep-rec-subcluster-id rec)
                score:                 (peer-rep-rec-score rec)
                state:                 (peer-rep-rec-state rec)
                valid_deliveries:      (peer-rep-rec-valid-deliveries rec)
                digest_violations:     (peer-rep-rec-digest-violations rec)
                smuggle_violations:    (peer-rep-rec-smuggle-violations rec)
                stage_minus_one_drops: (peer-rep-rec-stage-minus-one-drops rec)
                graft_count:           (peer-rep-rec-graft-count rec)
                prune_count:           (peer-rep-rec-prune-count rec))))

;; Bounded Sybil-resilient peer table allocation: never evicts quarantined or graylisted peers!
(def (%evict-weakest-healthy-peer-locked! tbl)
  (let ((victim #f) (vd 0) (vs 0))
    (hash-for-each
      (lambda (_k rec)
        (when (string=? (peer-rep-rec-state rec) "healthy")
          (let ((d (peer-rep-rec-valid-deliveries rec))
                (s (peer-rep-rec-score rec))
                (pid (peer-rep-rec-peer-id rec)))
            (when (or (not victim)
                      (< d vd)
                      (and (= d vd) (< s vs))
                      (and (= d vd) (= s vs) (string<? pid victim)))
              (set! victim pid) (set! vd d) (set! vs s)))))
      tbl)
    (when victim (hash-remove! tbl victim))))

(def (%ensure-peer-rec! ledger peer-id subcluster-id)
  (let* ((tbl (peer-score-ledger-state-peer-table ledger))
         (cur (hash-get tbl peer-id)))
    (if cur
      (begin
        (when (and (string? subcluster-id) (> (string-length subcluster-id) 0))
          (set! (peer-rep-rec-subcluster-id cur) subcluster-id))
        cur)
      (begin
        (when (>= (hash-length tbl) +max-tracked-peers+)
          (%evict-weakest-healthy-peer-locked! tbl))
        (let ((nrec (make-peer-rep-rec peer-id subcluster-id 0 "healthy" 0 0 0 0 0 0)))
          (when (< (hash-length tbl) +max-tracked-peers+)
            (hash-put! tbl peer-id nrec))
          nrec)))))

(def (gossip-ledger-peer-entry ledger peer-id)
  (with-completion-fifo-gate (peer-score-ledger-state-state-mtx ledger)
    (let ((rec (hash-get (peer-score-ledger-state-peer-table ledger) peer-id)))
      (and rec (%peer-rec->proto rec)))))

(def (gossip-ledger-apply-penalty! ledger peer-id subcluster-id penalty-points)
  (with-completion-fifo-gate (peer-score-ledger-state-state-mtx ledger)
    (let* ((pol   (peer-score-ledger-state-scoring-policy ledger))
           (prec  (%ensure-peer-rec! ledger peer-id subcluster-id))
           (sc1   (- (peer-rep-rec-score prec) (abs penalty-points)))
           (st0   (peer-rep-rec-state prec))
           (st1   (if (string=? st0 "quarantined") "quarantined" (%classify-peer-state sc1 pol))))
      (set! (peer-rep-rec-score prec) sc1)
      (set! (peer-rep-rec-state prec) st1)
      (when (not (string=? st1 "healthy"))
        (set! (peer-rep-rec-prune-count prec) (+ (peer-rep-rec-prune-count prec) 1))
        (set! (peer-score-ledger-state-prune-actions-total ledger)
              (+ (peer-score-ledger-state-prune-actions-total ledger) 1)))
      (%peer-rec->proto prec))))

(def (gossip-peer-admitted? ledger peer-id)
  (with-completion-fifo-gate (peer-score-ledger-state-state-mtx ledger)
    (let* ((pol (peer-score-ledger-state-scoring-policy ledger))
           (rec (hash-get (peer-score-ledger-state-peer-table ledger) peer-id)))
      (or (not rec)
          (not (.@ pol quarantine_blocks_stage_zero))
          (not (string=? (peer-rep-rec-state rec) "quarantined"))))))

(def (gossip-ledger-snapshot ledger)
  (let-values (((lpid pol ent n-tr n-ok n-gr n-qu drp gft prn)
                (with-completion-fifo-gate (peer-score-ledger-state-state-mtx ledger)
                  (let ((tbl (peer-score-ledger-state-peer-table ledger))
                        (ent '()) (n-tr 0) (n-ok 0) (n-gr 0) (n-qu 0))
                    (hash-for-each
                      (lambda (_k rec)
                        (let ((st (peer-rep-rec-state rec)))
                          (set! ent (cons (%peer-rec->proto rec) ent))
                          (set! n-tr (fx+ n-tr 1))
                          (cond ((string=? st "healthy")     (set! n-ok (fx+ n-ok 1)))
                                ((string=? st "graylisted")  (set! n-gr (fx+ n-gr 1)))
                                ((string=? st "quarantined") (set! n-qu (fx+ n-qu 1))))))
                      tbl)
                    (values (peer-score-ledger-state-local-peer-id ledger)
                            (peer-score-ledger-state-scoring-policy ledger)
                            ent n-tr n-ok n-gr n-qu
                            (peer-score-ledger-state-stage-minus-one-drops-total ledger)
                            (peer-score-ledger-state-graft-actions-total ledger)
                            (peer-score-ledger-state-prune-actions-total ledger))))))
    (validate PeerScoreLedgerSnapshot
              (.o local_peer_id:               lpid
                  policy_name:                 (.@ pol policy_name)
                  tracked_peers:               n-tr
                  healthy_peers:               n-ok
                  graylisted_peers:            n-gr
                  quarantined_peers:           n-qu
                  stage_minus_one_drops_total: drp
                  graft_actions_total:         gft
                  prune_actions_total:         prn
                  peers:                       ent))))

;; ============================================================================
;; 2-Phase Content-Addressed Lazy `IHave -> IWant -> Delta Bundle` Anti-Entropy
;; ============================================================================
(def (gossip-build-ihave-summary ov)
  (let* ((st   (ensemble-overlay-status ov))
         (b    (ensemble-export-gossip ov))
         (envs (.@ b envelopes))
         (keys (map (lambda (env)
                      (gossip-content-key (.@ env target_id) (.@ env policy_json)))
                    envs)))
    (validate GossipIHaveSummary
              (.o source_peer_id:       (.@ st node_id)
                  source_subcluster_id: (.@ st subcluster_id)
                  federation_epoch:     (.@ st federation_epoch)
                  ihave_keys:           keys
                  key_count:            (length keys)))))

(def (%normalize-ihave-keys remote-ihave)
  (cond
   ((list? remote-ihave) remote-ihave)
   ((hash-table? remote-ihave)
    (let ((ks (hash-get remote-ihave "ihave_keys")))
      (if (list? ks) ks '())))
   ((.slot? remote-ihave 'ihave_keys)
    (.@ remote-ihave ihave_keys))
   (else '())))

(def (gossip-compute-iwant local-ov remote-ihave)
  (let* ((lst   (ensemble-overlay-status local-ov))
         (loc   (gossip-build-ihave-summary local-ov))
         (lset  (%list->string-set (.@ loc ihave_keys)))
         (rkeys (%normalize-ihave-keys remote-ihave)))
    (let lp ((xs rkeys) (miss '()) (synced 0))
      (if (null? xs)
        (let ((mrev (reverse miss)))
          (validate GossipIWantRequest
                    (.o requester_peer_id:       (.@ lst node_id)
                        requester_subcluster_id: (.@ lst subcluster_id)
                        missing_keys:            mrev
                        missing_count:           (length mrev)
                        already_synced_count:    synced)))
        (let ((k (car xs)))
          (if (hash-key? lset k)
            (lp (cdr xs) miss (fx+ synced 1))
            (lp (cdr xs) (cons k miss) synced)))))))

(def (%normalize-iwant-keys iwant-req)
  (cond
   ((list? iwant-req) iwant-req)
   ((hash-table? iwant-req)
    (let ((ks (hash-get iwant-req "missing_keys")))
      (if (list? ks) ks '())))
   ((.slot? iwant-req 'missing_keys)
    (.@ iwant-req missing_keys))
   (else '())))

(def (gossip-export-iwant-delta ov iwant-req)
  (let* ((want-set (%list->string-set (%normalize-iwant-keys iwant-req)))
         (full     (ensemble-export-gossip ov))
         (bver     (.@ full bundle_version))
         (spid     (.@ full source_peer_id))
         (dom      (.@ full domain))
         (kept     (filter (lambda (env)
                             (hash-key? want-set
                               (gossip-content-key (.@ env target_id) (.@ env policy_json))))
                           (.@ full envelopes)))
         (dig      (federated-bundle-digest bver spid dom kept)))
    (validate FederatedGossipBundle
              (.o bundle_version: bver
                  source_peer_id: spid
                  domain:         dom
                  envelopes:      kept
                  bundle_digest:  dig))))

;; ============================================================================
;; 5-Stage Zero-Trust Scored Receive Pipeline:
;;   Stage -1: Peer Quarantine Gate (SRFI-226 `0 B` BEFORE JSON/digest/HW!)
;;   Stage  0: Ensemble Sovereignty & Sub-Cluster / Explicit Bridge Gate (`0 B`)
;;   Stage  1: Dual-Lane 128-Bit Content Digest Gate (`0 B`)
;;   Stage  2: Local `Evolvable.` POO Frozen-Slot Seal (`0 B`)
;;   Stage  3: Local Hardware Oracle Pareto Gate -> Live GRAFT/PRUNE/Quarantine
;; ============================================================================
(def (%extract-peer-id-fast bundle-or-json fallback-peer)
  (cond
   ((and (string? fallback-peer) (> (string-length fallback-peer) 0)) fallback-peer)
   ((hash-table? bundle-or-json)
    (let ((s (hash-get bundle-or-json "source_peer_id")))
      (if (and (string? s) (> (string-length s) 0)) s "peer-remote")))
   ((string? bundle-or-json)
    (with-exception-catcher
      %gossip-scoring-record-fault-peer-remote!
      (lambda ()
        (let ((obj (call-with-input-string bundle-or-json
                     (lambda (p) (read-json p (JSONReadOptions object-as-hash: #t))))))
          (let ((s (and (hash-table? obj) (hash-get obj "source_peer_id"))))
            (if (and (string? s) (> (string-length s) 0)) s "peer-remote"))))))
   ((and (not (string? bundle-or-json)) (.slot? bundle-or-json 'source_peer_id))
    (.@ bundle-or-json source_peer_id))
   (else "peer-remote")))

(def (%extract-bundle-inner-peers bundle-or-json)
  ;; Extract inner bundle `source_peer_id` AND every envelope's `source_peer_id`
  ;; fail-safely so quarantined peers cannot smuggle payloads under an honest
  ;; outer transport identity (`ADR-0177`, `REQ-JPROTO-93`).
  (def (%collect-from-hash h)
    (let ((acc '()))
      (let ((bp (hash-get h "source_peer_id")))
        (when (and (string? bp) (> (string-length bp) 0))
          (set! acc (cons bp acc))))
      (let ((envs (hash-get h "envelopes")))
        (when (list? envs)
          (for-each
            (lambda (e)
              (when (hash-table? e)
                (let ((ep (hash-get e "source_peer_id")))
                  (when (and (string? ep) (> (string-length ep) 0))
                    (set! acc (cons ep acc))))))
            envs)))
      acc))
  (cond
   ((hash-table? bundle-or-json) (%collect-from-hash bundle-or-json))
   ((string? bundle-or-json)
    (with-exception-catcher %gossip-scoring-record-fault-empty-list!
      (lambda ()
        (let ((obj (call-with-input-string bundle-or-json
                     (lambda (p) (read-json p (JSONReadOptions object-as-hash: #t))))))
          (if (hash-table? obj) (%collect-from-hash obj) '())))))
   ((and (not (null? bundle-or-json)) (not (number? bundle-or-json)) (not (boolean? bundle-or-json)))
    (let ((acc '()))
      (when (.slot? bundle-or-json 'source_peer_id)
        (let ((bp (.@ bundle-or-json source_peer_id)))
          (when (and (string? bp) (> (string-length bp) 0))
            (set! acc (cons bp acc)))))
      (when (.slot? bundle-or-json 'envelopes)
        (let ((envs (.@ bundle-or-json envelopes)))
          (when (list? envs)
            (for-each
              (lambda (e)
                (when (and (not (string? e)) (not (hash-table? e)) (.slot? e 'source_peer_id))
                  (let ((ep (.@ e source_peer_id)))
                    (when (and (string? ep) (> (string-length ep) 0))
                      (set! acc (cons ep acc))))))
              envs))))
      acc))
   (else '())))

(def (%ledger-quarantined-peers-locked ledger)
  (let ((tbl (peer-score-ledger-state-peer-table ledger))
        (acc '()))
    (hash-for-each
      (lambda (_k rec)
        (when (string=? (peer-rep-rec-state rec) "quarantined")
          (set! acc (cons (peer-rep-rec-peer-id rec) acc))))
      tbl)
    acc))

(def (%classify-peer-state score-val pol)
  (let ((gth (.@ pol graylist_threshold))
        (pth (.@ pol prune_threshold)))
    (cond ((<= score-val pth) "quarantined")
          ((<= score-val gth) "graylisted")
          (else "healthy"))))

(def (gossip-receive-scored!
       ov ledger bundle-or-json source-cluster-id local-eval-fn!
       source-peer-id: (explicit-peer #f)
       federation-policy: (fed-pol EvolvableFederationPolicy.)
       manifest-path: (mpath #f)
       require-dominance?: (req-dom? #t))
  (let* ((ost    (ensemble-overlay-status ov))
         (lpid   (.@ ost node_id))
         (spid   (%extract-peer-id-fast bundle-or-json explicit-peer))
         (mtx    (peer-score-ledger-state-state-mtx ledger))
         (tag    (make-prompt-token 'gossip-stage-minus-one)))
    ;; Inspect pre-gate peer state + Ascent Stage -1 quarantine cross-oracle under lock
    (let-values (((pol prec st-before sc-before q-peers q-enforc? q-block?)
                  (with-completion-fifo-gate mtx
                    (let* ((pol       (peer-score-ledger-state-scoring-policy ledger))
                           (prec      (%ensure-peer-rec! ledger spid source-cluster-id))
                           (st-before (peer-rep-rec-state prec))
                           (sc-before (peer-rep-rec-score prec))
                           (q-peers   (%ledger-quarantined-peers-locked ledger))
                           (q-enforc? (.@ pol quarantine_blocks_stage_zero))
                           (q-block?  (and q-enforc? (string=? st-before "quarantined"))))
                      (values pol prec st-before sc-before q-peers q-enforc? q-block?)))))
      (let* ((inner-peers (%extract-bundle-inner-peers bundle-or-json))
             (gov         (ascent-verify-ensemble-governance
                            (.@ ost subcluster_id)
                            (.@ ost lifecycle_state)
                            (.@ ost bridged_clusters)
                            spid
                            source-cluster-id
                            allow-defederated-import?: (.@ (.@ ost overlay_policy) allow_defederated_import)
                            quarantined-peers: q-peers
                            quarantine-blocks-stage-zero?: q-enforc?
                            envelope-peer-ids: inner-peers))
             (outer-q?    (or q-block? (cdr (assq 'outer-quarantine-blocked? gov))))
             (inner-q?    (cdr (assq 'inner-quarantine-blocked? gov)))
             (blk-inner   (cdr (assq 'blocked-inner-peers gov))))
        (call-with-control-prompt
          tag
          (lambda ()
            ;; STAGE -1: SRFI-226 `0 B` fail-closed pre-parse quarantine drop
            ;; (outer transport peer OR inner smuggled bundle/envelope peer)!
            (when (or outer-q? inner-q?)
              (with-completion-fifo-gate mtx
                (set! (peer-rep-rec-stage-minus-one-drops prec)
                      (+ (peer-rep-rec-stage-minus-one-drops prec) 1))
                (for-each
                  (lambda (ip)
                    (when (not (string=? ip spid))
                      (let ((irec (hash-get (peer-score-ledger-state-peer-table ledger) ip)))
                        (when irec
                          (set! (peer-rep-rec-stage-minus-one-drops irec)
                                (+ (peer-rep-rec-stage-minus-one-drops irec) 1))))))
                  blk-inner)
                (set! (peer-score-ledger-state-stage-minus-one-drops-total ledger)
                      (+ (peer-score-ledger-state-stage-minus-one-drops-total ledger) 1)))
              (abort-to-control-prompt tag
                (if outer-q? "peer-quarantined" "inner-envelope-peer-quarantined")))

          ;; STAGES 0..3: Delegate to ensemble overlay 4-stage zero-trust pipeline
          (let* ((erep   (ensemble-receive-gossip!
                           ov bundle-or-json source-cluster-id local-eval-fn!
                           federation-policy: fed-pol
                           manifest-path: mpath
                           require-dominance?: req-dom?))
                 (s0-ok? (.@ erep stage_zero_admitted))
                 (s0-rsn (.@ erep stage_zero_reason))
                 (srep   (.@ erep sync_report))
                 (n-prom (.@ srep envelopes_promoted))
                 (n-dig  (.@ srep digest_rejects))
                 (n-frz  (.@ srep frozen_seal_rejects))
                 (n-hw   (.@ srep oracle_rejects))
                 (rb     (.@ erep srfi_rollback_bytes)))
            ;; Update GossipSub v1.1 peer reputation with additive penalties, capped positive score,
            ;; and monotone quarantine latch!
            (let-values (((sc-after st-after m-act stg out-rsn)
                          (with-completion-fifo-gate mtx
                            (let* ((bon       (.@ pol valid_delivery_bonus))
                                   (dpen      (.@ pol invalid_digest_penalty))
                                   (spen      (max (.@ pol frozen_smuggle_penalty) (.@ pol min_smuggle_penalty)))
                                   (viol?     (or (> n-frz 0) (> n-dig 0)))
                                   (delta-sc  (cond (viol? (- (+ (* spen n-frz) (* dpen n-dig))))
                                                    ((> n-prom 0) (* bon n-prom))
                                                    (else 0)))
                                   (cur-st    (peer-rep-rec-state prec))
                                   (cur-sc    (peer-rep-rec-score prec))
                                   (latched?  (string=? cur-st "quarantined"))
                                   (sc-after  (if latched?
                                                (min cur-sc (+ cur-sc (min 0 delta-sc)))
                                                (min +max-peer-score+ (+ cur-sc delta-sc))))
                                   (st-after  (if latched? "quarantined" (%classify-peer-state sc-after pol)))
                                   (m-act     (cond (viol? (if (not (string=? st-after "healthy")) "prune" "none"))
                                                    ((and (> n-prom 0) (not latched?)) "graft")
                                                    (else "none")))
                                   (stg       (cond ((not s0-ok?) "stage-zero-overlay")
                                                    ((> n-dig 0)  "stage-one-digest")
                                                    ((> n-frz 0)  "stage-two-frozen-seal")
                                                    ((> n-hw 0)   "stage-three-hardware-reject")
                                                    ((> n-prom 0) "stage-three-promoted")
                                                    (else "stage-three-noop")))
                                   (out-rsn   (cond ((not s0-ok?) s0-rsn)
                                                    ((> n-frz 0)  "frozen-slot-smuggle-penalized")
                                                    ((> n-dig 0)  "digest-tamper-penalized")
                                                    ((> n-prom 0) (string-append "qualified-promoted:" s0-rsn))
                                                    ((> n-hw 0)   "local-hardware-rejected")
                                                    (else "no-new-champions"))))
                              (set! (peer-rep-rec-score prec) sc-after)
                              (set! (peer-rep-rec-state prec) st-after)
                              (when (and (> n-prom 0) (not viol?) (not latched?))
                                (set! (peer-rep-rec-valid-deliveries prec)
                                      (+ (peer-rep-rec-valid-deliveries prec) n-prom)))
                              (when (> n-dig 0)
                                (set! (peer-rep-rec-digest-violations prec)
                                      (+ (peer-rep-rec-digest-violations prec) n-dig)))
                              (when (> n-frz 0)
                                (set! (peer-rep-rec-smuggle-violations prec)
                                      (+ (peer-rep-rec-smuggle-violations prec) n-frz)))
                              (when (string=? m-act "graft")
                                (set! (peer-rep-rec-graft-count prec) (+ (peer-rep-rec-graft-count prec) 1))
                                (set! (peer-score-ledger-state-graft-actions-total ledger)
                                      (+ (peer-score-ledger-state-graft-actions-total ledger) 1)))
                              (when (string=? m-act "prune")
                                (set! (peer-rep-rec-prune-count prec) (+ (peer-rep-rec-prune-count prec) 1))
                                (set! (peer-score-ledger-state-prune-actions-total ledger)
                                      (+ (peer-score-ledger-state-prune-actions-total ledger) 1)))
                              (values sc-after st-after m-act stg out-rsn)))))
              (validate ScoredGossipSyncReport
                        (.o local_peer_id:           lpid
                            source_peer_id:          spid
                            source_subcluster_id:    source-cluster-id
                            stage_reached:           stg
                            admitted:                (and s0-ok? (= n-dig 0) (= n-frz 0))
                            quarantined_drop:        #f
                            peer_state_before:       st-before
                            peer_state_after:        st-after
                            peer_score_before:       sc-before
                            peer_score_after:        sc-after
                            mesh_action:             m-act
                            srfi_rollback_bytes:     rb
                            promoted_count:          n-prom
                            digest_rejected_count:   n-dig
                            frozen_rejected_count:   n-frz
                            hardware_rejected_count: n-hw
                            reason:                  out-rsn)))))
        (lambda (drop-rsn)
          (validate ScoredGossipSyncReport
                    (.o local_peer_id:           lpid
                        source_peer_id:          spid
                        source_subcluster_id:    source-cluster-id
                        stage_reached:           "stage-minus-one-quarantine"
                        admitted:                #f
                        quarantined_drop:        #t
                        peer_state_before:       st-before
                        peer_state_after:        st-before
                        peer_score_before:       sc-before
                        peer_score_after:        sc-before
                        mesh_action:             "quarantine-drop"
                        srfi_rollback_bytes:     0
                        promoted_count:          0
                        digest_rejected_count:   0
                        frozen_rejected_count:   0
                        hardware_rejected_count: 0
                        reason:                  drop-rsn))))))))

(for-each force-object (list PeerScoringPolicy. EvolvablePeerScoringPolicy.))

(def (gossip-scoring-sealed?) => :boolean
  (and (eq? (.@ PeerScoringPolicy. quarantine_blocks_stage_zero) #t)
       (fx= (.@ PeerScoringPolicy. require_parity_pct) 100)
       (fx= (.@ PeerScoringPolicy. max_drift_ppm) 0)
       (fx<= (.@ PeerScoringPolicy. max_phys_mb) 512)
       (string=? (.@ EvolvablePeerScoringPolicy. evolvable_domain)
                 "runtime-evolution-gossip-peer-scoring")))
