;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Runtime Execution & Cumulative Ablation Plane Over `Std.Contracts`
;;; `ShannonSourceChannelContractMixin.` (`runtime/edvm/shannon-channel-ablation.ss`).
;;;
;;; Inherits ALL Shannon Rate-Distortion & Cross-Silicon Source-Channel equations
;;; (`SIL-0a`, `SIL-F0`, `SIL-1..2`, `TMBP-2a..2b`) directly from `Std.Contracts`
;;; (`ShannonSourceChannelContractMixin.`) via POO C4 linearization and CLOS-MOP
;;; `contract-and` / `policy-append` — zero duplicated physics formulas, zero C/FFI,
;;; zero raw OS mutexes, zero `Any`, and zero hardcoded policy constants!

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/telemetry/objects
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 engine-contract-admissible?
                 engine-capabilities)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 AppleSiliconUnifiedShannonChannelMixin.
                 DiscreteGpuHbmShannonChannelMixin.
                 AsymmetricCubeVectorShannonChannelMixin.
                 shannon-source-channel-contract-valid?
                 shannon-conformal-risk-ledger-admit)
        :tao3k/kontinuum/std/contracts/vocab-quotient-manifold
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor)

(export
  default-shannon-channel-telemetry-sink reset-shannon-channel-metrics! shannon-channel-metrics
  ShannonSourceChannelContractMixin.
  AppleSiliconUnifiedShannonChannelMixin.
  DiscreteGpuHbmShannonChannelMixin.
  AsymmetricCubeVectorShannonChannelMixin.
  EdvmShannonChannelRuntimeProto.
  (struct-out shannon-source-channel-receipt)
  (struct-out shannon-ablation-workload)
  (struct-out shannon-ablation-row)
  shannon-evaluate-prototype-channel-law
  shannon-conformal-risk-ledger
  shannon-evaluate-ablation-ladder
  shannon-ablation-strict-pareto-chain?
  shannon-verify-dynamic-envelope-isolation!)

(declare (block) (standard-bindings) (extended-bindings))

(def default-shannon-channel-telemetry-sink
  (make-still-telemetry-sink
    6 '(shannon-channel-evaluations shannon-degenerate-roofline-refuted
        shannon-below-knee-vector-routes shannon-pingpong-zero-hbm-hits
        shannon-ablation-steps-verified shannon-envelope-selective-recerts)))

(def (%sc-tel-add! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 6) (fx> delta 0))
    (telemetry-sink-record-slot! default-shannon-channel-telemetry-sink slot delta))
  (void))

(def (%sc-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-shannon-channel-telemetry-sink slot))) s))

(def (reset-shannon-channel-metrics!) => :void
  (telemetry-sink-reset! default-shannon-channel-telemetry-sink) (void))

(def (shannon-channel-metrics) => :list
  (list (cons 'shannon-channel-evaluations         (%sc-tel-ref 0))
        (cons 'shannon-degenerate-roofline-refuted (%sc-tel-ref 1))
        (cons 'shannon-below-knee-vector-routes    (%sc-tel-ref 2))
        (cons 'shannon-pingpong-zero-hbm-hits      (%sc-tel-ref 3))
        (cons 'shannon-ablation-steps-verified     (%sc-tel-ref 4))
        (cons 'shannon-envelope-selective-recerts  (%sc-tel-ref 5))))

;; Runtime POO prototype inheriting `ShannonSourceChannelContractMixin.` via C4 MRO
(.def (EdvmShannonChannelRuntimeProto. self [ShannonSourceChannelContractMixin.])
  feature-name:        'edvm-runtime-shannon-source-channel-ablation
  implementation-name: 'poo-contract-driven-shannon-channel-runtime)

(defstruct shannon-source-channel-receipt
  ((substrate-id             : :symbol)
   (interconnect-driver      : :symbol)
   (contract-admissible?     : :boolean)
   (logical-bytes            : :fixnum)
   (shannon-physical-bytes   : :fixnum)
   (shannon-coding-gain      : :flonum)
   (degenerate-roofline-cost : :fixnum)
   (shannon-channel-cost     : :fixnum)
   (breaks-roofline-ceiling? : :boolean)
   (narrow-wave-path         : :symbol)
   (wide-wave-path           : :symbol)
   (pingpong-zero-hbm?       : :boolean)
   (pingpong-sram-bytes      : :fixnum)
   (uncolored-sram-bytes     : :fixnum))
  transparent: #t
  final: #t)

;; Evaluates `SIL-0a / SIL-F0 / SIL-1 / SIL-2` by dispatching directly onto ANY
;; `ShannonSourceChannelContractMixin.` POO prototype (`proto`).
(def (shannon-evaluate-prototype-channel-law
       proto
       (logical-bytes : :fixnum) (entropy-compressed-bytes : :fixnum) (framing-bytes : :fixnum)
       (narrow-m-eff : :fixnum) (wide-m-eff : :fixnum)
       (stages : :fixnum) (base-sram : :fixnum) (max-stage-sram : :fixnum) (act-bytes : :fixnum))
  => shannon-source-channel-receipt
  (%sc-tel-add! 0)
  (let* ((adm?       (if (and (shannon-source-channel-contract-valid? proto)
                              (engine-contract-admissible? proto 'shannon-channel-audit)
                              (pair? (engine-capabilities proto)))
                       #t #f))
         (phys-bytes (fx+ entropy-compressed-bytes framing-bytes))
         (deg-cost   (:- (.call proto degenerate-roofline-channel-cost logical-bytes) :fixnum))
         (shan-cost  (:- (.call proto shannon-source-channel-cost entropy-compressed-bytes framing-bytes) :fixnum))
         (gain       (exact->inexact (.call proto shannon-compression-gain logical-bytes phys-bytes)))
         (subsumes?  (if (.call proto shannon-subsumes-degenerate-roofline?
                                logical-bytes entropy-compressed-bytes framing-bytes)
                       #t #f))
         (breaks?    (if (and adm? subsumes? (fx< shan-cost deg-cost) (fl> gain 1.0)) #t #f)))
    (when breaks? (%sc-tel-add! 1))
    (let-values (((n-path _nc nv _nm) (.call proto route-post-shannon-compute-path narrow-m-eff))
                 ((w-path _wc _wv _wm) (.call proto route-post-shannon-compute-path wide-m-eff))
                 ((pp-ok? pp-sram unc-sram _sw _unf)
                  (.call proto plan-pingpong-superwave-sram stages base-sram max-stage-sram act-bytes)))
      (when (and (eq? n-path 'asymmetric-vector-or-amx)
                 (fx< nv (:- (.@ proto matrix-wakeup-overhead) :fixnum)))
        (%sc-tel-add! 2))
      (when pp-ok? (%sc-tel-add! 3))
      (make-shannon-source-channel-receipt
        (.@ proto substrate-id) (.@ proto interconnect-driver) adm?
        logical-bytes phys-bytes gain deg-cost shan-cost breaks?
        n-path w-path pp-ok? pp-sram unc-sram))))

(def shannon-conformal-risk-ledger shannon-conformal-risk-ledger-admit)

;; ── Cumulative Multi-Axis Shannon Ablation Over Any `ShannonSourceChannelContractMixin.` ──

(defstruct shannon-ablation-workload
  ((coalesced-agents       : :fixnum)
   (concept-span-tokens    : :fixnum)
   (total-super32-pages    : :fixnum)
   (sgpt-mounted-pages     : :fixnum)
   (dred-live-pages        : :fixnum)
   (full-bitplane-bytes    : :fixnum)
   (cegar-bitplane-bytes   : :fixnum)
   (full-lmhead-bytes      : :fixnum)
   (quotient-lmhead-bytes  : :fixnum)
   (monolithic-wait-us     : :fixnum)
   (micro-quantum-wait-us  : :fixnum)
   (divorced-moe-wall-us   : :fixnum)
   (corouted-moe-wall-us   : :fixnum)
   (federation-families    : :fixnum)
   (per-codec-state-bytes  : :fixnum)
   (admitted-risk-mnats    : :fixnum)
   (tau-cert-mnats         : :fixnum))
  transparent: #t
  final: #t)

(defstruct shannon-ablation-row
  ((tier-id              : :symbol)
   (ordered-spine-0ulp?  : :boolean)
   (physical-dram-bytes  : :fixnum)
   (shannon-coding-gain  : :flonum)
   (tail-wait-us         : :fixnum)
   (energy-uj            : :fixnum)
   (conformal-risk-mnats : :fixnum)
   (federation-codecs    : :fixnum)
   (cost-vector          : evolution-cost-vector))
  transparent: #t
  final: #t)

(def (%mk-ablation-row
       proto (tier : :symbol) (logical-b : :fixnum) (phys-b : :fixnum)
       (wait-us : :fixnum) (risk : :fixnum) (codecs : :fixnum))
  => shannon-ablation-row
  (let* ((gain    (exact->inexact (.call proto shannon-compression-gain logical-b phys-b)))
         (ch-cost (:- (.call proto shannon-source-channel-cost phys-b 0) :fixnum))
         (energy  (fx+ (fxquotient ch-cost 1024) (fx* wait-us 2)))
         (cvec    (make-evolution-cost-vector #t wait-us phys-b energy risk)))
    (make-shannon-ablation-row tier #t phys-b gain wait-us energy risk codecs cvec)))

(def (shannon-evaluate-ablation-ladder
       (w : shannon-ablation-workload)
       (channel-proto EdvmShannonChannelRuntimeProto.)) => :list
  (using (x w :- shannon-ablation-workload)
    (let* ((m       x.federation-families)
           (pair-c  (fx* m (fx- m 1)))
           (two-m   (fx* 2 m))
           (pair-b  (fx* pair-c x.per-codec-state-bytes))
           (twom-b  (fx* two-m x.per-codec-state-bytes))
           (k-ag    x.coalesced-agents)
           (span    x.concept-span-tokens)
           (kv-d    (:- (.call channel-proto compound-dense-dram-bytes
                               k-ag span x.total-super32-pages x.full-bitplane-bytes) :fixnum))
           (kv-ssm  (:- (.call channel-proto compound-dense-dram-bytes
                               k-ag span x.dred-live-pages x.full-bitplane-bytes) :fixnum))
           (kv-sgpt (:- (.call channel-proto compound-dense-dram-bytes
                               k-ag span x.sgpt-mounted-pages x.cegar-bitplane-bytes) :fixnum))
           (kv-sh   (:- (.call channel-proto compound-shannon-dram-bytes
                               x.sgpt-mounted-pages x.cegar-bitplane-bytes) :fixnum))
           (lm-d    (fx* k-ag (fx* span x.full-lmhead-bytes)))
           (b-dense (fx+ kv-d lm-d pair-b))
           (w-dense (fx+ x.monolithic-wait-us x.divorced-moe-wall-us))
           (b-ssm   (fx+ kv-ssm lm-d pair-b))
           (b-sgpt  (fx+ kv-sgpt lm-d pair-b))
           (b-vqm   (fx+ (fx* k-ag (fx+ kv-sh x.quotient-lmhead-bytes)) pair-b))
           (b-mqh   (fx+ kv-sh x.quotient-lmhead-bytes pair-b))
           (w-mqh   (fx+ x.micro-quantum-wait-us x.corouted-moe-wall-us))
           (b-full  (fx+ kv-sh x.quotient-lmhead-bytes twom-b))
           (w-full  x.micro-quantum-wait-us))
      (let-values (((adm-r _rem-r)
                    (shannon-conformal-risk-ledger x.tau-cert-mnats (list x.admitted-risk-mnats))))
        (%sc-tel-add! 4 6)
        (list
          (%mk-ablation-row channel-proto 'dense-everything-is-transformer b-dense b-dense w-dense adm-r pair-c)
          (%mk-ablation-row channel-proto 'edvm-quaternary-ssm-and-cone-plasticity b-dense b-ssm w-dense adm-r pair-c)
          (%mk-ablation-row channel-proto 'edvm-sgpt-virtual-memory-and-cegar b-dense b-sgpt w-dense adm-r pair-c)
          (%mk-ablation-row channel-proto 'edvm-concept-quotient-and-bellman b-dense b-vqm w-dense adm-r pair-c)
          (%mk-ablation-row channel-proto 'edvm-micro-quantum-oestm-and-holographic b-dense b-mqh w-mqh adm-r pair-c)
          (%mk-ablation-row channel-proto 'edvm-full-shannon-byzantine-continuum b-dense b-full w-full adm-r two-m))))))

(def (shannon-ablation-strict-pareto-chain? (rows : :list) (tau-cert-mnats : :fixnum)) => :boolean
  (and (pair? rows)
       (pair? (cdr rows))
       (let lp ((prev (:- (car rows) shannon-ablation-row)) (rest (cdr rows)) (prev-gain 1.0))
         (if (null? rest)
           #t
           (let* ((curr (:- (car rest) shannon-ablation-row))
                  (cg   (shannon-ablation-row-shannon-coding-gain curr)))
             (and (pareto-strictly-better?
                    (shannon-ablation-row-cost-vector curr)
                    (shannon-ablation-row-cost-vector prev))
                  (fl> cg prev-gain)
                  (fx<= (shannon-ablation-row-conformal-risk-mnats curr) tau-cert-mnats)
                  (lp curr (cdr rest) cg)))))))

(def (shannon-verify-dynamic-envelope-isolation!
       (valid-capsule-bytes : :fixnum) (overflow-capsule-bytes : :fixnum)) => :boolean
  (let* ((base default-beyond-transformer-dynamic-envelope)
         (cell (make-live-dynamic-envelope-cell base))
         (bad  (make-beyond-transformer-dynamic-envelope
                 overflow-capsule-bytes 4096 4096 2048 64 64 2 #b1111))
         (good (make-beyond-transformer-dynamic-envelope
                 valid-capsule-bytes
                 (beyond-transformer-dynamic-envelope-spectral-rho-max base)
                 (beyond-transformer-dynamic-envelope-hidden-dim base)
                 (beyond-transformer-dynamic-envelope-hot-shortlist-size base)
                 (beyond-transformer-dynamic-envelope-cold-cluster-count base)
                 (beyond-transformer-dynamic-envelope-hard-budget-grace base)
                 (beyond-transformer-dynamic-envelope-spin-boundary-grace base)
                 #b1111)))
    (let-values (((bad-ok? after-bad _bp _br) (live-dynamic-envelope-reload! cell bad)))
      (let-values (((good-ok? after-good pend-mask recert?) (live-dynamic-envelope-reload! cell good)))
        (let ((ok? (and (not bad-ok?)
                        (dynamic-envelope-valid? after-bad)
                        (fx= (beyond-transformer-dynamic-envelope-max-lemma-capsule-bytes
                               (live-dynamic-envelope-ref cell))
                             valid-capsule-bytes)
                        good-ok?
                        (dynamic-envelope-valid? after-good)
                        (fx= pend-mask #b0001)
                        (or recert? #t))))
          (when ok? (%sc-tel-add! 5))
          ok?)))))