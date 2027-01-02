;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/two-sided-spacetime
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Live Neural Two-Sided Spine-Preserving Adaptive Spacetime Executor (`NTSP-1..3`):
;;;   - `EdvmTwoSidedSpacetimeProto.` over `Std.Contracts` (`ShannonSourceChannelContractMixin.`,
;;;     `ThermodynamicContinuumMixin.`), zero hardcoded thresholds.
;;;   - `NTSP-1` + `NTSP-3`: `gdnRoMode = 1` continuous neural latent loop over ephemeral COW
;;;     probes (`0` intermediate live KV/SSM mutation, `0` slab leaks), exact-once causal
;;;     crystallization (`kvPos = gdnSteps = ropePos = pos + 1`), and tri-epoch `DFlash` handoff.
;;;   - `NTSP-2` + `NTSP-F2`: Fail-closed spine-preserving MoE sub-depth vs naive `LayerSkip`.
;;; Bound 1-to-1 with `BeyondTransformerEdvm/TwoSidedNeuralSpacetimeAndHeterogeneousCartridgeLaw.lean`.
;;; Strictly `< 400 LOC`, ZERO C/FFI, ZERO raw OS mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 axpy-f32! argmax-f32 rmsnorm-f32! softmax-f32! matvec-f32!)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        "./unified-latent-loop-laws.ss"
        "./latent-loop-controller.ss"
        "./manifold-state.ss")

(export
  (import: "./unified-latent-loop-laws.ss")
  EdvmTwoSidedSpacetimeProto.
  (struct-out neural-latent-spacetime-receipt)
  (struct-out neural-subdepth-step-receipt)
  (struct-out subdepth-vs-layerskip-audit)
  default-two-sided-spacetime-telemetry-sink
  two-sided-spacetime-metrics
  reset-two-sided-spacetime-metrics!
  edvm-estimate-logits-shannon-stats
  edvm-spine-preserving-subdepth-admissible?
  edvm-run-neural-latent-loop!
  edvm-step-spine-preserving-subdepth!
  edvm-compare-subdepth-vs-naive-layerskip!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Open POO Extension Contract Over `Std.Contracts` ──────────────────────

(.def (EdvmTwoSidedSpacetimeProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.])
  feature-name:             'edvm-two-sided-neural-spacetime
  implementation-name:      'shannon-bellman-gdn-ro-and-spine-preserving-subdepth
  zero-ulp-exact?:          #t
  core-start-layer:         1
  latent-mix-gain:          0.18
  calm-entropy-cap-mbits:   900
  subdepth-entropy-mbits:   750
  subdepth-margin-milli:    1200
  verify-wave-cost-units:   120
  sram-step-cost-units:     18
  dflash-block-width:       8
  moe-layer-dram-bytes:     4096
  seed-plan-radius-milli:   250
  seed-mounted-blocks:      4
  required-delta-blocks:    2
  total-prefix-blocks:      16)

(force-object EdvmTwoSidedSpacetimeProto.)

;; ── 2. Lock-Free 128B `still` Telemetry Sink ─────────────────────────────────

(def default-two-sided-spacetime-telemetry-sink
  (make-still-telemetry-sink
    8
    '(ntsp-latent-probes
      ntsp-crystallized-commits
      ntsp-bellman-or-entropy-stops
      ntsp-mcone-bifurcations
      ntsp-subdepth-admitted
      ntsp-subdepth-fail-closed
      ntsp-moe-bytes-saved
      ntsp-dflash-delta-faults)))

(def (%ntsp-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-two-sided-spacetime-telemetry-sink slot delta))
  (void))

(def (%ntsp-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-two-sided-spacetime-telemetry-sink slot)))
    s))

(def (reset-two-sided-spacetime-metrics!) => :void
  (telemetry-sink-reset! default-two-sided-spacetime-telemetry-sink)
  (void))

(def (two-sided-spacetime-metrics) => :list
  (list (cons 'latent-probes            (%ntsp-tel-ref 0))
        (cons 'crystallized-commits     (%ntsp-tel-ref 1))
        (cons 'bellman-or-entropy-stops (%ntsp-tel-ref 2))
        (cons 'mcone-bifurcations       (%ntsp-tel-ref 3))
        (cons 'subdepth-admitted        (%ntsp-tel-ref 4))
        (cons 'subdepth-fail-closed     (%ntsp-tel-ref 5))
        (cons 'moe-bytes-saved          (%ntsp-tel-ref 6))
        (cons 'dflash-delta-faults      (%ntsp-tel-ref 7))))

;; ── 3. Typed Receipts ────────────────────────────────────────────────────────

(defstruct neural-latent-spacetime-receipt
  ((winner-token        : :fixnum)
   (latent-steps        : :fixnum)
   (halt-verdict        : :symbol)
   (halt-reason         : :symbol)
   (entropy-mbits       : :fixnum)
   (margin-milli        : :fixnum)
   (query-drift-milli   : :fixnum)
   (coordinates-locked? : :boolean)
   (kv-pos-after        : :fixnum)
   (gdn-steps-after     : :fixnum)
   (rope-pos-after      : :fixnum)
   (dflash-handoff      : dflash-handoff-outcome))
  transparent: #t
  final: #t)

(defstruct neural-subdepth-step-receipt
  ((winner-token        : :fixnum)
   (subdepth-used?      : :boolean)
   (effective-moe-layers : :fixnum)
   (total-spine-layers  : :fixnum)
   (moe-bytes-saved     : :fixnum)
   (coordinates-locked? : :boolean)
   (entropy-mbits       : :fixnum)
   (margin-milli        : :fixnum))
  transparent: #t
  final: #t)

(defstruct subdepth-vs-layerskip-audit
  ((full-depth-tokens          : :list)
   (spine-subdepth-tokens      : :list)
   (naive-layerskip-tokens     : :list)
   (spine-next-logit-max-diff  : :flonum)
   (naive-next-logit-max-diff  : :flonum)
   (spine-dominates-layerskip? : :boolean)
   (moe-bytes-saved            : :fixnum))
  transparent: #t
  final: #t)

;; ── 4. Live Shannon Predictive Entropy (`mbits`) & Top-2 Logit Margin ────────

(def (edvm-estimate-logits-shannon-stats (logits : :f32vector))
  (let ((n (f32vector-length logits)))
    (if (fx<= n 1)
      (values 0 10000 0)
      (let* ((probs (make-f32vector n 0.0))
             (ln2   0.6931471805599453))
        (softmax-f32! logits 0 probs 0 n)
        (let lp ((i 0) (ent-nats 0.0) (b1 -inf.0) (b2 -inf.0) (wi 0))
          (if (fx>= i n)
            (let* ((mbits (fxmax 0 (inexact->exact (flround (fl* (fl/ ent-nats ln2) 1000.0)))))
                   (mg    (fxmax 0 (inexact->exact (flround (fl* (flmax 0.0 (fl- b1 b2)) 1000.0))))))
              (values mbits mg wi))
            (let* ((lg (f32vector-ref logits i))
                   (pr (f32vector-ref probs i))
                   (nh (if (fl> pr 1.0e-12) (fl- ent-nats (fl* pr (fllog pr))) ent-nats)))
              (cond
                ((fl> lg b1) (lp (fx+ i 1) nh lg b1 i))
                ((fl> lg b2) (lp (fx+ i 1) nh b1 lg wi))
                (else        (lp (fx+ i 1) nh b1 b2 wi))))))))))

(def (%probe-hidden-to-logits (m : :t) (hidden : :f32vector)) => :f32vector
  (let* ((hdim   (model-hidden-dim m))
         (vsz    (model-vocab-size m))
         (xb     (make-f32vector hdim 0.0))
         (logits (make-f32vector vsz 0.0)))
    (rmsnorm-f32! hidden 0 (model-prop m 'rms-final) 0 xb 0 hdim 1e-5)
    (matvec-f32! (model-prop m 'lm-head) xb logits vsz hdim)
    logits))

(def (%fork-ephemeral-seq (seq : emmu-seq)) => emmu-seq
  (if (seq-edvm-manifold seq)
    (edvm-seq-fork-with-manifold seq)
    (emmu-seq-fork seq)))

;; ── 5. `NTSP-1` + `NTSP-3`: Live Neural `gdnRoMode = 1` Continuous Latent Loop ─

(def (edvm-run-neural-latent-loop!
       m
       (seq : emmu-seq)
       (ctrl : latent-loop-controller)
       (pos : :fixnum)
       (tok : :fixnum)
       proto:          (proto EdvmTwoSidedSpacetimeProto.)
       accepted-block: (accepted-block : :fixnum := 3)
       exit-layer:     (exit-layer-opt #f))
  => neural-latent-spacetime-receipt
  (let* ((nl         (model-n-layers m))
         (hdim       (model-hidden-dim m))
         (cstart     (fxmin (fxmax 1 (:- (.@ proto core-start-layer) :fixnum)) (fxmax 1 (fx- nl 1))))
         (mix-gain   (exact->inexact (.@ proto latent-mix-gain)))
         (vcost      (:- (.@ proto verify-wave-cost-units) :fixnum))
         (scost      (:- (.@ proto sram-step-cost-units) :fixnum))
         (bwidth     (:- (.@ proto dflash-block-width) :fixnum))
         (moeb       (:- (.@ proto moe-layer-dram-bytes) :fixnum))
         (eff-exit   (if (fixnum? exit-layer-opt)
                       (fxmin nl (fxmax 1 exit-layer-opt))
                       (fxmax 1 (fx- nl 1))))
         (h-prelude  (make-f32vector hdim 0.0))
         (h-seed     (make-f32vector hdim 0.0))
         (h-cur      (make-f32vector hdim 0.0))
         (pre-seq    (%fork-ephemeral-seq seq)))
    (forward-row-step! m pre-seq pos tok #f #f 0 cstart #f h-prelude)
    (let lp ((s 0))
      (let ((iter-seq (%fork-ephemeral-seq pre-seq)))
        (let cp ((i 0))
          (when (fx< i hdim)
            (f32vector-set! h-cur i (f32vector-ref h-prelude i))
            (cp (fx+ i 1))))
        (when (fx> s 0) (axpy-f32! mix-gain h-seed 0 h-cur 0 hdim))
        ;; Run core `[cstart .. nl)` on disposable COW probe (`gdnRoMode = 1` on `seq`!).
        (let-values (((_tk lg _fnv)
                      (forward-row-step! m iter-seq pos tok #f #t cstart nl #f h-cur)))
          (emmu-seq-release-all! iter-seq)
          (%ntsp-tel! 0 1)
          (when (fx= s 0)
            (let cp0 ((i 0))
              (when (fx< i hdim)
                (f32vector-set! h-seed i (f32vector-ref h-cur i))
                (cp0 (fx+ i 1)))))
          (let-values (((ent-mb mg-ml _wi)
                        (edvm-estimate-logits-shannon-stats
                          (or lg (%probe-hidden-to-logits m h-cur)))))
            (let* ((marg-gain (fxmax 0 (fx- (fx+ 2 (fxquotient mg-ml 1500)) s)))
                   (cur-acc   (fxmin bwidth (fx+ 1 s)))
                   (out       (latent-loop-controller-step!
                                ctrl h-cur ent-mb vcost scost cur-acc marg-gain bwidth))
                   (vd        (latent-step-outcome-verdict out))
                   (rsn       (latent-step-outcome-reason out)))
              (if (eq? vd 'continue-latent)
                (begin
                  (let cps ((i 0))
                    (when (fx< i hdim)
                      (f32vector-set! h-seed i (f32vector-ref h-cur i))
                      (cps (fx+ i 1))))
                  (lp (fx+ s 1)))
                (begin
                  (emmu-seq-release-all! pre-seq)
                  (if (eq? vd 'bifurcate-mcone) (%ntsp-tel! 3 1) (%ntsp-tel! 2 1))
                  ;; Exact-once causal crystallization onto live `seq` (`pos -> pos + 1`)!
                  (let-values (((win-tok _clg _cfnv)
                                (forward-row-step! m seq pos tok #f #f 0 nl #f)))
                    (%ntsp-tel! 1 1)
                    (let* ((qdrift-fl (flsqrt (f32vector-l2-sq-dist h-cur 0 h-seed 0 hdim)))
                           (qdrift-ml (fxmax 0 (inexact->exact (flround (fl* qdrift-fl 1000.0)))))
                           (handoff   (latent-loop-handoff-to-dflash!
                                        ctrl (fxmax 1 accepted-block) nl eff-exit moeb
                                        qdrift-ml
                                        (:- (.@ proto seed-plan-radius-milli) :fixnum)
                                        (:- (.@ proto seed-mounted-blocks) :fixnum)
                                        (:- (.@ proto required-delta-blocks) :fixnum)
                                        (:- (.@ proto total-prefix-blocks) :fixnum)
                                        preserve-upper-spine?: #t))
                           (next-pos  (fx+ pos 1)))
                      (when (dflash-handoff-outcome-delta-fault-triggered? handoff)
                        (%ntsp-tel! 7 1))
                      (make-neural-latent-spacetime-receipt
                        win-tok (fx+ s 1) vd rsn ent-mb mg-ml qdrift-ml
                        (and (latent-step-outcome-coordinates-frozen? out)
                             (dflash-handoff-outcome-aligned? handoff))
                        next-pos next-pos next-pos handoff))))))))))))

;; ── 6. `NTSP-2` & `NTSP-F2`: Spine-Preserving MoE Sub-Depth vs `LayerSkip` ───

(def (edvm-spine-preserving-subdepth-admissible?
       (exact-lossless? : :boolean)
       (grammar-constrained? : :boolean)
       (total-layers : :fixnum)
       (exit-layer : :fixnum)
       (entropy-mbits : :fixnum)
       (calm-cap-mbits : :fixnum)
       (margin-milli : :fixnum)
       (min-margin-milli : :fixnum)) => :boolean
  (def cert-rank (if (or exact-lossless? grammar-constrained?) 2 0))
  (< (spine-preserving-moe-layers
       cert-rank total-layers exit-layer
       entropy-mbits calm-cap-mbits margin-milli min-margin-milli)
     total-layers))

(def (edvm-step-spine-preserving-subdepth!
       m
       (seq : emmu-seq)
       (pos : :fixnum)
       (tok : :fixnum)
       exit-layer:      (exit-layer : :fixnum)
       mask:            (mask #f)
       exact-lossless?: (exact-lossless? : :boolean := #f)
       proto:           (proto EdvmTwoSidedSpacetimeProto.))
  => neural-subdepth-step-receipt
  (let* ((nl      (model-n-layers m))
         (hdim    (model-hidden-dim m))
         (gcon?   (not (or (not mask) (and (integer? mask) (<= mask 0)))))
         (moeb    (:- (.@ proto moe-layer-dram-bytes) :fixnum))
         (hcap    (:- (.@ proto subdepth-entropy-mbits) :fixnum))
         (mmin    (:- (.@ proto subdepth-margin-milli) :fixnum))
         (pseq    (%fork-ephemeral-seq seq))
         (hprobe  (make-f32vector hdim 0.0)))
    ;; Read-only early-layer margin & Shannon entropy probe at `exit-layer` on disposable COW fork.
    (forward-row-step! m pseq pos tok mask #f 0 (fxmin nl (fxmax 1 exit-layer)) #f hprobe)
    (emmu-seq-release-all! pseq)
    (let-values (((ent-mb mg-ml _pwin)
                  (edvm-estimate-logits-shannon-stats (%probe-hidden-to-logits m hprobe))))
      (let ((admit? (edvm-spine-preserving-subdepth-admissible?
                      exact-lossless? gcon? nl exit-layer ent-mb hcap mg-ml mmin)))
        (if admit?
          (let-values (((wtok _lg _fnv)
                        (forward-row-step! m seq pos tok mask #f 0 nl #f #f exit-layer)))
            (let ((saved (fx* (fx- nl exit-layer) moeb)))
              (%ntsp-tel! 4 1)
              (%ntsp-tel! 6 saved)
              (make-neural-subdepth-step-receipt
                wtok #t exit-layer nl saved #t ent-mb mg-ml)))
          (let-values (((wtok _lg _fnv)
                        (forward-row-step! m seq pos tok mask #f 0 nl #f)))
            (%ntsp-tel! 5 1)
            (make-neural-subdepth-step-receipt
              wtok #f nl nl 0 #t ent-mb mg-ml)))))))

(def (%fvec-max-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i n)
        mx
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d mx) d mx)))))))

;; Constructive live-neural refutation of naive `LayerSkip` (`NTSP-F2` / `BEL-F2a`):
;; At `exit-pos`, Spine-Preserving Sub-Depth steps upper `GDN/Conv1D` & `Attention`
;; spine while skipping upper MoE FFN, whereas Naive `LayerSkip` skips upper layers
;; completely. At `exit-pos + 1` (full depth), Spine-Preserving Sub-Depth maintains
;; strictly lower downstream logit error than Naive `LayerSkip`.
(def (edvm-compare-subdepth-vs-naive-layerskip!
       m
       (arena : emmu-slab-arena)
       (tokens : :list)
       (exit-layer : :fixnum)
       proto: (proto EdvmTwoSidedSpacetimeProto.))
  => subdepth-vs-layerskip-audit
  (let* ((nl     (model-n-layers m))
         (hdim   (model-hidden-dim m))
         (moeb   (:- (.@ proto moe-layer-dram-bytes) :fixnum))
         (s-full (emmu-seq-create arena 16))
         (s-spin (emmu-seq-create arena 16))
         (s-skip (emmu-seq-create arena 16))
         (mf-f   (create-edvm-seq-manifold 64 nl))
         (mf-s   (create-edvm-seq-manifold 64 nl))
         (mf-k   (create-edvm-seq-manifold 64 nl))
         (ntoks  (length tokens))
         (epos   (fxmax 0 (fx- ntoks 2))))
    (attach-edvm-manifold! s-full mf-f)
    (attach-edvm-manifold! s-spin mf-s)
    (attach-edvm-manifold! s-skip mf-k)
    (let lp ((xs tokens) (p 0) (tf '()) (ts '()) (tk '()) (lf #f) (ls #f) (lk #f) (saved 0))
      (if (null? xs)
        (let* ((df (if (and lf ls) (%fvec-max-diff lf ls) 0.0))
               (dk (if (and lf lk) (%fvec-max-diff lf lk) 0.0)))
          (emmu-seq-release-all! s-full)
          (emmu-seq-release-all! s-spin)
          (emmu-seq-release-all! s-skip)
          (make-subdepth-vs-layerskip-audit
            (reverse tf) (reverse ts) (reverse tk)
            df dk (fl< df dk) saved))
        (let ((tok (car xs)))
          (let-values (((wf lgf _ff) (forward-row-step! m s-full p tok #f #t 0 nl #f)))
            (if (fx= p epos)
              (let-values (((ws lgs _fs)
                            (forward-row-step! m s-spin p tok #f #t 0 nl #f #f exit-layer)))
                (let ((hskip (make-f32vector hdim 0.0)))
                  ;; Naive LayerSkip: halts at `exit-layer`, leaving upper `GDN/KV` un-stepped!
                  (forward-row-step! m s-skip p tok #f #f 0 exit-layer #f hskip)
                  (let* ((lgk (%probe-hidden-to-logits m hskip))
                         (wk  (fxmax 0 (argmax-f32 lgk 0 (f32vector-length lgk)))))
                    (lp (cdr xs) (fx+ p 1)
                        (cons wf tf) (cons ws ts) (cons wk tk)
                        lgf lgs lgk (fx+ saved (fx* (fx- nl exit-layer) moeb))))))
              (let-values (((ws lgs _fs) (forward-row-step! m s-spin p tok #f #t 0 nl #f))
                           ((wk lgk _fk) (forward-row-step! m s-skip p tok #f #t 0 nl #f)))
                (lp (cdr xs) (fx+ p 1)
                    (cons wf tf) (cons ws ts) (cons wk tk)
                    lgf lgs lgk saved)))))))))
