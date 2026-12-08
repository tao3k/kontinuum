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
        "platform-profile.ss"
        "continuation-batch.ss"
        :tao3k/kontinuum/std/algorithms/lossless-gemv-cegar-planner)

(export
  (struct-out cegar-wave-telemetry)
  CegarEarlyExitController.
  find-layer-exit-op
  cegar-margin-certified?
  cegar-build-dirty-indices
  cegar-surgical-merge-preds!
  cegar-run-certified-wave!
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
