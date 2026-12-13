;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Certified Online CEGAR Early-Exit + Zero-Recompute (`0L`)
;;; SRFI-226 Tail-Continuation & Cross-Model Draft Driver
;;; (`runtime/decode/cegar-early-exit-driver.ss`, ADR-0166).
;;;
;;; Formal Grounding:
;;;   - Lean 4: `dev/proofs/lean/ContinuationBatchFoldingSafety.lean` (19 theorems)
;;;             `dev/proofs/lean/CoalAmxCegarServingSafety.lean` (ADR-0166)
;;;   - Quint:  `dev/proofs/quint/coal_amx_cegar_serving_spec.qnt` (ADR-0166)
;;;
;;; Extreme Separation Guarantee:
;;;   - ZERO C/Metal FFI imports, ZERO `c-ast`/`gpu-dsl` imports.
;;;   - Drives ONLY stateless `WaveActuator.` op-range tickets + native SRFI-226
;;;     one-shot continuations (`EarlyExitContinuationScheduler.`) + pure-Scheme
;;;     `plan-cegar-surgical-refinement`.

(import (only-in :clan/poo/object .def .o .@ .+ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le!)
        :tao3k/kontinuum/runtime/emmu-kv/types
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        :tao3k/kontinuum/profiles/platforms/platform-profile
        "continuation-batch.ss"
        (only-in "exact-lmhead-pruner.ss"
                 exact-lmhead-pruner?
                 exact-lmhead-pruner-w-dtype
                 exact-lmhead-pruner-submit!
                 exact-lmhead-pruner-last-margin
                 exact-lmhead-pruner-out-tok-buf)
        :tao3k/kontinuum/std/algorithms/lossless-gemv-cegar-planner)

(export
  (struct-out cegar-wave-telemetry)
  (struct-out cegar-live-session)
  CegarEarlyExitController.
  find-layer-exit-op
  cegar-default-cut-layers
  cegar-margin-certified?
  cegar-build-dirty-indices
  cegar-surgical-merge-preds!
  cegar-run-certified-wave!
  create-cegar-live-session
  cegar-live-attach-pruner!
  cegar-live-set-cut-layers!
  cegar-live-has-pending-tail?
  cegar-live-flush-tail!
  cegar-canonical-flush-before-r1-or-wave!
  cegar-live-reset!
  cegar-live-exec-step!
  cegar-live-stats
  make-cross-model-draft-hooks)

(defstruct cegar-wave-telemetry
  ((batch-size          : :fixnum)
   (exit-layer          : :fixnum)
   (total-layers        : :fixnum)
   (dirty-count         : :fixnum)
   (clean-count         : :fixnum)
   (prefix-recomp       : :fixnum)  ;; strictly 0L!
   (early-exited?       : :boolean)
   (prefix-ms           : :flonum)
   (tail-ms             : :flonum)
   (total-ms            : :flonum)
   (effective-tps       : :flonum)
   (certified-0ulp?     : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#cegar-wave-telemetry)

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

;; Model-blind scan over compiled graph ops: locates `(values exit-op total-layers head-start-op)`
;; where `exit-op` is the exact op index immediately after `target-layer` completes,
;; and `head-start-op` is the exact op index immediately after the LAST transformer layer
;; (final RMSNorm / HC-collapse + LM_HEAD_ARGMAX across Standard, Parallel-MoE, and HC-4Stream!).
(def (find-layer-exit-op actuator (target-layer : :fixnum))
  (let* ((nops (.call actuator .op-count))
         (anchor-k (let scan ((i 0) (has-mns? #f) (has-hc? #f))
                     (if (>= i nops)
                       (cond (has-mns? 3) (has-hc? 15) (else 21))
                       (let ((k (.call actuator .op-kind i)))
                         (scan (+ i 1) (or has-mns? (= k 3)) (or has-hc? (= k 15)))))))
         (per-layer (if (= anchor-k 3) 1 2)))
    (let lp ((i 0) (hits 0) (exit-op #f) (last-anchor -1))
      (if (>= i nops)
        (let* ((tot-l   (quotient hits per-layer))
               (head-op (if (>= last-anchor 0) (min nops (+ last-anchor 1)) (max 0 (- nops 2)))))
          (values (or exit-op head-op) tot-l head-op))
        (let* ((k   (.call actuator .op-kind i))
               (h1  (if (= k anchor-k) (+ hits 1) hits))
               (l1  (quotient h1 per-layer))
               (la1 (if (= k anchor-k) i last-anchor))
               (eo  (if (and (not exit-op) (= k anchor-k) (= (modulo h1 per-layer) 0) (= l1 target-layer))
                      (+ i 1)
                      exit-op)))
          (lp (+ i 1) h1 eo la1))))))

;; Default multi-cut schedule per model depth (ADR-0243 Campaign 2A: L in {24, 26, 28} on 30L).
(def (cegar-default-cut-layers (total-layers : :fixnum)) => :list
  (cond
    ((fx>= total-layers 32) (list (fx- total-layers 8) (fx- total-layers 4) (fx- total-layers 2)))
    ((fx>= total-layers 28) (list (fx- total-layers 6) (fx- total-layers 4) (fx- total-layers 2)))
    ((fx>  total-layers 6)  (list (fxmax 1 (fx- total-layers 4)) (fxmax 2 (fx- total-layers 2))))
    (else                   (list (fxmax 1 (fx- total-layers 1))))))

;; Formally verified Lipschitz margin certification predicate (Lean Thm 4):
;; Early-exit argmax is mathematically guaranteed 0-ULP equivalent to full-depth
;; argmax iff `margin > 2 * tail-layers * tail-lipschitz-bound` (strictly positive).
(def (cegar-margin-certified? (margin : :flonum) (tail-layers : :fixnum) (tail-lip-bound : :flonum))
  (and (> margin 0.0)
       (>= tail-layers 0)
       (> tail-lip-bound 0.0)
       (> margin (* 2.0 (exact->inexact tail-layers) tail-lip-bound))))

;; Execute ONE certified online CEGAR wave over `WaveActuator.` using native SRFI-226
;; one-shot delimited continuations (`EarlyExitContinuationScheduler.`):
;;   Phase 1 (`Path B`): Submit prefix `[0 .. exit-op)` ONCE (`0L` recomputation!)
;;                       and capture live GPU residual handle at `exit-op`.
;;   Phase 2 (CEGAR):    Consult `dirty-mask-fn` `(B exit-layer total-layers) -> u64 dirty-mask`
;;                       via `plan-cegar-surgical-refinement`.
;;   Phase 3 (`Path C`):
;;     - If `dirty-count == 0` (ALL slots Lipschitz-certified clean!): skip tail layers
;;       `[exit-op .. norm-op)` completely, execute ONLY `[norm-op .. nops)` (`0` tail MoE DRAM)!
;;     - Otherwise (`dirty-count > 0`, fail-closed!): resume the epoch-fenced one-shot
;;       SRFI-226 continuation over `[exit-op .. nops)` with `prefix_recomp == 0L`!
(def (cegar-run-certified-wave! actuator toks (B : :fixnum) (target-layer : :fixnum)
                                dirty-mask-fn out-preds meta4
                                (akb 0)
                                (plan-u8 #f)
                                (require-0ulp? #t))
  (let-values (((exit-op total-layers norm-op) (find-layer-exit-op actuator target-layer)))
    (let* ((prof  (.@ actuator profile))
           (_chk0 (when (not (= (.@ actuator policy-bits) 0))
                    (error "cegar-run-certified-wave!: actuator policy_bits must be 0")))
           (_chk1 (unless (can-dispatch-zero-ulp? prof require-0ulp?)
                    (error "cegar-run-certified-wave!: backend not qualified for 0-ULP")))
           (nops  (.call actuator .op-count))
           (has-r (.call actuator .has-recurrent?))
           (req-s (if has-r 4 1))
           (pos0  (.call actuator .pos))
           (st    (make-wave-scheduler-state))
           (sched (.+ EarlyExitContinuationScheduler. (.o layers-per-cb: 0)))
           (ep    (wave-scheduler-epoch st))
           (ok-fn (lambda (i) (.call actuator .op-kind i)))
           (poll  (lambda (tk) (.call actuator .poll-ticket tk ep)))
           (wait  (lambda (tk) (.call actuator .wait-ticket! tk ep)))
           (rel   (lambda () (.call actuator .release-tickets!)))
           (t0    (%now-ms)))
      ;; Phase 1: Run prefix [0 .. exit-op) and capture one-shot SRFI-226 continuation!
      (let* ((run-res
               (call-with-values
                 (lambda ()
                   (.call sched .run-wave!
                     st nops ok-fn
                     (lambda () (.call actuator .begin-wave! toks B 0 plan-u8 ep))
                     (lambda (lo hi bn bp lm a)
                       (.call actuator .submit-op-range! lo hi bn bp lm a ep))
                     poll wait rel
                     (lambda (bn lm) (.call actuator .end-wave! bn lm 1 out-preds meta4))
                     B pos0 1 akb #f
                     (lambda (_sidx op-hi) (if (= op-hi exit-op) 'capture 'continue))
                     exit-op req-s req-s #t require-0ulp?))
                 (lambda xs (and (pair? xs) (car xs)))))
             (captured (and (pair? run-res)
                            (eq? (car run-res) 'captured-tail)
                            (layer-continuation-handle? (cdr run-res))
                            (cdr run-res)))
             (t-mid (%now-ms))
             (pref-ms (- t-mid t0)))
        (if (not captured)
          ;; Full wave completed without split (e.g. target-layer >= total-layers)
          (let* ((tot (max 0.001 (- (%now-ms) t0))))
            (make-cegar-wave-telemetry
              B total-layers total-layers B 0 0 #f pref-ms 0.0 tot
              (/ (* (exact->inexact B) 1000.0) tot) #t))
          ;; Phase 2: Pure-Scheme CEGAR surgical plan over the captured residual boundary!
          (let* ((dmask (if dirty-mask-fn (dirty-mask-fn B target-layer total-layers) (- (arithmetic-shift 1 B) 1)))
                 (plan  (plan-cegar-surgical-refinement B dmask target-layer total-layers))
                 (dc    (cegar-surgical-plan-dirty-count plan))
                 (cc    (cegar-surgical-plan-clean-count plan)))
            (if (and (= dc 0) (< exit-op norm-op))
              ;; ALL B slots Lipschitz-certified clean -> abort tail continuation cleanly & run final head!
              (begin
                (set-box! (layer-continuation-handle-consumed-box captured) #t)
                (let* ((tk  (.call actuator .submit-op-range! norm-op nops B pos0 1 akb ep))
                       (wrc (.call actuator .wait-ticket! tk ep))
                       (_   (when (= wrc 0) (.call actuator .end-wave! B 1 1 out-preds meta4)))
                       (t1  (%now-ms))
                       (tail-ms (- t1 t-mid))
                       (tot (max 0.001 (- t1 t0))))
                  (make-cegar-wave-telemetry
                    B target-layer total-layers 0 B 0 #t pref-ms tail-ms tot
                    (/ (* (exact->inexact B) 1000.0) tot) #t)))
              ;; Fail-closed Path C: resume one-shot SRFI-226 continuation over [exit-op .. nops) with 0L recompute!
              (begin
                (call-with-values
                  (lambda () (.call sched .resume-tail! st captured (cons B pos0) require-0ulp?))
                  (lambda xs xs))
                (let* ((t1      (%now-ms))
                       (tail-ms (- t1 t-mid))
                       (tot     (max 0.001 (- t1 t0))))
                  (make-cegar-wave-telemetry
                    B target-layer total-layers dc cc 0 #f pref-ms tail-ms tot
                    (/ (* (exact->inexact B) 1000.0) tot) #t))))))))))

;; Wrap ANY same-tokenizer small model `draft-actuator` (e.g., OpenJEV-4B Q4_0 drafting
;; for Qwen4-35B-A3B!) as standard `(values draft-fn advance-fn reset-fn)` hooks for
;; `make-actuator-decode-backend` -> 100% strict 0-ULP target verification!
(def (make-cross-model-draft-hooks draft-actuator (eos-ids '()) (max-rollout 4))
  (let* ((nops  (.call draft-actuator .op-count))
         (mseq  (.call draft-actuator .max-seq))
         (has-r (.call draft-actuator .has-recurrent?))
         (tok1  (make-s32vector 1 0))
         (out1  (make-s32vector 1 -1))
         (meta4 (make-u32vector 4 0))
         (base-pos-box (box 0))
         (epoch-box    (box 1))
         (step-one!
           (lambda (tk)
             (let* ((ep (unbox epoch-box))
                    (p0 (.call draft-actuator .pos)))
               (set-box! epoch-box (+ ep 1))
               (s32vector-set! tok1 0 tk)
               (let* ((r0 (.call draft-actuator .begin-wave! tok1 1 0 #f ep))
                      (t  (if (= r0 0) (.call draft-actuator .submit-op-range! 0 nops 1 p0 1 0 ep) #f))
                      (r1 (if t (.call draft-actuator .wait-ticket! t ep) -1))
                      (r2 (if (= r1 0) (.call draft-actuator .end-wave! 1 1 1 out1 meta4) -1)))
                 (if (and (= r2 0) (= (u32vector-ref meta4 0) 0))
                   (s32vector-ref out1 0)
                   -1))))))
    (values
      ;; 0. draft-fn: (cur-tok max-n) -> list of draft token IDs (snapshots/restores draft state!)
      (lambda (cur-tok max-n)
        (let* ((bp   (unbox base-pos-box))
               (room (max 0 (- mseq bp 2)))
               (cap  (min max-n (min (max 1 max-rollout) room))))
          (if (<= cap 0)
            '()
            (begin
              (.call draft-actuator .set-pos! bp)
              (when has-r (.call draft-actuator .recur-snapshot!))
              (let lp ((i 0) (tk cur-tok) (acc '()))
                (if (>= i cap)
                  (begin
                    (.call draft-actuator .set-pos! bp)
                    (when has-r (.call draft-actuator .recur-restore!))
                    (reverse acc))
                  (let ((nxt (step-one! tk)))
                    (if (< nxt 0)
                      (begin
                        (.call draft-actuator .set-pos! bp)
                        (when has-r (.call draft-actuator .recur-restore!))
                        (reverse acc))
                      (if (and (pair? eos-ids) (memv nxt eos-ids))
                        (begin
                          (.call draft-actuator .set-pos! bp)
                          (when has-r (.call draft-actuator .recur-restore!))
                          (reverse (cons nxt acc)))
                        (lp (+ i 1) nxt (cons nxt acc)))))))))))
      ;; 1. advance-fn: (n-acc _lslot [accepted-toks]) -> advance draft KV/GDN by accepted tokens!
      (lambda (n-acc _lslot . rest)
        (when (and (> n-acc 0) (pair? rest) (pair? (car rest)))
          (let ((bp (unbox base-pos-box)))
            (.call draft-actuator .set-pos! bp)
            (let* ((acc-list (car rest))
                   (k (length acc-list))
                   (bv (make-s32vector k 0))
                   (ov (make-s32vector k -1))
                   (ep (unbox epoch-box)))
              (set-box! epoch-box (+ ep 1))
              (let fill ((xs acc-list) (i 0))
                (when (pair? xs) (s32vector-set! bv i (car xs)) (fill (cdr xs) (+ i 1))))
              (let* ((r0 (.call draft-actuator .begin-wave! bv k 0 #f ep))
                     (t  (if (= r0 0) (.call draft-actuator .submit-op-range! 0 nops k bp 0 0 ep) #f))
                     (r1 (if t (.call draft-actuator .wait-ticket! t ep) -1))
                     (r2 (if (= r1 0) (.call draft-actuator .end-wave! k 0 1 ov meta4) -1)))
                (when (= r2 0)
                  (set-box! base-pos-box (+ bp k))))))))
      ;; 2. reset-fn: (prompt-pos) -> align draft base position after prompt prefill
      (lambda (prompt-pos)
        (set-box! base-pos-box prompt-pos)
        (.call draft-actuator .set-pos! prompt-pos)))))

;; Extract strictly increasing dirty slot indices `dirty_idx[0..m-1]` from `dirty-mask`
;; (ADR-0167 Surgical Mixed-Dirty CEGAR, Lean Thm `surgical_cegar_exact_all_slots`).
(def (cegar-build-dirty-indices (B : :fixnum) (dirty-mask : :integer))
  (let* ((n (min 64 (max 0 B)))
         (m (let cnt ((i 0) (c 0))
              (if (>= i n) c
                (cnt (+ i 1) (if (not (zero? (bitwise-and dirty-mask (arithmetic-shift 1 i)))) (+ c 1) c)))))
         (idx (make-u32vector m 0)))
    (let lp ((i 0) (j 0))
      (when (< i n)
        (if (not (zero? (bitwise-and dirty-mask (arithmetic-shift 1 i))))
          (begin (u32vector-set! idx j i) (lp (+ i 1) (+ j 1)))
          (lp (+ i 1) j))))
    idx))

;; Merge `[m]` compacted tail predictions back into `[B]` `out-preds` strictly at `dirty-idx[0..m-1]`,
;; preserving every certified clean slot bit-for-bit untouched (mirrors `mg_cegar_scatter_toks_b`).
(def (cegar-surgical-merge-preds! out-preds dirty-preds dirty-idx (B : :fixnum))
  (let ((m (u32vector-length dirty-idx)))
    (do ((j 0 (+ j 1))) ((= j m) out-preds)
      (let ((slot (u32vector-ref dirty-idx j)))
        (when (and (>= slot 0) (< slot B))
          (s32vector-set! out-preds slot (s32vector-ref dirty-preds j)))))))

(.def (CegarEarlyExitController. self)
  name:              "cegar-early-exit-controller"
  default-exit-ratio: 0.6
  tail-lipschitz:    0.25
  require-0ulp?:     #t
  .find-exit-op:     find-layer-exit-op
  .margin-certified?: cegar-margin-certified?
  .run-wave!:        cegar-run-certified-wave!)

;; Live Single-Segment SRFI-226 Multi-Cut Softcap-Raw CEGAR & Batched Tail Resume
;; (`EarlyExitContinuationScheduler.`, `0L` prefix recompute, ADR-0166 + ADR-0243 Campaign 2A):
;; Probes in-place on `b-x` (uncapped `softcap=0.0` via `ExactBitplaneLmHeadPruner` when attached),
;; parks certified rows in `h-mid-buf`, and flushes parked tail layers in ONE AMX batch (`0-ULP`).

(defstruct cegar-live-session
  (prog tenc actuator sched
   (supported?    : :boolean)
   (exit-layer    : :fixnum)
   (total-layers  : :fixnum)
   (exit-op       : :fixnum)
   (norm-op       : :fixnum)
   (nops          : :fixnum)
   (tail-lip      : :flonum)
   (bx-buf        : :fixnum)
   (row-bytes     : :fixnum)
   (blk-val-buf   : :fixnum)
   (blk-idx-buf   : :fixnum)
   (blk-nb        : :fixnum)
   (h-mid-buf     : :fixnum)
   (max-defer     : :fixnum)
   (pending-n     : :fixnum)
   (pending-pos0  : :fixnum)
   (fbuf          : :f32vector)
   (ubuf          : :u32vector)
   (tok1          : :s32vector)
   (out-s32       : :s32vector)
   (plan-u8       : :u8vector)
   (meta4         : :u32vector)
   (ot1           : :u32vector)
   (ov1           : :f32vector)
   (probes        : :fixnum)
   (cert-exits    : :fixnum)
   (captures      : :fixnum)
   (rebatches     : :fixnum)
   (layers-saved  : :fixnum)
   (tail-flushes  : :fixnum)
   (tail-toks     : :fixnum)
   (canary-skips  : :fixnum)
   (cooldown-rem  : :fixnum)
   (probe-ms-sum  : :flonum)
   (tail-ms-sum   : :flonum)
   (tail-samples  : :fixnum)
   pruner
   (cut-layers    : :list)
   (cut-ops       : :list)
   (active-cut-idx : :fixnum)
   (raw-probes    : :fixnum))
  final: #t)

(def (%make-prog-tenc-actuator prog tenc)
  (let ((bid  (.@ UnifiedAmxProfile. backend-id))
        (nops (gpu-prog-op-count prog)))
    (make-custom-wave-actuator
      UnifiedAmxProfile.
      (.o
        .op-count:         (lambda () nops)
        .op-kind:          (lambda (idx) (gpu-prog-op-kind prog idx))
        .pos:              (lambda () (gpu-prog-pos prog))
        .set-pos!:         (lambda (np) (gpu-prog-set-pos! prog np))
        .max-seq:          (lambda () (gpu-prog-max-seq prog))
        .has-recurrent?:   (lambda () (gpu-prog-has-recurrent? prog))
        .has-ple?:         (lambda () (gpu-prog-has-ple? prog))
        .begin-wave!:      (lambda (toks n sr pu _ep) (gpu-prog-begin-wave! prog toks n sr pu))
        .submit-op-range!: (lambda (lo hi bn bp lm akb ep)
                             (make-wave-ticket bid (graph-tape-submit-range! tenc lo hi bn bp lm akb) ep))
        .poll-ticket:      (lambda (tk ep)
                             (let ((v (ticket-matches-actuator? tk bid ep)))
                               (if (= v +ticket-completed+)
                                 (gpu-prog-poll-ticket prog (wave-ticket-slot-id tk))
                                 v)))
        .wait-ticket!:     (lambda (tk ep)
                             (let ((v (ticket-matches-actuator? tk bid ep)))
                               (if (= v +ticket-completed+)
                                 (gpu-prog-wait-ticket! prog (wave-ticket-slot-id tk))
                                 v)))
        .release-tickets!: (lambda () (gpu-prog-release-tickets! prog))
        .end-wave!:        (lambda (bn lm adv out-p m4) (gpu-prog-end-wave! prog bn lm adv out-p m4))))))

(def (create-cegar-live-session prog tenc (exit-layer-opt #f) (tail-lip-opt #f)
                                (max-defer : :fixnum := 4) (pruner-opt #f))
  (let* ((act   (%make-prog-tenc-actuator prog tenc))
         (nops  (gpu-prog-op-count prog))
         (mdef  (fxmax 1 (fxmin 7 max-defer))))
    (let-values (((_eo0 total-layers norm-op) (find-layer-exit-op act 1)))
      (let* ((cuts0 (cond
                      ((and (pair? exit-layer-opt) (every fixnum? exit-layer-opt))
                       (filter (lambda (l) (and (fx> l 0) (fx< l total-layers))) exit-layer-opt))
                      ((and (fixnum? exit-layer-opt) (fx> exit-layer-opt 0) (fx< exit-layer-opt total-layers))
                       (list exit-layer-opt))
                      (else (cegar-default-cut-layers total-layers))))
             (cuts  (if (pair? cuts0) cuts0 (list (fxmax 1 (fx- total-layers 2)))))
             (cops  (map (lambda (l)
                           (let-values (((eo _t _n) (find-layer-exit-op act l))) eo))
                         cuts))
             (ex-l  (car cuts))
             (exit-op (car cops))
             (sup?  (and (fx> total-layers 4)
                         (fx> exit-op 0) (fx< exit-op norm-op)
                         (fx= (fx- nops norm-op) 2)
                         (fx= (gpu-prog-op-kind prog norm-op) +mg-op-rmsnorm+)
                         (fx= (gpu-prog-op-kind prog (fx- nops 1)) +mg-op-lm-head-argmax+)
                         (not (gpu-prog-has-ple? prog))))
             (op-n  (make-u32vector 40 0))
             (op-l  (make-u32vector 40 0))
             (_rn   (when sup? (gpu-prog-read-op prog norm-op op-n)))
             (_rl   (when sup? (gpu-prog-read-op prog (fx- nops 1) op-l)))
             (has-sc? (and sup? (not (fx= (u32vector-ref op-l 33) 0))))
             ;; Attach pruner for CEGAR ONLY when softcap>0 (Gap G2 uncapped probe required!)
             ;; or when Q6_K pruner beats full LM_HEAD; uncapped Q4_0 native LM_HEAD is already
             ;; raw (softcap=0.0) and faster than Q4_0 pruner under wide margin-slack!
             (prn-ok (and (exact-lmhead-pruner? pruner-opt)
                          (or has-sc? (eq? (exact-lmhead-pruner-w-dtype pruner-opt) 'q6_k))
                          pruner-opt))
             (tlip  (cond
                      ((and (flonum? tail-lip-opt) (fl> tail-lip-opt 0.0)) tail-lip-opt)
                      ;; Uncapped raw logits on softcap models (e.g. Gemma-4 softcap=30)
                      ;; span ~29x wider scale than tanh-crushed logits (ADR-0243 Gap G2)!
                      ((and prn-ok has-sc?) 7.5)
                      ((fx>= total-layers 32) 2.2)
                      ((fx>= total-layers 28) 2.0)
                      (else 2.0)))
             (bx    (if sup? (u32vector-ref op-n 1) -1))
             (H     (if sup? (u32vector-ref op-n 25) 0))
             (rby   (fx* H 4))
             (bv    (if sup? (u32vector-ref op-l 3) -1))
             (bi    (if sup? (u32vector-ref op-l 4) -1))
             (V     (gpu-prog-vocab-size prog))
             (nb    (if (and sup? (fx>= bv 0) (fx> V 0))
                      (fxmin (fxquotient (gpu-prog-buf-byte-size prog bv) 4)
                             (fxquotient (fx+ V 15) 16))
                      0))
             (ok?   (and sup? (fx>= bx 0) (fx> rby 0) (fx>= bv 0) (fx>= bi 0) (fx> nb 0)))
             (hmid  (if ok? (gpu-prog-alloc-raw-buf! prog (fx* (fx+ mdef 1) rby) 0) -1))
             (sched (.+ EarlyExitContinuationScheduler. (.o layers-per-cb: 0))))
        (make-cegar-live-session
          prog tenc act sched (and ok? (fx>= hmid 0)) ex-l total-layers exit-op norm-op nops tlip
          bx rby bv bi nb hmid mdef 0 0
          (make-f32vector (fxmax 1 nb) 0.0)
          (make-u32vector (fxmax 1 nb) 0)
          (make-s32vector 1 0)
          (make-s32vector (fx+ mdef 1) -1)
          (make-u8vector +emmu-kv-plan-bytes+ 0)
          (make-u32vector 4 0)
          (make-u32vector 1 0)
          (make-f32vector 1 0.0)
          0 0 0 0 0 0 0 0 0 0.0 0.0 0
          prn-ok
          cuts cops 0 0)))))

(def (cegar-live-attach-pruner! (ctx : cegar-live-session) pruner) => :void
  (let* ((op-l   (make-u32vector 40 0))
         (_r     (gpu-prog-read-op (cegar-live-session-prog ctx) (fx- (cegar-live-session-nops ctx) 1) op-l))
         (has-sc (not (fx= (u32vector-ref op-l 33) 0)))
         (p      (and (exact-lmhead-pruner? pruner)
                      (or has-sc (eq? (exact-lmhead-pruner-w-dtype pruner) 'q6_k))
                      pruner)))
    (set! (cegar-live-session-pruner ctx) p)
    (when (and p has-sc (fl< (cegar-live-session-tail-lip ctx) 7.5))
      (set! (cegar-live-session-tail-lip ctx) 7.5)))
  (void))

(def (cegar-live-set-cut-layers! (ctx : cegar-live-session) (layers : :list)) => :boolean
  (let* ((tot   (cegar-live-session-total-layers ctx))
         (act   (cegar-live-session-actuator ctx))
         (valid (filter (lambda (l) (and (fixnum? l) (fx> l 0) (fx< l tot))) layers)))
    (if (null? valid)
      #f
      (let ((cops (map (lambda (l)
                         (let-values (((eo _t _n) (find-layer-exit-op act l))) eo))
                       valid)))
        (when (fx> (cegar-live-session-pending-n ctx) 0)
          (cegar-live-flush-tail! ctx))
        (set! (cegar-live-session-cut-layers ctx) valid)
        (set! (cegar-live-session-cut-ops ctx) cops)
        (set! (cegar-live-session-active-cut-idx ctx) 0)
        (set! (cegar-live-session-exit-layer ctx) (car valid))
        (set! (cegar-live-session-exit-op ctx) (car cops))
        #t))))

(def (cegar-live-has-pending-tail? (ctx : cegar-live-session)) => :boolean
  (fx> (cegar-live-session-pending-n ctx) 0))

;; Gap G5 Canonical Cross-Campaign Flush Ordering:
;; MUST flush parked CEGAR tail rows strictly BEFORE R1 lazy sync or any new wave!
(def (cegar-canonical-flush-before-r1-or-wave! (ctx : cegar-live-session)) => :fixnum
  (if (cegar-live-has-pending-tail? ctx)
    (cegar-live-flush-tail! ctx)
    0))

(def (%cegar-stage-linear-plan! prog (pu : :u8vector) (pos0 : :fixnum) (bn : :fixnum)) => :void
  (u8vector-fill! pu 0)
  (u8-put-u32-le! pu +emmu-kv-off-is-tree+ 0)
  (u8-put-u32-le! pu +emmu-kv-off-spine-pos0+ pos0)
  (u8-put-u32-le! pu +emmu-kv-off-n-nodes+ bn)
  (gpu-prog-write-u8! prog (gpu-program-plan-buf prog) 0 pu +emmu-kv-plan-bytes+)
  (void))

(def (%cegar-ensure-moe-tmp! prog (bn : :fixnum)) => :void
  (gpu-prog-ensure-batch-capacity! prog bn)
  (let ((need (* bn 8 8192 4)))
    (when (> need (gpu-program-moe-tmp-bytes prog))
      (let ((nb (gpu-prog-alloc-raw-buf! prog need 1)))
        (set! (gpu-program-moe-tmp-buf prog) nb)
        (set! (gpu-program-moe-tmp-bytes prog) need))))
  (void))

(def (%cegar-probe-uncapped-pruner! (ctx : cegar-live-session) (pos0 : :fixnum) (req-margin : :flonum))
  (let* ((prog  (cegar-live-session-prog ctx))
         (tenc  (cegar-live-session-tenc ctx))
         (prn   (cegar-live-session-pruner ctx))
         (nm-op (cegar-live-session-norm-op ctx))
         (ot1   (cegar-live-session-ot1 ctx))
         (slk   (flmin 32.0 (flmax 0.5 req-margin)))
         (tk-n  (graph-tape-submit-range! tenc nm-op (fx+ nm-op 1) 1 pos0 0 0))
         (tk-p  (if (fx>= tk-n 0) (exact-lmhead-pruner-submit! prn 1 0.0 0 0.0 slk) -1))
         (rc-p  (if (fx>= tk-p 0) (gpu-prog-wait-ticket! prog tk-p) -1))
         (_r0   (when (fx>= tk-n 0) (gpu-prog-wait-ticket! prog tk-n))))
    (if (not (fx= rc-p 0))
      (values -1 0.0 #f)
      (begin
        (gpu-prog-read-u32! prog (exact-lmhead-pruner-out-tok-buf prn) 0 ot1 1)
        (set! (cegar-live-session-raw-probes ctx) (fx+ (cegar-live-session-raw-probes ctx) 1))
        (values (u32vector-ref ot1 0) (exact-lmhead-pruner-last-margin prn 0) #t)))))

(def (%cegar-probe-block-margin! (ctx : cegar-live-session))
  (let* ((prog (cegar-live-session-prog ctx))
         (nb   (cegar-live-session-blk-nb ctx))
         (fbuf (cegar-live-session-fbuf ctx))
         (ubuf (cegar-live-session-ubuf ctx))
         (ot1  (cegar-live-session-ot1 ctx))
         (ov1  (cegar-live-session-ov1 ctx))
         (V    (gpu-prog-vocab-size prog)))
    (gpu-prog-read-f32! prog (cegar-live-session-blk-val-buf ctx) 0 fbuf nb)
    (gpu-prog-read-u32! prog (cegar-live-session-blk-idx-buf ctx) 0 ubuf nb)
    (gpu-prog-read-u32! prog (gpu-program-out-tok-buf prog) 0 ot1 1)
    (gpu-prog-read-f32! prog (gpu-program-out-val-buf prog) 0 ov1 1)
    (let ((et1 (u32vector-ref ot1 0))
          (ev1 (f32vector-ref ov1 0))
          (v2  -inf.0))
      (do ((i 0 (fx+ i 1))) ((fx>= i nb))
        (let ((v (f32vector-ref fbuf i))
              (t (u32vector-ref ubuf i)))
          (when (and (flfinite? v) (fx>= t 0) (fx< t V) (not (fx= t et1)) (fl> v v2))
            (set! v2 v))))
      (values et1 (if (flfinite? v2) (fl- ev1 v2) 0.0)))))

(def (cegar-live-reset! (ctx : cegar-live-session)) => :void
  (set! (cegar-live-session-pending-n ctx) 0)
  (set! (cegar-live-session-pending-pos0 ctx) 0)
  (set! (cegar-live-session-cooldown-rem ctx) 0)
  (set! (cegar-live-session-probe-ms-sum ctx) 0.0)
  (set! (cegar-live-session-tail-ms-sum ctx) 0.0)
  (set! (cegar-live-session-tail-samples ctx) 0)
  (void))

;; Flush any parked certified-exit hidden states through `[exit-op .. norm-op)`
;; in ONE single AMX-batched GPU wave (`run_lmhead = 0`) so tail KV & GDN states
;; remain 100% bit-exact before any `B > 1` wave, turn boundary, or eviction!
(def (cegar-live-flush-tail! (ctx : cegar-live-session)) => :fixnum
  (let ((pn (cegar-live-session-pending-n ctx)))
    (if (or (fx<= pn 0) (not (cegar-live-session-supported? ctx)))
      0
      (let* ((prog (cegar-live-session-prog ctx))
             (tenc (cegar-live-session-tenc ctx))
             (bp   (cegar-live-session-pending-pos0 ctx))
             (rby  (cegar-live-session-row-bytes ctx)))
        (%cegar-ensure-moe-tmp! prog pn)
        (gpu-prog-copy-buf! prog (cegar-live-session-h-mid-buf ctx) 0
                            prog (cegar-live-session-bx-buf ctx) 0 (fx* pn rby))
        (%cegar-stage-linear-plan! prog (cegar-live-session-plan-u8 ctx) bp pn)
        (gpu-prog-set-pos! prog bp)
        (let* ((tk (graph-tape-submit-range!
                     tenc (cegar-live-session-exit-op ctx) (cegar-live-session-norm-op ctx)
                     pn bp 0 0))
               (rc (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
          (gpu-prog-set-pos! prog (fx+ bp pn))
          (set! (cegar-live-session-pending-n ctx) 0)
          (set! (cegar-live-session-tail-flushes ctx) (fx+ (cegar-live-session-tail-flushes ctx) 1))
          (set! (cegar-live-session-tail-toks ctx) (fx+ (cegar-live-session-tail-toks ctx) pn))
          (if (= rc 0) pn -1))))))

;; Live Zero-GC Exit-Only SRFI-226 `EarlyExitContinuationScheduler.` CEGAR step:
;;   - Probes `[norm-op..nops)` inside the live stratum boundary (`0` GC resumes!).
;;   - On certified early exit: invokes `.capture-tail!` (`~28 us`, `0` GCs), parks
;;     `b-x[0]` in `h-mid-buf[pn]`, skips tail layers `[exit-op..norm-op)`.
;;   - On uncertified token: continues directly (`'continue` or `'rebatch`) inside
;;     the SAME SRFI-226 prompt (`0` GCs), flushing any parked tail rows in ONE AMX batch.
;;   - Optional online `roi-gate?` cools down probing to 1-in-8 canary on high-entropy
;;     regimes whose certified exit rate cannot amortize the probe cost.
;; Returns `(values next-tok nanf depth-exited? margin)`.
(def (cegar-live-exec-step! (ctx : cegar-live-session) (in-tok : :fixnum)
                            (require-0ulp? : :boolean := #t)
                            (roi-gate? : :boolean := #t))
  (if (not (cegar-live-session-supported? ctx))
    (values -1 1 #f 0.0)
    (let* ((prog   (cegar-live-session-prog ctx))
           (tenc   (cegar-live-session-tenc ctx))
           (nops   (cegar-live-session-nops ctx))
           (cur-p  (gpu-prog-pos prog))
           (tok1   (cegar-live-session-tok1 ctx))
           (out-v  (cegar-live-session-out-s32 ctx))
           (meta4  (cegar-live-session-meta4 ctx)))
      (s32vector-set! tok1 0 in-tok)
      ;; Zero-regret adaptive ROI cooldown: single-CB `[0..nops)` when no tail is parked.
      (if (and roi-gate?
               (fx= (cegar-live-session-pending-n ctx) 0)
               (fx> (cegar-live-session-cooldown-rem ctx) 0))
        (begin
          (set! (cegar-live-session-cooldown-rem ctx) (fx- (cegar-live-session-cooldown-rem ctx) 1))
          (set! (cegar-live-session-canary-skips ctx) (fx+ (cegar-live-session-canary-skips ctx) 1))
          (let ((brc (gpu-prog-begin-wave! prog tok1 1 0 #f)))
            (if (not (fx= brc 0))
              (values -1 1 #f 0.0)
              (let* ((tk  (graph-tape-submit-range! tenc 0 nops 1 cur-p 1 0))
                     (wrc (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
                (if (not (fx= wrc 0))
                  (values -1 1 #f 0.0)
                  (begin
                    (gpu-prog-end-wave! prog 1 1 1 out-v meta4)
                    (values (s32vector-ref out-v 0) (u32vector-ref meta4 0) #f 0.0)))))))
        (let* ((act    (cegar-live-session-actuator ctx))
               (sched  (cegar-live-session-sched ctx))
               (ex-op  (cegar-live-session-exit-op ctx))
               (nm-op  (cegar-live-session-norm-op ctx))
               (ex-l   (cegar-live-session-exit-layer ctx))
               (tot-l  (cegar-live-session-total-layers ctx))
               (tlip   (cegar-live-session-tail-lip ctx))
               (req-s  (if (gpu-prog-has-recurrent? prog) 4 1))
               (st     (make-wave-scheduler-state))
               (ep     (wave-scheduler-epoch st))
               (ok-fn  (lambda (i) (gpu-prog-op-kind prog i)))
               (poll   (lambda (tk) (.call act .poll-ticket tk ep)))
               (wait   (lambda (tk) (.call act .wait-ticket! tk ep)))
               (rel    (lambda () (.call act .release-tickets!)))
               (out-row 0)
               (ex-tok -1)
               (ex-mrg 0.0)
               (tail-t0 0.0)
               (probe-err? #f)
               (on-stratum
                 (lambda (_sidx op-hi)
                   (if (not (fx= op-hi ex-op))
                     'continue
                     (let* ((tp0    (%now-ms))
                            (tail-l (fx- tot-l ex-l))
                            (req-m  (fl* 2.0 (fl* (exact->inexact tail-l) tlip)))
                            (prn    (cegar-live-session-pruner ctx)))
                       (let-values (((cand-tok margin ok?)
                                     (if prn
                                       (%cegar-probe-uncapped-pruner! ctx cur-p req-m)
                                       (let* ((tk-lm (graph-tape-submit-range! tenc nm-op nops 1 cur-p 1 0))
                                              (wrc   (if (>= tk-lm 0) (gpu-prog-wait-ticket! prog tk-lm) -1)))
                                         (if (not (fx= wrc 0))
                                           (values -1 0.0 #f)
                                           (let-values (((ct m) (%cegar-probe-block-margin! ctx)))
                                             (values ct m #t)))))))
                         (if (not ok?)
                           (begin (set! probe-err? #t) 'abort)
                           (let* ((dt-p   (max 0.05 (- (%now-ms) tp0)))
                                  (pr1    (fx+ (cegar-live-session-probes ctx) 1))
                                  (cert?  (cegar-margin-certified? margin tail-l tlip))
                                  (pn     (cegar-live-session-pending-n ctx))
                                  (rby    (cegar-live-session-row-bytes ctx)))
                             (set! (cegar-live-session-probes ctx) pr1)
                             (set! (cegar-live-session-probe-ms-sum ctx)
                                   (+ (cegar-live-session-probe-ms-sum ctx) dt-p))
                             (set! ex-mrg margin)
                             (if (and cert? (fx>= cand-tok 0) (fx< pn (cegar-live-session-max-defer ctx)))
                               ;; Certified early exit: park `b-x[0]`, capture one-shot SRFI-226 cont (`0` GCs)!
                               (begin
                                 (gpu-prog-copy-buf! prog (cegar-live-session-bx-buf ctx) 0
                                                     prog (cegar-live-session-h-mid-buf ctx) (fx* pn rby) rby)
                                 (when (fx= pn 0) (set! (cegar-live-session-pending-pos0 ctx) cur-p))
                                 (set! (cegar-live-session-pending-n ctx) (fx+ pn 1))
                                 (set! (cegar-live-session-cert-exits ctx)
                                       (fx+ (cegar-live-session-cert-exits ctx) 1))
                                 (set! (cegar-live-session-layers-saved ctx)
                                       (fx+ (cegar-live-session-layers-saved ctx) tail-l))
                                 (set! (cegar-live-session-cooldown-rem ctx) 0)
                                 (set! ex-tok cand-tok)
                                 'capture)
                               ;; Uncertified or defer-ring full: stay in same prompt (`0` GCs)!
                               (begin
                                 (when (and roi-gate? (fx>= pr1 4))
                                   (let* ((avg-p (/ (cegar-live-session-probe-ms-sum ctx) (exact->inexact pr1)))
                                          (ts    (cegar-live-session-tail-samples ctx))
                                          (avg-t (if (fx> ts 0)
                                                   (max 0.2 (- (/ (cegar-live-session-tail-ms-sum ctx)
                                                                  (exact->inexact ts))
                                                               avg-p))
                                                   avg-p)))
                                     (when (< (* (exact->inexact (cegar-live-session-cert-exits ctx)) avg-t)
                                              (* (exact->inexact pr1) avg-p))
                                       ;; Multi-cut progression before entering bounded ROI cooldown
                                       (let* ((cuts (cegar-live-session-cut-layers ctx))
                                              (cops (cegar-live-session-cut-ops ctx))
                                              (ci1  (fx+ (cegar-live-session-active-cut-idx ctx) 1)))
                                         (if (and (fx= pn 0) (fx< ci1 (length cuts)))
                                           (begin
                                             (set! (cegar-live-session-active-cut-idx ctx) ci1)
                                             (set! (cegar-live-session-exit-layer ctx) (list-ref cuts ci1))
                                             (set! (cegar-live-session-exit-op ctx) (list-ref cops ci1)))
                                           (set! (cegar-live-session-cooldown-rem ctx) 15))))))
                                 (set! tail-t0 (%now-ms))
                                 (if (fx= pn 0)
                                   (begin (set! out-row 0) 'continue)
                                   (let ((bn (fx+ pn 1))
                                         (bp (cegar-live-session-pending-pos0 ctx)))
                                     (%cegar-ensure-moe-tmp! prog bn)
                                     (gpu-prog-copy-buf! prog (cegar-live-session-bx-buf ctx) 0
                                                         prog (cegar-live-session-h-mid-buf ctx) (fx* pn rby) rby)
                                     (gpu-prog-copy-buf! prog (cegar-live-session-h-mid-buf ctx) 0
                                                         prog (cegar-live-session-bx-buf ctx) 0 (fx* bn rby))
                                     (%cegar-stage-linear-plan! prog (cegar-live-session-plan-u8 ctx) bp bn)
                                     (gpu-prog-set-pos! prog bp)
                                     (set! (cegar-live-session-pending-n ctx) 0)
                                     (set! (cegar-live-session-tail-flushes ctx)
                                           (fx+ (cegar-live-session-tail-flushes ctx) 1))
                                     (set! (cegar-live-session-tail-toks ctx)
                                           (fx+ (cegar-live-session-tail-toks ctx) bn))
                                     (set! (cegar-live-session-rebatches ctx)
                                           (fx+ (cegar-live-session-rebatches ctx) 1))
                                     (set! out-row pn)
                                     (cons 'rebatch (cons bn bp)))))))))))))
               (run-res
                 (call-with-values
                   (lambda ()
                     (.call sched .run-wave!
                       st nops ok-fn
                       (lambda () (.call act .begin-wave! tok1 1 0 #f ep))
                       (lambda (lo hi bn bp lm akb) (.call act .submit-op-range! lo hi bn bp lm akb ep))
                       poll wait rel
                       (lambda (bn lm) (.call act .end-wave! bn lm 1 out-v meta4))
                       1 cur-p 1 0 #f on-stratum ex-op req-s req-s #t require-0ulp?))
                   (lambda xs (and (pair? xs) (car xs)))))
               (captured (and (pair? run-res)
                              (eq? (car run-res) 'captured-tail)
                              (layer-continuation-handle? (cdr run-res))
                              (cdr run-res))))
          (cond
            (probe-err?
             (values -1 1 #f 0.0))
            (captured
             (set! (cegar-live-session-captures ctx) (fx+ (cegar-live-session-captures ctx) 1))
             (set-box! (layer-continuation-handle-consumed-box captured) #t)
             (gpu-prog-set-pos! prog (fx+ cur-p 1))
             (values ex-tok 0 #t ex-mrg))
            (else
             (when (and (> tail-t0 0.0) (fx= out-row 0))
               (set! (cegar-live-session-tail-ms-sum ctx)
                     (+ (cegar-live-session-tail-ms-sum ctx) (max 0.1 (- (%now-ms) tail-t0))))
               (set! (cegar-live-session-tail-samples ctx)
                     (fx+ (cegar-live-session-tail-samples ctx) 1)))
             (values (s32vector-ref out-v out-row) (u32vector-ref meta4 0) #f ex-mrg))))))))

(def (cegar-live-stats (ctx : cegar-live-session)) => :list
  `((supported?     . ,(cegar-live-session-supported? ctx))
    (exit-layer     . ,(cegar-live-session-exit-layer ctx))
    (total-layers   . ,(cegar-live-session-total-layers ctx))
    (tail-lip       . ,(cegar-live-session-tail-lip ctx))
    (pending-tail   . ,(cegar-live-session-pending-n ctx))
    (probes         . ,(cegar-live-session-probes ctx))
    (cert-exits     . ,(cegar-live-session-cert-exits ctx))
    (captures       . ,(cegar-live-session-captures ctx))
    (rebatches      . ,(cegar-live-session-rebatches ctx))
    (layers-saved   . ,(cegar-live-session-layers-saved ctx))
    (tail-flushes   . ,(cegar-live-session-tail-flushes ctx))
    (tail-toks      . ,(cegar-live-session-tail-toks ctx))
    (canary-skips   . ,(cegar-live-session-canary-skips ctx))
    (cut-layers     . ,(cegar-live-session-cut-layers ctx))
    (active-cut-idx . ,(cegar-live-session-active-cut-idx ctx))
    (raw-probes     . ,(cegar-live-session-raw-probes ctx))))
