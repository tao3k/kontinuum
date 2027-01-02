;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core Stateless Execution, Pruner Health, Shortlist Toggle, & Dyadic Prewarm
;;; Helpers for `device-wave-actuator.ss` (`runtime/wavefront/device-wave-actuator-core.ss`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-os-telemetry-u64!)
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel
        :tao3k/kontinuum/runtime/emmu-kv/shortlist
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-decode-wave-admit?
                 exec-residency-current-prewarm-admit?)
        "device-program.ss"
        "device-program-waves.ss"
        "graph-dispatch-encoder.ss"
        "geometric-wave-horizon.ss"
        "exact-lmhead-pruner.ss"
        (only-in "pre-wired-expert-slab-driver.ss"
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-cert-kind)
        "super32-graph-rewriter.ss"
        "persistent-megakernel-rewriter.ss"
        "prewarm-egraph-autolock.ss"
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-update/old!))

(export
  %make-fresh-metal-tape-encoder
  %metal-process-major-page-faults-impl
  %s32->list
  %prog-pruner-exact-only?
  %prog-pruner-skip-exact?
  %gpu-prog-run-step-impl!
  %gpu-prog-sync-forced-span-impl!
  %check-pruner-health!
  %pruner-ready-wave?
  %make-metal-draft-shortlist-toggle-impl
  %gpu-prog-prewarm-dyadic-waves-impl!)

(def (%make-fresh-metal-tape-encoder prog policy)
  (let ((enc (new-graph-tape-encoder
               (gpu-prog-op-count prog)
               (lambda (idx out) (gpu-prog-read-op prog idx out))
               (lambda (lib fn sk ht tt hb b64) (gpu-prog-resolve-pso! prog lib fn sk ht tt hb b64))
               (lambda (tape nd mr) (gpu-prog-submit-tape! prog tape nd mr))
               (lambda (ws4) (gpu-prog-wave-state! prog ws4))
               policy
               (lambda () (gpu-prog-runtime-bufs prog)))))
    (graph-tape-set-oopp-kv-hooks!
      enc
      (lambda () (gpu-prog-layer-emuu-kv-pos prog))
      (lambda () (gpu-prog-oopp-compacted? prog))
      (lambda () (gpu-prog-oopp-attn-lidx prog)))
    enc))

(def (%metal-process-major-page-faults-impl)
  (let ((buf (make-u64vector 12 0)))
    (if (fx= (host-os-telemetry-u64! buf) 1)
      (u64vector-ref buf 11)
      0)))

(def (%s32->list vec n)
  (let lp ((i 0) (acc '()))
    (if (>= i n) (reverse acc) (lp (+ i 1) (cons (s32vector-ref vec i) acc)))))

(def (%prog-pruner-exact-only? prog) => :boolean
  (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
    (not (and pdrv (eq? (pre-wired-expert-slab-driver-cert-kind pdrv) 'bounded-kl)))))

(def (%prog-pruner-skip-exact? prog) => :boolean
  (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
    (and pdrv (not (eq? (pre-wired-expert-slab-driver-cert-kind pdrv) 'bounded-kl)))))

;; Pure-Scheme single-token step (`temp = 0.0`: 0-ULP greedy via blind tape or
;; optional adaptive `ExactBitplaneLmHeadPruner.`; `temp > 0.0`: exact Gumbel-Max).
(def (%gpu-prog-run-step-impl! prog tenc tok temp seed meta4 pruner
                               tok1-opt out1-opt st4-opt super32-bank)
  (if (not (exec-residency-current-decode-wave-admit?))
    -1
    (let* ((nops (gpu-prog-op-count prog))
           (p0   (gpu-prog-pos prog))
           (tok1 (if tok1-opt (begin (s32vector-set! tok1-opt 0 tok) tok1-opt) (make-s32vector 1 tok)))
           (out1 (if out1-opt (begin (s32vector-set! out1-opt 0 -1) out1-opt) (make-s32vector 1 -1)))
           (st4  (or st4-opt (make-u32vector 4 0)))
           (t-fl (exact->inexact temp))
           (use-p? (and pruner (exact-lmhead-pruner-q6k? pruner) (fl<= t-fl 0.0)
                        (not (%prog-pruner-skip-exact? prog))
                        (< (graph-tape-encoder-shortlist-buf-id tenc) 0)
                        (exact-lmhead-pruner-should-use? pruner)))
           (_s32 (when (super32-layer-bank? super32-bank)
                   (super32-layer-bank-prepare-wave!
                     (:- super32-bank super32-layer-bank) (fx+ p0 1) 1 tenc: tenc)))
           (rc0  (gpu-prog-begin-wave! prog tok1 1 0 #f))
           (tkt  (cond
                   ((not (= rc0 0)) -1)
                   (use-p? (exact-lmhead-pruner-submit-fused! pruner tenc 1 p0 0 0.0 0 #f 1.0 (%prog-pruner-exact-only? prog)))
                   (else (graph-tape-submit-range! tenc 0 nops 1 p0 1 0))))
           (rc1  (if (>= tkt 0) (gpu-prog-wait-ticket! prog tkt) -1))
           (_brk (when (and use-p? (= rc1 0)) (exact-lmhead-pruner-record-outcome! pruner)))
           (_rel (gpu-prog-release-tickets! prog))
           (rc2  (if (= rc1 0) (gpu-prog-end-wave! prog 1 1 1 out1 st4) -1)))
      (if (not (= rc2 0))
        -1
        (let ((chosen
                (if (fl<= t-fl 0.0)
                  (s32vector-ref out1 0)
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
          0)))))

;; Single-wave coalesced KV/GDN/PLE prefix sync for silent forced spans.
(def (%gpu-prog-sync-forced-span-impl! prog tenc (toks-s32 : :s32vector) (n : :fixnum)
                                       (run-lmhead : :fixnum)) => :fixnum
  (if (or (fx<= n 0) (not (exec-residency-current-decode-wave-admit?)))
    -1
    (let* ((_cap (gpu-prog-ensure-batch-capacity! prog n))
           (nops (gpu-prog-op-count prog))
           (p0   (gpu-prog-pos prog))
           (lm?  (not (fx= run-lmhead 0)))
           (outn (if lm? (make-s32vector n -1) #f))
           (st4  (make-u32vector 4 0))
           (rc0  (gpu-prog-begin-wave! prog toks-s32 n 0 #f))
           (tkt  (if (= rc0 0) (graph-tape-submit-range! tenc 0 nops n p0 run-lmhead 0) -1))
           (rc1  (if (>= tkt 0) (gpu-prog-wait-ticket! prog tkt) -1))
           (rc2  (if (= rc1 0) (gpu-prog-end-wave! prog n run-lmhead 1 outn st4) -1)))
      (if (and (= rc2 0) (= (u32vector-ref st4 0) 0))
        (if lm? (s32vector-ref outn (fx- n 1)) 0)
        -1))))

;; Online adaptive survivor-rate monitor with bounded canary recovery.
(def (%check-pruner-health! prn cooldown-box streak-box)
  (let* ((st      (exact-lmhead-pruner-last-stats prn))
         (ovf     (cdr (assq 'overflow-full st)))
         (surv    (cdr (assq 'survivors st)))
         (V       (max 1 (cdr (assq 'vocab-size st))))
         (max-pct (if (eq? (exact-lmhead-pruner-w-dtype prn) 'q4_0) 20 24)))
    (if (or ovf (> (* surv 100) (* V max-pct)))
      (let ((ns (atomic-box-update! streak-box (lambda (cur) (+ cur 1)))))
        (when (>= ns 3)
          (atomic-box-set! cooldown-box 16)
          (atomic-box-set! streak-box 0)))
      (begin
        (atomic-box-set! streak-box 0)
        (atomic-box-set! cooldown-box 0)))))

(def (%pruner-ready-wave? prn-on? prn-seeded? prn-box cooldown-box)
  (let ((p (and (atomic-box-ref prn-on?) (atomic-box-ref prn-seeded?) (atomic-box-ref prn-box))))
    (if (not p)
      #f
      (let ((cd (atomic-box-update/old! cooldown-box (lambda (v) (if (> v 0) (- v 1) v)))))
        (if (> cd 0) #f p)))))

(def (%make-metal-draft-shortlist-toggle-impl prog actuator ranked-core-u32 cap)
  (let* ((vocab  (gpu-prog-vocab-size prog))
         (mseq   (gpu-prog-max-seq prog))
         (sl-cap (min vocab (max 64 cap)))
         (sl-buf (gpu-prog-alloc-raw-buf! prog (* sl-cap 4) 0))
         (sl-st  (make-emmu-kv-shortlist vocab mseq sl-cap))
         (sl-len (make-atomic-box 0)))
    (emmu-shortlist-set-static-core! sl-st ranked-core-u32)
    (let ((n (emmu-shortlist-compose! sl-st '() '())))
      (when (and (>= sl-buf 0) (> n 0))
        (gpu-prog-write-u32! prog sl-buf 0 (emmu-kv-shortlist-state-packed-ids sl-st) n)
        (atomic-box-set! sl-len n)))
    (lambda (enable? . rest)
      (if (and enable? (>= sl-buf 0))
        (begin
          (when (and (pair? rest) (pair? (car rest)))
            (let ((n (emmu-shortlist-compose! sl-st (car rest) '())))
              (when (> n 0)
                (gpu-prog-write-u32! prog sl-buf 0 (emmu-kv-shortlist-state-packed-ids sl-st) n)
                (atomic-box-set! sl-len n))))
          (when (> (atomic-box-ref sl-len) 0)
            (.call actuator .set-shortlist! sl-buf (atomic-box-ref sl-len))))
        (.call actuator .clear-shortlist!)))))

(def (%gpu-prog-prewarm-dyadic-waves-impl! prog tenc coord-opt autotune-pvm? pvm-bank pvm-budget-ms)
  (if (not (exec-residency-current-prewarm-admit?))
    '(0 . 0)
    (let ((work
            (lambda ()
              (let ((nops (gpu-prog-op-count prog)))
                (if (or (fx<= nops 0) (not (gpu-program-dev prog)))
                  '(0 . 0)
                  (let* ((_rb      (gpu-prog-runtime-bufs prog))
                         (bcap     (max 1 (gpu-prog-batch-cap prog)))
                         (need-mt  (* (min bcap 64) 8 8192 4))
                         (_mt      (when (< (gpu-program-moe-tmp-bytes prog) need-mt)
                                     (let ((old (gpu-program-moe-tmp-buf prog))
                                           (nb  (gpu-prog-alloc-raw-buf! prog need-mt 1)))
                                       (set! (gpu-program-moe-tmp-buf prog) nb)
                                       (set! (gpu-program-moe-tmp-bytes prog) need-mt)
                                       (when (>= old 0) (gpu-prog-free-buf! prog old)))))
                         (dyadic-bs (let lp ((b 1) (acc '()))
                                      (if (> b bcap) (reverse acc) (lp (* b 2) (cons b acc)))))
                         (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
                         (has-ple? (and (gpu-prog-has-ple? prog) #t))
                         (old-save (gpu-program-wave-save-recur-in? prog))
                         (old-ro   (gpu-program-wave-gdn-readonly? prog))
                         (tcount   0)
                         (rcount   0)
                         (warm!    (lambda (B run-lm? save? ro-mode)
                                     (set! (gpu-program-wave-save-recur-in? prog) save?)
                                     (set! (gpu-program-wave-gdn-readonly? prog) ro-mode)
                                     (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops B 0 run-lm? 0)
                                     (set! tcount (fx+ tcount 1)))))
                    (dynamic-wind
                      void
                      (lambda ()
                        (for-each (lambda (b) (warm! b #f #f 0)) dyadic-bs)
                        (warm! 1 #t #f 0)
                        (for-each (lambda (b) (warm! b #t has-rec? (if has-rec? 1 0))) '(2 4 8))
                        (for-each (lambda (b) (warm! b #t has-rec? 0)) '(16 32))
                        (when has-rec?
                          (for-each (lambda (b) (warm! b #t #t 2)) '(2 4 8))
                          (for-each
                            (lambda (fn)
                              (when (fx>= (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0) 0)
                                (set! rcount (fx+ rcount 1))))
                            (if has-ple?
                              '("mg_compact_rows_by_plan" "mg_ple_gate_and_conv_b"
                                "mg_gdn_conv1d_silu_b" "mg_gdn_l2norm_qk_b"
                                "mg_gdn_recurrence_b" "mg_gdn_rmsnorm_gate_b")
                              '("mg_compact_rows_by_plan" "mg_gdn_conv1d_silu_b"
                                "mg_gdn_l2norm_qk_b" "mg_gdn_recurrence_b" "mg_gdn_rmsnorm_gate_b"))))
                        (when (and autotune-pvm? (persistent-megakernel-bank? pvm-bank))
                          (persistent-megakernel-autotune!
                            prog tenc (:- pvm-bank persistent-megakernel-bank)
                            budget-ms: pvm-budget-ms lock-winner?: #t)))
                      (lambda ()
                        (set! (gpu-program-wave-save-recur-in? prog) old-save)
                        (set! (gpu-program-wave-gdn-readonly? prog) old-ro)))
                    (cons tcount rcount)))))))
      (if (dyadic-prewarm-coordinator? coord-opt)
        (dyadic-prewarm-run! coord-opt work)
        (begin (work) 'prewarmed)))))
