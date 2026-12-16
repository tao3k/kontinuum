;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-topology-kv-tiered-eviction-policy
;;;
;;; Constitutional Law 28 — Hardware-Topology-Certified Exact `EMUU-KV` Accounting,
;;; Shannon Causal-Sparsity Conservation Boundary, & Autonomous Multi-Turn Bounded
;;; Host-RAM <-> NVMe `KONTSLB1` Spill-Before-Evict LRU Governance
;;; Pure Policy (`TopologyKvTieredEvictionPolicy.`).
;;;
;;; Formally verified in:
;;;   - `TopologyCertifiedKvAccountingAndTieredHostEvictionSafety.lean`
;;;     (`TC-1a..1d`, `[RED-NEG-TC-1..7]`, `0 sorry`, `0 axiom`)
;;;   - `IcsTopologyCertifiedKvAndTieredHostEvictionSpec.lean`
;;;     (`40/40`, `93/93` Lean, `95` artifacts `0`-byte drift, `9/9` Quint)
;;;
;;; Strictly pure Reasoning layer (`REASONING_IMPORTS_RUNTIME=0`): ZERO Runtime,
;;; ZERO Metal/GPU, ZERO I/O, ZERO raw `box`, pure POO/CLOS-MOP `.defgeneric`/`.defmethod`
;;; + `trace-slot-dependencies`.

(import (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        "epistemic-async-spill-radix-policy.ss")

(export
  +tiered-host-default-max-radix-bytes+
  (struct-out topology-attn-layer-descriptor)
  (struct-out topology-kv-profile)
  (struct-out topology-kv-accounting-certificate)
  (struct-out host-radix-eviction-candidate)
  (struct-out host-radix-eviction-plan)
  TopologyKvTieredEvictionPolicy.
  topology-kv-build-profile
  topology-kv-exact-bytes
  topology-kv-certify-accounting
  tiered-host-plan-lru-eviction
  tiered-host-allow-cold-disk-reload?
  topology-kv-tiered-eviction-slot-dependencies)

(def +tiered-host-default-max-radix-bytes+ 1073741824) ;; 1 GiB per-tenant Host-RAM cap

;; ============================================================================
;; 1. Declarative Value Records (`TC-1a..1d`)
;; ============================================================================

(defstruct topology-attn-layer-descriptor
  ((n-kv-heads  : :fixnum)
   (head-dim    : :fixnum)
   (dtype-bytes : :fixnum)   ;; 2 for FP16, 4 for FP32
   (swa-window  : :fixnum))  ;; 0 for Global attention, > 0 for SWA sliding window
  transparent: #t
  final: #t)

(defstruct topology-kv-profile
  ((layers               : :list)     ;; list of unique `topology-attn-layer-descriptor`
   (n-global-layers      : :fixnum)
   (n-swa-layers         : :fixnum)
   (recur-fixed-bytes    : :integer)  ;; exact fixed recurrent state bytes (e.g., 24 GDN = 48 bufs)
   (global-bpt           : :integer)  ;; exact sum of `2 * h_kv * d * dtype_bytes` across Global layers
   (swa-bpt-sum          : :integer)  ;; exact sum of `2 * h_kv * d * dtype_bytes` across SWA layers
   (swa-fixed-tail-bytes : :integer)  ;; exact saturated SWA tail bytes (`sum kv_bpt * (swa_win + 1)`)
   (max-swa-tail         : :fixnum))  ;; max `(swa_win + 1)` over SWA layers (`0` if none)
  transparent: #t
  final: #t)

(defstruct topology-kv-accounting-certificate
  ((valid?                : :boolean)
   (reason                : :symbol)
   (total-corpus-tokens   : :integer)
   (cone-tokens           : :integer)
   (global-bpt            : :integer)
   (flat-hybrid-kv-bytes  : :integer)
   (virtual-cone-bytes    : :integer)
   (observed-bundle-bytes : :integer)
   (bundle-drift-bytes    : :integer)
   (collapse-ratio        : :flonum)
   (token-ratio           : :flonum)
   (shannon-dense-parity? : :boolean)
   (amdahl-bound-holds?   : :boolean))
  transparent: #t
  final: #t)

(defstruct host-radix-eviction-candidate
  ((tenant-id       : :string)
   (cone-id         : :string)
   (host-bytes      : :integer)
   (last-access-seq : :fixnum)
   (disk-committed? : :boolean))
  transparent: #t
  final: #t)

(defstruct host-radix-eviction-plan
  ((admitted?             : :boolean)
   (needs-spill-flush?    : :boolean)
   (victim-cone-ids       : :list)
   (reclaimed-bytes       : :integer)
   (next-tenant-host-bytes : :integer)
   (reason                : :symbol))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Pure POO Prototype (`TopologyKvTieredEvictionPolicy. @ AsyncSpillRadixPolicy.`)
;; ============================================================================

(.def (TopologyKvTieredEvictionPolicy. @ AsyncSpillRadixPolicy.)
  policy-id:                          'constitutional-law-topology-kv-tiered-host-eviction
  require-zero-bundle-drift?:         #t
  enforce-shannon-dense-bound?:       #t
  enforce-amdahl-collapse-ceiling?:   #t
  enforce-spill-before-evict?:        #t
  enforce-tenant-eviction-isolation?: #t
  enforce-cold-reload-dred-fence?:    #t
  enforce-cold-reload-epoch-fence?:   #t
  max-host-radix-bytes-per-tenant:    +tiered-host-default-max-radix-bytes+)

;; ============================================================================
;; 3. Pure Helpers & CLOS-MOP Generics (`TC-1a..1d`, `[RED-NEG-TC-1..7]`)
;; ============================================================================

(def (%layer-kv-bpt (ly : topology-attn-layer-descriptor)) => :integer
  (* 2
     (topology-attn-layer-descriptor-n-kv-heads ly)
     (topology-attn-layer-descriptor-head-dim ly)
     (topology-attn-layer-descriptor-dtype-bytes ly)))

(def (%layer-checkpoint-bytes (ly : topology-attn-layer-descriptor) (seq-len : :integer)) => :integer
  (let ((bpt (%layer-kv-bpt ly))
        (sw  (topology-attn-layer-descriptor-swa-window ly)))
    (if (fx<= sw 0)
      (* bpt seq-len)
      (* bpt (min seq-len (fx+ sw 1))))))

(def (%sort-candidates-lru (cands : :list)) => :list
  ;; Pure deterministic insertion sort by `(last-access-seq ASC, cone-id ASC)` (`0` randomness).
  (let ((before?
          (lambda (a b)
            (let ((sa (host-radix-eviction-candidate-last-access-seq a))
                  (sb (host-radix-eviction-candidate-last-access-seq b)))
              (or (fx< sa sb)
                  (and (fx= sa sb)
                       (string<? (host-radix-eviction-candidate-cone-id a)
                                 (host-radix-eviction-candidate-cone-id b))))))))
    (let lp ((xs cands) (sorted '()))
      (if (null? xs)
        sorted
        (let ((cur (car xs)))
          (let ins ((ys sorted) (acc '()))
            (cond
              ((null? ys) (lp (cdr xs) (reverse (cons cur acc))))
              ((before? cur (car ys))
               (lp (cdr xs) (append (reverse acc) (cons cur ys))))
              (else (ins (cdr ys) (cons (car ys) acc))))))))))

(def (%any-constituent-defeated? (cids : :list) (defeated : :list)) => :boolean
  (let lp ((r cids))
    (cond
      ((null? r) #f)
      ((member (car r) defeated) #t)
      (else (lp (cdr r))))))

(.defgeneric topology-kv-build-profile (policy layer-descriptors recur-fixed-bytes))
(.defgeneric topology-kv-exact-bytes (policy profile seq-len))
(.defgeneric topology-kv-certify-accounting
  (policy profile total-corpus-tokens cone-tokens observed-bundle-bytes
          claimed-global-bpt-opt claimed-flat-bytes-opt claimed-cone-bytes-opt))
(.defgeneric tiered-host-plan-lru-eviction
  (policy req-tenant req-cone new-entry-bytes max-host-bytes candidates))
(.defgeneric tiered-host-allow-cold-disk-reload?
  (policy req-tenant req-cone cur-epoch defeated-ids
          slab-tenant slab-cone slab-epoch slab-constituents))

(without-observation
  (lambda ()
    ;; `TC-1a`: Derive exact per-layer Global + SWA + Recurrent KV profile (`0` hardcoded heads).
    (.defmethod (topology-kv-build-profile
                  (policy (prototype TopologyKvTieredEvictionPolicy.))
                  layer-descriptors
                  recur-fixed-bytes)
      (let lp ((xs layer-descriptors) (ng 0) (ns 0) (gbpt 0) (sbpt 0) (stail 0) (msw 0))
        (if (null? xs)
          (make-topology-kv-profile
            layer-descriptors ng ns recur-fixed-bytes gbpt sbpt stail msw)
          (let* ((ly  (:- (car xs) topology-attn-layer-descriptor))
                 (bpt (%layer-kv-bpt ly))
                 (sw  (topology-attn-layer-descriptor-swa-window ly)))
            (if (fx<= sw 0)
              (lp (cdr xs) (fx+ ng 1) ns (+ gbpt bpt) sbpt stail msw)
              (let ((tc (fx+ sw 1)))
                (lp (cdr xs) ng (fx+ ns 1) gbpt (+ sbpt bpt)
                    (+ stail (* bpt tc)) (fxmax msw tc))))))))

    ;; `TC-1a`: Exact hardware-topology hybrid `EMUU-KV` + recurrent bytes for any `seq-len`.
    (.defmethod (topology-kv-exact-bytes
                  (policy (prototype TopologyKvTieredEvictionPolicy.))
                  profile
                  seq-len)
      (let lp ((xs (topology-kv-profile-layers profile))
               (acc (topology-kv-profile-recur-fixed-bytes profile)))
        (if (null? xs)
          acc
          (lp (cdr xs) (+ acc (%layer-checkpoint-bytes (car xs) seq-len))))))

    ;; `TC-1a..1b` + `[RED-NEG-TC-1..2]`: Hardware-certified exact KV accounting + Shannon boundary.
    (.defmethod (topology-kv-certify-accounting
                  (policy (prototype TopologyKvTieredEvictionPolicy.))
                  profile
                  total-corpus-tokens
                  cone-tokens
                  observed-bundle-bytes
                  claimed-global-bpt-opt
                  claimed-flat-bytes-opt
                  claimed-cone-bytes-opt)
      (let* ((gbpt   (topology-kv-profile-global-bpt profile))
             (flat-b (topology-kv-exact-bytes policy profile total-corpus-tokens))
             (cone-b (topology-kv-exact-bytes policy profile cone-tokens))
             (drift  (abs (- cone-b observed-bundle-bytes)))
             (col-x  (if (> cone-b 0) (/ (* 1.0 flat-b) (* 1.0 cone-b)) 1.0))
             (tok-x  (if (> cone-tokens 0) (/ (* 1.0 total-corpus-tokens) (* 1.0 cone-tokens)) 1.0))
             (dense? (= cone-tokens total-corpus-tokens))
             (shannon-ok? (if dense? (= cone-b flat-b) #t))
             (amdahl-ok?  (or (< cone-tokens (topology-kv-profile-max-swa-tail profile))
                              (<= (* flat-b cone-tokens) (* total-corpus-tokens cone-b))))
             (bad-cone-gt?  (> cone-tokens total-corpus-tokens))
             (bad-drift?    (and (.@ policy require-zero-bundle-drift?) (not (= drift 0))))
             (bad-gbpt?     (and (integer? claimed-global-bpt-opt) (not (= claimed-global-bpt-opt gbpt))))
             (bad-flat?     (and (integer? claimed-flat-bytes-opt) (not (= claimed-flat-bytes-opt flat-b))))
             (bad-cone-clm? (and (integer? claimed-cone-bytes-opt) (not (= claimed-cone-bytes-opt cone-b))))
             (bad-dense-clm? (and dense?
                                  (.@ policy enforce-shannon-dense-bound?)
                                  (integer? claimed-cone-bytes-opt)
                                  (< claimed-cone-bytes-opt flat-b)))
             (reason
               (cond
                 (bad-cone-gt?   'reject-cone-exceeds-corpus)
                 (bad-dense-clm? 'reject-shannon-dense-lower-bound-violation)
                 (bad-gbpt?      'reject-inflated-or-mismatched-global-bpt)
                 (bad-flat?      'reject-mismatched-flat-hybrid-kv-bytes)
                 (bad-cone-clm?  'reject-mismatched-cone-bytes)
                 (bad-drift?     'reject-observed-metal-bundle-byte-drift)
                 ((not shannon-ok?) 'reject-shannon-dense-parity-failed)
                 ((and (.@ policy enforce-amdahl-collapse-ceiling?) (not amdahl-ok?))
                  'reject-amdahl-hybrid-collapse-ceiling-violated)
                 (else 'certified-exact-hardware-topology-kv))))
        (make-topology-kv-accounting-certificate
          (eq? reason 'certified-exact-hardware-topology-kv)
          reason total-corpus-tokens cone-tokens gbpt
          flat-b cone-b observed-bundle-bytes drift
          col-x tok-x shannon-ok? amdahl-ok?)))

    ;; `TC-1c..1d` + `[RED-NEG-TC-3..5]`: Autonomous Spill-Before-Evict per-tenant Host-RAM LRU.
    (.defmethod (tiered-host-plan-lru-eviction
                  (policy (prototype TopologyKvTieredEvictionPolicy.))
                  req-tenant
                  req-cone
                  new-entry-bytes
                  max-host-bytes
                  candidates)
      (let* ((enforce-iso?   (.@ policy enforce-tenant-eviction-isolation?))
             (enforce-spill? (.@ policy enforce-spill-before-evict?))
             ;; Strictly isolate to `req-tenant`'s OWN Host-RAM entries (`[RED-NEG-TC-5]`)!
             (own-cands
               (let lp ((xs candidates) (acc '()))
                 (if (null? xs)
                   (reverse acc)
                   (let ((c (:- (car xs) host-radix-eviction-candidate)))
                     (if (or (not enforce-iso?)
                             (string=? (host-radix-eviction-candidate-tenant-id c) req-tenant))
                       (lp (cdr xs) (cons c acc))
                       (lp (cdr xs) acc))))))
             ;; Exclude overwriting `req-cone` itself from retained bytes.
             (other-own
               (let lp ((xs own-cands) (acc '()))
                 (if (null? xs)
                   (reverse acc)
                   (if (string=? (host-radix-eviction-candidate-cone-id (car xs)) req-cone)
                     (lp (cdr xs) acc)
                     (lp (cdr xs) (cons (car xs) acc))))))
             (cur-other-bytes
               (let lp ((xs other-own) (tot 0))
                 (if (null? xs)
                   tot
                   (lp (cdr xs) (+ tot (host-radix-eviction-candidate-host-bytes (car xs))))))))
        (cond
          ((> new-entry-bytes max-host-bytes)
           (make-host-radix-eviction-plan
             #f #f '() 0 cur-other-bytes 'reject-single-entry-exceeds-host-radix-cap))
          ((<= (+ cur-other-bytes new-entry-bytes) max-host-bytes)
           (make-host-radix-eviction-plan
             #t #f '() 0 (+ cur-other-bytes new-entry-bytes) 'admit-within-host-radix-headroom))
          (else
           (let* ((ordered (%sort-candidates-lru other-own))
                  (need    (- (+ cur-other-bytes new-entry-bytes) max-host-bytes)))
             (let lp ((xs ordered) (vics '()) (recl 0) (saw-uncommitted? #f))
               (cond
                 ((>= recl need)
                  (make-host-radix-eviction-plan
                    #t #f (reverse vics) recl
                    (+ (- cur-other-bytes recl) new-entry-bytes)
                    'admit-after-spill-backed-lru-eviction))
                 ((null? xs)
                  (if saw-uncommitted?
                    ;; Spill-Before-Evict barrier (`TC-1c`, `[RED-NEG-TC-3]`): caller MUST flush
                    ;; in-flight async spills to NVMe before evicting uncommitted LRU victims!
                    (make-host-radix-eviction-plan
                      #f #t '() 0 cur-other-bytes 'requires-spill-flush-before-lru-evict)
                    (make-host-radix-eviction-plan
                      #f #f '() 0 cur-other-bytes 'reject-host-radix-cap-insufficient)))
                 (else
                  (let ((c (:- (car xs) host-radix-eviction-candidate)))
                    (if (and enforce-spill? (not (host-radix-eviction-candidate-disk-committed? c)))
                      (lp (cdr xs) vics recl #t)
                      (lp (cdr xs)
                          (cons (host-radix-eviction-candidate-cone-id c) vics)
                          (+ recl (host-radix-eviction-candidate-host-bytes c))
                          saw-uncommitted?)))))))))))

    ;; `TC-1d` + `[RED-NEG-TC-6..7]`: Fail-closed NVMe `KONTSLB1` cold-reload fence.
    (.defmethod (tiered-host-allow-cold-disk-reload?
                  (policy (prototype TopologyKvTieredEvictionPolicy.))
                  req-tenant
                  req-cone
                  cur-epoch
                  defeated-ids
                  slab-tenant
                  slab-cone
                  slab-epoch
                  slab-constituents)
      (and (string=? slab-tenant req-tenant)
           (string=? slab-cone req-cone)
           (or (not (.@ policy enforce-cold-reload-epoch-fence?))
               (fx= slab-epoch cur-epoch))
           (or (not (.@ policy enforce-cold-reload-dred-fence?))
               (not (%any-constituent-defeated? slab-constituents defeated-ids)))))))

(def (topology-kv-tiered-eviction-slot-dependencies
       (policy : :t := TopologyKvTieredEvictionPolicy.)) => :list
  (let-values (((_res deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ policy policy-id)
                          (.@ policy require-zero-bundle-drift?)
                          (.@ policy enforce-shannon-dense-bound?)
                          (.@ policy enforce-amdahl-collapse-ceiling?)
                          (.@ policy enforce-spill-before-evict?)
                          (.@ policy enforce-tenant-eviction-isolation?)
                          (.@ policy enforce-cold-reload-dred-fence?)
                          (.@ policy enforce-cold-reload-epoch-fence?)
                          (.@ policy max-host-radix-bytes-per-tenant))))))
    deps))
