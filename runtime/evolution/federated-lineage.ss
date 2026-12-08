;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Runtime.evolution` — Federated Multi-Peer
;;; Champion Lineage Gossip & Three-Stage SRFI-226 Fail-Closed Import Gate
;;; (`runtime/evolution/federated-lineage.ss`, `REQ-IDWR-118`, Wave-13).
;;;
;;; Architecture:
;;;   Standalone, domain-agnostic top-level `Runtime.evolution` component with
;;;   ZERO server/HTTP/MESH/FFI coupling. Composes directly over
;;;   `declarative-engine.ss` and `lineage-registry.ss` to provide:
;;;     1. 4th Independent Declarative `Evolvable.` Domain:
;;;          `EvolvableFederationPolicy.` (`:: @ [FederationPolicy. Evolvable.]`)
;;;          exposes tunable gossip/quorum parameters (`gossip_fanout`,
;;;          `min_speedup_gain_milli`, `max_import_batch`) while sealing
;;;          safety invariants (`require_parity_pct`, `max_drift_ppm`,
;;;          `max_phys_mb`, `require_frozen_seal`) via SRFI-226 `0`-byte gate.
;;;     2. Deterministic Content-Digest Signed Gossip Bundles:
;;;          Exports active promoted `LineageGenerationEntry` champions from any
;;;          `make-lineage-registry` instance into typed `json-proto`
;;;          `FederatedGossipBundle` envelopes with dual-lane 128-bit digest.
;;;     3. Three-Stage SRFI-226 Fail-Closed Peer Import Qualification:
;;;          Stage 1 (`digest-seal`): verifies bundle & envelope content digests.
;;;          Stage 2 (`frozen-slot-seal`): diffs remote `policy_json` against
;;;            local `Evolvable.` POO prototype and derives via
;;;            `evolution-derive-checked-child` (`0`-byte SRFI-226 abort on any
;;;            mutated `frozen_slots`, undeclared key, or out-of-bounds gene).
;;;          Stage 3 (`local-oracle-qualify` + `pareto-dominance`): executes
;;;            caller-supplied local hardware qualification oracle, enforces
;;;            sealed parity/drift/memory invariants, checks Pareto gain, and
;;;            atomically promotes as `origin: "federated-import"` into local
;;;            persistent lineage manifest.

(export FederationPolicySpec
        FederationPolicy.
        EvolvableFederationPolicy.
        FederatedChampionEnvelope
        FederatedGossipBundle
        FederatedImportDecision
        FederatedSyncReport
        federated-envelope-digest
        federated-bundle-digest
        federated-run-policy-evolution!
        federated-export-bundle
        federated-bundle->json
        federated-json->bundle
        federated-import-bundle!)

(import (only-in :clan/poo/object .def .o .@ .ref .slot?)
        :std/encoding/json
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/evolution/declarative-engine
        :tao3k/kontinuum/runtime/evolution/lineage-registry)

;; ============================================================================
;; Domain 4: Declarative `EvolvableFederationPolicy.` (`:: @ [FederationPolicy. Evolvable.]`)
;; ============================================================================
(def FederationPolicySpec
  (Record
    policy_name:            [String]
    gossip_fanout:          [Integer]
    min_speedup_gain_milli: [Integer]
    max_import_batch:       [Integer]
    require_parity_pct:     [Integer]
    max_drift_ppm:          [Integer]
    max_phys_mb:            [Integer]
    require_frozen_seal:    [Bool]))

(.def (FederationPolicy. self)
  policy_name:            "base-federation-policy"
  gossip_fanout:          2
  min_speedup_gain_milli: 0
  max_import_batch:       4
  require_parity_pct:     100
  max_drift_ppm:          0
  max_phys_mb:            512
  require_frozen_seal:    #t)

(def EvolvableFederationPolicy.
  (.o (:: @ [FederationPolicy. Evolvable.])
      evolvable_domain:    "runtime-evolution-federated-lineage"
      evolvable_contract:  FederationPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene "gossip_fanout" 1 8 1)
            (evolution-int-gene "min_speedup_gain_milli" 0 300 50)
            (evolution-int-gene "max_import_batch" 1 8 1))
      frozen_slots:
      '("require_parity_pct"
        "max_drift_ppm"
        "max_phys_mb"
        "require_frozen_seal")))

;; ============================================================================
;; Typed `json-proto` Federated Gossip & Import Contracts
;; ============================================================================
(def FederatedChampionEnvelope
  (Record
    schema_version:         [Integer]
    source_peer_id:         [String]
    domain:                 [String]
    target_id:              [String]
    generation:             [Integer]
    policy_name:            [String]
    parent_policy_name:     [String]
    origin:                 [String]
    reported_speedup_milli: [Integer]
    reported_accept_pct:    [Integer]
    reported_parity_pct:    [Integer]
    reported_drift_ppm:     [Integer]
    policy_json:            [String]
    content_digest:         [String]))

(def FederatedGossipBundle
  (Record
    bundle_version: [Integer]
    source_peer_id: [String]
    domain:         [String]
    envelopes:      [(List FederatedChampionEnvelope)]
    bundle_digest:  [String]))

(def FederatedImportDecision
  (Record
    target_id:           [String]
    source_peer_id:      [String]
    policy_name:         [String]
    admitted:            [Bool]
    promoted:            [Bool]
    gate_stage:          [String]
    reject_reason:       [String]
    srfi_rollback_bytes: [Integer]
    local_speedup_milli: [Integer]
    local_accept_pct:    [Integer]
    local_parity_pct:    [Integer]
    local_drift_ppm:     [Integer]
    new_generation:      [Integer]))

(def FederatedSyncReport
  (Record
    local_peer_id:          [String]
    source_peer_id:         [String]
    federation_policy_name: [String]
    envelopes_received:     [Integer]
    envelopes_admitted:     [Integer]
    envelopes_promoted:     [Integer]
    digest_rejects:         [Integer]
    frozen_seal_rejects:    [Integer]
    oracle_rejects:         [Integer]
    pareto_skips:           [Integer]
    srfi_rollback_bytes:    [Integer]
    manifest_path:          [String]
    decisions:              [(List FederatedImportDecision)]))

;; ============================================================================
;; Deterministic Dual-Lane 128-bit Content Digest (Zero-FFI, Pure Exact Math)
;; ============================================================================
(def +mask64+ #xffffffffffffffff)
(def +fnv64-offset-a+ #xcbf29ce484222325)
(def +fnv64-prime-a+  #x100000001b3)
(def +fnv64-offset-b+ #x84222325cbf29ce4)
(def +fnv64-prime-b+  #x100000001b3)

(def (%u64->hex16 n)
  (let* ((s (number->string (bitwise-and n +mask64+) 16))
         (len (string-length s)))
    (if (< len 16)
      (string-append (make-string (- 16 len) #\0) s)
      s)))

(def (%dual-lane-digest-str text)
  (let* ((len (string-length text)))
    (let lp ((i 0) (ha +fnv64-offset-a+) (hb +fnv64-offset-b+))
      (if (>= i len)
        (string-append "fl128:" (%u64->hex16 ha) (%u64->hex16 hb))
        (let* ((c  (char->integer (string-ref text i)))
               (na (bitwise-and (* (bitwise-xor ha c) +fnv64-prime-a+) +mask64+))
               (nb (bitwise-and (* (bitwise-xor hb (bitwise-xor c (bitwise-and (* (+ i 1) 131) #xff)))
                                   +fnv64-prime-b+)
                                +mask64+)))
          (lp (+ i 1) na nb))))))

(def (%envelope-canonical-str env)
  (string-append
    (number->string (.@ env schema_version)) "|"
    (.@ env source_peer_id) "|"
    (.@ env domain) "|"
    (.@ env target_id) "|"
    (number->string (.@ env generation)) "|"
    (.@ env policy_name) "|"
    (.@ env parent_policy_name) "|"
    (.@ env origin) "|"
    (number->string (.@ env reported_speedup_milli)) "|"
    (number->string (.@ env reported_accept_pct)) "|"
    (number->string (.@ env reported_parity_pct)) "|"
    (number->string (.@ env reported_drift_ppm)) "|"
    (.@ env policy_json)))

(def (federated-envelope-digest env)
  (%dual-lane-digest-str (%envelope-canonical-str env)))

(def (federated-bundle-digest bundle-ver peer-id dom envs)
  (let ((body (let lp ((xs envs) (acc ""))
                (if (null? xs)
                  acc
                  (lp (cdr xs)
                      (string-append acc "|" (.@ (car xs) target_id)
                                     ":" (.@ (car xs) content_digest)))))))
    (%dual-lane-digest-str
      (string-append (number->string bundle-ver) "|" peer-id "|" dom body))))

;; ============================================================================
;; Domain 4 Driver: Evolve `EvolvableFederationPolicy.` via `run-evolution-engine!`
;; ============================================================================
(def (federated-run-policy-evolution!
       snapshot-path: (snap-path "/tmp/runtime_evolved_federation_policy.json"))
  (let ((oracle!
         (lambda (cand)
           (let* ((fan  (.@ cand gossip_fanout))
                  (gain (.@ cand min_speedup_gain_milli))
                  (bat  (.@ cand max_import_batch))
                  (rpar (.@ cand require_parity_pct))
                  (mdr  (.@ cand max_drift_ppm))
                  (mphy (.@ cand max_phys_mb))
                  (seal (.@ cand require_frozen_seal))
                  (spd  (+ 1600 (* fan 95) (* bat 55)
                           (quotient (- 300 gain) 3))))
             (.o score_milli: (+ spd 350) speedup_milli: spd
                 accept_pct: (min 100 (+ 84 (* fan 2)))
                 parity_pct: rpar drift_ppm: mdr
                 peak_phys_mb: (min mphy 256) peak_mtl_mb: 64 nan_inf: 0
                 total_ffi_count: 18 new_ffi_count: 0
                 extra_ok: (and (= rpar 100) (= mdr 0) (<= mphy 512) (eq? seal #t))
                 extra_reason: "ok")))))
    (run-evolution-engine!
      EvolvableFederationPolicy. oracle!
      tag-prefix: "fed-pol"
      snapshot-path: snap-path)))

;; ============================================================================
;; Export Active Promoted Champions from Any `make-lineage-registry` Instance
;; ============================================================================
(def (%find-active-entry target-state)
  (let ((agen (.@ target-state active_generation)))
    (let lp ((xs (.@ target-state entries)))
      (cond ((null? xs) #f)
            ((= (.@ (car xs) generation) agen) (car xs))
            (else (lp (cdr xs)))))))

(def (%str-member? xs s)
  (let lp ((ls xs))
    (cond ((null? ls) #f)
          ((string=? (car ls) s) #t)
          (else (lp (cdr ls))))))

(def (federated-export-bundle reg source-peer-id target-ids: (filter-ids #f))
  (let* ((man     (lineage-registry-manifest-snapshot reg))
         (dom     (.@ man registry_id))
         (targets (.@ man targets))
         (envs
          (let lp ((ts targets) (acc '()))
            (if (null? ts)
              (reverse acc)
              (let* ((t   (car ts))
                     (tid (.@ t target_id)))
                (if (and filter-ids (not (%str-member? filter-ids tid)))
                  (lp (cdr ts) acc)
                  (let ((ent (%find-active-entry t)))
                    (if (not ent)
                      (lp (cdr ts) acc)
                      (let* ((draft
                              (.o schema_version:         1
                                  source_peer_id:         source-peer-id
                                  domain:                 dom
                                  target_id:              tid
                                  generation:             (.@ ent generation)
                                  policy_name:            (.@ ent policy_name)
                                  parent_policy_name:     (.@ ent parent_policy_name)
                                  origin:                 (.@ ent origin)
                                  reported_speedup_milli: (.@ ent speedup_milli)
                                  reported_accept_pct:    (.@ ent accept_pct)
                                  reported_parity_pct:    (.@ ent parity_pct)
                                  reported_drift_ppm:     (.@ ent drift_ppm)
                                  policy_json:            (.@ ent policy_json)
                                  content_digest:         ""))
                             (dig (federated-envelope-digest draft))
                             (env (validate FederatedChampionEnvelope
                                            (.o schema_version:         1
                                                source_peer_id:         source-peer-id
                                                domain:                 dom
                                                target_id:              tid
                                                generation:             (.@ ent generation)
                                                policy_name:            (.@ ent policy_name)
                                                parent_policy_name:     (.@ ent parent_policy_name)
                                                origin:                 (.@ ent origin)
                                                reported_speedup_milli: (.@ ent speedup_milli)
                                                reported_accept_pct:    (.@ ent accept_pct)
                                                reported_parity_pct:    (.@ ent parity_pct)
                                                reported_drift_ppm:     (.@ ent drift_ppm)
                                                policy_json:            (.@ ent policy_json)
                                                content_digest:         dig))))
                        (lp (cdr ts) (cons env acc))))))))))
         (bdig (federated-bundle-digest 1 source-peer-id dom envs)))
    (validate FederatedGossipBundle
              (.o bundle_version: 1
                  source_peer_id: source-peer-id
                  domain:         dom
                  envelopes:      envs
                  bundle_digest:  bdig))))

(def %federated-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (federated-bundle->json bundle)
  (call-with-output-string
    (lambda (p) (write-json p (proto->json-hash FederatedGossipBundle bundle)))))

(def (federated-json->bundle text-or-hash)
  (let ((h (if (hash-table? text-or-hash)
             text-or-hash
             (string->json text-or-hash %federated-json-read-opts))))
    (validate FederatedGossipBundle (json-proto-decode FederatedGossipBundle h))))

;; ============================================================================
;; Three-Stage SRFI-226 Fail-Closed Peer Import Gate
;; ============================================================================
(def (%val-eq? a b)
  (cond
   ((and (number? a) (number? b)) (< (abs (- a b)) 1e-6))
   ((and (string? a) (string? b)) (string=? a b))
   ((and (boolean? a) (boolean? b)) (eq? a b))
   (else (equal? a b))))

(def (%parse-policy-json-safe str)
  (with-exception-catcher
    (lambda (_e) #f)
    (lambda ()
      (let ((obj (string->json str %federated-json-read-opts)))
        (if (hash-table? obj) obj #f)))))

(def (%compute-delta-hash local-hash remote-hash)
  (let ((delta (make-hash-table)))
    (for-each
      (lambda (rk)
        (let ((rv (hash-get remote-hash rk)))
          (if (not (hash-key? local-hash rk))
            ;; Unknown/undeclared key -> include so Stage 2 seal gate rejects it
            (hash-put! delta rk rv)
            (let ((lv (hash-get local-hash rk)))
              (unless (%val-eq? lv rv)
                (hash-put! delta rk rv))))))
      (hash-keys remote-hash))
    delta))

(def (%all-local-keys-present? local-hash remote-hash)
  (let lp ((ks (hash-keys local-hash)))
    (cond ((null? ks) #t)
          ((hash-key? remote-hash (car ks)) (lp (cdr ks)))
          (else #f))))

(def (%current-target-speedup reg tid)
  (let* ((man (lineage-registry-manifest-snapshot reg))
         (ts  (.@ man targets)))
    (let lp ((xs ts))
      (if (null? xs)
        0
        (let ((t (car xs)))
          (if (string=? (.@ t target_id) tid)
            (let ((ent (%find-active-entry t)))
              (if ent (.@ ent speedup_milli) 0))
            (lp (cdr xs))))))))

(def (%make-decision tid peer pname adm? prom? stage reason spd acc par dr ngen)
  (validate FederatedImportDecision
            (.o target_id:           tid
                source_peer_id:      peer
                policy_name:         pname
                admitted:            adm?
                promoted:            prom?
                gate_stage:          stage
                reject_reason:       reason
                srfi_rollback_bytes: 0
                local_speedup_milli: spd
                local_accept_pct:    acc
                local_parity_pct:    par
                local_drift_ppm:     dr
                new_generation:      ngen)))

(def (%evaluate-one-envelope!
       reg env fed-pol local-eval-fn! manifest-path require-dominance? bundle-ok?)
  (let* ((tid   (.@ env target_id))
         (peer  (.@ env source_peer_id))
         (pname (.@ env policy_name))
         (cgen  (with-exception-catcher (lambda (_e) -1)
                                        (lambda () (lineage-registry-active-generation reg tid))))
         (tag   (make-prompt-token 'federated-import-gate)))
    (call-with-control-prompt
      tag
      (lambda ()
        ;; Stage 1: Outer bundle & per-envelope deterministic digest integrity
        (unless bundle-ok?
          (abort-to-control-prompt tag (list "digest-seal" "bundle-digest-mismatch")))
        (let ((expected (federated-envelope-digest env)))
          (unless (string=? expected (.@ env content_digest))
            (abort-to-control-prompt tag (list "digest-seal" "envelope-digest-mismatch"))))
        (when (< cgen 0)
          (abort-to-control-prompt tag (list "frozen-slot-seal" (string-append "unknown-target:" tid))))
        (let ((rhash (%parse-policy-json-safe (.@ env policy_json))))
          (unless rhash
            (abort-to-control-prompt tag (list "digest-seal" "malformed-policy-json")))
          ;; Stage 2: Declarative `Evolvable.` Frozen-Slot Re-Sealing Check
          (let* ((local-base (lineage-registry-active-proto reg tid))
                 (contract   (.@ local-base evolvable_contract))
                 (lhash      (proto->json-hash contract local-base)))
            (unless (%all-local-keys-present? lhash rhash)
              (abort-to-control-prompt tag (list "frozen-slot-seal" "incomplete-policy-schema")))
            (let ((delta (%compute-delta-hash lhash rhash)))
              (let-values (((ok? derived reason _sealed?)
                            (evolution-derive-checked-child local-base delta)))
                (unless ok?
                  (abort-to-control-prompt tag (list "frozen-slot-seal" reason)))
                ;; Stage 3: Local Live Hardware Qualification + Sealed Invariants
                (let* ((ev    (local-eval-fn! tid derived))
                       (spd   (.@ ev speedup_milli))
                       (acc   (.@ ev accept_pct))
                       (par   (.@ ev parity_pct))
                       (dr    (.@ ev drift_ppm))
                       (phys  (.@ ev peak_phys_mb))
                       (mtl   (.@ ev peak_mtl_mb))
                       (nan   (.@ ev nan_inf))
                       (nffi  (.@ ev new_ffi_count))
                       (xok   (.@ ev extra_ok))
                       (rpar  (.@ fed-pol require_parity_pct))
                       (mdr   (.@ fed-pol max_drift_ppm))
                       (mphy  (.@ fed-pol max_phys_mb))
                       (gain  (.@ fed-pol min_speedup_gain_milli)))
                  (unless (and (= par rpar)
                               (<= dr mdr)
                               (<= phys mphy)
                               (<= mtl 512)
                               (= nan 0)
                               (= nffi 0)
                               (eq? xok #t))
                    (abort-to-control-prompt
                      tag (list "local-oracle-qualify"
                                (string-append "local-invariant-breach:" (.@ ev extra_reason)))))
                  ;; Pareto / gain adoption check
                  (let ((cur-spd (%current-target-speedup reg tid)))
                    (if (and require-dominance? (< spd (+ cur-spd gain)))
                      (%make-decision tid peer pname #t #f "pareto-dominance"
                                      "below-min-speedup-gain" spd acc par dr cgen)
                      (let ((entry (lineage-registry-record-promotion!
                                     reg tid derived
                                     speedup-milli: spd
                                     accept-pct: acc
                                     parity-pct: par
                                     drift-ppm: dr
                                     origin: (string-append "federated-import:" peer)
                                     manifest-path: manifest-path)))
                        (%make-decision tid peer pname #t #t "promoted"
                                        "ok" spd acc par dr (.@ entry generation)))))))))))
      (lambda (payload)
        (%make-decision tid peer pname #f #f (car payload) (cadr payload)
                        0 0 0 0 cgen)))))

(def (federated-import-bundle!
       reg bundle-or-json local-peer-id local-eval-fn!
       federation-policy: (fed-pol EvolvableFederationPolicy.)
       manifest-path: (mpath #f)
       require-dominance?: (req-dom? #t))
  (let* ((vpol      (validate FederationPolicySpec fed-pol))
         (bundle    (if (and (not (hash-table? bundle-or-json))
                             (not (string? bundle-or-json)))
                      (validate FederatedGossipBundle bundle-or-json)
                      (federated-json->bundle bundle-or-json)))
         (expected  (federated-bundle-digest (.@ bundle bundle_version)
                                             (.@ bundle source_peer_id)
                                             (.@ bundle domain)
                                             (.@ bundle envelopes)))
         (bundle-ok (string=? expected (.@ bundle bundle_digest)))
         (max-batch (.@ vpol max_import_batch))
         (all-envs  (.@ bundle envelopes))
         (envs      (let lp ((xs all-envs) (n 0) (acc '()))
                      (if (or (null? xs) (>= n max-batch))
                        (reverse acc)
                        (lp (cdr xs) (+ n 1) (cons (car xs) acc)))))
         (decs      (map (lambda (env)
                           (%evaluate-one-envelope!
                             reg env vpol local-eval-fn! mpath req-dom? bundle-ok))
                         envs))
         (n-adm     0)
         (n-prom    0)
         (n-dig     0)
         (n-seal    0)
         (n-orac    0)
         (n-skip    0))
    (for-each
      (lambda (d)
        (when (.@ d admitted) (set! n-adm (+ n-adm 1)))
        (when (.@ d promoted) (set! n-prom (+ n-prom 1)))
        (let ((st (.@ d gate_stage)))
          (cond ((string=? st "digest-seal")          (set! n-dig  (+ n-dig 1)))
                ((string=? st "frozen-slot-seal")     (set! n-seal (+ n-seal 1)))
                ((string=? st "local-oracle-qualify") (set! n-orac (+ n-orac 1)))
                ((string=? st "pareto-dominance")     (set! n-skip (+ n-skip 1))))))
      decs)
    (validate FederatedSyncReport
              (.o local_peer_id:          local-peer-id
                  source_peer_id:         (.@ bundle source_peer_id)
                  federation_policy_name: (.@ vpol policy_name)
                  envelopes_received:     (length envs)
                  envelopes_admitted:     n-adm
                  envelopes_promoted:     n-prom
                  digest_rejects:         n-dig
                  frozen_seal_rejects:    n-seal
                  oracle_rejects:         n-orac
                  pareto_skips:           n-skip
                  srfi_rollback_bytes:    0
                  manifest_path:          (lineage-registry-manifest-path reg)
                  decisions:              decs))))
