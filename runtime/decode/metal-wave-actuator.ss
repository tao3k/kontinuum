;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Zero-Graph Hardware Adapter for the Backend-Agnostic `WaveActuator.`
;;; Protocol (`runtime/decode/metal-wave-actuator.ss`).
;;;
;;; Drives `gpu-program` (100% pure Scheme IR & wave state) over the minimal
;;; blind GPU device/buffer/PSO/tape FFI (`csrc/ffi-gpu-device.ss`).

(import (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/csrc/ffi-gpu-device
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel
        :tao3k/kontinuum/runtime/emmu-kv/shortlist
        "device-program.ss"
        "platform-profile.ss"
        "continuation-batch.ss"
        "graph-dispatch-encoder.ss")

(export
  make-metal-tape-encoder
  make-metal-wave-actuator
  make-metal-draft-shortlist-toggle
  make-metal-continuation-forward-fn
  metal-process-major-page-faults
  gpu-prog-run-step!)

(def (make-metal-tape-encoder prog (policy DispatchPolicy.))
  (new-graph-tape-encoder
    (gpu-prog-op-count prog)
    (lambda (idx out) (gpu-prog-read-op prog idx out))
    (lambda (lib fn sk ht tt hb b64) (gpu-prog-resolve-pso! prog lib fn sk ht tt hb b64))
    (lambda (tape nd mr) (gpu-prog-submit-tape! prog tape nd mr))
    (lambda (ws4) (gpu-prog-wave-state! prog ws4))
    policy
    (lambda () (gpu-prog-runtime-bufs prog))))

(def (metal-process-major-page-faults)
  (let ((v (c-kont-gpu-process-majflt)))
    (if (< v 0) 0 v)))

(register-process-majflt-probe! metal-process-major-page-faults)

;; Pure-Scheme single-token step (`temp = 0.0`: 0-ULP greedy via blind tape;
;; `temp > 0.0`: exact Gumbel-Max over logits read from UMA buffer).
(def (gpu-prog-run-step! prog tenc tok temp seed meta4)
  (let* ((nops (gpu-prog-op-count prog))
         (p0   (gpu-prog-pos prog))
         (tok1 (make-s32vector 1 tok))
         (out1 (make-s32vector 1 -1))
         (st4  (make-u32vector 4 0))
         (rc0  (gpu-prog-begin-wave! prog tok1 1 0 #f))
         (tkt  (if (= rc0 0) (graph-tape-submit-range! tenc 0 nops 1 p0 1 0) -1))
         (rc1  (if (>= tkt 0) (gpu-prog-wait-ticket! prog tkt) -1))
         (rc2  (if (= rc1 0) (gpu-prog-end-wave! prog 1 1 1 out1 st4) -1)))
    (if (not (= rc2 0))
      -1
      (let* ((t-fl (exact->inexact temp))
             (chosen
               (if (fl<= t-fl 0.0)
                 (s32vector-ref out1 0)
                 ;; Exact pure-Scheme Gumbel-Max fallback when T > 0
                 (let* ((V (gpu-prog-vocab-size prog))
                        (lb (gpu-program-out-logits-buf prog)))
                   (if (or (<= V 0) (< lb 0))
                     (s32vector-ref out1 0)
                     (let ((logits (make-f32vector V 0.0)))
                       (gpu-prog-read-f32! prog lb 0 logits V)
                       (let lp ((v 0) (st seed) (bv 0) (bs -inf.0))
                         (if (>= v V) bv
                           (let-values (((u ns) (splitmix64-uniform-open01 st)))
                             (let ((sc (fl+ (f32vector-ref logits v) (gumbel-sample-max 1 t-fl u))))
                               (if (fl> sc bs) (lp (+ v 1) ns v sc) (lp (+ v 1) ns bv bs))))))))))))
        (u32vector-set! meta4 0 chosen)
        (u32vector-set! meta4 1 (u32vector-ref st4 0))
        (u32vector-set! meta4 2 (u32vector-ref st4 1))
        (u32vector-set! meta4 3 (u32vector-ref st4 2))
        0))))

(def (make-metal-wave-actuator prog (profile UnifiedAmxProfile.) (policy DispatchPolicy.))
  (let ((bid  (.@ profile backend-id))
        (tenc (make-metal-tape-encoder prog policy)))
    (make-custom-wave-actuator
      profile
      (.o
        tape-encoder:      tenc
        .set-shortlist!:   (lambda (buf-id sl-len) (graph-tape-set-shortlist! tenc buf-id sl-len))
        .clear-shortlist!: (lambda () (graph-tape-clear-shortlist! tenc))
        .op-count:         (lambda () (gpu-prog-op-count prog))
        .op-kind:          (lambda (idx) (gpu-prog-op-kind prog idx))
        .pos:              (lambda () (gpu-prog-pos prog))
        .set-pos!:         (lambda (np) (gpu-prog-set-pos! prog np))
        .max-seq:          (lambda () (gpu-prog-max-seq prog))
        .has-recurrent?:   (lambda () (gpu-prog-has-recurrent? prog))
        .begin-wave!:      (lambda (toks n save-rec plan-u8 _epoch)
                             (gpu-prog-begin-wave! prog toks n save-rec plan-u8))
        .stage-h2d!:       (lambda (_toks _n _plan-u8 epoch)
                             (make-wave-ticket bid 0 epoch))
        .poll-dma:         (lambda (dma-tk expected-epoch)
                             (ticket-matches-actuator? dma-tk bid expected-epoch))
        .wait-dma!:        (lambda (dma-tk expected-epoch)
                             (let ((v (ticket-matches-actuator? dma-tk bid expected-epoch)))
                               (if (= v +ticket-completed+) 0 v)))
        .submit-op-range!: (lambda (lo hi bn bp lm akb epoch)
                             (let ((raw (graph-tape-submit-range! tenc lo hi bn bp lm akb)))
                               (make-wave-ticket bid raw epoch)))
        .poll-ticket:      (lambda (tk expected-epoch)
                             (let ((v (ticket-matches-actuator? tk bid expected-epoch)))
                               (if (= v +ticket-completed+)
                                 (gpu-prog-poll-ticket prog (wave-ticket-slot-id tk))
                                 v)))
        .wait-ticket!:     (lambda (tk expected-epoch)
                             (let ((v (ticket-matches-actuator? tk bid expected-epoch)))
                               (if (= v +ticket-completed+)
                                 (gpu-prog-wait-ticket! prog (wave-ticket-slot-id tk))
                                 v)))
        .release-tickets!: (lambda () (gpu-prog-release-tickets! prog))
        .end-wave!:        (lambda (bn lm adv out-preds meta4)
                             (gpu-prog-end-wave! prog bn lm adv out-preds meta4))
        .compact-kv-plan!: (lambda (plan-u8) (gpu-prog-compact-kv-plan! prog plan-u8))
        .recur-snapshot!:  (lambda () (gpu-prog-recur-snapshot! prog))
        .recur-restore!:   (lambda () (gpu-prog-recur-restore! prog))
        .recur-replay!:    (lambda (na) (gpu-prog-recur-replay! prog na))
        .step!:            (lambda (tok temp seed meta4)
                             (gpu-prog-run-step! prog tenc tok temp seed meta4))))))

;; Allocates ONE shared GPU shortlist buffer for `prog` and returns a toggle
;; closure `(enable? [extra-toks])` for draft-only 8K shortlist.
(def (make-metal-draft-shortlist-toggle prog actuator ranked-core-u32 (cap 8192))
  (let* ((vocab  (gpu-prog-vocab-size prog))
         (mseq   (gpu-prog-max-seq prog))
         (sl-cap (min vocab (max 64 cap)))
         (sl-buf (gpu-prog-alloc-raw-buf! prog (* sl-cap 4) 0))
         (sl-st  (make-emmu-kv-shortlist vocab mseq sl-cap))
         (sl-len (box 0)))
    (emmu-shortlist-set-static-core! sl-st ranked-core-u32)
    (let ((n (emmu-shortlist-compose! sl-st '() '())))
      (when (and (>= sl-buf 0) (> n 0))
        (gpu-prog-write-u32! prog sl-buf 0 (emmu-kv-shortlist-state-packed-ids sl-st) n)
        (set-box! sl-len n)))
    (lambda (enable? . rest)
      (if (and enable? (>= sl-buf 0))
        (begin
          (when (and (pair? rest) (pair? (car rest)))
            (let ((n (emmu-shortlist-compose! sl-st (car rest) '())))
              (when (> n 0)
                (gpu-prog-write-u32! prog sl-buf 0 (emmu-kv-shortlist-state-packed-ids sl-st) n)
                (set-box! sl-len n))))
          (when (> (unbox sl-len) 0)
            (.call actuator .set-shortlist! sl-buf (unbox sl-len))))
        (.call actuator .clear-shortlist!)))))

(def (make-metal-continuation-forward-fn prog _has-rec?
                                         (scheduler-proto #f)
                                         (aux-thunk-box #f)
                                         (require-0ulp? #f)
                                         (profile UnifiedAmxProfile.))
  (make-continuation-forward-fn
    (make-metal-wave-actuator prog profile)
    scheduler-proto
    aux-thunk-box
    require-0ulp?
    profile))
