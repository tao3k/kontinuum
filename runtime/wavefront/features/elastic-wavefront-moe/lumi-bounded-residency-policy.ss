;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/lumi-bounded-residency-policy
;;; Feature:   `(wavefront +elastic-wavefront-moe)` — ESPA/LUMI Hard-Bounded Low-RSS
;;;            MoE Residency Contract (`LBR-1..LBR-4`), POO-Composed on `Std.Contracts`
;;;            Shannon Rate-Distortion & Source-Channel Mixins.
;;;
;;; Bound 1-to-1 with:
;;;   - Lean 4:  `dev/proofs/lean/BeyondTransformerEdvm/LumiBoundedRssAndNocacheSlabLaw.lean`
;;;   - CBMC:    `dev/proofs/cbmc/lumi-bounded-rss-nocache-slab-c11/harness.c`
;;;   - C-ABI:   `DomainEquivalenceOracle.lean` (`kont_eq_lumi_*`, `kont_eq_host_os_probe_cache_action`)
;;;
;;; Strictly pure Gerbil Scheme (`< 240 LOC`, ZERO C/FFI, ZERO model-name hardcodes).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib))

(export
  LumiBoundedResidencyContract.
  (struct-out lumi-residency-plan)
  current-lumi-rss-budget-mib
  current-lumi-reasoning-phase
  resolve-active-lumi-rss-budget-mib
  lumi-ceil-mib-from-kib
  lumi-effective-budget-mib
  lumi-select-regime
  lumi-bounded-rss-plan
  lumi-bounded-rss-plan-pack
  lumi-slab-replace-action
  lumi-shannon-expert-utility
  host-os-probe-cache-action)

(declare (block) (standard-bindings) (extended-bindings))

;; Runtime parameter for explicit or adaptive coexistent RSS budget:
;;   - `#f`: consult `KONTINUUM_LUMI_RSS_BUDGET_MIB` env (default `0` = auto)
;;   - `0` / `'off`: unconstrained when model fits hardware ceiling
;;   - `'coexistent`: adaptive 20% of live host RAM clamped to `[3072, 8192]` MiB
;;   - positive `fixnum`: explicit hard RSS budget cap in MiB (e.g. `4096`, `5120`)
(def current-lumi-rss-budget-mib (make-parameter #f))

;; Active reasoning phase tag (`'thinking-cot | 'code-syntax | 'math-proof | 'prose-answer | #f`)
;; driving `LBR-3` Shannon + Reasoning-Phase hot-expert retention priority.
(def current-lumi-reasoning-phase (make-parameter #f))

;; Pure Yuanxu POO Prototype extending `Std.Contracts` Shannon Source-Channel
;; & Rate-Distortion First-Law Mixin chain (`ShannonSourceChannelContractMixin.` -> `RateDistortionContractMixin.`).
(.def (LumiBoundedResidencyContract. self [ShannonSourceChannelContractMixin.])
  feature-name:                'wavefront-lumi-bounded-rss-residency
  implementation-name:         'zero-mmap-nocache-fixed-slab-inclusive-cache
  hw-safe-ram-pct:             65
  coexistent-ram-pct:          20
  coexistent-floor-mib:        3072
  coexistent-ceiling-mib:      8192
  tier2-ring-budget-kib:       98304
  tier2-ring-max-slots:        32
  lean-bounded-batch-cap:      256
  unconstrained-batch-cap:     2048
  probe-ttl-ms:                200
  probe-stale-hard-ms:         2000
  zero-mmap-expert-invariant?: #t)

(force-object LumiBoundedResidencyContract.)

(defstruct lumi-residency-plan
  ((regime            : :fixnum)   ;; 0 = inram-strided, 1 = lumi-bounded-nocache-slab, 2 = over-ram-lumi-compact
   (allow-inram?      : :boolean)
   (allow-bg-advise?  : :boolean)
   (allow-q4-arena?   : :boolean)
   (use-nocache-t1?   : :boolean)
   (tier1-cap         : :fixnum)
   (tier2-slots       : :fixnum)
   (lean-batch-cap    : :fixnum)
   (eff-budget-mib    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#lumi-residency-plan)

(def (%adaptive-coexistent-mib (total-ram-mib : :fixnum)) => :fixnum
  (let* ((pol  LumiBoundedResidencyContract.)
         (pct  (:- (.@ pol coexistent-ram-pct) :fixnum))
         (flr  (:- (.@ pol coexistent-floor-mib) :fixnum))
         (ceil (:- (.@ pol coexistent-ceiling-mib) :fixnum))
         (raw  (fxquotient (fx* (fxmax 0 total-ram-mib) pct) 100)))
    (if (fx<= total-ram-mib flr)
      (fxmax 1024 (fxquotient (fx* (fxmax 0 total-ram-mib) 60) 100))
      (fxmin ceil (fxmax flr raw)))))

(def (resolve-active-lumi-rss-budget-mib (total-ram-mib : :fixnum := 0)) => :fixnum
  (let* ((tram (if (fx> total-ram-mib 0)
                 total-ram-mib
                 (host-memory-telemetry-total-ram-mib (host-os-detailed-memory-telemetry))))
         (p    (current-lumi-rss-budget-mib)))
    (cond
      ((and (fixnum? p) (fx> p 0)) (:- p :fixnum))
      ((or (eq? p 'off) (and (fixnum? p) (fx<= p 0))) 0)
      ((or (eq? p 'adaptive) (eq? p 'elastic) (eq? p 'oeh))
       (fxmax 1024 (fxquotient (fx* (fxmax 0 tram) 11) 100)))
      ((eq? p 'coexistent) (%adaptive-coexistent-mib tram))
      (else
       (let ((ev (getenv "KONTINUUM_LUMI_RSS_BUDGET_MIB" #f)))
         (cond
           ((not (string? ev)) 0)
           ((or (string=? ev "adaptive") (string=? ev "elastic") (string=? ev "oeh"))
            (fxmax 1024 (fxquotient (fx* (fxmax 0 tram) 11) 100)))
           ((or (string=? ev "coexistent") (string=? ev "auto-coexistent"))
            (%adaptive-coexistent-mib tram))
           ((or (string=? ev "off") (string=? ev "0") (string=? ev "")) 0)
           (else
            (let ((n (string->number ev)))
              (if (and (fixnum? n) (fx> n 0)) (:- n :fixnum) 0)))))))))

;; ── LBR-1: Hard-Bounded LUMI Residency Plan (bit-identical to Lean 4) ────────

(def (lumi-ceil-mib-from-kib (kib : :integer)) => :fixnum
  (let ((k (if (> kib 0) kib 0)))
    (:- (quotient (+ k 1023) 1024) :fixnum)))

(def (lumi-effective-budget-mib
       (total-ram-mib : :fixnum) (avail-mib : :fixnum) (budget-cap-mib : :fixnum)
       (dense-mib : :fixnum) (kv-base-mib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :fixnum
  (let* ((tram    (max 0 total-ram-mib))
         (av      (max 0 avail-mib))
         (bcap    (max 0 budget-cap-mib))
         (dm      (max 0 dense-mib))
         (km      (max 0 kv-base-mib))
         (hw-safe (quotient (* tram 65) 100)))
    (:- (if (> bcap 0)
          (cond
            ((or (fx>= pressure-level 2) (fx> swapout-pps 0)) (quotient (* bcap 60) 100))
            ((fx= pressure-level 1) (quotient (* bcap 80) 100))
            (else bcap))
          (let* ((auto-base (+ dm km))
                 (avail-cap (if (> av 0) (max auto-base (quotient (* av 80) 100)) hw-safe))
                 (raw-cap   (min hw-safe avail-cap)))
            (cond
              ((or (fx>= pressure-level 2) (fx> swapout-pps 0)) (quotient (* raw-cap 60) 100))
              ((fx= pressure-level 1) (quotient (* raw-cap 80) 100))
              (else raw-cap))))
        :fixnum)))

(def (lumi-select-regime
       (total-ram-mib : :fixnum) (avail-mib : :fixnum) (budget-cap-mib : :fixnum)
       (dense-mib : :fixnum) (kv-base-mib : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (slice-kib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :fixnum
  (let* ((nl     (max 0 n-layers))
         (ne     (max 0 n-experts))
         (sk     (max 0 slice-kib))
         (dm     (max 0 dense-mib))
         (km     (max 0 kv-base-mib))
         (bcap   (max 0 budget-cap-mib))
         (full-r (lumi-ceil-mib-from-kib (* nl ne sk)))
         (full-m (+ dm km full-r))
         (hw-s   (quotient (* (max 0 total-ram-mib) 65) 100))
         (eff-b  (lumi-effective-budget-mib
                   total-ram-mib avail-mib budget-cap-mib dense-mib kv-base-mib
                   pressure-level swapout-pps)))
    (cond
      ((or (= nl 0) (= ne 0) (= sk 0)) 0)
      ((> bcap 0)
       (if (or (> full-m eff-b) (fx> pressure-level 0) (fx> swapout-pps 0)) 1 0))
      (else
       (if (or (> full-m hw-s) (fx> pressure-level 0) (fx> swapout-pps 0)) 2 0)))))

(def (lumi-bounded-rss-plan
       (total-ram-mib : :fixnum) (avail-mib : :fixnum) (budget-cap-mib : :fixnum)
       (dense-mib : :fixnum) (kv-base-mib : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum) (slice-kib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => lumi-residency-plan
  (let* ((nl    (max 0 n-layers))
         (ne    (max 0 n-experts))
         (tk    (max 0 top-k))
         (sk    (max 0 slice-kib))
         (dm    (max 0 dense-mib))
         (km    (max 0 kv-base-mib))
         (eff-b (lumi-effective-budget-mib
                  total-ram-mib avail-mib budget-cap-mib dense-mib kv-base-mib
                  pressure-level swapout-pps))
         (reg   (lumi-select-regime
                  total-ram-mib avail-mib budget-cap-mib dense-mib kv-base-mib
                  n-layers n-experts slice-kib pressure-level swapout-pps)))
    (if (fx= reg 0)
      (make-lumi-residency-plan
        0 #t #t #t #f (:- ne :fixnum) (:- (min ne (max tk 16)) :fixnum) 2048 eff-b)
      (let* ((min-st   (min ne (max 1 tk)))
             (want-st  (min ne (max min-st (min 32 (if (= sk 0) 0 (quotient 98304 sk))))))
             (t2-slots (if (<= (+ dm km (lumi-ceil-mib-from-kib (* want-st sk))) eff-b)
                         want-st min-st))
             (t2-mib   (lumi-ceil-mib-from-kib (* t2-slots sk)))
             (base-mib (+ dm km t2-mib))
             (rem-mib  (if (> eff-b base-mib) (- eff-b base-mib) 0))
             (lkib     (* nl sk))
             (raw-cap  (if (= lkib 0) 0 (quotient (* rem-mib 1024) lkib)))
             (t1-cap   (min ne raw-cap)))
        (make-lumi-residency-plan
          reg #f #f #f #t (:- t1-cap :fixnum) (:- t2-slots :fixnum) 256 eff-b)))))

(def (lumi-bounded-rss-plan-pack
       (total-ram-mib : :fixnum) (avail-mib : :fixnum) (budget-cap-mib : :fixnum)
       (dense-mib : :fixnum) (kv-base-mib : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum) (slice-kib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :integer
  (let* ((p     (lumi-bounded-rss-plan
                  total-ram-mib avail-mib budget-cap-mib dense-mib kv-base-mib
                  n-layers n-experts top-k slice-kib pressure-level swapout-pps))
         (flags (+ (if (lumi-residency-plan-allow-inram? p) 1 0)
                   (if (lumi-residency-plan-allow-bg-advise? p) 2 0)
                   (if (lumi-residency-plan-allow-q4-arena? p) 4 0)
                   (if (lumi-residency-plan-use-nocache-t1? p) 8 0))))
    (+ (modulo (lumi-residency-plan-regime p) 4)
       (* (modulo flags 16) 4)
       (* (min 4095 (lumi-residency-plan-tier1-cap p)) 64)
       (* (min 4095 (lumi-residency-plan-tier2-slots p)) 262144)
       (* (min 4095 (lumi-residency-plan-lean-batch-cap p)) 1073741824))))

;; ── LBR-2: Fixed-Slab `F_NOCACHE` In-Place Replacement Guard ─────────────────

(def (lumi-slab-replace-action
       (slot-pinned? : :boolean)
       (is-prefill? : :boolean)
       (victim-decode-touched? : :boolean)
       (slot-gpu-epoch : :fixnum)
       (completed-epoch : :fixnum)
       (victim-utility : :fixnum)
       (cand-utility : :fixnum)
       (hysteresis : :fixnum)) => :fixnum
  (cond
    ((or slot-pinned? (< completed-epoch slot-gpu-epoch)) 0)
    ((and is-prefill? victim-decode-touched?) 1)
    ((< cand-utility (+ victim-utility hysteresis)) 1)
    (else 2)))

;; ── LBR-3: Shannon-Weighted Reasoning-Phase Expert Utility ───────────────────

(def (lumi-shannon-expert-utility
       (base-core-member? : :boolean)
       (reasoning-phase-match? : :boolean)
       (routing-mass-q16 : :fixnum)
       (distinct-wave-hits : :fixnum)
       (entropy-mbits : :fixnum)) => :fixnum
  (let* ((b-term (if base-core-member? 1000000 0))
         (p-term (if reasoning-phase-match? 50000 0))
         (m-term (min 65536 (max 0 routing-mass-q16)))
         (w-term (min 10000 (* (max 0 distinct-wave-hits) 500)))
         (c-term (cond ((<= (max 0 entropy-mbits) 600) 8000)
                       ((<= (max 0 entropy-mbits) 1800) 4000)
                       (else 0))))
    (:- (+ b-term p-term m-term w-term c-term) :fixnum)))

;; ── LBR-4: Non-Blocking Single-Flight `HostOsProbe` Cache Policy ─────────────

(def (host-os-probe-cache-action
       (has-snapshot? : :boolean)
       (refresh-inflight? : :boolean)
       (age-ms : :fixnum)
       (ttl-ms : :fixnum)
       (stale-hard-ms : :fixnum)) => :fixnum
  (cond
    ((not has-snapshot?) 3)
    ((< stale-hard-ms age-ms) 3)
    ((<= age-ms ttl-ms) 0)
    (refresh-inflight? 2)
    (else 1)))
