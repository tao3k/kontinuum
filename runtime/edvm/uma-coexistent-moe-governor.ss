;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; OS-Coexistent Ultra-Low-Memory Elastic Precision MoE Governor (`OCM-1..4`).
;;;
;;; Solves consumer UMA desktop/browser coexistence jank (e.g., 35B+ MoE on
;;; MacBook alongside active Browser/WindowServer tabs) while elevating four
;;; orthogonal dimensions beyond static Top-K and binary SSD-offload caches:
;;;   1. `OCM-1` (Proactive Foreground Headroom Floor & Early Yield): Reads live
;;;      `HostOsProbePortCap.` (`host-os-detailed-memory-telemetry`) and yields
;;;      proactively at `'coexist-trim` as soon as `avail-burn-mib-per-s > 0`,
;;;      `decompress-pages-per-s >= warn`, or `compressor-mib >= warn` — BEFORE
;;;      `swapout-pages-per-s > 0` or `kernel-pressure >= 2` can stall Chrome/Safari!
;;;   2. `OCM-2` (Four-Tier Shannon Elastic Precision Lattice): Demotes non-core
;;;      resident experts IN-PLACE (`'hot-resident -> 'q2-eora -> 'q2-warm`,
;;;      reclaiming up to 44.4% resident bytes with ZERO SSD reload stall) before
;;;      evicting to `'cold-unloaded`, with strict Base-Core, inflight-pin, and
;;;      `0-ULP` lossless/grammar fail-closed protection.
;;;   3. `OCM-3` (Page-Cache-Neutral Bounded Direct Streaming `F_NOCACHE`): Tracks
;;;      cold expert reads through a constant-bound direct I/O staging ring
;;;      (`active-ring-bytes <= ring-cap-bytes`, `file-backed-delta == 0`) so
;;;      streaming 35B..1.6T weights never pollutes OS page cache or evicts
;;;      foreground anonymous pages.
;;;   4. `OCM-4` (Semantic-Priority Elastic Contraction): Contracts in strict
;;;      semantic order (inactive-intent zombies -> background warm in-place
;;;      demotion -> stale Q2 unload -> critical active-clause floor), bound to
;;;      `OsCoexistentElasticMoeSoundness.lean` and CBMC `os-coexistent-elastic-moe-c11`.
;;;
;;; Pure Gerbil Scheme + POO/MOP over `Std.Contracts`: zero C/FFI, strongly typed,
;;; pure Shannon source-channel framing, strict downward layering (`RUNTIME_IMPORTS_SERVER=0`).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-memory-telemetry?
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-compressor-mib
                 host-memory-telemetry-swapout-pages-per-s
                 host-memory-telemetry-decompress-pages-per-s
                 host-memory-telemetry-avail-burn-mib-per-s
                 host-memory-telemetry-kernel-pressure-level)
        :tao3k/kontinuum/std/telemetry/objects
        "intent-moe-residency.ss")

(export
  OsCoexistentElasticMoeProto.
  (struct-out uma-coexist-governor)
  default-uma-coexist-telemetry-sink
  uma-coexistent-moe-metrics
  reset-uma-coexistent-moe-metrics!
  uma-coexist-precision-lattice-valid?
  uma-coexist-admit-lossy-precision?
  uma-coexist-regime-rank
  uma-coexist-classify-regime
  uma-coexist-foreground-floor-mib
  uma-coexist-target-budget-mib
  uma-coexist-contraction-priority
  uma-coexist-bank-resident-bytes
  uma-coexist-bank-tier-counts
  create-uma-coexistent-moe-governor
  uma-coexist-attach-bank!
  uma-coexist-stream-cold-direct!
  uma-coexist-sync-telemetry!
  uma-coexist-governor-stats)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Open POO Contract Inheriting `IntentMoeResidencyProto.` & Shannon Law ────

(.def (OsCoexistentElasticMoeProto. self
       [IntentMoeResidencyProto. ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:              'edvm-os-coexistent-elastic-moe-governor
  implementation-name:       'shannon-four-tier-uma-coexistent-elastic-moe
  zero-ulp-exact?:           #t
  direct-io-bypass-cache?:   #t
  default-fg-reserve-mib:    4096
  mobile-fg-reserve-mib:     2048
  default-cushion-mib:       1024
  decompress-warn-ps:        200
  decompress-crit-ps:        1000
  compressor-warn-mib:       3072
  direct-io-ring-cap-bytes:  33554432   ;; 32 MiB bounded F_NOCACHE direct ring
  nominal-lookahead-horizon: 3)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype OsCoexistentElasticMoeProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (eq? (.@ m direct-io-bypass-cache?) #t)
           (fx> (:- (.@ m default-fg-reserve-mib) :fixnum) 0)
           (fx> (:- (.@ m direct-io-ring-cap-bytes) :fixnum) 0)
           (fx< (:- (.@ m decompress-warn-ps) :fixnum)
                (:- (.@ m decompress-crit-ps) :fixnum))))

    (.defmethod (engine-capabilities (m (prototype OsCoexistentElasticMoeProto.)))
      (qualifier (policy-append))
      '(proactive-foreground-headroom-conservation
        zero-swapout-early-yield-governor
        four-tier-shannon-elastic-precision-demotion
        page-cache-neutral-direct-io-ring))))

(force-object OsCoexistentElasticMoeProto.)

;; ── Lock-Free 128B `still` Telemetry Sink ────────────────────────────────────

(def +ocm-tel-slots+
  '((sync-calls          . 0)
    (proactive-yields    . 1)
    (pressure-contracts  . 2)
    (critical-survivals  . 3)
    (inplace-demotions   . 4)
    (pressure-unloads    . 5)
    (deferred-demotions  . 6)
    (direct-streams      . 7)
    (bytes-reclaimed-kib . 8)))

(def default-uma-coexist-telemetry-sink
  (make-still-telemetry-sink
    10
    '(ocm-sync-calls ocm-proactive-yields ocm-pressure-contracts ocm-critical-survivals
      ocm-inplace-demotions ocm-pressure-unloads ocm-deferred-demotions
      ocm-direct-streams ocm-bytes-reclaimed-kib ocm-reserved)))

(def (%ocm-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (fx> delta 0)
    (telemetry-sink-record-slot! default-uma-coexist-telemetry-sink slot delta))
  (void))

(def (%ocm-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-uma-coexist-telemetry-sink slot)))
    s))

(def (uma-coexistent-moe-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%ocm-tel-ref (cdr kv)))) +ocm-tel-slots+))

(def (reset-uma-coexistent-moe-metrics!) => :void
  (telemetry-sink-reset! default-uma-coexist-telemetry-sink)
  (void))

;; ── Formally Verified Guards (`OCM-1..4`, Bit-Exact with Lean 4) ─────────────

(def (uma-coexist-precision-lattice-valid? (q4-bytes : :fixnum)
                                           (q2-bytes : :fixnum)
                                           (eora-bytes : :fixnum)) => :boolean
  (and (fx> q2-bytes 0)
       (fx> eora-bytes 0)
       (fx< (fx+ q2-bytes eora-bytes) q4-bytes)))

(def (uma-coexist-admit-lossy-precision? (exact-lossless? : :boolean)
                                         (grammar-constrained? : :boolean)
                                         (tier : :symbol)) => :boolean
  (if (or (eq? tier 'q2-eora) (eq? tier 'q2-warm))
    (and (not exact-lossless?) (not grammar-constrained?))
    #t))

(def (uma-coexist-regime-rank (regime : :symbol)) => :fixnum
  (cond
    ((eq? regime 'nominal)           0)
    ((eq? regime 'coexist-trim)      1)
    ((eq? regime 'pressure-contract) 2)
    (else                            3)))

(def (uma-coexist-foreground-floor-mib (total-ram-mib : :fixnum)
                                       proto: (proto OsCoexistentElasticMoeProto.)) => :fixnum
  (let ((desktop-fl (:- (.@ proto default-fg-reserve-mib) :fixnum))
        (mobile-fl  (:- (.@ proto mobile-fg-reserve-mib) :fixnum)))
    (cond
      ((fx<= total-ram-mib 0)     desktop-fl)
      ((fx< total-ram-mib 16384)  (fxmin mobile-fl (fxmax 1024 (fxquotient total-ram-mib 4))))
      (else (fxmax desktop-fl (fxquotient total-ram-mib 5))))))

(def (uma-coexist-classify-regime (avail-mib : :fixnum)
                                  (compressor-mib : :fixnum)
                                  (swapout-ps : :fixnum)
                                  (decompress-ps : :fixnum)
                                  (avail-burn-mib-ps : :fixnum)
                                  (kernel-pressure : :fixnum)
                                  (fg-reserve-mib : :fixnum)
                                  cushion-mib: (cushion-mib 1024)
                                  decompress-warn-ps: (dwarn 200)
                                  decompress-crit-ps: (dcrit 1000)
                                  compressor-warn-mib: (cwarn 3072)) => :symbol
  (cond
    ((or (fx>= kernel-pressure 2)
         (fx> swapout-ps 0)
         (fx<= (fx* avail-mib 2) fg-reserve-mib))
     'critical-survival)
    ((or (fx= kernel-pressure 1)
         (fx< avail-mib fg-reserve-mib)
         (fx>= decompress-ps dcrit))
     'pressure-contract)
    ((or (fx> avail-burn-mib-ps 0)
         (fx>= decompress-ps dwarn)
         (fx>= compressor-mib cwarn)
         (fx< avail-mib (fx+ fg-reserve-mib cushion-mib)))
     'coexist-trim)
    (else
     'nominal)))

(def (uma-coexist-target-budget-mib (base-core-mib : :fixnum)
                                    (cur-moe-mib : :fixnum)
                                    (max-moe-mib : :fixnum)
                                    (fg-reserve-mib : :fixnum)
                                    (avail-mib : :fixnum)
                                    (regime : :symbol)) => :fixnum
  (let* ((total-pool (fx+ (fxmax 0 avail-mib) (fxmax 0 cur-moe-mib)))
         (fg-safe    (if (fx>= total-pool fg-reserve-mib) (fx- total-pool fg-reserve-mib) 0))
         (clamped    (fxmax base-core-mib (fxmin max-moe-mib fg-safe))))
    (cond
      ((eq? regime 'nominal)           clamped)
      ((eq? regime 'coexist-trim)      (fxmax base-core-mib (fxmin clamped (fxquotient (fx* clamped 3) 4))))
      ((eq? regime 'pressure-contract) (fxmax base-core-mib (fxmin clamped (fxquotient clamped 2))))
      (else                            base-core-mib))))

(def (uma-coexist-contraction-priority (base-core-cap : :fixnum)
                                       (active-intent : :fixnum)
                                       (active-clause : :fixnum)
                                       (slot : intent-moe-slot)) => :fixnum
  (using (s slot :- intent-moe-slot)
    (cond
      ((or (fx< s.eid base-core-cap)
           (eq? s.tier 'base-core)
           (fx> s.inflight-pins 0))
       3)
      ((not (fx= s.owner-intent active-intent))
       0)
      ((and (fx> active-clause 0) (fx= s.owner-clause active-clause))
       2)
      (else
       1))))

;; ── Bank Footprint & Tier Accounting ─────────────────────────────────────────

(def (uma-coexist-bank-resident-bytes (bank : intent-moe-bank)) => :integer
  (using (b bank :- intent-moe-bank)
    (let llp ((l 0) (total 0))
      (if (fx>= l b.n-layers)
        total
        (let ((svec (vector-ref b.layers l)))
          (let elp ((e 0) (acc total))
            (if (fx>= e b.n-experts)
              (llp (fx+ l 1) acc)
              (let ((s (vector-ref svec e)))
                (elp (fx+ e 1) (+ acc (intent-moe-tier-bytes bank (intent-moe-slot-tier s))))))))))))

(def (uma-coexist-bank-tier-counts (bank : intent-moe-bank)) => :list
  (using (b bank :- intent-moe-bank)
    (let ((n-core 0) (n-q4 0) (n-q2e 0) (n-q2w 0) (n-cold 0))
      (let llp ((l 0))
        (when (fx< l b.n-layers)
          (let ((svec (vector-ref b.layers l)))
            (let elp ((e 0))
              (when (fx< e b.n-experts)
                (let ((t (intent-moe-slot-tier (vector-ref svec e))))
                  (cond
                    ((eq? t 'base-core)    (set! n-core (fx+ n-core 1)))
                    ((eq? t 'hot-resident) (set! n-q4   (fx+ n-q4 1)))
                    ((eq? t 'q2-eora)      (set! n-q2e  (fx+ n-q2e 1)))
                    ((eq? t 'q2-warm)      (set! n-q2w  (fx+ n-q2w 1)))
                    (else                  (set! n-cold (fx+ n-cold 1)))))
                (elp (fx+ e 1)))))
          (llp (fx+ l 1))))
      (list (cons 'base-core n-core)
            (cons 'hot-resident n-q4)
            (cons 'q2-eora n-q2e)
            (cons 'q2-warm n-q2w)
            (cons 'cold-unloaded n-cold)))))

;; ── Stateful OS-Coexistent Elastic Precision Governor ────────────────────────

(defstruct uma-coexist-governor
  ((proto                 : :t)
   (fg-reserve-override   : :fixnum)   ;; 0 = auto from total-ram-mib
   (cushion-mib           : :fixnum)
   (decompress-warn-ps    : :fixnum)
   (decompress-crit-ps    : :fixnum)
   (compressor-warn-mib   : :fixnum)
   (ring-cap-bytes        : :fixnum)
   (direct-no-cache?      : :boolean)
   (nominal-horizon       : :fixnum)
   (current-regime        : :symbol)
   (last-fg-floor-mib     : :fixnum)
   (last-target-mib       : :fixnum)
   (last-target-bytes     : :integer)
   (active-ring-bytes     : :fixnum)
   (file-backed-delta     : :integer)
   (total-streamed-bytes  : :integer)
   (sync-calls            : :fixnum)
   (proactive-yields      : :fixnum)
   (pressure-contracts    : :fixnum)
   (critical-survivals    : :fixnum)
   (inplace-demotions     : :fixnum)
   (pressure-unloads      : :fixnum)
   (deferred-demotions    : :fixnum)
   (bytes-reclaimed       : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#uma-coexist-governor)

(def (create-uma-coexistent-moe-governor
       fg-reserve-mib: (fg-ovr 0)
       cushion-mib: (cush #f)
       decompress-warn-ps: (dwarn #f)
       decompress-crit-ps: (dcrit #f)
       compressor-warn-mib: (cwarn #f)
       ring-cap-bytes: (rcap #f)
       direct-no-cache?: (nocache #t)
       nominal-horizon: (nhor #f)
       proto: (proto OsCoexistentElasticMoeProto.))
  => uma-coexist-governor
  (make-uma-coexist-governor
    proto
    (fxmax 0 fg-ovr)
    (or cush  (:- (.@ proto default-cushion-mib) :fixnum))
    (or dwarn (:- (.@ proto decompress-warn-ps) :fixnum))
    (or dcrit (:- (.@ proto decompress-crit-ps) :fixnum))
    (or cwarn (:- (.@ proto compressor-warn-mib) :fixnum))
    (or rcap  (:- (.@ proto direct-io-ring-cap-bytes) :fixnum))
    nocache
    (or nhor  (:- (.@ proto nominal-lookahead-horizon) :fixnum))
    'nominal 0 0 0 0 0 0 0 0 0 0 0 0 0 0))

;; `OCM-3`: Page-cache-neutral bounded direct I/O streaming accounting.
(def (uma-coexist-stream-cold-direct! (gov : uma-coexist-governor) (chunk-bytes : :fixnum)) => :fixnum
  (using (g gov :- uma-coexist-governor)
    (let* ((cb  (fxmax 0 chunk-bytes))
           (act (fxmin g.ring-cap-bytes cb)))
      (set! g.active-ring-bytes act)
      (set! g.total-streamed-bytes (+ g.total-streamed-bytes cb))
      (unless g.direct-no-cache?
        (set! g.file-backed-delta (+ g.file-backed-delta cb)))
      (%ocm-tel! 7 1)
      act)))

;; Internal: Run one monotonic priority-bounded contraction pass over `bank`
;; until `resident <= target-bytes` or no eligible slots remain at `<= max-prio`.
;; Prefers IN-PLACE precision demotion (`hot-resident -> q2-eora -> q2-warm`)
;; across all eligible slots BEFORE evicting any `q2-warm` slot to cold storage!
(def (%contract-bank-to-budget! (gov : uma-coexist-governor)
                                (bank : intent-moe-bank)
                                (target-bytes : :integer)
                                (max-prio : :fixnum)
                                (allow-cold-evict? : :boolean))
  => :integer
  (using (g gov :- uma-coexist-governor)
    (using (b bank :- intent-moe-bank)
      (let* ((cur0     (uma-coexist-bank-resident-bytes bank))
             (cur      cur0)
             (reclaimed 0))
        ;; Pass order: first demote 'hot-resident -> 'q2-eora (0 SSD stall),
        ;; then 'q2-eora -> 'q2-warm (0 SSD stall), finally (if allowed) 'q2-warm -> 'cold-unloaded.
        (let ((stage-tiers (if allow-cold-evict?
                             '(hot-resident q2-eora q2-warm)
                             '(hot-resident q2-eora))))
          (let plp ((prio 0))
            (when (and (fx<= prio max-prio) (> cur target-bytes))
              (for-each
                (lambda (src-tier)
                  (when (> cur target-bytes)
                    (let llp ((l 0))
                      (when (and (fx< l b.n-layers) (> cur target-bytes))
                        (let ((svec (vector-ref b.layers l)))
                          (let elp ((e b.base-core-cap))
                            (when (and (fx< e b.n-experts) (> cur target-bytes))
                              (let ((s (vector-ref svec e)))
                                (when (and (eq? (intent-moe-slot-tier s) src-tier)
                                           (fx= (uma-coexist-contraction-priority
                                                  b.base-core-cap b.active-intent-id b.active-clause-id s)
                                                prio))
                                  (if (fx> (intent-moe-slot-inflight-pins s) 0)
                                    (begin
                                      (set! (intent-moe-slot-deferred-demote? s) #t)
                                      (set! g.deferred-demotions (fx+ g.deferred-demotions 1))
                                      (%ocm-tel! 6 1))
                                    (let ((freed (intent-moe-slot-demote-step! bank s)))
                                      (when (fx> freed 0)
                                        (set! cur (- cur freed))
                                        (set! reclaimed (+ reclaimed freed))
                                        (if (eq? src-tier 'q2-warm)
                                          (begin (set! g.pressure-unloads (fx+ g.pressure-unloads 1))
                                                 (%ocm-tel! 5 1))
                                          (begin (set! g.inplace-demotions (fx+ g.inplace-demotions 1))
                                                 (%ocm-tel! 4 1))))))))
                              (elp (fx+ e 1)))))
                        (llp (fx+ l 1))))))
                stage-tiers)
              (plp (fx+ prio 1)))))
        (when (> reclaimed 0)
          (set! g.bytes-reclaimed (+ g.bytes-reclaimed reclaimed))
          (%ocm-tel! 8 (:- (quotient reclaimed 1024) :fixnum)))
        reclaimed))))

;; `OCM-1..4` Live Telemetry Sync & Elastic Contraction Step.
;; Accepts an explicit `host-memory-telemetry` snapshot or reads live `host-os-detailed-memory-telemetry`.
;; Returns `(values regime target-budget-mib reclaimed-bytes)`.
(def (uma-coexist-sync-telemetry! (gov : uma-coexist-governor)
                                  (bank : intent-moe-bank)
                                  telemetry: (tel-opt #f)
                                  target-bytes-override: (target-ovr #f))
  (using (g gov :- uma-coexist-governor)
    (using (b bank :- intent-moe-bank)
      (let* ((tel     (if (host-memory-telemetry? tel-opt)
                        tel-opt
                        (host-os-detailed-memory-telemetry)))
             (tram    (host-memory-telemetry-total-ram-mib tel))
             (avail   (host-memory-telemetry-effective-avail-mib tel))
             (comp    (host-memory-telemetry-compressor-mib tel))
             (swps    (host-memory-telemetry-swapout-pages-per-s tel))
             (dcps    (host-memory-telemetry-decompress-pages-per-s tel))
             (burn    (host-memory-telemetry-avail-burn-mib-per-s tel))
             (prs     (host-memory-telemetry-kernel-pressure-level tel))
             (fg-fl   (if (fx> g.fg-reserve-override 0)
                        g.fg-reserve-override
                        (uma-coexist-foreground-floor-mib tram proto: g.proto)))
             (regime  (uma-coexist-classify-regime
                        avail comp swps dcps burn prs fg-fl
                        cushion-mib: g.cushion-mib
                        decompress-warn-ps: g.decompress-warn-ps
                        decompress-crit-ps: g.decompress-crit-ps
                        compressor-warn-mib: g.compressor-warn-mib))
             (cur-b   (uma-coexist-bank-resident-bytes bank))
             (base-b  (* b.n-layers b.base-core-cap b.expert-bytes))
             (max-b   (* b.n-layers b.cap-per-layer b.expert-bytes))
             (cur-m   (:- (quotient (+ cur-b 1048575) 1048576) :fixnum))
             (base-m  (:- (quotient (+ base-b 1048575) 1048576) :fixnum))
             (max-m   (:- (quotient (+ max-b 1048575) 1048576) :fixnum))
             (prev-reg g.current-regime)
             (tgt-m   (uma-coexist-target-budget-mib base-m cur-m max-m fg-fl avail regime))
             (tgt-b   (cond
                        ((and (integer? target-ovr) (>= target-ovr base-b)) target-ovr)
                        ((eq? regime 'coexist-trim)
                         (if (and (eq? prev-reg 'coexist-trim) (> g.last-target-bytes 0))
                           (max base-b (min (* tgt-m 1048576) g.last-target-bytes))
                           (max base-b (min (* tgt-m 1048576) (quotient (* cur-b 3) 4)))))
                        ((eq? regime 'pressure-contract)
                         (if (and (eq? prev-reg 'pressure-contract) (> g.last-target-bytes 0))
                           (max base-b (min (* tgt-m 1048576) g.last-target-bytes))
                           (max base-b (min (* tgt-m 1048576) (quotient cur-b 2)))))
                        ((eq? regime 'critical-survival) base-b)
                        (else (max base-b (* tgt-m 1048576))))))
        (set! g.sync-calls (fx+ g.sync-calls 1))
        (set! g.current-regime regime)
        (set! g.last-fg-floor-mib fg-fl)
        (set! g.last-target-mib tgt-m)
        (set! g.last-target-bytes (if (eq? regime 'nominal) 0 tgt-b))
        (set! b.coexist-regime regime)
        (set! b.lookahead-horizon (if (eq? regime 'nominal) g.nominal-horizon 0))
        (%ocm-tel! 0 1)
        (let ((reclaimed
                (cond
                  ((eq? regime 'nominal) 0)
                  ((eq? regime 'coexist-trim)
                   (set! g.proactive-yields (fx+ g.proactive-yields 1))
                   (%ocm-tel! 1 1)
                   ;; Early yield: demote inactive zombies + background warm IN-PLACE (0 SSD stall!)
                   (%contract-bank-to-budget! gov bank tgt-b 1 #f))
                  ((eq? regime 'pressure-contract)
                   (set! g.pressure-contracts (fx+ g.pressure-contracts 1))
                   (%ocm-tel! 2 1)
                   ;; Sustained pressure: demote in-place first, then unload stale non-active-clause slots
                   (%contract-bank-to-budget! gov bank tgt-b 1 #t))
                  (else
                   (set! g.critical-survivals (fx+ g.critical-survivals 1))
                   (%ocm-tel! 3 1)
                   ;; Critical survival: contract all non-Base-Core unpinned slots down to minimal floor
                   (%contract-bank-to-budget! gov bank tgt-b 2 #t)))))
          ;; Autonomous opportunistic EoRA refinement when foreground is not actively yielding.
          ;; Runs strictly bounded steps in `'nominal` / `'coexist-trim` and 0 under pressure/critical.
          (when (and (= reclaimed 0) (procedure? b.slab-prewave-refine-fn))
            (b.slab-prewave-refine-fn regime))
          (values regime tgt-m reclaimed))))))

;; Bind `gov` directly to `bank` so pre-wave inference and cold direct streams
;; execute zero-wrapper coexistence governance automatically.
(def (uma-coexist-attach-bank! (gov : uma-coexist-governor)
                               (bank : intent-moe-bank)
                               auto-prewave-sync?: (auto-sync? #t))
  => uma-coexist-governor
  (using (b bank :- intent-moe-bank)
    (set! b.coexist-stream-fn (lambda (cb) (uma-coexist-stream-cold-direct! gov cb)))
    (set! b.coexist-prewave-fn
          (if auto-sync?
            (lambda (bk) (uma-coexist-sync-telemetry! gov bk))
            #f)))
  gov)

(def (uma-coexist-governor-stats (gov : uma-coexist-governor)) => :list
  (using (g gov :- uma-coexist-governor)
    (list (cons 'current-regime       g.current-regime)
          (cons 'last-fg-floor-mib    g.last-fg-floor-mib)
          (cons 'last-target-mib      g.last-target-mib)
          (cons 'ring-cap-bytes       g.ring-cap-bytes)
          (cons 'active-ring-bytes    g.active-ring-bytes)
          (cons 'file-backed-delta    g.file-backed-delta)
          (cons 'total-streamed-bytes g.total-streamed-bytes)
          (cons 'sync-calls           g.sync-calls)
          (cons 'proactive-yields     g.proactive-yields)
          (cons 'pressure-contracts   g.pressure-contracts)
          (cons 'critical-survivals   g.critical-survivals)
          (cons 'inplace-demotions    g.inplace-demotions)
          (cons 'pressure-unloads     g.pressure-unloads)
          (cons 'deferred-demotions   g.deferred-demotions)
          (cons 'bytes-reclaimed      g.bytes-reclaimed))))
