;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy
;;;
;;; Constitutional Law 22 — Pure POO / CLOS-MOP Policy Plane for:
;;;   1. Monotonic Prefix-Floor `Super32` Envelope Conservation (`PF-1a..1c`):
;;;      - `PrefixFloorEnvelopePolicy.` computes the exact minimal envelope sync
;;;        action across speculative `BPAT` tree compactions (`spine_pos0 > 0`)
;;;        and beyond-SWA cursor rewinds (`np > 0`), guaranteeing `full_env_delta = 0`
;;;        forever while failing closed on `np = 0`, `oopp_compacted?`, or
;;;        full slab mount at `dst_pos = 0`.
;;;   2. 3-Tier Content-Addressed Physical `EMUU-KV` Slab Hierarchy (`T3-2a..2d`):
;;;      - `ThreeTierDiskSlabPolicy.` extends `TieredUmaSlabSwitchPolicy.` via
;;;        native POO/CLOS-MOP (`trace-slot-dependencies`), orchestrating
;;;        `Tier 0 Active GPU <-> Tier 1 UMA-Bounded LRU <-> Tier 2 Disposable
;;;        KONTSLB1 Disk` with spill-before-free LRU eviction, `cut_reprefill = 0`
;;;        eviction reload & cold-boot warm reload, zero-trust 7-axis cryptographic
;;;        fencing (`0` foreign/tampered/defeated mounts), and complete GDN recurrent
;;;        state checking (`T3-2d`).
;;;
;;; Strictly pure Reasoning layer: ZERO `runtime/*` imports, ZERO C/FFI,
;;; ZERO raw I/O, ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        "epistemic-scale-free-closure-policy.ss"
        "epistemic-dyadic-tiered-uma-policy.ss")

(export
  +prefix-floor-super32-block-tokens+
  (struct-out prefix-floor-env-plan)
  (struct-out tier-disk-slab-fence)
  (struct-out tier-disk-live-query)
  (struct-out three-tier-slab-switch-plan)
  prefix-floor-safe-tokens
  prefix-floor-safe-blocks
  prefix-floor-next-rewind-floor
  prefix-floor-plan-env-sync
  tier-disk-fence-admissible?
  tier-disk-reject-reason
  three-tier-plan-slab-switch
  three-tier-policy-slot-dependencies
  three-tier-evaluate-slab-switch
  three-tier-evaluate-slab-switch$clos-generic
  PrefixFloorEnvelopePolicy.
  ThreeTierDiskSlabPolicy.)

(def +prefix-floor-super32-block-tokens+ 32)

;; ============================================================================
;; 1. Monotonic Prefix-Floor `Super32` Envelope Conservation (`PF-1a..1c`)
;; ============================================================================

(defstruct prefix-floor-env-plan
  ((action        : :symbol)   ;; 'noop | 'zero-dispatch-refresh | 'incr-range | 'full-rebuild
   (start-blk     : :fixnum)
   (end-blk       : :fixnum)
   (safe-blks     : :fixnum)
   (hist-blks     : :fixnum)
   (clamped-n-kv  : :fixnum)
   (full-rebuild? : :boolean))
  transparent: #t
  final: #t)

(def (prefix-floor-safe-tokens
       (indexed-n-kv : :fixnum)
       (valid-prefix-floor : :fixnum)
       (pos0 : :fixnum)) => :fixnum
  (fxmax 0 (fxmin (fxmin indexed-n-kv valid-prefix-floor) pos0)))

(def (prefix-floor-safe-blocks
       (indexed-n-kv : :fixnum)
       (valid-prefix-floor : :fixnum)
       (pos0 : :fixnum)) => :fixnum
  (fxarithmetic-shift-right
    (prefix-floor-safe-tokens indexed-n-kv valid-prefix-floor pos0)
    5))

;; Theorem `PF-1b` / `PF-1c`: exact post-touch monotonic floor transition.
(def (prefix-floor-next-rewind-floor
       (cur-floor : :fixnum)
       (touch-pos : :fixnum)
       (oopp-compacted? : :boolean)) => :fixnum
  (if (or oopp-compacted? (fx<= touch-pos 0))
    0
    (fxmin (fxmax 0 cur-floor) touch-pos)))

;; Exact runtime twin of `PrefixFloorEnvelopeAndDiskTierSlabSafety.lean`
;; `planPrefixFloorEnvSync` (`Theorems PF-1a..1c` & `[RED-NEG-PF-1..3]`).
(def (prefix-floor-plan-env-sync
       (indexed-n-kv       : :fixnum)
       (valid-prefix-floor : :fixnum)
       (pos0               : :fixnum)
       (cur-prefix-ep      : :fixnum)
       (env-prefix-ep      : :fixnum)
       (cur-write-ep       : :fixnum)
       (env-write-ep       : :fixnum)
       (cur-comp-ep        : :fixnum)
       (env-comp-ep        : :fixnum)) => prefix-floor-env-plan
  (let* ((hist-blks (if (fx> pos0 0) (fxarithmetic-shift-right pos0 5) 0))
         (safe-blks (prefix-floor-safe-blocks indexed-n-kv valid-prefix-floor pos0))
         (safe-end  (fxarithmetic-shift-left safe-blks 5))
         (hist-end  (fxarithmetic-shift-left hist-blks 5)))
    (cond
      ((fx<= hist-blks 0)
       (make-prefix-floor-env-plan 'noop 0 0 0 0 0 #f))
      ((or (fx<= safe-blks 0)
           (not (fx= env-prefix-ep cur-prefix-ep)))
       (make-prefix-floor-env-plan 'full-rebuild 0 hist-blks 0 hist-blks hist-end #t))
      ((fx< safe-blks hist-blks)
       (make-prefix-floor-env-plan 'incr-range safe-blks hist-blks safe-blks hist-blks hist-end #f))
      ((or (fx> indexed-n-kv safe-end)
           (not (fx= env-write-ep cur-write-ep))
           (not (fx= env-comp-ep cur-comp-ep)))
       (make-prefix-floor-env-plan 'zero-dispatch-refresh safe-blks safe-blks safe-blks hist-blks safe-end #f))
      (else
       (make-prefix-floor-env-plan 'noop safe-blks safe-blks safe-blks hist-blks safe-end #f)))))

(.def PrefixFloorEnvelopePolicy.
  feature-name:          'constitutional-law-prefix-floor-envelope-conservation
  super32-block-tokens:  +prefix-floor-super32-block-tokens+
  zero-full-rebuild-on-bpat-compact?: #t
  fail-closed-on-slab-mount-zero?:    #t
  .safe-tokens:          prefix-floor-safe-tokens
  .safe-blocks:          prefix-floor-safe-blocks
  .next-rewind-floor:    prefix-floor-next-rewind-floor
  .plan-env-sync:        prefix-floor-plan-env-sync)

;; ============================================================================
;; 2. 3-Tier Content-Addressed Physical `EMUU-KV` Slab Policy (`T3-2a..2d`)
;; ============================================================================

(defstruct tier-disk-slab-fence
  ((model-digest    : :string)
   (arch-fp         : :fixnum)
   (kv-dtype        : :string)
   (tenant-id       : :string)
   (graph-epoch     : :fixnum)
   (entity-id       : :string)
   (tokens-sha256   : :string)
   (sha256-valid?   : :boolean)
   (entity-defeated? : :boolean)
   (n-recur-bufs    : :fixnum))
  transparent: #t
  final: #t)

(defstruct tier-disk-live-query
  ((model-digest      : :string)
   (arch-fp           : :fixnum)
   (kv-dtype          : :string)
   (tenant-id         : :string)
   (graph-epoch       : :fixnum)
   (entity-id         : :string)
   (tokens-sha256     : :string)
   (has-gdn?          : :boolean)
   (expected-recur-bufs : :fixnum))
  transparent: #t
  final: #t)

;; Theorem `T3-2c` / `T3-2d` & `[RED-NEG-PF-5..7]`: explicit diagnostic reason
;; (`'admitted` iff ALL 7 cryptographic axes + SHA-256 + anti-zombie + GDN recur pass).
(def (tier-disk-reject-reason
       (fence : tier-disk-slab-fence)
       (query : tier-disk-live-query)) => :symbol
  (using ((f fence :- tier-disk-slab-fence)
          (q query :- tier-disk-live-query))
    (cond
      ((not f.sha256-valid?) 'sha256-payload-corrupted)
      (f.entity-defeated? 'defeated-entity-zombie-rejected)
      ((not (string=? f.model-digest q.model-digest)) 'foreign-model-digest-rejected)
      ((not (fx= f.arch-fp q.arch-fp)) 'topology-fingerprint-mismatch)
      ((not (string=? f.kv-dtype q.kv-dtype)) 'kv-dtype-mismatch)
      ((not (string=? f.tenant-id q.tenant-id)) 'foreign-tenant-rejected)
      ((not (fx= f.graph-epoch q.graph-epoch)) 'stale-graph-epoch-rejected)
      ((not (string=? f.entity-id q.entity-id)) 'entity-id-mismatch)
      ((not (string=? f.tokens-sha256 q.tokens-sha256)) 'anchor-tokens-digest-mismatch)
      ((and q.has-gdn?
            (or (fx<= q.expected-recur-bufs 0)
                (not (fx= f.n-recur-bufs q.expected-recur-bufs))))
       'gdn-incomplete-recurrent-state-rejected)
      (else 'admitted))))

(def (tier-disk-fence-admissible?
       (fence : tier-disk-slab-fence)
       (query : tier-disk-live-query)) => :boolean
  (eq? (tier-disk-reject-reason fence query) 'admitted))

(defstruct three-tier-slab-switch-plan
  ((admitted?                  : :boolean)
   (mode                       : :symbol)   ;; 'tier1-uma-hit | 'tier2-disk-warm-reload | 'tier2-rejected-fallback-ssot
   (reason                     : :symbol)
   (expected-cut-reprefill     : :fixnum)
   (invalidates-prefix-floor?  : :boolean)
   (spill-victims-to-disk?     : :boolean)
   (eviction-plan-opt          : :t)        ;; `#f` or `uma-slab-lru-eviction-plan`
   (effective-cert-floor-rank  : :fixnum)
   (semantic-truth-loss-bytes  : :fixnum)
   (observed-slots             : :list))
  transparent: #t
  final: #t)

;; Exact runtime twin of `routeThreeTierSlab` + `spillVictimAndFreeUma` (`T3-2a..2d`):
;;   1. Tier-1 UMA hit -> `cut_reprefill = 0`, `invalidates-prefix-floor? = #t` (dst=0 mount).
;;   2. Tier-1 miss + valid Tier-2 `KONTSLB1` fence -> bounded spill-before-free LRU eviction +
;;      Tier-2 disk warm reload (`cut_reprefill = 0`, `invalidates-prefix-floor? = #t`).
;;   3. Tier-1 miss + absent/rejected Tier-2 fence -> fail-closed fallback to semantic `KONTGAR1`
;;      Org SSOT dyadic prefill (`0` semantic truth loss) + spill-before-free LRU eviction!
(def (three-tier-plan-slab-switch
       (focal-entity-id  : :string)
       (tier1-hit?       : :boolean)
       fence-opt
       (query            : tier-disk-live-query)
       (cut-tokens       : :fixnum)
       (slab-bytes       : :fixnum)
       (active-uma-bytes : :fixnum)
       (max-uma-bytes    : :fixnum)
       (lru-entries      : :list)
       (n-global-layers  : :fixnum)
       (has-gdn?         : :boolean)
       (requested-cert-rank : :fixnum)) => three-tier-slab-switch-plan
  (let* ((floor-r  (model-global-union-bound-floor-rank n-global-layers))
         (eff-cert (fxmax requested-cert-rank floor-r))
         (t2-ok?   (and (tier-disk-slab-fence? fence-opt)
                        (tier-disk-fence-admissible? (:- fence-opt tier-disk-slab-fence) query)))
         (obs-o    (.o tier1-hit-v?: tier1-hit?
                       tier2-ok-v?:  t2-ok?
                       has-gdn-v?:   has-gdn?
                       eff-cert-v:   eff-cert)))
    (let-values (((selected-mode obs)
                  (trace-slot-dependencies
                    (lambda ()
                      (let ((_g (.@ obs-o has-gdn-v?))
                            (_c (.@ obs-o eff-cert-v)))
                        (cond
                          ((.@ obs-o tier1-hit-v?) 'tier1-uma-hit)
                          ((.@ obs-o tier2-ok-v?)  'tier2-disk-warm-reload)
                          (else 'tier2-rejected-fallback-ssot)))))))
      (cond
        ((eq? selected-mode 'tier1-uma-hit)
         (make-three-tier-slab-switch-plan
           #t 'tier1-uma-hit 'tier1-uma-lru-slab-hit
           0 #t #f #f eff-cert 0 obs))
        (else
         (let ((evpl (tiered-uma-compute-lru-eviction
                       focal-entity-id slab-bytes lru-entries active-uma-bytes max-uma-bytes)))
           (if (not (uma-slab-lru-eviction-plan-admitted? evpl))
             (make-three-tier-slab-switch-plan
               #f 'tier2-rejected-fallback-ssot 'uma-cap-smaller-than-single-slab
               cut-tokens #t #f evpl eff-cert 0 obs)
             (if (eq? selected-mode 'tier2-disk-warm-reload)
               (make-three-tier-slab-switch-plan
                 #t 'tier2-disk-warm-reload 'tier2-kontslb1-verified-warm-reload
                 0 #t #t evpl eff-cert 0 obs)
               (let ((rej-r (if (tier-disk-slab-fence? fence-opt)
                              (tier-disk-reject-reason (:- fence-opt tier-disk-slab-fence) query)
                              'tier2-disk-slab-miss)))
                 (make-three-tier-slab-switch-plan
                   #t 'tier2-rejected-fallback-ssot rej-r
                   cut-tokens #t #t evpl eff-cert 0 obs))))))))))

(.def (ThreeTierDiskSlabPolicy. @ [TieredUmaSlabSwitchPolicy.])
  feature-name:                   'constitutional-law-three-tier-kontslb1-emmu-kv-policy
  persistent-tier-magic:          "KONTSLB1"
  spill-before-free-lru?:         #t
  zero-trust-seven-axis-fence?:   #t
  gdn-requires-full-recur-state?: #t
  .prefix-floor-policy:           PrefixFloorEnvelopePolicy.
  .tier-disk-fence-admissible?:   tier-disk-fence-admissible?
  .tier-disk-reject-reason:       tier-disk-reject-reason
  .plan-three-tier-switch:        three-tier-plan-slab-switch)

(.defgeneric three-tier-evaluate-slab-switch
  (policy focal-id tier1-hit? fence-opt query cut-tokens slab-bytes
          active-uma-bytes max-uma-bytes lru-entries n-global-layers has-gdn? req-cert-rank))

(without-observation
  (lambda ()
    (.defmethod (three-tier-evaluate-slab-switch
                  (policy (prototype ThreeTierDiskSlabPolicy.))
                  focal-id tier1-hit? fence-opt query cut-tokens slab-bytes
                  active-uma-bytes max-uma-bytes lru-entries n-global-layers has-gdn? req-cert-rank)
      (three-tier-plan-slab-switch
        focal-id tier1-hit? fence-opt query cut-tokens slab-bytes
        active-uma-bytes max-uma-bytes lru-entries n-global-layers has-gdn? req-cert-rank))))

(def (three-tier-policy-slot-dependencies)
  (let-values (((_res obs)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ ThreeTierDiskSlabPolicy. persistent-tier-magic)
                          (.@ ThreeTierDiskSlabPolicy. spill-before-free-lru?)
                          (.@ ThreeTierDiskSlabPolicy. zero-trust-seven-axis-fence?)
                          (.@ ThreeTierDiskSlabPolicy. default-uma-slab-budget-bytes))))))
    obs))
